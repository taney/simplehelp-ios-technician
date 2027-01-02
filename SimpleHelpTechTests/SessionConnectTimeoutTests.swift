import XCTest
@testable import SimpleHelpTech

final class SessionConnectTimeoutTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

    func testUnhandledSummaryOmitsPayloadSecrets() throws {
        let json = try JSONValue.parse(#"{"plane":0,"payload":{"conv":4,"payload":{"type":8000,"password":"secret-value"}}}"#)
        let summary = SessionConnectPolicy.unhandledSummary(json)
        XCTAssertTrue(summary.contains("plane=0"))
        XCTAssertTrue(summary.contains("conv=4"))
        XCTAssertFalse(summary.contains("secret-value"))
        XCTAssertFalse(summary.contains("password"))
    }

    func testBatchSummaryListsNestedTypesWithoutContents() throws {
        let json = try JSONValue.parse("""
        {"plane":1,"payload":{"type":10026010,"messages":[
          {"type":10025000,"machineName":"Secret Host"},
          {"plane":0,"payload":{"conv":0,"payload":{"type":1,"note":"hidden"}}}
        ]}}
        """)
        let summary = SessionConnectPolicy.setupSummary(json)
        XCTAssertTrue(summary.contains("type=10026010"))
        XCTAssertTrue(summary.contains("10025000"))
        XCTAssertFalse(summary.contains("Secret Host"))
        XCTAssertFalse(summary.contains("hidden"))
        XCTAssertEqual(SessionConnectPolicy.batchMessages(from: json["payload"]).count, 2)
    }

    func testDefaultConnectTimeoutLeavesRoomForASlowMachine() {
        XCTAssertGreaterThanOrEqual(SessionConnectPolicy.connectToTimeout, 60)
        XCTAssertGreaterThan(SessionConnectPolicy.setupTimeout, 30)
        XCTAssertEqual(SessionConnectPolicy.elapsedMilliseconds(since: Date(timeIntervalSince1970: 10), now: Date(timeIntervalSince1970: 30.03)), 20030)
    }

    func testConsoleNotificationsAreIgnoredWithoutTreatingThemAsConnectReplies() {
        XCTAssertTrue(SessionConnectPolicy.isIgnoredConsoleNotification(10004000))
        XCTAssertTrue(SessionConnectPolicy.isIgnoredConsoleNotification(10013000))
        XCTAssertTrue(SessionConnectPolicy.isIgnoredConsoleNotification(10023000))
        XCTAssertTrue(SessionConnectPolicy.isIgnoredConsoleNotification(SHPC.notifyMachineFilterableChanged))
        XCTAssertFalse(SessionConnectPolicy.isIgnoredConsoleNotification(SHPC.notifyRemoteUserAccept))
        XCTAssertFalse(SessionConnectPolicy.isIgnoredConsoleNotification(SHPC.notifyBatch))
    }

    func testToolbarStaysExpandedWhileConnectingOrFailed() {
        XCTAssertTrue(SessionToolbarPolicy.shouldKeepExpanded(sessionReady: false, connectionFailed: false, menuOpen: false))
        XCTAssertTrue(SessionToolbarPolicy.shouldKeepExpanded(sessionReady: true, connectionFailed: true, menuOpen: false))
        XCTAssertTrue(SessionToolbarPolicy.shouldKeepExpanded(sessionReady: true, connectionFailed: false, menuOpen: true))
        XCTAssertFalse(SessionToolbarPolicy.shouldKeepExpanded(sessionReady: true, connectionFailed: false, menuOpen: false))
        XCTAssertFalse(SessionToolbarPolicy.shouldAutoHide(sessionReady: false, connectionFailed: false, menuOpen: false, idleFor: 10))
        XCTAssertTrue(SessionToolbarPolicy.shouldAutoHide(sessionReady: true, connectionFailed: false, menuOpen: false, idleFor: 10))
    }

    @MainActor
    func testConnectToTimeoutCleansUpAndShowsReconnect() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(connectToTimeout: 0.25, setupTimeout: 5) { mock in
            mocks.append(mock)
        }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }

        try await waitUntil(timeout: 2) { session.connectionFailed }
        XCTAssertTrue(session.connectionFailed)
        XCTAssertEqual(session.status, SessionConnectPolicy.timedOutStatus)
        XCTAssertFalse(session.isSessionReady)
        session.disconnect()
    }

    @MainActor
    func testReconnectStartsOneCleanConnectAttempt() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(connectToTimeout: 0.25, setupTimeout: 5) { mock in
            mocks.append(mock)
        }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) { session.connectionFailed }

        session.connect()
        try await waitUntil(timeout: 2) { mocks.count == 2 }
        XCTAssertFalse(session.connectionFailed)
        try await finishHandshake(mocks[1])
        try await waitUntil(timeout: 2) {
            mocks[1].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        let firstAttemptConnects = mocks[0].sent.filter {
            (try? JSONValue.parse($0))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
        }
        let secondAttemptConnects = mocks[1].sent.filter {
            (try? JSONValue.parse($0))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
        }
        XCTAssertEqual(firstAttemptConnects.count, 1)
        XCTAssertEqual(secondAttemptConnects.count, 1)
        session.disconnect()
    }

    @MainActor
    func testSuccessfulConnectToStillCompletesSetup() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(connectToTimeout: 2, setupTimeout: 3) { mock in
            mocks.append(mock)
        }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        mocks[0].enqueue(.text(#"{"plane":0,"payload":{"conv":0,"payload":{"type":1}}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_DEMO"}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))
        try await waitUntil(timeout: 2) { session.isSessionReady }
        XCTAssertTrue(session.isSessionReady)
        XCTAssertFalse(session.connectionFailed)
        XCTAssertEqual(session.status, SessionConnectPolicy.waitingForScreenStatus)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(session.connectionFailed)
        XCTAssertEqual(session.status, SessionConnectPolicy.waitingForScreenStatus)
        session.disconnect()
    }

    @MainActor
    func testBatchedConnectToResponseCompletesHandshake() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(connectToTimeout: 2, setupTimeout: 3) { mock in
            mocks.append(mock)
        }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        mocks[0].enqueue(.text(#"{"plane":1,"payload":{"type":10026010,"messages":[{"plane":0,"payload":{"conv":0,"payload":{"type":1}}}]}}"#))
        try await waitUntil(timeout: 2) { session.status == "Waiting for remote desktop…" }
        XCTAssertFalse(session.connectionFailed)
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_DEMO"}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))
        try await waitUntil(timeout: 2) { session.isSessionReady }
        XCTAssertTrue(session.isSessionReady)
        XCTAssertEqual(session.status, SessionConnectPolicy.waitingForScreenStatus)
        session.disconnect()
    }

    @MainActor
    func testDelayedConnectToReplyStillCompletesAfterTheOldTwentySecondWindow() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(connectToTimeout: 0.8, setupTimeout: 2) { mock in
            mocks.append(mock)
        }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        mocks[0].enqueue(.text(#"{"plane":1,"payload":{"type":10026010,"messages":[{"type":10004000},{"type":10023000}]}}"#))
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(session.connectionFailed)
        mocks[0].enqueue(.text(#"{"plane":0,"payload":{"conv":0,"payload":{"type":1}}}"#))
        mocks[0].enqueue(.text(#"{"plane":1,"payload":{"type":10026010,"messages":[{"type":10013000}]}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_DEMO"}}"#))
        mocks[0].enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))
        try await waitUntil(timeout: 2) { session.isSessionReady }
        XCTAssertTrue(session.isSessionReady)
        XCTAssertFalse(session.connectionFailed)
        XCTAssertEqual(session.status, SessionConnectPolicy.waitingForScreenStatus)
        session.disconnect()
    }

    @MainActor
    func testBatchedRemoteUserAcceptKeepsWaitingPastTheNormalTimeout() async throws {
        var mocks: [MockWebSocketTransport] = []
        let session = makeSession(connectToTimeout: 0.3, setupTimeout: 2) { mock in
            mocks.append(mock)
        }
        session.connect()
        try await finishHandshake(mocks[0])
        try await waitUntil(timeout: 2) {
            mocks[0].sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        mocks[0].enqueue(.text(#"{"plane":1,"payload":{"type":10026010,"messages":[{"type":10025000}]}}"#))
        try await waitUntil(timeout: 1) { session.status == "Waiting for the remote user to accept" }
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertFalse(session.connectionFailed)
        XCTAssertEqual(session.status, "Waiting for the remote user to accept")
        session.disconnect()
    }

    @MainActor
    private func makeSession(
        connectToTimeout: TimeInterval,
        setupTimeout: TimeInterval,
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
            setupTimeout: setupTimeout,
            automaticRetryLimit: 0
        )
    }

    @MainActor
    private func finishHandshake(_ mock: MockWebSocketTransport) async throws {
        try await waitUntil(timeout: 1) { mock.sent.count >= 1 }
        mock.enqueue(.text(#"{"code":1}"#))
        mock.enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Demo","username":"demo","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Condition not met before timeout")
    }
}
