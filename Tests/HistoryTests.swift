import XCTest
@testable import HouseCallCore

final class HistoryTests: XCTestCase {
    private var folder: URL!
    private var dbURL: URL { folder.appendingPathComponent("test.sqlite") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor func testInterruptedRunContinuesUnderSameIdentityAndFinishes() throws {
        let first = HouseMonitor(storageURL: dbURL)
        first.beginRun("Good Morning")
        let run = try XCTUnwrap(first.activeRun)
        first.beginRun("Different run")
        XCTAssertEqual(run, first.activeRun)
        first.markWarning()
        let relaunched = HouseMonitor(storageURL: dbURL)
        XCTAssertEqual(relaunched.activeRun, run)
        let stamp = Date.now
        relaunched.record(.home, subject: "Outlet", detail: "Off", at: stamp)
        relaunched.endRun()

        let db = try ObservationStore(url: dbURL)
        XCTAssertNil(try db.activeRun())
        let rows = try db.recent(runID: run)
        XCTAssertEqual(rows.map(\.subject), ["Run ended", "Outlet", "Siri warning reported", "Good Morning"])
        XCTAssertEqual(rows[1].time.timeIntervalSince1970, stamp.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(Set(rows.compactMap(\.runID)), [run])
    }

    func testDuplicateMarkerRollsBackRunChange() throws {
        let db = try ObservationStore(url: dbURL)
        let run = UUID()
        let marker = HouseEvent(id: UUID(), time: Date(), kind: .marker, subject: "Run", detail: "", milliseconds: nil, runID: run)
        try db.changeRun(to: run, marker: marker)
        XCTAssertThrowsError(try db.changeRun(to: nil, marker: marker))
        XCTAssertEqual(try db.activeRun(), run)
        XCTAssertEqual(try db.recent().count, 1)
    }

    @MainActor func testDelayedPacketsAreAssignedByCaptureTime() throws {
        let monitor = HouseMonitor(storageURL: dbURL)
        monitor.beginRun("Morning")
        let run = try XCTUnwrap(monitor.activeRun)
        let opened = try XCTUnwrap(monitor.recentRuns().first).time
        monitor.endRun()
        monitor.record(.packet, subject: "During", detail: "Delayed delivery", at: opened)
        monitor.record(.packet, subject: "Before", detail: "Delayed delivery", at: opened.addingTimeInterval(-1))
        monitor.record(.packet, subject: "After", detail: "Later observation")
        let db = try ObservationStore(url: dbURL)
        XCTAssertEqual(try db.recent(runID: run).filter { $0.kind == .packet }.map(\.subject), ["During"])
        XCTAssertEqual(try db.recent().first?.subject, "After")
        XCTAssertEqual(try db.recentRuns().map(\.runID), [run])
    }

    @MainActor func testStoryNamesObservedFailuresAndSlowestSuccessfulConnection() throws {
        let monitor = HouseMonitor(storageURL: dbURL)
        monitor.beginRun("Morning")
        let run = try XCTUnwrap(monitor.activeRun)
        monitor.record(.reachability, subject: "Speaker", detail: "Connected", milliseconds: 29.9)
        monitor.record(.reachability, subject: "Outlet", detail: "Connection timed out")
        monitor.record(.home, subject: "Bedroom lamp", detail: "Apple Home reports no response.", homeReachable: false)
        monitor.markWarning()
        monitor.endRun()
        let summary = RunStory(events: monitor.history(for: run)).summary
        for evidence in ["Siri warning", "1 of 2", "Outlet", "Speaker at 30 ms", "no response from Bedroom lamp"] {
            XCTAssertTrue(summary.contains(evidence), summary)
        }
    }

    @MainActor func testDelayedActionResultStaysWithOriginatingRun() throws {
        let monitor = HouseMonitor(storageURL: dbURL)
        monitor.beginRun("First")
        let first = try XCTUnwrap(monitor.activeRun)
        monitor.endRun()
        monitor.beginRun("Second")
        let second = try XCTUnwrap(monitor.activeRun)
        monitor.recordRunResult(.home, runID: first, subject: "First", detail: "Action completed")
        XCTAssertTrue(monitor.history(for: first).contains { $0.detail == "Action completed" })
        XCTAssertFalse(monitor.history(for: second).contains { $0.detail == "Action completed" })
    }

    @MainActor func testRelaunchNeverPresentsOldProbeAsLive() throws {
        let db = try ObservationStore(url: dbURL)
        let lastSeen = Date(timeIntervalSince1970: 1_790_000_000)
        let device = ObservedDevice(id: "kitchen", name: "Kitchen", service: "_airplay._tcp", available: true,
                                    latencyMS: 9, lastSeen: lastSeen, presence: .responding)
        try db.save(device)
        let monitor = HouseMonitor(storageURL: dbURL)
        let restored = try XCTUnwrap(monitor.devices.first)
        XCTAssertFalse(restored.available)
        XCTAssertEqual(restored.lastSeen, lastSeen)
        XCTAssertEqual(restored.presence, .remembered)
        XCTAssertNil(restored.latencyMS)
    }

    func testRetentionPreservesActiveRun() throws {
        let db = try ObservationStore(url: dbURL)
        let old = Date(timeIntervalSince1970: 1000)
        let run = UUID()
        let retained = HouseEvent(id: UUID(), time: old, kind: .marker, subject: "Run", detail: "", milliseconds: nil, runID: run)
        let expired = HouseEvent(id: UUID(), time: old, kind: .discovery, subject: "Observer", detail: "", milliseconds: nil, runID: nil)
        try db.changeRun(to: run, marker: retained)
        try db.add(expired)
        try db.prune(olderThan: Date())
        XCTAssertEqual(try db.recent().map(\.id), [retained.id])
    }
}
