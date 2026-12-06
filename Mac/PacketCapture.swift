import Combine
import Darwin
import Foundation
import SystemConfiguration

struct CaptureInterface: Identifiable {
    let id: String
    let title: String

    static func list() -> [Self] {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return [] }
        defer { freeifaddrs(addresses) }
        var active: Set<String> = []
        var next = addresses
        while let address = next {
            let entry = address.pointee
            let family = entry.ifa_addr?.pointee.sa_family
            let up = (entry.ifa_flags & UInt32(IFF_UP)) != 0
            if up && (family == UInt8(AF_INET) || family == UInt8(AF_INET6)) {
                active.insert(String(cString: entry.ifa_name))
            }
            next = entry.ifa_next
        }

        let interfaces = (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? []
        return interfaces.compactMap { interface in
            guard let id = SCNetworkInterfaceGetBSDName(interface) as String?,
                  active.contains(id) else { return nil }
            let name = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? ?? id
            return Self(id: id, title: "\(name) (\(id))")
        }
    }

    static func preferred(in interfaces: [Self]) -> String {
        let network = SCDynamicStoreCreate(nil, "House Call" as CFString, nil, nil)
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            let values = SCDynamicStoreCopyValue(network, key as CFString) as? [String: Any]
            if let id = values?["PrimaryInterface"] as? String, interfaces.contains(where: { $0.id == id }) {
                return id
            }
        }
        return interfaces.first?.id ?? ""
    }
}

private struct PacketHeader: Sendable {
    let source: String
    let destination: String
    let bytes: Int
    let time: Date
    let protocolName: String

    init(_ info: HCPacketInfo) {
        func address<T>(_ value: T) -> String {
            withUnsafeBytes(of: value) { raw in
                let text = String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
                return text.isEmpty ? "Unknown endpoint" : text
            }
        }
        source = address(info.source)
        destination = address(info.destination)
        bytes = Int(info.wire_size)
        time = Date(timeIntervalSince1970: info.timestamp)
        switch info.protocol_number {
        case 6: protocolName = "TCP"
        case 17: protocolName = "UDP"
        case 1: protocolName = "ICMP"
        case 58: protocolName = "ICMPv6"
        case -1: protocolName = "Link layer"
        default: protocolName = "IP protocol \(info.protocol_number)"
        }
    }
}

private enum CaptureUpdate: Sendable {
    case opened
    case packets([PacketHeader])
    case failed(String)
    case ended(Int64)
}

// libpcap stays on a single worker queue; cancellation is the only shared state.
private final class CaptureWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true }
    }

    func stream(on interface: String, host: String, promiscuous: Bool) -> AsyncStream<CaptureUpdate> {
        AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in self?.cancel() }
            DispatchQueue.global(qos: .utility).async {
                self.collect(interface: interface, host: host, promiscuous: promiscuous, into: continuation)
            }
        }
    }

    private func collect(interface: String, host: String, promiscuous: Bool, into updates: AsyncStream<CaptureUpdate>.Continuation) {
        defer { updates.finish() }
        var error = [CChar](repeating: 0, count: 256)
        guard let scanner = hc_scanner_open(interface, host, promiscuous ? 1 : 0, &error, 256) else {
            updates.yield(.failed(String(cString: error)))
            return
        }
        defer { hc_scanner_close(scanner) }
        updates.yield(.opened)

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(60))
        var lastFlush = clock.now
        var batch: [PacketHeader] = []
        var total = 0
        while total < 256 && clock.now < deadline && !lock.withLock({ cancelled }) {
            var packet = HCPacketInfo()
            let result = hc_scanner_read(scanner, &packet, &error, 256)
            if result < 0 {
                if !batch.isEmpty { updates.yield(.packets(batch)) }
                updates.yield(.failed(String(cString: error)))
                return
            }
            if result == 1 {
                batch.append(PacketHeader(packet))
                total += 1
            } else {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if !batch.isEmpty && (batch.count >= 16 || lastFlush.duration(to: clock.now) >= .milliseconds(200)) {
                updates.yield(.packets(batch))
                batch.removeAll(keepingCapacity: true)
                lastFlush = clock.now
            }
        }
        if !batch.isEmpty { updates.yield(.packets(batch)) }
        updates.yield(.ended(hc_scanner_dropped(scanner)))
    }
}

@MainActor
final class PacketCapture: ObservableObject {
    @Published private(set) var interfaces: [CaptureInterface] = []
    @Published var interface = ""
    @Published private(set) var running = false
    @Published var filterByHost = false
    @Published var host = ""
    @Published var promiscuous = false
    @Published private(set) var dropped: Int64?
    @Published private(set) var packetCount = 0
    @Published private(set) var byteCount = 0
    @Published private(set) var status = "Ready to capture"
    @Published private(set) var error: String?
    private var worker: CaptureWorker?

    init() { refreshInterfaces() }

    func refreshInterfaces() {
        guard !running else { return }
        let options = CaptureInterface.list()
        interfaces = options
        if !options.contains(where: { $0.id == interface }) {
            interface = CaptureInterface.preferred(in: options)
        }
    }

    func start(monitor: HouseMonitor) {
        guard !running, !interface.isEmpty else { return }
        let link = interface
        let target = filterByHost ? host.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if filterByHost && target.isEmpty {
            error = "Enter an IPv4 or IPv6 address."
            return
        }
        let scope = filterByHost ? "Host \(target)" : "Bonjour mDNS"
        dropped = nil
        packetCount = 0
        byteCount = 0
        error = nil
        status = "Opening \(link)…"
        running = true
        let newWorker = CaptureWorker()
        worker = newWorker
        let updates = newWorker.stream(on: link, host: target, promiscuous: promiscuous)
        Task {
            for await update in updates {
                switch update {
                case .opened:
                    status = "Listening on \(link)"
                    monitor.record(.packet, subject: "Capture started", detail: "\(scope) on \(link)")
                case .packets(let batch):
                    packetCount += batch.count
                    for packet in batch {
                        byteCount += packet.bytes
                        monitor.record(.packet, subject: packet.source,
                                       detail: "\(packet.protocolName) → \(packet.destination) · \(packet.bytes) bytes · \(link)",
                                       at: packet.time)
                    }
                case .failed(let reason):
                    error = reason
                    status = "Capture unavailable"
                    monitor.record(.system, subject: "Capture unavailable", detail: "\(link) · \(reason)")
                case .ended(let kernelDrops):
                    dropped = kernelDrops >= 0 ? kernelDrops : nil
                    status = "Capture finished"
                    monitor.record(.packet, subject: "Capture finished", detail: "\(packetCount) packets on \(link)")
                }
            }
            running = false
            worker = nil
        }
    }

    func stop() {
        guard running else { return }
        worker?.cancel()
        status = "Stopping…"
    }
}
