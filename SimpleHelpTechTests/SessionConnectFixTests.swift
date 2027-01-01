import UIKit
import XCTest
@testable import SimpleHelpTech

final class SessionConnectFixTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

    func testManualClockSleepReturnsWhenThePingTimeoutTaskIsCancelled() async {
        let clock = ManualSessionClock()
        let sleeper = Task {
            await clock.sleep(seconds: 30)
        }
        try? await Task.sleep(for: .milliseconds(20))
        sleeper.cancel()
        await sleeper.value
    }

    func testHistoryFloorAndActiveSocketExtensionPolicy() {
        let slow = SessionAutoPolicy.retryPlan(serverLatencyMs: 40, previousConnectMs: 24_100, attempt: 0)
        XCTAssertEqual(slow.connectTimeout, 60)

        XCTAssertTrue(
            SessionConnectPolicy.shouldExtendConnectWait(
                socketAlive: true,
                secondsSinceLastInbound: 1,
                elapsed: 15,
                ceiling: 60
            )
        )
        XCTAssertFalse(
            SessionConnectPolicy.shouldExtendConnectWait(
                socketAlive: true,
                secondsSinceLastInbound: nil,
                elapsed: 15,
                ceiling: 60
            )
        )
        XCTAssertFalse(
            SessionConnectPolicy.shouldExtendConnectWait(
                socketAlive: false,
                secondsSinceLastInbound: 0.2,
                elapsed: 15,
                ceiling: 60
            )
        )
        XCTAssertEqual(SessionConnectPolicy.extendedConnectWait(elapsed: 15, ceiling: 60), 45)
        XCTAssertTrue(SessionConnectPolicy.shouldRetryFirstFrame(retriesUsed: 0, tilesDrawn: 0))
        XCTAssertFalse(SessionConnectPolicy.shouldRetryFirstFrame(retriesUsed: 0, tilesDrawn: 1))
        XCTAssertFalse(SessionConnectPolicy.shouldRetryFirstFrame(retriesUsed: 2, tilesDrawn: 0))
        XCTAssertEqual(SessionConnectPolicy.firstFrameWait(previousConnectMs: nil), 2.8)
        XCTAssertEqual(SessionConnectPolicy.firstFrameWait(previousConnectMs: 9_339), 2.8)
        XCTAssertEqual(SessionConnectPolicy.firstFrameWait(previousConnectMs: 24_100), 6)
    }

    @MainActor
    func testFirstFrameWatchdogRetriesThenCancelsWhenATileDraws() async throws {
        var mocks: [MockWebSocketTransport] = []
        let clock = ManualSessionClock()
        let session = makeSession(firstFrameTimeout: 0.2, clock: clock) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await completeSetup(mocks[0])
        try await sendScreenSize(mocks[0])
        try await waitUntil(timeout: 1) { session.displays.count == 1 }

        let grabsBefore = grabCount(mocks[0])
        await advance(clock, 0.2)
        try await waitUntil(timeout: 1) {
            session.status == SessionConnectPolicy.requestingScreenAgainStatus && self.grabCount(mocks[0]) > grabsBefore
        }
        XCTAssertGreaterThan(self.grabCount(mocks[0]), grabsBefore)
        XCTAssertFalse(session.connectionFailed)

        mocks[0].enqueue(.data(tileFrame()))
        try await waitUntil(timeout: 1) { session.framebufferImage != nil && session.status == "Connected" }
        let grabsAfterTile = self.grabCount(mocks[0])
        await advance(clock, 0.7)
        XCTAssertEqual(self.grabCount(mocks[0]), grabsAfterTile)
        XCTAssertNotEqual(session.status, SessionConnectPolicy.requestingScreenAgainStatus)
        XCTAssertFalse(session.connectionFailed)
        XCTAssertEqual(session.status, "Connected")
        session.disconnect()
    }

    @MainActor
    func testEarlyFramesAreBufferedAndReplayedAfterScreenSize() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(firstFrameTimeout: 2) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await completeSetup(mocks[0])
        mocks[0].enqueue(.data(tileFrame()))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(session.framebufferImage)

        try await sendScreenSize(mocks[0])
        try await waitUntil(timeout: 1) { session.framebufferImage != nil }
        XCTAssertNotNil(session.framebufferImage)
        XCTAssertEqual(session.status, "Connected")
        session.disconnect()
    }

    @MainActor
    func testActiveSocketExtendsConnectWaitPastTheFirstTimeout() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(
            connectToTimeout: 0.3,
            connectWaitCeiling: 1.6,
            automaticRetryLimit: 0
        ) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }

        let deadline = Date().addingTimeInterval(0.7)
        while Date() < deadline {
            mocks[0].enqueue(.text(#"{"plane":1,"payload":{"type":10004000}}"#))
            try await Task.sleep(for: .milliseconds(120))
        }
        XCTAssertFalse(session.connectionFailed)

        mocks[0].enqueue(.text(#"{"plane":0,"payload":{"conv":0,"payload":{"type":1}}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_DEMO"}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))
        try await waitUntil(timeout: 2) { session.isSessionReady }
        XCTAssertTrue(session.isSessionReady)
        XCTAssertFalse(session.connectionFailed)
        session.disconnect()
    }

    @MainActor
    func testConnectWaitShowsElapsedProgressOnAFakeClock() async throws {
        var mocks: [MockWebSocketTransport] = []
        let clock = ManualSessionClock()
        let session = makeSession(connectToTimeout: 8, automaticRetryLimit: 0, clock: clock) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        await advance(clock, 3)
        try await waitUntil(timeout: 1) { session.status.contains("Waiting for Demo Server to accept") }
        XCTAssertTrue(session.status.contains("s"))
        XCTAssertFalse(session.connectionFailed)
        session.disconnect()
    }

    @MainActor
    func testFreshConnectDoesNotLogADisconnect() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(automaticRetryLimit: 0) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        XCTAssertFalse(session.connectionFailed)
        session.disconnect()
        session.disconnect()
    }

    @MainActor
    func testScreenSizeBeforeSetupDoesNotArmTheFirstFrameWatchdog() async throws {
        var mocks: [MockWebSocketTransport] = []
        let clock = ManualSessionClock()
        let session = makeSession(automaticRetryLimit: 0, firstFrameTimeout: 0.15, clock: clock) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        mocks[0].enqueue(.text(#"{"plane":0,"payload":{"conv":0,"payload":{"type":1}}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_DEMO"}}"#))
        try await sendScreenSize(mocks[0])
        await advance(clock, 0.6)
        XCTAssertFalse(session.connectionFailed)
        XCTAssertNotEqual(session.status, SessionConnectPolicy.requestingScreenAgainStatus)
        XCTAssertNotEqual(session.status, SessionConnectPolicy.setupTimedOutStatus)
        session.disconnect()
    }

    @MainActor
    func testForegroundReconnectKeepsTheLastFrameAndOpensOneSocket() async throws {
        var mocks: [MockWebSocketTransport] = []
        let clock = ManualSessionClock()
        let session = makeSession(automaticRetryLimit: 0, clock: clock) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await completeSetup(mocks[0])
        try await sendScreenSize(mocks[0])
        mocks[0].enqueue(.data(tileFrame()))
        try await waitUntil(timeout: 1) { session.framebufferImage != nil && session.isSessionReady }
        let frame = session.framebufferImage

        mocks[0].fail(AuthError.transport("Software caused connection abort"))
        try await waitUntil(timeout: 1) { session.connectionFailed }
        session.resumeConnectAfterForeground(backgroundedFor: 30)
        session.resumeConnectAfterForeground(backgroundedFor: 30)
        XCTAssertEqual(mocks.count, 2)
        XCTAssertNotNil(session.framebufferImage)
        XCTAssertNotNil(session.framebufferImage)
        XCTAssertNotNil(frame)
        XCTAssertTrue(session.isReconnecting)
        XCTAssertEqual(session.status, "Reconnecting…")
        XCTAssertEqual(session.displays.count, 1)
        session.disconnect()
    }

    @MainActor
    func testBackgroundPauseDoesNotCountAgainstTheConnectTimeout() async throws {
        var mocks: [MockWebSocketTransport] = []
        let clock = ManualSessionClock()
        let session = makeSession(connectToTimeout: 1, automaticRetryLimit: 0, clock: clock) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        try await waitUntil(timeout: 1) { clock.pendingWaiterCount > 0 }
        session.pauseConnectForBackground()
        await advance(clock, 5)
        XCTAssertFalse(session.connectionFailed)
        XCTAssertEqual(mocks.count, 1)
        session.resumeConnectAfterForeground(backgroundedFor: 5)
        await advance(clock, 0.2)
        XCTAssertFalse(session.connectionFailed)
        session.closeByUser()
    }

    @MainActor
    func testBackgroundPausesAPendingRetryAndForegroundRestartsIt() async throws {
        var mocks: [MockWebSocketTransport] = []
        let clock = ManualSessionClock()
        let session = makeSession(
            connectToTimeout: 0.2,
            automaticRetryLimit: 2,
            clock: clock
        ) { mocks.append($0) }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        try await advanceUntil(clock, timeout: 2) { session.status == "Retrying connection…" }

        session.pauseConnectAfterBackgroundHold()
        await advance(clock, 1)
        XCTAssertEqual(mocks.count, 1)
        XCTAssertFalse(session.isTerminated)

        session.resumeConnectAfterForeground()
        try await advanceUntil(clock, timeout: 2) { mocks.count == 2 }
        XCTAssertEqual(mocks.count, 2)
        session.closeByUser()
    }

    @MainActor
    private func makeSession(
        connectToTimeout: TimeInterval = 2,
        connectWaitCeiling: TimeInterval? = nil,
        automaticRetryLimit: Int = 0,
        firstFrameTimeout: TimeInterval = SessionConnectPolicy.firstFrameWait,
        clock: SessionClock = SystemSessionClock(),
        onMock: @escaping (MockWebSocketTransport) -> Void
    ) -> SessionClient {
        let model = AppModel()
        return SessionClient(
            launch: SessionLaunch(targetID: "SG_DEMO", title: "Demo Server", viewOnly: false),
            settings: model.settings,
            auth: model.authClient,
            urlSession: model.urlSession,
            transportFactory: { _ in
                let mock = MockWebSocketTransport()
                onMock(mock)
                return mock
            },
            connectToTimeout: connectToTimeout,
            setupTimeout: 3,
            automaticRetryLimit: automaticRetryLimit,
            connectWaitCeiling: connectWaitCeiling,
            firstFrameTimeout: firstFrameTimeout,
            clock: clock
        )
    }

    private func advance(_ clock: ManualSessionClock, _ seconds: TimeInterval) async {
        for _ in 0..<8 { await Task.yield() }
        clock.advance(seconds)
        for _ in 0..<8 { await Task.yield() }
    }

    @MainActor
    private func advanceUntil(
        _ clock: ManualSessionClock,
        timeout: TimeInterval,
        condition: @escaping () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            await advance(clock, 0.05)
        }
        XCTFail("Condition not met before timeout")
        throw TestWaitTimeout()
    }

    @MainActor
    private func finishHandshake(_ mock: MockWebSocketTransport) async throws {
        try await waitUntil(timeout: 1) { mock.sent.count >= 1 }
        mock.enqueue(.text(#"{"code":1}"#))
        mock.enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Demo","username":"demo","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
    }

    @MainActor
    private func completeSetup(_ mock: MockWebSocketTransport) async throws {
        try await waitUntil(timeout: 2) {
            mock.sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        mock.enqueue(.text(#"{"plane":0,"payload":{"conv":0,"payload":{"type":1}}}"#))
        mock.enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_DEMO"}}"#))
        mock.enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))
        try await waitUntil(timeout: 2) { mock.sent.contains { $0.contains("196624") } }
    }

    @MainActor
    private func sendScreenSize(_ mock: MockWebSocketTransport) async throws {
        mock.enqueue(.text(#"{"plane":2,"payload":{"plane":1,"payload":{"type":196613,"dimensions":[{"x":0,"y":0,"width":8,"height":8}]}}}"#))
    }

    private func grabCount(_ mock: MockWebSocketTransport) -> Int {
        mock.sent.filter { text in
            (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.screenForceResendAll
                || (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.screenGrab
        }.count
    }

    private func tileFrame() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format)
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        return SHWBDecoder.encodeSingle(x: 0, y: 0, png: image.pngData()!)
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Condition not met before timeout")
        throw TestWaitTimeout()
    }
}

private struct TestWaitTimeout: Error {}
