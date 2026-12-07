import Foundation

enum EventKind: String, Codable, CaseIterable {
    case discovery, reachability, home, marker, packet, system
}

enum DevicePresence: String, Codable {
    case remembered, advertised, responding, connectionFailed, absent

    var label: String {
        switch self {
        case .remembered: return "Last session"
        case .advertised: return "Advertised"
        case .responding: return "Responding"
        case .connectionFailed: return "Probe failed"
        case .absent: return "No advertisement"
        }
    }
}

struct ObservedDevice: Identifiable, Codable {
    let id: String
    let name: String
    let service: String
    var available: Bool
    var latencyMS: Double?
    /// Latest discovery or successful connection. A failed probe or withdrawal leaves this unchanged.
    var lastSeen: Date
    var presence: DevicePresence = .remembered

    var currentLatencyMS: Double? {
        guard available, presence == .responding, let latencyMS, latencyMS.isFinite, latencyMS >= 0 else { return nil }
        return latencyMS
    }

    private var diagnosticPriority: Int {
        switch presence {
        case .connectionFailed: return 0
        case .absent: return 1  // Bonjour withdrew the service during this observation session.
        case .responding: return currentLatencyMS == nil ? 3 : 2
        case .advertised: return 3
        case .remembered: return 4
        }
    }

    /// Show failed probes and withdrawals first, followed by measured responses, pending probes and history.
    static func diagnosticOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.diagnosticPriority != rhs.diagnosticPriority { return lhs.diagnosticPriority < rhs.diagnosticPriority }
        if let left = lhs.currentLatencyMS, let right = rhs.currentLatencyMS, left != right { return left > right }
        let names = lhs.name.localizedStandardCompare(rhs.name)
        return names == .orderedSame ? lhs.id < rhs.id : names == .orderedAscending
    }
}

struct HouseEvent: Identifiable, Codable {
    let id: UUID
    let time: Date
    let kind: EventKind
    let subject: String
    let detail: String
    let milliseconds: Double?
    let runID: UUID?
    var homeReachable: Bool? = nil
}
