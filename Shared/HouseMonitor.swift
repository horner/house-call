import Combine
import Foundation

@MainActor
final class HouseMonitor: ObservableObject {
    @Published private(set) var devices: [ObservedDevice] = []
    @Published private(set) var events: [HouseEvent] = []
    @Published private(set) var activeRun: UUID?
    @Published private(set) var active = false
    @Published private(set) var status = "Ready"
    @Published private(set) var storageWarning: String?

    private let observer = LANObserver()
    private var store: ObservationStore?
    private var browserErrors: [String: String] = [:]
    private var lastSavedProbe: [String: Date] = [:]
    private var pruneAfter = Date.now.addingTimeInterval(3600)

    init(storageURL: URL? = nil) {
        do {
            let db = try ObservationStore(url: storageURL ?? ObservationStore.defaultURL())
            store = db
            try db.prune(olderThan: Date.now.addingTimeInterval(-30 * 86400))
            events = try db.recent()
            devices = try db.devices().map { previous in
                var device = previous
                device.available = false
                device.presence = .remembered
                device.latencyMS = nil
                return device
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            activeRun = try db.activeRun()
        } catch { storageFailure(error) }
        observer.servicesChanged = { [weak self] type, services in self?.discover(type, services) }
        observer.probeFinished = { [weak self] id, ms, error in self?.probe(id, ms, error) }
        observer.stateChanged = { [weak self] type, error in
            guard let self else { return }
            self.browserErrors[type] = error
            self.refreshStatus()
        }
    }

    func start() {
        guard !active else { return }
        active = true
        browserErrors.removeAll()
        refreshStatus()
        record(.system, subject: "Observer started", detail: "Watching this device’s LAN. Earlier gaps are unobserved.")
        observer.start()
    }

    func stop() {
        guard active else { return }
        observer.stop()
        active = false
        for i in devices.indices {
            devices[i].available = false
            devices[i].latencyMS = nil
            devices[i].presence = .remembered
        }
        refreshStatus()
        record(.system, subject: "Observer paused", detail: "Events during this gap may be missing.")
    }

    func beginRun(_ name: String) {
        guard activeRun == nil else { return }
        let run = UUID()
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let event = HouseEvent(id: UUID(), time: .now, kind: .marker, subject: title.isEmpty ? "Scene run" : String(title.prefix(180)),
                               detail: "Observation window opened", milliseconds: nil, runID: run)
        changeRun(to: run, marker: event)
        if activeRun == run { observer.sampleNow() }
    }

    func markWarning() {
        guard activeRun != nil else { return }
        record(.marker, subject: "Siri warning reported", detail: "Manually marked by the observer.")
    }

    func endRun() {
        guard let run = activeRun else { return }
        let event = HouseEvent(id: UUID(), time: .now, kind: .marker, subject: "Run ended",
                               detail: "Observation window closed", milliseconds: nil, runID: run)
        changeRun(to: nil, marker: event)
    }

    private func changeRun(to id: UUID?, marker: HouseEvent) {
        do { try store?.changeRun(to: id, marker: marker) }
        catch { storageFailure(error); return }
        activeRun = id
        publish(marker)
    }

    func record(_ kind: EventKind, subject: String, detail: String, milliseconds: Double? = nil,
                at: Date = .now, homeReachable: Bool? = nil) {
        var run = activeRun
        if kind == .packet, let store {
            do { run = try store.run(at: at) } catch { storageFailure(error) }
        }
        save(HouseEvent(id: UUID(), time: at, kind: kind, subject: subject, detail: detail,
                        milliseconds: milliseconds, runID: run, homeReachable: homeReachable))
    }

    /// An explicitly launched action can finish after the user closes its observation window.
    func recordRunResult(_ kind: EventKind, runID: UUID, subject: String, detail: String) {
        save(HouseEvent(id: UUID(), time: .now, kind: kind, subject: subject, detail: detail,
                        milliseconds: nil, runID: runID))
    }

    private func save(_ event: HouseEvent) {
        do {
            try store?.add(event)
            if Date.now >= pruneAfter {
                try store?.prune(olderThan: Date.now.addingTimeInterval(-30 * 86400))
                pruneAfter = Date.now.addingTimeInterval(3600)
            }
        } catch { storageFailure(error) }
        publish(event)
    }

    func recentRuns() -> [HouseEvent] {
        do { if let store { return try store.recentRuns() } } catch { storageFailure(error) }
        return events.filter { $0.kind == .marker && $0.detail == "Observation window opened" }
    }

    func history(for run: UUID) -> [HouseEvent] {
        do { if let store { return try store.recent(limit: 2000, runID: run) } }
        catch { storageFailure(error) }
        return events.filter { $0.runID == run }
    }

    private func publish(_ event: HouseEvent) {
        let position = events.firstIndex(where: { $0.time <= event.time }) ?? events.count
        events.insert(event, at: position)
        if events.count > 500 { events.removeLast(events.count - 500) }
    }

    private func discover(_ type: String, _ found: [LANObserver.Service]) {
        let ids = Set(found.map(\.id))
        for index in devices.indices where devices[index].service == type && devices[index].available && !ids.contains(devices[index].id) {
            devices[index].available = false
            devices[index].latencyMS = nil
            devices[index].presence = .absent
            persist(devices[index])
            record(.discovery, subject: devices[index].name, detail: "Bonjour withdrew \(type).")
        }
        for item in found {
            if let index = devices.firstIndex(where: { $0.id == item.id }) {
                guard !devices[index].available else { continue }
                devices[index].available = true
                devices[index].presence = .advertised
                devices[index].lastSeen = .now
                persist(devices[index])
            } else {
                let device = ObservedDevice(id: item.id, name: item.name, service: type, available: true,
                                            latencyMS: nil, lastSeen: .now, presence: .advertised)
                devices.append(device)
                persist(device)
            }
            record(.discovery, subject: item.name, detail: "Discovered \(type) via Bonjour.")
        }
        devices.sort { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    private func probe(_ id: String, _ elapsed: Double?, _ failure: String?) {
        guard let i = devices.firstIndex(where: { $0.id == id }), devices[i].available else { return }
        let prior = devices[i].presence
        let presence: DevicePresence = elapsed == nil ? .connectionFailed : .responding
        devices[i].presence = presence
        devices[i].latencyMS = elapsed
        if elapsed != nil { devices[i].lastSeen = .now }
        let now = Date.now
        // Record every probe during a marked run, plus transitions and one baseline sample per minute.
        if activeRun != nil || prior != presence || now.timeIntervalSince(lastSavedProbe[id] ?? .distantPast) >= 60 {
            lastSavedProbe[id] = now
            persist(devices[i])
            record(.reachability, subject: devices[i].name,
                   detail: failure ?? "Connected to advertised \(devices[i].service) service.", milliseconds: elapsed)
        }
    }

    private func persist(_ device: ObservedDevice) {
        do { try store?.save(device) } catch { storageFailure(error) }
    }

    private func storageFailure(_ error: Error) {
        storageWarning = "History storage: \(error.localizedDescription)"
        refreshStatus()
    }

    private func refreshStatus() {
        if let storageWarning { status = storageWarning }
        else if !active { status = "Paused" }
        else if let error = browserErrors.sorted(by: { $0.key < $1.key }).first {
            status = "Bonjour \(error.key): \(error.value)"
        }
        else { status = "Observing locally" }
    }
}
