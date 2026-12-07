import Foundation

struct ProbeHistoryBin: Identifiable, Sendable, Codable {
    let start: Date
    let successCount: Int
    let failureCount: Int
    let averageMS: Double?
    let minimumMS: Double?
    let maximumMS: Double?
    let earlierSampleCount: Int
    let earlierAverageMS: Double?

    var id: Date { start }
}

/// Rolling response times from this observer, including the tail of its previous session.
struct RecentProbeWindow {
    private var byService: [String: [(time: Date, milliseconds: Double)]] = [:]

    mutating func record(for serviceID: String, at time: Date, milliseconds: Double?) {
        let cutoff = time.addingTimeInterval(-60)
        byService[serviceID]?.removeAll { $0.time < cutoff || $0.time > time }
        if let milliseconds {
            byService[serviceID, default: []].append((time, milliseconds))
        } else if byService[serviceID]?.isEmpty == true {
            byService.removeValue(forKey: serviceID)
        }
    }

    func average(for serviceID: String, at time: Date) -> Double? {
        guard let samples = byService[serviceID] else { return nil }
        let cutoff = time.addingTimeInterval(-60)
        var total = 0.0
        var count = 0
        for sample in samples where sample.time >= cutoff && sample.time <= time {
            total += sample.milliseconds
            count += 1
        }
        return count == 0 ? nil : total / Double(count)
    }
}
