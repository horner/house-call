import Foundation

/// Describe recorded evidence, never use LAN latency to assign responsibility for a Siri warning.
struct RunStory {
    let summary: String

    init(events: [HouseEvent]) {
        let probes = events.filter { $0.kind == .reachability }
        let successes = probes.compactMap { event -> (String, Double)? in
            guard let ms = event.milliseconds else { return nil }
            return (event.subject, ms)
        }
        let failures = probes.count - successes.count
        var parts: [String] = []
        if events.count >= 2000 { parts.append("Summary of the displayed events.") }
        if events.contains(where: { $0.kind == .marker && $0.subject == "Siri warning reported" }) {
            parts.append("A Siri warning was marked.")
        }
        let unavailable = Set(events.filter { $0.homeReachable == false }.map(\.subject)).sorted()
        if !unavailable.isEmpty {
            parts.append("Apple Home reported no response from \(unavailable.joined(separator: ", ")) during the run.")
        }
        if probes.isEmpty {
            parts.append("This window contains no connection samples.")
        } else {
            parts.append("\(successes.count) of \(probes.count) connection probes answered.")
            if failures > 0 {
                let names = Set(probes.filter { $0.milliseconds == nil }.map(\.subject)).sorted()
                parts.append("Connection attempts failed for \(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? " and others" : "").")
            }
            if let slowest = successes.max(by: { $0.1 < $1.1 }) {
                parts.append("The longest successful connection was to \(slowest.0) at \(Int(slowest.1.rounded())) ms.")
            }
        }
        summary = parts.joined(separator: " ")
    }
}
