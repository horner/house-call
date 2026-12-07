import XCTest
@testable import HouseCallCore

final class DeviceOrderingTests: XCTestCase {
    private func device(_ id: String, _ presence: DevicePresence, latency: Double? = nil, name: String? = nil) -> ObservedDevice {
        ObservedDevice(id: id, name: name ?? id, service: "_airplay._tcp",
                       available: presence != .absent && presence != .remembered,
                       latencyMS: latency, lastSeen: .now, presence: presence)
    }

    func testFailuresAndWithdrawalsLeadCurrentResponsesOrderedByLatency() {
        let devices = [
            device("fast", .responding, latency: 1.2),
            device("previous session", .remembered, latency: 800),
            device("pending", .advertised),
            device("slow", .responding, latency: 201),
            device("withdrawn", .absent),
            device("failed", .connectionFailed)
        ]
        XCTAssertEqual(devices.sorted(by: ObservedDevice.diagnosticOrder).map(\.id),
                       ["failed", "withdrawn", "slow", "fast", "pending", "previous session"])
    }

    func testTiedResponseTimesUseNaturalNamesThenServiceIDs() {
        let devices = [
            device("third", .responding, latency: 3, name: "Room 10"),
            device("second", .responding, latency: 3, name: "Room 2"),
            device("first", .responding, latency: 3, name: "Room 2")
        ]
        XCTAssertEqual(devices.sorted(by: ObservedDevice.diagnosticOrder).map(\.id), ["first", "second", "third"])
    }

    func testOnlyCurrentSuccessfulProbesSupplyResponseTimes() {
        for presence in [DevicePresence.remembered, .advertised, .absent, .connectionFailed] {
            XCTAssertNil(device("speaker", presence, latency: 4).currentLatencyMS)
        }
        XCTAssertNil(device("speaker", .responding).currentLatencyMS)
        XCTAssertEqual(device("speaker", .responding, latency: 4).currentLatencyMS, 4)
    }
}
