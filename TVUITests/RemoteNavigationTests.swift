import XCTest

final class RemoteNavigationTests: XCTestCase {
    @MainActor
    func testDeviceHistoryRestoresTheSelectedService() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let remote = XCUIRemote.shared
        remote.press(.down)
        assertFocus(app.buttons["tv-menu-Devices"])

        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv-device-'"))
        guard tiles.firstMatch.waitForExistence(timeout: 5) else {
            let waitingForMac = app.staticTexts["Waiting for Mac diagnostics"].exists
            XCTAssertTrue(waitingForMac || app.descendants(matching: .any)["tv-devices-empty"].exists)
            throw XCTSkip("This observer has no service to open.")
        }
        remote.press(.right)
        let focusedTile = tiles.matching(NSPredicate(format: "hasFocus == YES")).firstMatch
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 5))
        if tiles.count > 1 {
            let firstID = focusedTile.identifier
            remote.press(.right)
            XCTAssertNotEqual(focusedTile.identifier, firstID)
        }
        let selectedTile = app.buttons[focusedTile.identifier]
        let tileLabel = selectedTile.label
        remote.press(.select)

        let title = app.staticTexts["tv-device-history-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(title.label.isEmpty)
        XCTAssertTrue(tileLabel.contains(title.label))
        assertFocus(app.buttons["tv-device-history-range-15m"])
        remote.press(.right)
        let hour = app.buttons["tv-device-history-range-1h"]
        assertFocus(hour)
        remote.press(.select)
        assertFocus(hour)
        XCTAssertTrue(hour.isSelected)
        remote.press(.menu)
        assertFocus(selectedTile)
        remote.press(.menu)
        assertFocus(app.buttons["tv-menu-Devices"])
    }

    @MainActor
    func testCenterAndRightEnterPageWithoutActivatingItsPrimaryAction() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if app.descendants(matching: .any)["tv-mac-source"].exists {
            throw XCTSkip("Standalone controls require an unpaired TV.")
        }
        let remote = XCUIRemote.shared

        let overview = app.buttons["tv-menu-Overview"]
        assertFocus(overview)
        let runAction = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Observe a run", "Mark Siri warning"])
        ).firstMatch
        for enter in [XCUIRemote.Button.right, .select] {
            remote.press(enter)
            assertFocus(runAction)
            if runAction.label == "Mark Siri warning" {
                remote.press(.right)
                assertFocus(app.buttons["Finish run"])
                remote.press(.left)
                assertFocus(runAction)
            }
            remote.press(.left)
            assertFocus(overview)
        }

        remote.press(.down)
        let devicesMenu = app.buttons["tv-menu-Devices"]
        assertFocus(devicesMenu)
        let devicesContent = app.descendants(matching: .any).matching(NSPredicate(
            format: "hasFocus == YES AND (identifier BEGINSWITH 'tv-device-' OR identifier == 'tv-devices-empty')"
        )).firstMatch
        for enter in [XCUIRemote.Button.right, .select] {
            remote.press(enter)
            XCTAssertTrue(devicesContent.waitForExistence(timeout: 5), "Expected focus inside Devices")
            remote.press(.left)
            assertFocus(devicesMenu)
        }
        remote.press(.down)
        let timeline = app.buttons["tv-menu-Timeline"]
        assertFocus(timeline)
        remote.press(.right)
        assertFocus(runAction)
        remote.press(.left)
        assertFocus(timeline)

        remote.press(.down)
        assertFocus(app.buttons["tv-menu-Scenes"])
        let homeAction = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Connect Apple Home", "Disconnect Apple Home"])
        ).firstMatch
        XCTAssertTrue(homeAction.waitForExistence(timeout: 5))
        let originalHomeAction = app.buttons[homeAction.label]
        for enter in [XCUIRemote.Button.right, .select] {
            remote.press(enter)
            assertFocus(originalHomeAction)
            if enter == .right { checkSceneActionsIfAvailable(app, remote: remote) }
            remote.press(.left)
            assertFocus(app.buttons["tv-menu-Scenes"])
        }

        remote.press(.down)
        let macMenu = app.buttons["tv-menu-Mac mini"]
        assertFocus(macMenu)
        remote.press(.right)
        let findMacs = app.buttons["link-find-macs"]
        assertFocus(findMacs)
        remote.press(.select)
        assertFocus(app.buttons["link-stop"])
        XCTAssertFalse(app.descendants(matching: .any)["link-comparison-code"].exists)
        remote.press(.select)
        assertFocus(findMacs)
        remote.press(.left)
        assertFocus(macMenu)
    }

    @MainActor
    func testPairedDashboardShowsMacDiagnosticsAndReadOnlyTimeline() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let source = app.descendants(matching: .any)["tv-mac-source"]
        guard source.exists else { throw XCTSkip("This TV has no saved pairing.") }
        let remote = XCUIRemote.shared
        remote.press(.down)
        let devices = app.buttons["tv-menu-Devices"]
        assertFocus(devices)
        XCTAssertTrue(source.exists)
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv-device-'"))
        if tiles.firstMatch.exists {
            remote.press(.right)
            let selected = tiles.matching(NSPredicate(format: "hasFocus == YES")).firstMatch
            XCTAssertTrue(selected.waitForExistence(timeout: 5))
            let selectedID = selected.identifier
            remote.press(.select)
            assertFocus(app.buttons["tv-device-history-range-15m"])
            XCTAssertTrue(source.exists)
            remote.press(.menu)
            assertFocus(app.buttons[selectedID])
            remote.press(.menu)
            assertFocus(devices)
        }
        remote.press(.down)
        assertFocus(app.buttons["tv-menu-Timeline"])
        XCTAssertTrue(source.exists)
        XCTAssertFalse(app.buttons["Observe a run"].exists)
        XCTAssertFalse(app.buttons["Mark Siri warning"].exists)
        XCTAssertFalse(app.buttons["Finish run"].exists)
        remote.press(.right)
        let action = app.buttons.matching(NSPredicate(
            format: "label IN %@ AND hasFocus == YES", ["Recorded runs", "Mac connection"]
        )).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5))
    }

    @MainActor
    private func checkSceneActionsIfAvailable(_ app: XCUIApplication, remote: XCUIRemote) {
        let details = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '-details'")).firstMatch
        guard details.exists else { return }
        remote.press(.down)
        assertFocus(details)
        let sceneID = details.identifier.dropLast("-details".count)
        let observe = app.buttons["\(sceneID)-observe"]
        guard observe.isEnabled else { return }
        remote.press(.right)
        assertFocus(observe)
        let run = app.buttons["\(sceneID)-run"]
        if run.isEnabled {
            remote.press(.right)
            assertFocus(run)
            remote.press(.left)
            assertFocus(observe)
        }
        remote.press(.left)
        assertFocus(details)
    }

    @MainActor
    private func assertFocus(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hasFocus == true"), object: element
        )
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 5), .completed,
                       "Expected remote focus on \(element)", file: file, line: line)
    }
}
