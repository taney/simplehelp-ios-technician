import XCTest
@testable import SimpleHelpTech

final class SessionRecoveryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

    func testWebSocketMaximumMessageSizeIsAtLeast64MB() {
        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: URL(string: "wss://127.0.0.1/simplehelp-test")!)
        URLSessionWebSocketTransport.configure(task)
        XCTAssertGreaterThanOrEqual(task.maximumMessageSize, 64 * 1024 * 1024)
        XCTAssertEqual(WebSocketMessageLimit.bytes, 64 * 1024 * 1024)
        task.cancel()
        session.invalidateAndCancel()
    }

    @MainActor
    func testUnexpectedSocketCompletionMarksSessionDisconnected() async throws {
        let model = AppModel()
        let mock = MockWebSocketTransport()
        let session = SessionClient(
            launch: SessionLaunch(targetID: "SG_AWS0524", title: "AWS0524", viewOnly: false),
            settings: model.settings,
            auth: model.authClient,
            urlSession: model.urlSession,
            transportFactory: { _ in mock }
        )
        session.connect()
        XCTAssertFalse(session.connectionFailed)
        mock.onComplete?(NSError(
            domain: NSPOSIXErrorDomain,
            code: 40,
            userInfo: [NSLocalizedDescriptionKey: "Message too long"]
        ))
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline, session.status != "Disconnected. Tap Reconnect." {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(session.connectionFailed)
        XCTAssertEqual(session.status, "Disconnected. Tap Reconnect.")
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(session.status, "Disconnected. Tap Reconnect.")
        session.selectMonitor(.display(0))
        XCTAssertTrue(session.connectionFailed)
        session.disconnect()
    }

    @MainActor
    func testNewSessionStartsWithViewOnlyOff() {
        let suite = "simplehelp.viewonly.start.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(ViewOnlySettings.isEnabledByDefault(in: defaults))
        XCTAssertFalse(ViewOnlySettings.initialViewOnly(requested: nil, defaults: defaults))

        let model = AppModel()
        let session = SessionClient(
            launch: SessionLaunch(targetID: "SG_ADVISENT", title: "Advisent Tax 5", viewOnly: false),
            settings: model.settings,
            auth: model.authClient,
            urlSession: model.urlSession,
            transportFactory: { _ in MockWebSocketTransport() }
        )
        XCTAssertFalse(session.isViewOnly)
        session.setViewOnly(true)
        XCTAssertTrue(session.isViewOnly)
        session.applyLaunchViewOnly(false)
        XCTAssertFalse(session.isViewOnly)
        defaults.removePersistentDomain(forName: suite)
    }
}
