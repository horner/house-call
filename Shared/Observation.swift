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
    var lastSeen: Date
    var presence: DevicePresence = .remembered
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
