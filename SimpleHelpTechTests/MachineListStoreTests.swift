import XCTest
@testable import SimpleHelpTech

final class MachineListStoreTests: XCTestCase {
    func testHiddenTelemetryUpdatesLiveStoreWithoutUIFlush() {
        var store = MachineListStore()
        let original = machine(id: "SG_HQ", name: "HQ-DC01", wanIP: "203.0.113.10")
        store.replaceAll([original])
        XCTAssertTrue(store.flushVisible(now: Date(timeIntervalSince1970: 10), force: true))
        XCTAssertEqual(store.uiFlushCount, 1)

        var telemetry = original
        telemetry.wanIP = "203.0.113.44"
        telemetry.lanIPs = ["10.0.0.8"]
        store.ingest(telemetry)

        XCTAssertEqual(store.liveMachine(id: "SG_HQ")?.wanIP, "203.0.113.44")
        XCTAssertEqual(store.liveMachine(id: "SG_HQ")?.lanIPs, ["10.0.0.8"])
        XCTAssertFalse(store.flushVisible(now: Date(timeIntervalSince1970: 14), force: true))
        XCTAssertEqual(store.uiFlushCount, 1)
        XCTAssertEqual(store.published.first?.wanIP, "203.0.113.44")
    }

    func testVisibleChangesCoalesceUntilScheduledFlushAndForceRefreshIsImmediate() {
        var store = MachineListStore()
        store.replaceAll([
            machine(id: "SG_B", name: "beta"),
            machine(id: "SG_A", name: "Alpha")
        ])
        XCTAssertTrue(store.flushVisible(now: Date(timeIntervalSince1970: 20), force: true))
        XCTAssertEqual(store.published.map(\.machineID), ["SG_A", "SG_B"])

        var changed = machine(id: "SG_A", name: "Alpha")
        changed.online = false
        store.ingest(changed)
        XCTAssertFalse(store.flushVisible(now: Date(timeIntervalSince1970: 21), force: false))
        XCTAssertTrue(store.pendingVisibleFlush)
        XCTAssertEqual(store.published.first?.online, true)

        XCTAssertTrue(store.flushVisible(now: Date(timeIntervalSince1970: 23), force: false))
        XCTAssertEqual(store.published.first?.online, false)
        XCTAssertEqual(store.uiFlushCount, 2)
    }

    func testScrollPauseDefersVisibleFlushUntilScrollingEnds() {
        var store = MachineListStore()
        store.replaceAll([machine(id: "SG_HQ", name: "HQ-DC01")])
        XCTAssertTrue(store.flushVisible(now: Date(timeIntervalSince1970: 30), force: true))

        store.setScrolling(true)
        var changed = machine(id: "SG_HQ", name: "HQ-DC01")
        changed.online = false
        store.ingest(changed)
        XCTAssertFalse(store.flushVisible(now: Date(timeIntervalSince1970: 34), force: false))
        XCTAssertEqual(store.published.first?.online, true)

        store.setScrolling(false)
        XCTAssertTrue(store.flushAfterScroll(now: Date(timeIntervalSince1970: 35)))
        XCTAssertEqual(store.published.first?.online, false)
    }

    func testLiveMachineReturnsFreshestRecordImmediately() {
        var store = MachineListStore()
        store.replaceAll([machine(id: "SG_HQ", name: "HQ-DC01", wanIP: "203.0.113.10")])
        _ = store.flushVisible(force: true)

        var fresh = machine(id: "SG_HQ", name: "HQ-DC01", wanIP: "198.51.100.9")
        fresh.consoleUser = "tech.live"
        store.ingest(fresh)

        XCTAssertEqual(store.liveMachine(id: "SG_HQ")?.wanIP, "198.51.100.9")
        XCTAssertEqual(store.liveMachine(id: "SG_HQ")?.consoleUser, "tech.live")
        XCTAssertEqual(store.published.first?.wanIP, "203.0.113.10")
    }

    func testMachineCacheSavesAndRestoresPerServer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = URL(string: "https://one.example")!
        let second = URL(string: "https://two.example/")!
        MachineListCache.save(
            [machine(id: "SG_HQ", name: "HQ-DC01"), machine(id: "SG_FS", name: "File-Server")],
            server: first,
            directory: directory
        )
        MachineListCache.save(
            [machine(id: "SG_NW", name: "Build-Server")],
            server: second,
            directory: directory
        )

        let restoredFirst = MachineListCache.load(server: URL(string: "https://ONE.example")!, directory: directory)
        let restoredSecond = MachineListCache.load(server: second, directory: directory)
        XCTAssertEqual(restoredFirst.map(\.machineID), ["SG_FS", "SG_HQ"])
        XCTAssertEqual(restoredSecond.map(\.machineID), ["SG_NW"])
        XCTAssertTrue(MachineListCache.load(server: URL(string: "https://missing.example")!, directory: directory).isEmpty)
    }

    private func machine(id: String, name: String, wanIP: String = "") -> RemoteMachine {
        RemoteMachine(
            machineID: id,
            name: name,
            online: true,
            sessionCount: 0,
            os: "Windows 11",
            consoleUser: "demo.user",
            groups: ["Demo Lab"],
            hostname: name,
            wanIP: wanIP
        )
    }
}
