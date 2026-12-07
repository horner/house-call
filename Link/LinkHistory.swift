import Foundation
import Network

/// These commands are accepted only on the established PSK-authenticated snapshot connection.
enum LinkHistoryRequest: Codable {
    case probes(id: UUID, serviceID: String, from: Date, to: Date, bucketCount: Int)
    case runs(id: UUID)
    case run(id: UUID, runID: UUID)
    case cancel(id: UUID)

    var id: UUID {
        switch self {
        case let .probes(id, _, _, _, _), let .runs(id), let .run(id, _), let .cancel(id): return id
        }
    }

    var valid: Bool {
        if case let .probes(_, serviceID, start, end, count) = self {
            let duration = end.timeIntervalSince(start)
            return !serviceID.isEmpty && serviceID.utf8.count <= 512 && (1...512).contains(count)
                && duration > 0 && duration <= ObservationStore.retention
        }
        return true
    }
}

struct LinkHistoryResponse: Codable {
    let id: UUID
    var bins: [ProbeHistoryBin]?
    var events: [HouseEvent]?
    var more: Bool?
    var error: String?
}

struct LinkHistoryError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension LinkWire {
    static let maxCommandBytes = 4096
    static let maxEventTransfer = 8 * 1024 * 1024

    /// A run can exceed one snapshot frame. Preserve newest-first order across bounded frames.
    static func eventFrames(_ events: [HouseEvent], id: UUID) async throws -> [Data] {
        var frames: [Data] = []
        var totalBytes = 0
        func append(_ slice: ArraySlice<HouseEvent>, more: Bool) throws {
            try Task.checkCancellation()
            let response = LinkHistoryResponse(id: id, events: Array(slice), more: more)
            let data: Data
            do { data = try frame(response) }
            catch {
                guard slice.count > 1 else { throw error }
                let middle = slice.index(slice.startIndex, offsetBy: slice.count / 2)
                try append(slice[..<middle], more: true)
                try append(slice[middle...], more: more)
                return
            }
            totalBytes += data.count
            guard totalBytes <= maxEventTransfer else {
                throw LinkHistoryError(message: "This run exceeds the remote history limit.")
            }
            frames.append(data)
        }
        try append(events[...], more: false)
        return frames
    }

    static func receive(from connection: NWConnection, limit: Int = maxBytes, then: @escaping @MainActor (Data?) -> Void) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { data, _, _, error in
            guard error == nil, let data, let length = bodyLength(from: data), length <= limit else {
                Task { @MainActor in then(nil) }; return
            }
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                Task { @MainActor in then(error == nil && body?.count == length ? body : nil) }
            }
        }
    }
}

@MainActor
final class LinkHistoryServer {
    private let connection: NWConnection
    private let monitor: HouseMonitor
    private let onEnd: () -> Void
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var stopped = false

    init(connection: NWConnection, monitor: HouseMonitor, onEnd: @escaping () -> Void) {
        self.connection = connection
        self.monitor = monitor
        self.onEnd = onEnd
    }

    func readNext() {
        LinkWire.receive(from: connection, limit: LinkWire.maxCommandBytes) { [weak self] body in
            guard let self, !self.stopped else { return }
            guard let body, let request = try? JSONDecoder().decode(LinkHistoryRequest.self, from: body)
            else { self.onEnd(); return }
            if case let .cancel(id) = request {
                self.tasks.removeValue(forKey: id)?.cancel()
            } else {
                guard self.tasks.count < 4, self.tasks[request.id] == nil else { self.onEnd(); return }
                self.tasks[request.id] = Task { await self.respond(to: request) }
            }
            self.readNext()
        }
    }

    func stop() {
        stopped = true
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    private func respond(to request: LinkHistoryRequest) async {
        defer { if !Task.isCancelled { tasks.removeValue(forKey: request.id) } }
        guard !Task.isCancelled else { return }
        let frames: [Data]
        do {
            guard request.valid else { throw LinkHistoryError(message: "Invalid history range.") }
            switch request {
            case let .probes(id, serviceID, start, end, count):
                guard monitor.devices.contains(where: { $0.id == serviceID }) else {
                    throw LinkHistoryError(message: "This service is unavailable on the Mac.")
                }
                let bins = try await monitor.probeHistory(for: serviceID, from: start, to: end, bucketCount: count)
                frames = [try LinkWire.frame(LinkHistoryResponse(id: id, bins: bins))]
            case let .runs(id):
                let events = try await monitor.recordedEvents(for: nil)
                frames = try await LinkWire.eventFrames(Array(events.prefix(100)), id: id)
            case let .run(id, runID):
                let events = try await monitor.recordedEvents(for: runID)
                frames = try await LinkWire.eventFrames(Array(events.prefix(2_000)), id: id)
            case .cancel: return
            }
        } catch {
            guard !Task.isCancelled else { return }
            let message = (error as? LinkHistoryError)?.message ?? "The Mac could not read this history."
            guard let frame = try? LinkWire.frame(LinkHistoryResponse(id: request.id, error: message)) else { return }
            frames = [frame]
        }
        for frame in frames {
            guard !Task.isCancelled, !stopped else { return }
            let error = await withCheckedContinuation { continuation in
                connection.send(content: frame, completion: .contentProcessed { continuation.resume(returning: $0) })
            }
            if error != nil { if !stopped { onEnd() }; return }
        }
    }
}

@MainActor
final class LinkHistoryClient {
    private struct Pending {
        let request: LinkHistoryRequest
        let continuation: CheckedContinuation<LinkHistoryResponse, Error>
        let timeout: Task<Void, Never>
        var events: [HouseEvent] = []
        var bytes = 0
    }
    private var pending: [UUID: Pending] = [:]

    func request(_ request: LinkHistoryRequest, on connection: NWConnection) async throws -> LinkHistoryResponse {
        try Task.checkCancellation()
        if case .cancel = request { throw CancellationError() }
        guard request.valid, pending.count < 4, pending[request.id] == nil else {
            throw LinkHistoryError(message: "This Mac history request is unavailable.")
        }
        let frame = try LinkWire.frame(request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeout = Task {
                    try? await Task.sleep(for: .seconds(15))
                    if !Task.isCancelled {
                        cancel(request.id, on: connection, error: LinkHistoryError(message: "The Mac did not answer the history request."))
                    }
                }
                pending[request.id] = Pending(request: request, continuation: continuation, timeout: timeout)
                connection.send(content: frame, completion: .contentProcessed { [weak self] error in
                    if let error { Task { @MainActor in self?.fail(request.id, with: error) } }
                })
            }
        } onCancel: {
            Task { @MainActor in self.cancel(request.id, on: connection, error: CancellationError()) }
        }
    }

    private func cancel(_ id: UUID, on connection: NWConnection, error: Error) {
        guard pending[id] != nil else { return }
        fail(id, with: error)
        if let frame = try? LinkWire.frame(LinkHistoryRequest.cancel(id: id)) {
            connection.send(content: frame, completion: .idempotent)
        }
    }

    private func fail(_ id: UUID, with error: Error) {
        guard let item = pending.removeValue(forKey: id) else { return }
        item.timeout.cancel()
        item.continuation.resume(throwing: error)
    }

    func disconnected() {
        for id in Array(pending.keys) { fail(id, with: LinkHistoryError(message: "The Mac disconnected.")) }
    }

    func receive(_ response: LinkHistoryResponse, byteCount: Int) -> Bool {
        guard var item = pending[response.id] else { return true } // A cancelled request can have a frame in flight.
        if let message = response.error {
            fail(response.id, with: LinkHistoryError(message: message))
            return true
        }
        var combined = response
        switch item.request {
        case let .probes(_, _, start, end, count):
            guard let bins = response.bins, bins.count <= count, response.events == nil, response.more != true,
                  bins.allSatisfy({ bin in
                      (start...end).contains(bin.start) && [bin.successCount, bin.failureCount, bin.earlierSampleCount].allSatisfy { (0...Int(Int32.max)).contains($0) }
                          && [bin.averageMS, bin.minimumMS, bin.maximumMS, bin.earlierAverageMS].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
                  }) else { return false }
        case .runs, .run:
            let limit: Int
            if case .runs = item.request { limit = 100 } else { limit = 2_000 }
            guard let events = response.events, response.bins == nil, item.events.count + events.count <= limit,
                  item.bytes + byteCount <= LinkWire.maxEventTransfer else { return false }
            item.events.append(contentsOf: events)
            item.bytes += byteCount
            if response.more == true {
                guard !events.isEmpty else { return false }
                pending[response.id] = item
                return true
            }
            combined.events = item.events
        case .cancel: return false
        }
        pending.removeValue(forKey: response.id)
        item.timeout.cancel()
        item.continuation.resume(returning: combined)
        return true
    }
}
