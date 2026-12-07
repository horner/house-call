import CryptoKit
import Foundation
import Network

/// A single comparison-code exchange on a dedicated TCP connection. Each display commits to its
/// ephemeral public key and random nonce before seeing the peer's opening. Only a local user
/// confirmation sends an approval. Both approvals and their authenticated receipts precede pairing.
@MainActor
final class DisplayPairing {
    static let service = "_housecall-pair._tcp"

    enum Role: UInt8 {
        case mac = 1, tv
        fileprivate var peer: Role { self == .mac ? .tv : .mac }
    }

    private enum Message: UInt8 {
        case commitment = 1, opening, approval, receipt
        var payloadSize: Int { self == .opening ? 64 : 32 }
    }

    private static let domain = Data("House Call display pairing v1".utf8)
    private let role: Role
    private let connection: NWConnection
    private let onCode: (String) -> Void
    private let onPaired: (String) -> Void
    private let onCancel: () -> Void
    private var privateKey: Curve25519.KeyAgreement.PrivateKey?
    private let opening: Data
    private var sessionKey: SymmetricKey?
    private var deadline: ContinuousClock.Instant?
    private var timeout: Task<Void, Never>?
    private var exchangeStarted = false
    private var ended = false
    private var localApproval = false
    private var peerApproval = false
    private var receiptSent = false
    private var receiptReceived = false

    init(connection: NWConnection, role: Role, onCode: @escaping (String) -> Void,
         onPaired: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.connection = connection
        self.role = role
        self.onCode = onCode
        self.onPaired = onPaired
        self.onCancel = onCancel
        let key = Curve25519.KeyAgreement.PrivateKey()
        privateKey = key
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        opening = key.publicKey.rawRepresentation + nonce
    }

    func start() {
        guard deadline == nil, !ended else { return }
        let expires = ContinuousClock.now.advanced(by: .seconds(120))
        deadline = expires
        timeout = Task { [weak self] in
            try? await ContinuousClock().sleep(until: expires)
            if !Task.isCancelled { self?.cancel() }
        }
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                switch state {
                case .ready:
                    guard !self.exchangeStarted else { return }
                    self.exchangeStarted = true
                    self.send(.commitment, self.commitment(for: self.role, opening: self.opening))
                    self.receive(.commitment) { session, peerCommitment in
                        session.send(.opening, session.opening)
                        session.receive(.opening) { session, peerOpening in
                            session.open(peerOpening, committedTo: peerCommitment)
                        }
                    }
                case .failed, .cancelled: self.cancel()
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    func confirm() {
        guard isActive, let sessionKey, !localApproval else { return }
        localApproval = true
        send(.approval, proof(.approval, for: role, key: sessionKey))
        if peerApproval { sendReceipt(key: sessionKey) }
    }

    func cancel() {
        guard !ended else { return }
        finish()
        onCancel()
    }

    private var isActive: Bool {
        guard !ended, let deadline else { return false }
        if ContinuousClock.now >= deadline { cancel(); return false }
        return true
    }

    private func finish() {
        ended = true
        timeout?.cancel()
        timeout = nil
        privateKey = nil
        sessionKey = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func commitment(for role: Role, opening: Data) -> Data {
        Data(SHA256.hash(data: Self.domain + Data([role.rawValue]) + opening))
    }

    private func open(_ peerOpening: Data, committedTo peerCommitment: Data) {
        guard let privateKey, commitment(for: role.peer, opening: peerOpening) == peerCommitment,
              let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerOpening.prefix(32)),
              peerKey.rawRepresentation != privateKey.publicKey.rawRepresentation,
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: peerKey),
              shared.withUnsafeBytes({ $0.contains(where: { $0 != 0 }) })
        else { cancel(); return }
        self.privateKey = nil
        // The fixed-width transcript is always Mac opening, then TV opening.
        let ordered = role == .mac ? opening + peerOpening : peerOpening + opening
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(SHA256.hash(data: Self.domain + ordered)),
                                                 sharedInfo: Self.domain, outputByteCount: 32)
        sessionKey = key
        receive(.approval) { session, tag in
            guard session.valid(tag, for: .approval, key: key) else { session.cancel(); return }
            session.peerApproval = true
            session.receive(.receipt) { session, tag in
                guard session.localApproval, session.valid(tag, for: .receipt, key: key)
                else { session.cancel(); return }
                session.receiptReceived = true
                session.completeIfReady(key: key)
            }
            if session.localApproval { session.sendReceipt(key: key) }
        }
        // Independent HMAC domains for the displayed number, each wire proof, and the TLS PSK.
        let digits = HMAC<SHA256>.authenticationCode(for: Data("display".utf8), using: key)
            .prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } % 1_000_000
        onCode(String(format: "%06u", UInt32(digits)))
    }

    private func proof(_ message: Message, for sender: Role, key: SymmetricKey) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data([message.rawValue, sender.rawValue]), using: key))
    }

    private func valid(_ tag: Data, for message: Message, key: SymmetricKey) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: Data([message.rawValue, role.peer.rawValue]), using: key)
    }

    private func sendReceipt(key: SymmetricKey) {
        send(.receipt, proof(.receipt, for: role, key: key)) { session in
            session.receiptSent = true
            session.completeIfReady(key: key)
        }
    }

    private func completeIfReady(key: SymmetricKey) {
        guard receiptSent, receiptReceived else { return }
        let bytes = HMAC<SHA256>.authenticationCode(for: Data("snapshot PSK".utf8), using: key)
        let secret = String(bytes.prefix(20).map { PairingSecret.alphabet[Int($0 & 31)] })
        finish()
        onPaired(secret)
    }

    private func send(_ message: Message, _ payload: Data, completed: ((DisplayPairing) -> Void)? = nil) {
        let frame = Data([1, role.rawValue, message.rawValue]) + payload
        let context = message == .receipt ? NWConnection.ContentContext.finalMessage : .defaultMessage
        connection.send(content: frame, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] error in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                if error != nil { self.cancel() } else { completed?(self) }
            }
        })
    }

    private func receive(_ message: Message, next: @escaping (DisplayPairing, Data) -> Void) {
        let count = 3 + message.payloadSize
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                guard error == nil, let data, data.count == count,
                      data.starts(with: [1, self.role.peer.rawValue, message.rawValue])
                else { self.cancel(); return }
                next(self, Data(data.dropFirst(3)))
            }
        }
    }
}
