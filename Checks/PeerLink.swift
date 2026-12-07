// Run from the repository root on macOS:
// out=$(mktemp -d) && xcrun swiftc Shared/*.swift Link/HouseLink.swift Link/DisplayPairing.swift Checks/PeerLink.swift -o "$out/peer" && "$out/peer"
import Foundation
import Network

@MainActor
private final class PairingEndpoint {
    var session: DisplayPairing?
    var code: String?
    var credential: String?
    var cancelled = false

    func start(_ connection: NWConnection, role: DisplayPairing.Role) {
        session = DisplayPairing(connection: connection, role: role,
            onCode: { [weak self] in self?.code = $0 },
            onPaired: { [weak self] in self?.credential = $0 },
            onCancel: { [weak self] in self?.cancelled = true })
        session?.start()
    }
}

@main @MainActor
struct PeerLinkCheck {
    private enum Decision { case macFirst, tvFirst, reject }

    private static func waitFor(_ description: String, until condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition() {
            precondition(clock.now < deadline, "Timed out waiting for \(description)")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func start(_ listener: NWListener) async {
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { state in
                if case .ready = state { listener.stateUpdateHandler = nil; ready.resume() }
                if case .failed(let error) = state { fatalError("Listener failed: \(error)") }
            }
            listener.start(queue: .main)
        }
    }

    private static func compareCodes(_ decision: Decision) async throws -> String? {
        let mac = PairingEndpoint(), tv = PairingEndpoint()
        func loopback() -> NWParameters {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .loopback
            return parameters
        }
        let listener = try NWListener(using: loopback())
        listener.newConnectionHandler = { connection in
            Task { @MainActor in mac.start(connection, role: .mac) }
        }
        defer { listener.cancel(); tv.session?.cancel(); mac.session?.cancel() }
        await start(listener)
        tv.start(NWConnection(host: .ipv4(.loopback), port: listener.port!, using: loopback()), role: .tv)
        try await waitFor("both displayed codes") { mac.code != nil && tv.code != nil }
        let digits = mac.code!.utf8
        precondition(digits.count == 6 && digits.allSatisfy { (48...57).contains($0) })
        precondition(mac.code == tv.code && mac.credential == nil && tv.credential == nil)

        let first = decision == .macFirst ? mac : tv
        let second = decision == .macFirst ? tv : mac
        first.session?.confirm()
        // Give the first approval time to reach the other end of the local connection.
        try await Task.sleep(for: .milliseconds(200))
        precondition(mac.credential == nil && tv.credential == nil, "One approval completed pairing")
        if decision == .reject {
            second.session?.cancel()
            try await waitFor("remote rejection") { first.cancelled }
            precondition(mac.credential == nil && tv.credential == nil)
            return nil
        }
        second.session?.confirm()
        try await waitFor("both pairing credentials") { mac.credential != nil && tv.credential != nil }
        let credential = mac.credential!
        precondition(credential == tv.credential && PairingSecret.normalize(credential) == credential)
        return credential
    }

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

        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { fatalError("Loopback check timed out") }
        let first = try await compareCodes(.macFirst)
        let second = try await compareCodes(.tvFirst)
        precondition(first != nil && second != nil && first != second)
        let rejected = try await compareCodes(.reject)
        precondition(rejected == nil)
        let secret = "0123456789ABCDEFGHJK"
        for dash in ["-", "–", "—"] {
            let code = ["0123", "4567", "89ab", "cdef", "ghjk"].joined(separator: " " + dash + " ")
            precondition(PairingSecret.normalize(code) == secret)
        }
        precondition(LinkWire.bodyLength(from: Data([0, 0, 0, 0])) == nil)
        precondition(LinkWire.bodyLength(from: Data([255, 255, 255, 255])) == nil)
        let future = LinkedSnapshot(version: 2, sampledAt: .now, observing: false, activeRun: nil, devices: [], events: [])
        let futureBytes = try JSONEncoder().encode(future)
        precondition(LinkWire.snapshot(from: futureBytes) == nil)

        try await verifySnapshot(secret: secret, monitor: monitor)
        // A stored credential also works after the client and server start a fresh connection.
        try await verifySnapshot(secret: first!, monitor: monitor)
        try await verifySnapshot(secret: first!, monitor: monitor)
        print("PASS · Matching six-digit codes, two approvals in either order, rejection and fresh per-session credentials.")
        print("PASS · Saved and legacy PSK reconnect, wrong-key rejection, version checks, 512 services and 30 recent events.")
    }

    private static func verifySnapshot(secret: String, monitor: HouseMonitor) async throws {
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
        await start(listener)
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
        precondition(server.readers == 0, "Unauthenticated reader received access")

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
    }
}
