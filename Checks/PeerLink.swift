// Run from the repository root on macOS:
// out=$(mktemp -d) && xcrun swiftc Shared/*.swift Link/HouseLink.swift Checks/PeerLink.swift -o "$out/peer" && "$out/peer"
import Foundation
import Network

@main @MainActor
struct PeerLinkCheck {
    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("peer.sqlite")
        let db = try ObservationStore(url: url)
        for i in 0...512 {
            try db.save(ObservedDevice(id: "speaker-\(i)", name: "Speaker \(i)", service: "_airplay._tcp",
                                       available: true, latencyMS: 5, lastSeen: .now, presence: .responding))
        }
        let monitor = HouseMonitor(storageURL: url)
        monitor.beginRun("Test scene")
        for i in 0...30 { monitor.record(.home, subject: "Event \(i)", detail: "Synthetic change") }
        precondition(monitor.activeRun != nil && monitor.storageWarning == nil)

        let secret = PairingSecret.make()
        for dash in ["-", "–", "—"] {
            let code = PairingSecret.display(secret).lowercased().replacingOccurrences(of: "–", with: dash)
            precondition(PairingSecret.normalize(code) == secret)
        }
        precondition(LinkWire.bodyLength(from: Data([0, 0, 0, 0])) == nil)
        precondition(LinkWire.bodyLength(from: Data([255, 255, 255, 255])) == nil)
        let future = LinkedSnapshot(version: 2, sampledAt: .now, observing: false, activeRun: nil, devices: [], events: [])
        let futureBytes = try JSONEncoder().encode(future)
        precondition(LinkWire.snapshot(from: futureBytes) == nil)

        let server = HouseLink()
        server.attach(monitor)
        func parameters(_ code: String) -> NWParameters {
            let options = LinkWire.parameters(secret: code)
            options.requiredInterfaceType = .loopback
            return options
        }
        let listener = try NWListener(using: parameters(secret))
        listener.newConnectionHandler = { connection in Task { @MainActor in server.accept(connection) } }
        defer { listener.cancel(); server.stop() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { fatalError("Loopback check timed out") }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { state in
                if case .ready = state { listener.stateUpdateHandler = nil; ready.resume() }
                if case .failed(let error) = state { fatalError("Listener failed: \(error)") }
            }
            listener.start(queue: .main)
        }
        let port = listener.port!
        let wrongCode = String(secret.dropLast()) + (secret.last == "A" ? "B" : "A")
        let wrong = NWConnection(host: .ipv4(.loopback), port: port, using: parameters(wrongCode))
        await withCheckedContinuation { rejected in
            wrong.stateUpdateHandler = { state in
                switch state {
                case .waiting(.tls), .failed(.tls):
                    wrong.stateUpdateHandler = nil
                    rejected.resume()
                case .ready: fatalError("Wrong pairing code authenticated")
                default: break
                }
            }
            wrong.start(queue: .main)
        }
        wrong.cancel()

        let peer = NWConnection(host: .ipv4(.loopback), port: port, using: parameters(secret))
        defer { peer.cancel() }
        await withCheckedContinuation { ready in
            peer.stateUpdateHandler = { state in
                if case .ready = state { peer.stateUpdateHandler = nil; ready.resume() }
                if case .failed(let error) = state { fatalError("Paired client failed: \(error)") }
            }
            peer.start(queue: .main)
        }
        precondition(LinkWire.authenticated(peer))
        func receive(_ count: Int) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                peer.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    if let data, data.count == count { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? NWError.posix(.ECONNRESET)) }
                }
            }
        }
        let header = try await receive(4)
        guard let length = LinkWire.bodyLength(from: header) else { fatalError("Invalid length") }
        let body = try await receive(length)
        guard let snapshot = LinkWire.snapshot(from: body) else { fatalError("Invalid snapshot") }
        precondition(server.readers == 1 && snapshot.activeRun == monitor.activeRun && !snapshot.observing)
        precondition(snapshot.devices.count == 512 && snapshot.devices.first?.presence == .remembered)
        precondition(snapshot.events.count == 30 && snapshot.events.first?.subject == "Event 30")
        precondition(snapshot.events.last?.subject == "Event 1")
        print("PASS · Paired TLS loopback, wrong-code rejection, version checks, 512 services and 30 recent events.")
    }
}
