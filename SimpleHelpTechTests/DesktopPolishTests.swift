import XCTest
@testable import SimpleHelpTech

final class MonitorSwitchingTests: XCTestCase {
    private let displays = [
        RemoteDisplay(
            index: 0,
            logicalBounds: DisplayBounds(x: 0, y: 0, width: 1920, height: 1080),
            physicalWidth: 1920,
            physicalHeight: 1080
        ),
        RemoteDisplay(
            index: 1,
            logicalBounds: DisplayBounds(x: 1920, y: 0, width: 1280, height: 1024),
            physicalWidth: 2560,
            physicalHeight: 2048
        )
    ]

    func testUnionBoundsAndAllMonitorsGrabArea() {
        let union = DisplayGeometry.unionBounds(of: displays)
        XCTAssertEqual(union, DisplayBounds(x: 0, y: 0, width: 3200, height: 1080))

        let all = DisplayGeometry.allMonitorsDisplay(from: displays)
        XCTAssertEqual(all?.index, DisplayGeometry.allMonitorsIndex)
        XCTAssertEqual(all?.logicalBounds.width, 3200)
        XCTAssertEqual(all?.shortTitle, "All")
        XCTAssertEqual(displays[0].shortTitle, "Monitor 1")
        XCTAssertEqual(displays[1].shortTitle, "Monitor 2")

        let grab = DisplayGeometry.grabPayload(for: all!, quality: .crisp)
        let area = grab["grabArea"] as? [String: Int]
        XCTAssertEqual(area?["x"], 0)
        XCTAssertEqual(area?["y"], 0)
        XCTAssertEqual(area?["width"], 3200)
        XCTAssertEqual(area?["height"], 1080)
    }

    func testMonitorChoiceResolutionAndTileScale() {
        XCTAssertEqual(DisplayGeometry.resolvedChoice(.all, displays: displays), .all)
        XCTAssertEqual(DisplayGeometry.resolvedChoice(.display(4), displays: displays), .display(0))
        XCTAssertEqual(DisplayGeometry.resolvedChoice(.all, displays: [displays[0]]), .display(0))
        XCTAssertEqual(DisplayGeometry.display(for: .display(1), in: displays)?.logicalBounds.x, 1920)
        XCTAssertEqual(DisplayGeometry.display(for: .all, in: displays)?.logicalBounds.width, 3200)
        XCTAssertEqual(
            DisplayGeometry.scaleFactor(forTileX: 2000, y: 10, displays: displays, fallback: displays[0]),
            2,
            accuracy: 0.01
        )
        XCTAssertEqual(MonitorChoice.parse("display-1"), .display(1))
        XCTAssertEqual(MonitorChoice.parse("all"), .all)
    }

    func testPerMonitorZoomAndPanMemory() {
        let memory = MonitorViewportMemory()
        let monitor1 = CanvasViewport(zoomScale: 1.8, offsetX: 40, offsetY: 90, fitMode: false)
        let monitor2 = CanvasViewport(zoomScale: 2.4, offsetX: 12, offsetY: 220, fitMode: false)
        let all = CanvasViewport.fit

        memory.save(.display(0), viewport: monitor1)
        memory.save(.display(1), viewport: monitor2)
        memory.save(.all, viewport: all)

        XCTAssertEqual(memory.restore(.display(0)), monitor1)
        XCTAssertEqual(memory.restore(.display(1)), monitor2)
        XCTAssertEqual(memory.restore(.all), all)
        XCTAssertNil(memory.restore(.display(3)))

        memory.save(.display(0), viewport: CanvasViewport(zoomScale: 1.1, offsetX: 8, offsetY: 16, fitMode: false))
        XCTAssertEqual(memory.restore(.display(0))?.offsetY, 16)
        XCTAssertEqual(memory.restore(.display(1))?.zoomScale, 2.4)

        memory.reset()
        XCTAssertTrue(memory.storedKeys.isEmpty)
    }

    func testKeyboardAutoPanKeepsCursorAboveKeyboard() {
        let current = CGPoint(x: 10, y: 20)
        let covered = KeyboardAutoPan.adjustedOffset(
            current: current,
            cursorInView: CGPoint(x: 80, y: 700),
            viewportHeight: 800,
            keyboardOverlap: 280
        )
        XCTAssertGreaterThan(covered.y, current.y)

        let visible = KeyboardAutoPan.adjustedOffset(
            current: current,
            cursorInView: CGPoint(x: 80, y: 200),
            viewportHeight: 800,
            keyboardOverlap: 280
        )
        XCTAssertEqual(visible, current)
    }
}

final class ShortcutBarPersistenceTests: XCTestCase {
    func testDefaultShortcutCatalogIncludesRequestedCombos() {
        let titles = ShortcutItem.defaultOrder.map(\.title)
        for expected in ["Esc", "Tab", "Win", "Ctrl", "Alt", "Alt+Tab", "Ctrl+Shift+Esc", "Win+R", "Win+X", "Copy", "Paste", "F1", "F12"] {
            XCTAssertTrue(titles.contains(expected), "Missing \(expected)")
        }
    }

    func testShortcutBarOrderVisibilityAndCollapsePersist() {
        let suite = "simplehelp.shortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        var prefs = ShortcutBarStore.load(from: defaults)
        XCTAssertEqual(prefs.order, ShortcutItem.defaultOrder)
        XCTAssertTrue(prefs.hidden.isEmpty)
        XCTAssertFalse(prefs.collapsed)

        prefs.toggleHidden(.f12)
        prefs.toggleHidden(.cad)
        prefs.move(from: IndexSet(integer: 0), to: 3)
        prefs.collapsed = true
        prefs.visibleFromHUD = false
        ShortcutBarStore.save(prefs, to: defaults)

        let reloaded = ShortcutBarStore.load(from: defaults)
        XCTAssertTrue(reloaded.hidden.contains(.f12))
        XCTAssertTrue(reloaded.hidden.contains(.cad))
        XCTAssertFalse(reloaded.visibleItems.contains(.f12))
        XCTAssertEqual(reloaded.order[2], .escape)
        XCTAssertTrue(reloaded.collapsed)
        XCTAssertFalse(reloaded.visibleFromHUD)

        defaults.removePersistentDomain(forName: suite)
    }

    func testTopToolbarAndBottomButtonsPersistIndependently() {
        let suite = "simplehelp.bars.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        var shortcuts = ShortcutBarStore.load(from: defaults)
        shortcuts.toggleHidden(.f12)
        shortcuts.move(from: IndexSet(integer: 0), to: 3)
        ShortcutBarStore.save(shortcuts, to: defaults)

        var toolbar = SessionToolbarStore.load(from: defaults)
        XCTAssertEqual(toolbar.order, SessionToolbarItem.defaultOrder)
        XCTAssertTrue(toolbar.hidden.isEmpty)
        toolbar.toggleHidden(.cad)
        toolbar.toggleHidden(.files)
        toolbar.move(from: IndexSet(integer: 0), to: 4)
        SessionToolbarStore.save(toolbar, to: defaults)

        let reloadedShortcuts = ShortcutBarStore.load(from: defaults)
        let reloadedToolbar = SessionToolbarStore.load(from: defaults)
        XCTAssertTrue(reloadedShortcuts.hidden.contains(.f12))
        XCTAssertEqual(reloadedShortcuts.order[2], .escape)
        XCTAssertFalse(reloadedShortcuts.hidden.contains(.cad))
        XCTAssertTrue(reloadedToolbar.hidden.contains(.cad))
        XCTAssertTrue(reloadedToolbar.hidden.contains(.files))
        XCTAssertFalse(reloadedToolbar.visibleItems.contains(.cad))
        XCTAssertEqual(reloadedToolbar.order[3], .viewOnly)
        XCTAssertFalse(reloadedToolbar.hidden.contains(.keyboard))

        var resetToolbar = reloadedToolbar
        resetToolbar = .default
        SessionToolbarStore.save(resetToolbar, to: defaults)
        XCTAssertEqual(SessionToolbarStore.load(from: defaults), .default)
        XCTAssertTrue(ShortcutBarStore.load(from: defaults).hidden.contains(.f12))

        var resetShortcuts = ShortcutBarStore.load(from: defaults)
        resetShortcuts = .default
        ShortcutBarStore.save(resetShortcuts, to: defaults)
        XCTAssertEqual(ShortcutBarStore.load(from: defaults).order, ShortcutItem.defaultOrder)
        XCTAssertEqual(SessionToolbarStore.load(from: defaults), .default)

        defaults.removePersistentDomain(forName: suite)
    }

    func testExistingShortcutCustomizationMigratesWithoutToolbarKeys() {
        let suite = "simplehelp.migrate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        defaults.set(["cad", "escape", "tab"], forKey: ShortcutBarStore.orderKey)
        defaults.set(["f12"], forKey: ShortcutBarStore.hiddenKey)
        defaults.set(true, forKey: ShortcutBarStore.collapsedKey)

        let shortcuts = ShortcutBarStore.load(from: defaults)
        XCTAssertEqual(shortcuts.order.first, .cad)
        XCTAssertTrue(shortcuts.hidden.contains(.f12))
        XCTAssertTrue(shortcuts.collapsed)
        XCTAssertEqual(shortcuts.order.count, ShortcutItem.defaultOrder.count)

        let toolbar = SessionToolbarStore.load(from: defaults)
        XCTAssertEqual(toolbar, .default)
        XCTAssertNil(defaults.array(forKey: SessionToolbarStore.orderKey))

        defaults.removePersistentDomain(forName: suite)
    }
}

final class MachineFavoritesOrderingTests: XCTestCase {
    private let machines = [
        RemoteMachine(machineID: "SG_HQ", name: "HQ-DC01", online: true, sessionCount: 0, os: "Windows Server", consoleUser: "Administrator", groups: ["Acme Corp"], hostname: "HQ-DC01", wanIP: ""),
        RemoteMachine(machineID: "SG_FS", name: "File-Server", online: true, sessionCount: 0, os: "Windows Server", consoleUser: "svc-files", groups: ["Acme Corp", "Servers"], hostname: "File-Server", wanIP: ""),
        RemoteMachine(machineID: "SG_NW", name: "Build-Server", online: true, sessionCount: 0, os: "Windows Server", consoleUser: "builder", groups: ["Northwind"], hostname: "Build-Server", wanIP: ""),
        RemoteMachine(machineID: "SG_LAB", name: "Win11-Workstation", online: true, sessionCount: 0, os: "Windows 11", consoleUser: "demo.user", groups: ["Demo Lab"], hostname: "Win11-Workstation", wanIP: "")
    ]

    func testPinToggleAndRecentOrdering() {
        var snapshot = MachineFavoritesSnapshot(pinnedIDs: [], recentIDs: [])
        snapshot = MachineFavorites.recordRecent("SG_LAB", snapshot: snapshot)
        snapshot = MachineFavorites.recordRecent("SG_HQ", snapshot: snapshot)
        snapshot = MachineFavorites.recordRecent("SG_NW", snapshot: snapshot)
        XCTAssertEqual(snapshot.recentIDs, ["SG_NW", "SG_HQ", "SG_LAB"])

        snapshot = MachineFavorites.togglePin("SG_HQ", snapshot: snapshot)
        snapshot = MachineFavorites.togglePin("SG_FS", snapshot: snapshot)
        XCTAssertEqual(snapshot.pinnedIDs, ["SG_FS", "SG_HQ"])
        XCTAssertTrue(MachineFavorites.isPinned("SG_HQ", in: snapshot))

        let access = MachineFavorites.quickAccess(from: machines, snapshot: snapshot)
        XCTAssertEqual(access.pinned.map(\.machineID), ["SG_FS", "SG_HQ"])
        XCTAssertEqual(access.recent.map(\.machineID), ["SG_NW", "SG_LAB"])

        snapshot = MachineFavorites.togglePin("SG_HQ", snapshot: snapshot)
        XCTAssertEqual(snapshot.pinnedIDs, ["SG_FS"])
        XCTAssertEqual(
            MachineFavorites.recentMachines(from: machines, snapshot: snapshot).map(\.machineID),
            ["SG_NW", "SG_HQ", "SG_LAB"]
        )
    }

    func testFavoritesPersistAndIgnoreMissingMachines() {
        let suite = "simplehelp.favorites.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        var snapshot = MachineFavoritesSnapshot(pinnedIDs: ["SG_HQ", "SG_MISSING"], recentIDs: ["SG_LAB", "SG_HQ"])
        snapshot = MachineFavorites.recordRecent("SG_NW", snapshot: snapshot)
        MachineFavorites.save(snapshot, to: defaults)

        let loaded = MachineFavorites.load(from: defaults)
        XCTAssertEqual(loaded.pinnedIDs, ["SG_HQ", "SG_MISSING"])
        XCTAssertEqual(loaded.recentIDs.first, "SG_NW")
        XCTAssertEqual(
            MachineFavorites.pinnedMachines(from: machines, snapshot: loaded).map(\.name),
            ["HQ-DC01"]
        )
        defaults.removePersistentDomain(forName: suite)
    }

    func testRecentListCapsAtEightMachines() {
        var snapshot = MachineFavoritesSnapshot(pinnedIDs: [], recentIDs: [])
        for index in 1...10 {
            snapshot = MachineFavorites.recordRecent("SG_\(index)", snapshot: snapshot)
        }
        XCTAssertEqual(snapshot.recentIDs.count, 8)
        XCTAssertEqual(snapshot.recentIDs.first, "SG_10")
        XCTAssertEqual(snapshot.recentIDs.last, "SG_3")
    }
}

final class SessionQualitySettingsTests: XCTestCase {
    func testQualityPresetsMapToWebTechGrabParameters() {
        XCTAssertEqual(SessionQuality.crisp.compression, 100)
        XCTAssertEqual(SessionQuality.crisp.suggestedDelay, 0)
        XCTAssertEqual(SessionQuality.crisp.colorDepth, 256)
        XCTAssertEqual(SessionQuality.balanced.compression, 70)
        XCTAssertEqual(SessionQuality.balanced.suggestedDelay, 40)
        XCTAssertEqual(SessionQuality.lowBandwidth.compression, 40)
        XCTAssertEqual(SessionQuality.lowBandwidth.colorDepth, 64)
        XCTAssertEqual(SessionQuality.lowBandwidth.suggestedDelay, 120)
        XCTAssertGreaterThan(SessionQuality.lowBandwidth.clientPublishInterval, SessionQuality.balanced.clientPublishInterval)
        XCTAssertEqual(SessionQuality.crisp.clientPublishInterval, 0)

        let display = RemoteDisplay(
            index: 0,
            logicalBounds: DisplayBounds(x: 0, y: 0, width: 1920, height: 1080),
            physicalWidth: 1920,
            physicalHeight: 1080
        )
        let grab = DisplayGeometry.grabPayload(for: display, quality: .lowBandwidth)
        XCTAssertEqual(grab["comp"] as? Int, 40)
        XCTAssertEqual(grab["coldepth"] as? Int, 64)
        XCTAssertEqual(grab["suggested_delay"] as? Int, 120)
        XCTAssertEqual(grab["fil"] as? Int, 52)
    }

    func testQualityPersistsAndPerformancePillTracksFrames() {
        let suite = "simplehelp.quality.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(SessionQuality.load(from: defaults), .auto)
        SessionQuality.lowBandwidth.save(to: defaults)
        XCTAssertEqual(SessionQuality.load(from: defaults), .lowBandwidth)
        SessionQuality.crisp.save(to: defaults)
        XCTAssertEqual(SessionQuality.load(from: defaults), .crisp)
        defaults.removePersistentDomain(forName: suite)

        var performance = SessionPerformance()
        let start = Date()
        performance.noteInput(at: start)
        performance.noteFrame(at: start.addingTimeInterval(0.042))
        XCTAssertEqual(performance.latencyMs, 42)
        XCTAssertEqual(performance.framesPerSecond, 1)
        XCTAssertTrue(performance.pillTitle.contains("42 ms"))
        XCTAssertEqual(
            SessionHUDLayout.telemetryText(latencyMs: 4, framesPerSecond: 4).count,
            SessionHUDLayout.telemetryText(latencyMs: 327, framesPerSecond: 12).count
        )
        XCTAssertEqual(SessionHUDLayout.latencyGrade(latencyMs: 0), .unmeasured)
        XCTAssertEqual(SessionHUDLayout.latencyGrade(latencyMs: 99), .good)
        XCTAssertEqual(SessionHUDLayout.latencyGrade(latencyMs: 100), .fair)
        XCTAssertEqual(SessionHUDLayout.latencyGrade(latencyMs: 250), .fair)
        XCTAssertEqual(SessionHUDLayout.latencyGrade(latencyMs: 251), .poor)
        XCTAssertEqual(SessionHUDLayout.latencyGrade(latencyMs: 351), .poor)
        XCTAssertEqual(SessionHUDLayout.frameRateGrade(framesPerSecond: 0), .unmeasured)
        XCTAssertEqual(SessionHUDLayout.frameRateGrade(framesPerSecond: 2), .poor)
        XCTAssertEqual(SessionHUDLayout.frameRateGrade(framesPerSecond: 2, idle: true), .unmeasured)
        XCTAssertEqual(SessionHUDLayout.frameRateGrade(framesPerSecond: 3), .fair)
        XCTAssertEqual(SessionHUDLayout.frameRateGrade(framesPerSecond: 7), .fair)
        XCTAssertEqual(SessionHUDLayout.frameRateGrade(framesPerSecond: 8), .good)
        XCTAssertFalse(performance.frameRateIdle)
        performance.noteFrame(at: start.addingTimeInterval(0.20))
        XCTAssertFalse(performance.frameRateIdle)
        XCTAssertEqual(performance.framesPerSecond, 2)
        XCTAssertEqual(
            SessionHUDLayout.frameRateGrade(framesPerSecond: performance.framesPerSecond, idle: performance.frameRateIdle),
            .poor
        )
        performance.noteFrame(at: start.addingTimeInterval(2.5))
        XCTAssertTrue(performance.frameRateIdle)
        performance.noteInput(at: start.addingTimeInterval(2.6))
        performance.noteFrame(at: start.addingTimeInterval(2.7))
        XCTAssertFalse(performance.frameRateIdle)
        XCTAssertTrue(SessionHUDLayout.showsMenuTitle(containerWidth: 844, regularSizeClass: false))
        XCTAssertFalse(SessionHUDLayout.showsMenuTitle(containerWidth: 390, regularSizeClass: false))
        XCTAssertEqual(
            SessionHUDLayout.toolbarMaxWidth(containerWidth: 844, showsMenuTitle: true),
            SessionHUDLayout.toolbarMaxWidth(containerWidth: 844, showsMenuTitle: true)
        )
    }

    func testBlankAndLockStayUnsupportedOnWebTech() {
        XCTAssertFalse(TechnicianRemoteControl.webTechSupported)
        XCTAssertEqual(TechnicianRemoteControl.blankScreen.commandType, -1061158873)
        XCTAssertEqual(TechnicianRemoteControl.lockInput.commandType, -1061158872)
        XCTAssertTrue(TechnicianRemoteControl.unsupportedReason.contains("does not fake"))
    }
}

final class MachineLANIPParsingTests: XCTestCase {
    func testParsesIntegrationAPIAdapterListAndKeepsMultipleLANIPs() throws {
        let json = try JSONValue.parse("""
        {
          "machineID":"SG_HQ",
          "name":"HQ-DC01",
          "hostname":"HQ-DC01",
          "wanIP":"203.0.113.10",
          "ipAddresses":[
            {"ip":"192.168.10.21","mac":"00:11:22:33:44:55","name":"Ethernet"},
            {"ip":"10.0.0.8","mac":"00:11:22:33:44:66","name":"Wi-Fi"},
            {"ip":"127.0.0.1","mac":"00:00:00:00:00:00","name":"Loopback"}
          ]
        }
        """)
        let machine = try XCTUnwrap(RemoteMachine.parse(json))
        XCTAssertEqual(machine.wanIP, "203.0.113.10")
        XCTAssertEqual(machine.lanIPs, ["192.168.10.21", "10.0.0.8"])
        XCTAssertEqual(machine.lanIPDisplay, "192.168.10.21, 10.0.0.8")
    }

    func testParsesAlternateLANFieldsAndMachineProperties() throws {
        let json = try JSONValue.parse("""
        {
          "machineID":"SG_LAB",
          "name":"Win11-Workstation",
          "lanIP":"192.168.50.14",
          "localIP":"192.168.50.14",
          "internalIP":"172.16.4.9",
          "networkAdapters":[{"address":"172.16.4.9"}],
          "properties":[{"key":"LAN IP","value":"192.168.50.20, 192.168.50.21"}]
        }
        """)
        XCTAssertEqual(
            MachineNetworkInfo.lanIPs(from: json),
            ["172.16.4.9", "192.168.50.14", "192.168.50.20", "192.168.50.21"]
        )

        let properties = [
            MachineProperty(key: "Site", value: "Demo Lab"),
            MachineProperty(key: "Local IP", value: "10.10.10.4")
        ]
        XCTAssertEqual(MachineNetworkInfo.lanIPs(fromProperties: properties), ["10.10.10.4"])
        XCTAssertEqual(
            MachineNetworkInfo.merging(["192.168.10.21"], ["192.168.10.21", "10.0.0.8"]),
            ["192.168.10.21", "10.0.0.8"]
        )
    }

    func testCustomerStyleStringArrayAndMissingLANIP() throws {
        let customer = try JSONValue.parse(#"{"ipAddresses":["192.168.1.40","192.168.1.41"]}"#)
        XCTAssertEqual(MachineNetworkInfo.lanIPs(from: customer), ["192.168.1.40", "192.168.1.41"])

        let bare = try JSONValue.parse(#"{"machineID":"SG_EMPTY","name":"Lab-Kiosk","wanIP":"198.51.100.8"}"#)
        let machine = try XCTUnwrap(RemoteMachine.parse(bare))
        XCTAssertTrue(machine.lanIPs.isEmpty)
        XCTAssertEqual(machine.wanIP, "198.51.100.8")
    }
}
