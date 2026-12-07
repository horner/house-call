import Network
import SQLite3
import XCTest
@testable import HouseCallCore

final class ProbeHistoryTests: XCTestCase {
    private var folder: URL!
    private var url: URL { folder.appendingPathComponent("probes.sqlite") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor func testEveryCompletedProbeSurvivesTimelineThrottlingAndRelaunch() async throws {
        let monitor = HouseMonitor(storageURL: url)
        let now = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970))
        let type = "_airplay._tcp"
        let service = LANObserver.Service(id: "speaker|airplay|local", name: "Speaker", type: type,
                                          endpoint: .service(name: "Speaker", type: type, domain: "local.", interface: nil))
        monitor.updateServices(type, [service])
        monitor.recordProbe(for: service.id, milliseconds: 100, at: now.addingTimeInterval(-65))
        monitor.recordProbe(for: service.id, milliseconds: 10, at: now.addingTimeInterval(-20))
        monitor.recordProbe(for: service.id, milliseconds: 20, at: now.addingTimeInterval(-10))
        monitor.recordProbe(for: service.id, milliseconds: nil, failure: "Timed out", at: now.addingTimeInterval(-2))
        monitor.recordProbe(for: service.id, milliseconds: 30, at: now)
        XCTAssertEqual(monitor.events.filter { $0.kind == .reachability }.count, 3)
        XCTAssertEqual(monitor.averageProbeMS(for: service.id, at: now), 20)
        XCTAssertNil(monitor.averageProbeMS(for: service.id, at: now.addingTimeInterval(61)))

        let relaunched = HouseMonitor(storageURL: url)
        XCTAssertEqual(relaunched.devices.first?.presence, .remembered)
        XCTAssertEqual(relaunched.averageProbeMS(for: service.id, at: now), 20)
        let bins = try await relaunched.probeHistory(for: service.id, from: now.addingTimeInterval(-120), to: now, bucketCount: 2)
        XCTAssertEqual(bins.map(\.successCount), [1, 3])
        XCTAssertEqual(bins.map(\.failureCount), [0, 1])
        XCTAssertEqual(bins.map(\.averageMS), [100, 20])
        XCTAssertEqual(bins.last?.minimumMS, 10)
        XCTAssertEqual(bins.last?.maximumMS, 30)
    }

    func testBoundariesFailuresGapsAndRetentionArePerService() throws {
        let db = try ObservationStore(url: url)
        let start = Date(timeIntervalSince1970: 10_000)
        func probe(_ offset: TimeInterval, _ duration: Double?, service: String = "airplay") throws {
            try db.addProbe(for: service, at: start.addingTimeInterval(offset), milliseconds: duration,
                            failure: duration == nil ? "Timed out" : nil)
        }
        try probe(-1, 99)
        try probe(0, 1)
        try probe(10, 7, service: "homekit")
        try probe(40, nil)
        try probe(60, nil)
        try probe(61, 200)
        try db.prune(olderThan: start)
        let bins = try db.probeHistory(for: "airplay", from: start, to: start.addingTimeInterval(60), bucketCount: 6)
        XCTAssertEqual(bins.map { $0.start.timeIntervalSince(start) }, [0, 40, 50])
        XCTAssertEqual(bins.map(\.averageMS), [1, nil, nil])
        XCTAssertEqual(bins.map(\.failureCount), [0, 1, 1])
        let old = try db.probeHistory(for: "airplay", from: start.addingTimeInterval(-10), to: start.addingTimeInterval(-0.1))
        XCTAssertTrue(old.isEmpty)
        let window = try db.recentProbeWindow(at: start.addingTimeInterval(60))
        XCTAssertEqual(window.average(for: "airplay", at: start.addingTimeInterval(60)), 1)
        XCTAssertNil(window.average(for: "airplay", at: start.addingTimeInterval(60.01)))
    }

    func testMigrationKeepsOnlyUnambiguousSampledSuccessesAndRunsOnce() throws {
        let now = Date.now
        let airplay = "_airplay._tcp"
        let homekit = "_hap._tcp"
        do {
            let db = try ObservationStore(url: url)
            for (id, name, service) in [("speaker", "Kitchen", airplay), ("light", "Kitchen", homekit),
                                        ("first", "Bedroom", airplay), ("second", "Bedroom", airplay)] {
                try db.save(ObservedDevice(id: id, name: name, service: service, available: true, latencyMS: nil, lastSeen: now))
            }
            for (name, detail, duration) in [("Kitchen", "Connected to advertised \(airplay) service.", 12.0),
                                             ("Kitchen", "Connected to advertised \(homekit) service.", 7.0),
                                             ("Bedroom", "Connected to advertised \(airplay) service.", 19.0),
                                             ("Kitchen", "Could not connect", nil), ("Kitchen", "Some other probe", 8.0)] {
                try db.add(HouseEvent(id: UUID(), time: now, kind: .reachability, subject: name, detail: detail,
                                      milliseconds: duration, runID: nil))
            }
        }
        // Leave precisely the pre-probe schema and its stored device and journal payloads.
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let downgrade = "DROP TABLE probe_samples; DROP TABLE probe_services; DELETE FROM observation_state WHERE key = 'probe_history_imported';"
        XCTAssertEqual(sqlite3_exec(handle, downgrade, nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)
        for _ in 0..<2 {
            let db = try ObservationStore(url: url)
            func bins(_ id: String) throws -> [ProbeHistoryBin] {
                try db.probeHistory(for: id, from: now.addingTimeInterval(-1), to: now.addingTimeInterval(1))
            }
            let speaker = try XCTUnwrap(bins("speaker").first)
            XCTAssertEqual(speaker.earlierAverageMS, 12)
            XCTAssertEqual(speaker.earlierSampleCount, 1)
            XCTAssertEqual(speaker.successCount + speaker.failureCount, 0)
            XCTAssertNil(speaker.averageMS)
            XCTAssertEqual(try bins("light").first?.earlierAverageMS, 7)
            XCTAssertTrue(try bins("first").isEmpty)
            XCTAssertTrue(try bins("second").isEmpty)
            XCTAssertNil(try db.recentProbeWindow(at: now).average(for: "speaker", at: now))
        }
    }
}
