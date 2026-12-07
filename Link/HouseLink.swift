import Foundation
import Combine
import Network
import Security
import CryptoKit

struct LinkedSnapshot: Codable {
    let version: Int
    let sampledAt: Date
    let observing: Bool
    let activeRun: UUID?
    let devices: [ObservedDevice]
    let events: [HouseEvent]
}

struct LinkCandidate: Identifiable {
    let name: String
    let endpoint: NWEndpoint
    let isPairingInvitation: Bool
    let pairingID: String?
    var id: String { (isPairingInvitation ? "pair:" : "share:") + name }
}

enum PairingSecret {
    // Keep the 100-bit base-32 format used by saved TLS pairings.
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func normalize(_ input: String) -> String? {
        let value = input.uppercased().filter { !$0.isWhitespace && !"-–—".contains($0) }
        guard value.count == 20, value.allSatisfy(alphabet.contains) else { return nil }
        return value
    }

    private static var query: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "HouseCall") + ".live-link",
            kSecAttrAccount as String: "paired-reader"
        ]
        #if os(macOS)
        // Locally signed Mac builds use the login keychain. A team-signed app with a
        // data-protection access group keeps using its existing keychain item.
        if let task = SecTaskCreateFromSelf(nil),
           SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) != nil
           || SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) != nil {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        #else
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8)
        else { return nil }
        return normalize(value)
    }

    @discardableResult
    static func save(_ value: String) -> Bool {
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        var q = query
        q[kSecValueData as String] = data
        if q[kSecUseDataProtectionKeychain as String] != nil {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func forget() {
        SecItemDelete(query as CFDictionary)
    }
}

enum LinkWire {
    static let service = "_housecall-peer._tcp"
    static let maxBytes = 512 * 1024

    // Discovery hint only. The snapshot connection still has to authenticate with TLS.
    static func pairingID(for secret: String) -> String {
        let context = Data(("House Call Bonjour pairing identifier v1\n" + secret).utf8)
        return Data(SHA256.hash(data: context).prefix(16)).base64EncodedString()
    }
    static func parameters(secret: String) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        let suite = tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
        sec_protocol_options_append_tls_ciphersuite(options, suite)
        let key = Data(secret.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        let id = Data("house-call-snapshot-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, id as __DispatchData)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    static func authenticated(_ connection: NWConnection) -> Bool {
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return false }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata).rawValue == UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)
    }

    static func bodyLength(from header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        return (1...maxBytes).contains(length) ? length : nil
    }

    static func snapshot(from body: Data) -> LinkedSnapshot? {
        guard (1...maxBytes).contains(body.count),
              let snapshot = try? JSONDecoder().decode(LinkedSnapshot.self, from: body),
              snapshot.version == 1 else { return nil }
        return snapshot
    }

    static func frame(_ snapshot: LinkedSnapshot) throws -> Data {
        let encoded = try JSONEncoder().encode(snapshot)
        guard encoded.count <= maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        var size = UInt32(encoded.count).bigEndian
        var data = withUnsafeBytes(of: &size) { Data($0) }
        data.append(encoded)
        return data
    }
}

@MainActor
final class HouseLink: ObservableObject {
    static let shared = HouseLink()
    @Published private(set) var secret = PairingSecret.load()
    @Published private(set) var pairingNote: String?
    @Published private(set) var running = false
    @Published private(set) var connected = false
    @Published private(set) var status = "Disconnected"
    @Published private(set) var candidates: [LinkCandidate] = []
    @Published private(set) var snapshot: LinkedSnapshot?
    @Published private(set) var receivedAt: Date?
    @Published private(set) var readers = 0
    @Published private(set) var isPairing = false
    @Published private(set) var comparisonCode: String?
    @Published private(set) var pairingPeerName: String?
    @Published private(set) var locallyApproved = false
    private var attemptID: UUID?
    private var comparison: DisplayPairing?
    private(set) weak var monitor: HouseMonitor?

    func attach(_ monitor: HouseMonitor) { self.monitor = monitor }

    func storeSecret(_ value: String) {
        secret = value
        pairingNote = PairingSecret.save(value) ? nil : "Keychain unavailable. This pairing lasts for this session."
    }

    func forget() {
        stop()
        secret = nil
        pairingNote = nil
        snapshot = nil
        receivedAt = nil
        PairingSecret.forget()
    }

    func approvePairing() {
        guard comparisonCode != nil, let comparison, !locallyApproved else { return }
        locallyApproved = true
        comparison.confirm()
    }

    func cancelPairing() {
        guard isPairing else { return }
        clearPairing()
        status = "Pairing cancelled"
    }

    private func clearPairing() {
        attemptID = nil
        comparison?.cancel()
        comparison = nil
        #if os(macOS) || targetEnvironment(macCatalyst)
        closeInvitation()
        #endif
        isPairing = false
        comparisonCode = nil
        locallyApproved = false
        pairingPeerName = nil
    }

    private func compare(on connection: NWConnection, role: DisplayPairing.Role, peerName: String?) {
        let attempt = UUID()
        attemptID = attempt
        pairingPeerName = peerName
        isPairing = true
        status = "Preparing comparison…"
        let session = DisplayPairing(connection: connection, role: role, onCode: { [weak self] code in
            guard let self, self.attemptID == attempt else { return }
            self.comparisonCode = code
            self.status = "Compare both screens"
        }, onPaired: { [weak self] value in
            guard let self, self.attemptID == attempt else { return }
            self.comparison = nil
            self.clearPairing()
            #if os(macOS) || targetEnvironment(macCatalyst)
            self.share(with: value)
            #else
            self.storeSecret(value)
            self.snapshot = nil
            self.receivedAt = nil
            self.awaitingPairedShare = true
            self.status = "Paired. Waiting for the Mac to start sharing…"
            self.updateCandidates()
            #endif
        }, onCancel: { [weak self] in
            guard let self, self.attemptID == attempt else { return }
            self.comparison = nil
            self.clearPairing()
            self.status = "Pairing ended. Start a new comparison on the Mac to try again."
        })
        comparison = session
        session.start()
    }

    #if os(macOS) || targetEnvironment(macCatalyst)
    private var invitation: NWListener?
    private var invitationTimeout: Task<Void, Never>?
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var readyIDs = Set<UUID>()
    private var outstanding = Set<UUID>()
    private var ticks: Task<Void, Never>?

    func startPairing() {
        stop()
        do {
            let invite = try NWListener(using: .tcp)
            invitation = invite
            invite.service = NWListener.Service(type: DisplayPairing.service)
            isPairing = true
            status = "Waiting for an Apple TV…"
            invite.newConnectionHandler = { [weak self, weak invite] connection in
                Task { @MainActor in
                    guard let self, let invite, self.invitation === invite else { connection.cancel(); return }
                    self.closeInvitation()
                    self.compare(on: connection, role: .mac, peerName: nil)
                }
            }
            invite.stateUpdateHandler = { [weak self, weak invite] state in
                Task { @MainActor in
                    guard let self, let invite, self.invitation === invite else { return }
                    switch state {
                    case .waiting(let error): self.status = "Waiting for network · " + error.localizedDescription
                    case .ready: self.status = "Waiting for an Apple TV…"
                    case .failed(let error):
                        self.clearPairing()
                        self.status = "Pairing unavailable · " + error.localizedDescription
                    default: break
                    }
                }
            }
            invite.start(queue: .main)
            invitationTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(120))
                guard !Task.isCancelled, let self else { return }
                self.clearPairing()
                self.status = "Pairing invitation expired"
            }
        } catch { status = "Unable to start pairing · " + error.localizedDescription }
    }

    private func closeInvitation() {
        invitationTimeout?.cancel()
        invitationTimeout = nil
        invitation?.cancel()
        invitation = nil
    }

    func share(with value: String) {
        guard let normalized = PairingSecret.normalize(value) else {
            status = "Saved pairing is invalid. Pair with the Apple TV again."
            return
        }
        stop()
        if secret != normalized { storeSecret(normalized) }
        do {
            let listener = try NWListener(using: LinkWire.parameters(secret: normalized))
            self.listener = listener
            listener.service = NWListener.Service(type: LinkWire.service,
                                                  txtRecord: NWTXTRecord(["pair-id": LinkWire.pairingID(for: normalized)]))
            running = true
            status = "Starting sharing…"
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready: self.status = "Sharing on the local network"
                    case .waiting(let error): self.status = "Waiting for network · " + error.localizedDescription
                    case .failed(let error):
                        self.stop()
                        self.status = "Sharing stopped · " + error.localizedDescription
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { connection.cancel(); return }
                    self.accept(connection)
                }
            }
            listener.start(queue: .main)
            ticks = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { return }
                    for id in self.readyIDs { self.send(to: id) }
                }
            }
        } catch {
            status = "Unable to share · " + error.localizedDescription
        }
    }

    func accept(_ connection: NWConnection) {
        guard connections.count < 4 else { connection.cancel(); return }
        let id = UUID()
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, let active = self.connections[id] else { return }
                switch state {
                case .ready:
                    guard LinkWire.authenticated(active) else { self.remove(id); return }
                    self.readyIDs.insert(id)
                    self.readers = self.readyIDs.count
                    self.send(to: id)
                case .failed, .cancelled: self.remove(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, !self.readyIDs.contains(id) else { return }
            self.remove(id)
        }
    }

    private func send(to id: UUID) {
        guard let connection = connections[id], let monitor else { return }
        // A client that hasn't drained its last frame by the next tick is dropped.
        guard outstanding.insert(id).inserted else { remove(id); return }
        let events = monitor.events.sorted { $0.time > $1.time }
        let snapshot = LinkedSnapshot(version: 1, sampledAt: Date(), observing: monitor.active,
                                      activeRun: monitor.activeRun, devices: Array(monitor.devices.prefix(512)),
                                      events: Array(events.prefix(30)))
        do {
            let frame = try LinkWire.frame(snapshot)
            connection.send(content: frame, completion: .contentProcessed { [weak self] error in
                Task { @MainActor in
                    self?.outstanding.remove(id)
                    if error != nil { self?.remove(id) }
                }
            })
        } catch { remove(id) }
    }

    private func remove(_ id: UUID) {
        connections.removeValue(forKey: id)?.cancel()
        outstanding.remove(id)
        readyIDs.remove(id)
        readers = readyIDs.count
    }

    func stop() {
        clearPairing()
        ticks?.cancel()
        ticks = nil
        listener?.cancel()
        listener = nil
        for id in Array(connections.keys) { remove(id) }
        running = false
        status = "Sharing is off"
    }

    #else
    private var browsers: [String: NWBrowser] = [:]
    private var discoveries: [String: [LinkCandidate]] = [:]
    private var awaitingPairedShare = false
    private var connection: NWConnection?
    private var target: LinkCandidate?
    private var retry: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    func browse() {
        guard !running else { return }
        running = true
        status = "Looking for Macs…"
        search(for: DisplayPairing.service)
        search(for: LinkWire.service)
    }

    private func search(for service: String) {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: service, domain: "local."), using: .tcp)
        browsers[service] = browser
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor in
                guard let self, let browser, self.browsers[service] === browser else { return }
                var found: [String: LinkCandidate] = [:]
                for result in results {
                    guard case let .service(name, type, domain, _) = result.endpoint else { continue }
                    var pairingID: String?
                    if case let .bonjour(record) = result.metadata { pairingID = record["pair-id"] }
                    found[name] = LinkCandidate(name: name, endpoint: .service(name: name, type: type, domain: domain, interface: nil),
                                                isPairingInvitation: service == DisplayPairing.service, pairingID: pairingID ?? found[name]?.pairingID)
                }
                self.discoveries[service] = Array(found.values)
                self.updateCandidates()
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            Task { @MainActor in
                guard let self, let browser, self.browsers[service] === browser else { return }
                if case .failed(let error) = state {
                    self.stop()
                    self.status = "Discovery stopped · " + error.localizedDescription
                }
            }
        }
        browser.start(queue: .main)
    }

    private func updateCandidates() {
        let savedID = secret.map(LinkWire.pairingID(for:))
        let shares = (discoveries[LinkWire.service] ?? []).filter {
            savedID != nil && ($0.pairingID == nil || $0.pairingID == savedID)
        }
        candidates = ((discoveries[DisplayPairing.service] ?? []) + shares)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if awaitingPairedShare, let savedID, let mac = shares.first(where: { $0.pairingID == savedID }) {
            select(mac)
        } else if let target, let updated = shares.first(where: { $0.id == target.id }) {
            self.target = updated
        }
    }

    func select(_ candidate: LinkCandidate) {
        guard running, !isPairing else { return }
        awaitingPairedShare = false
        closeConnection()
        if candidate.isPairingInvitation {
            target = nil
            compare(on: NWConnection(to: candidate.endpoint, using: .tcp), role: .tv, peerName: candidate.name)
            return
        }
        if target?.id != candidate.id {
            snapshot = nil
            receivedAt = nil
        }
        target = candidate
        connect()
    }

    private func connect() {
        guard let target, let secret, connection == nil else { return }
        let connection = NWConnection(to: target.endpoint, using: LinkWire.parameters(secret: secret))
        self.connection = connection
        status = "Connecting to " + target.name + "…"
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                switch state {
                case .ready:
                    guard LinkWire.authenticated(connection) else { self.lost(connection); return }
                    self.connected = true
                    self.status = "Connected to " + target.name
                    self.read(on: connection)
                case .failed, .cancelled, .waiting(.tls): self.lost(connection)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        armTimeout(connection)
    }

    private func armTimeout(_ connection: NWConnection) {
        watchdog?.cancel()
        watchdog = Task { [weak self, weak connection] in
            try? await Task.sleep(for: .seconds(16))
            guard !Task.isCancelled, let self, let connection else { return }
            self.lost(connection)
        }
    }

    private func read(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self, weak connection] data, _, _, error in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                guard error == nil, let data, let length = LinkWire.bodyLength(from: data) else { self.lost(connection); return }
                self.readBody(length, on: connection)
            }
        }
    }

    private func readBody(_ length: Int, on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self, weak connection] data, _, _, error in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                guard error == nil, let data, data.count == length,
                      let value = LinkWire.snapshot(from: data)
                else { self.lost(connection); return }
                self.snapshot = value
                self.receivedAt = Date()
                self.armTimeout(connection)
                self.read(on: connection)
            }
        }
    }

    private func lost(_ old: NWConnection) {
        guard connection === old else { return }
        closeConnection()
        guard running, target != nil else { return }
        status = "No live connection · check that this Mac is sharing"
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.connect() }
        }
    }

    private func closeConnection() {
        connected = false
        retry?.cancel()
        retry = nil
        watchdog?.cancel()
        watchdog = nil
        let old = connection
        connection = nil
        old?.cancel()
    }

    func stop() {
        clearPairing()
        awaitingPairedShare = false
        target = nil
        closeConnection()
        for browser in browsers.values { browser.cancel() }
        browsers.removeAll()
        discoveries.removeAll()
        candidates = []
        running = false
        status = "Disconnected"
    }
    #endif
}
