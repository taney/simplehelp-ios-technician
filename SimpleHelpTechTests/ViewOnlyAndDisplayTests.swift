import XCTest
@testable import SimpleHelpTech

final class ViewOnlyAndDisplayTests: XCTestCase {
    func testViewOnlyBlocksRemoteInputAndAllowsLocalViewportActions() {
        for kind in RemoteInputKind.allCases {
            XCTAssertTrue(ViewOnlyPolicy.blocks(kind, viewOnly: true), "Expected \(kind) to be blocked")
            XCTAssertFalse(ViewOnlyPolicy.blocks(kind, viewOnly: false), "Expected \(kind) to be allowed")
        }
        XCTAssertFalse(RemoteInputRouter.shouldSendRemoteInput(viewOnly: true))
        XCTAssertTrue(RemoteInputRouter.shouldSendRemoteInput(viewOnly: false))
        XCTAssertTrue(ViewOnlyPolicy.allowsMonitorSwitch(viewOnly: true))
        XCTAssertTrue(ViewOnlyPolicy.allowsLocalViewportChange(viewOnly: true))
    }

    func testViewOnlyLaunchAndSettingsDefaultPersist() {
        let suite = "simplehelp.viewonly.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        XCTAssertFalse(ViewOnlySettings.isEnabledByDefault(in: defaults))
        XCTAssertFalse(ViewOnlySettings.initialViewOnly(requested: nil, defaults: defaults))
        XCTAssertTrue(ViewOnlySettings.initialViewOnly(requested: true, defaults: defaults))

        ViewOnlySettings.setEnabledByDefault(true, in: defaults)
        XCTAssertTrue(ViewOnlySettings.isEnabledByDefault(in: defaults))
        XCTAssertTrue(ViewOnlySettings.initialViewOnly(requested: nil, defaults: defaults))
        XCTAssertFalse(ViewOnlySettings.initialViewOnly(requested: false, defaults: defaults))

        let launch = SessionLaunch(targetID: "SG_HQ", title: "HQ-DC01", viewOnly: true)
        XCTAssertTrue(launch.viewOnly)

        defaults.removePersistentDomain(forName: suite)
    }

    func testSavedToolbarWithoutMonitorOrViewOnlyMigratesThemVisible() {
        let suite = "simplehelp.toolbar.migrate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(["keyboard", "cad"], forKey: SessionToolbarStore.orderKey)
        defaults.set(["keyboard"], forKey: SessionToolbarStore.hiddenKey)

        let prefs = SessionToolbarStore.load(from: defaults)
        XCTAssertTrue(prefs.visibleItems.contains(.monitor))
        XCTAssertTrue(prefs.visibleItems.contains(.viewOnly))
        XCTAssertTrue(prefs.hidden.contains(.keyboard))
        XCTAssertEqual(SessionToolbarPreferences.default.hidden, [])
        XCTAssertTrue(SessionToolbarItem.defaultOrder.contains(.monitor))
        XCTAssertTrue(SessionToolbarItem.defaultOrder.contains(.viewOnly))

        defaults.removePersistentDomain(forName: suite)
    }

    func testDisplayParseHandlesAlternateShapesNegativeOriginsAndUnionBounds() throws {
        let payload = try JSONValue.parse("""
        {
          "screens": [
            {"bounds": {"x": -1280, "y": -40, "width": 1280, "height": 1024}, "scaleFactor": 1},
            {"rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}, "physicalSize": {"width": 3840, "height": 2160}},
            {"x": 1920, "y": 100, "width": 1600, "height": 900, "dpi": 192}
          ]
        }
        """)
        let displays = DisplayGeometry.parse(payload)
        XCTAssertEqual(displays.count, 3)
        XCTAssertEqual(displays[0].logicalBounds.x, -1280)
        XCTAssertEqual(displays[0].logicalBounds.y, -40)
        XCTAssertEqual(displays[1].scaleFactor, 2, accuracy: 0.01)
        XCTAssertEqual(displays[2].physicalWidth, 3200)

        let union = DisplayGeometry.unionBounds(of: displays)
        XCTAssertEqual(union?.x, -1280)
        XCTAssertEqual(union?.y, -40)
        XCTAssertEqual(union?.width, 4800)
        XCTAssertEqual(union?.height, 1120)

        let all = DisplayGeometry.allMonitorsDisplay(from: displays)
        XCTAssertEqual(all?.index, DisplayGeometry.allMonitorsIndex)
        XCTAssertEqual(all?.logicalBounds, union)

        let note = DisplayGeometry.diagnosticNote(for: payload, displays: displays)
        XCTAssertTrue(note.contains("displays=3"))
        XCTAssertTrue(note.contains("-1280,-40"))

        let single = try JSONValue.parse("""
        {"monitors":[{"logicalBounds":{"x":0,"y":0,"width":1366,"height":768}}]}
        """)
        let one = DisplayGeometry.parse(single)
        XCTAssertEqual(one.count, 1)
        let singleNote = DisplayGeometry.diagnosticNote(for: single, displays: one)
        XCTAssertTrue(singleNote.contains("keys="))
        XCTAssertTrue(singleNote.contains("monitors"))
    }
}
