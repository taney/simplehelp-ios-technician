import XCTest
@testable import SimpleHelpTech

final class SessionAutoPolicyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

    func testFirstAttemptUsesLatencyBandsWithoutMachineHistory() {
        let low = SessionAutoPolicy.retryPlan(serverLatencyMs: 30, previousConnectMs: nil, attempt: 0)
        XCTAssertEqual(low.connectTimeout, 10)
        XCTAssertEqual(low.reconnectDelay, 0.5)

        let medium = SessionAutoPolicy.retryPlan(serverLatencyMs: 90, previousConnectMs: nil, attempt: 0)
        XCTAssertEqual(medium.connectTimeout, 15)
        XCTAssertEqual(medium.reconnectDelay, 1)

        let high = SessionAutoPolicy.retryPlan(serverLatencyMs: 220, previousConnectMs: nil, attempt: 0)
        XCTAssertEqual(high.connectTimeout, 25)
        XCTAssertEqual(high.reconnectDelay, 2)
    }

    func testFirstAttemptUsesSlowMachineHistoryInsteadOfAFastPing() {
        let plan = SessionAutoPolicy.retryPlan(serverLatencyMs: 58, previousConnectMs: 20_000, attempt: 0)
        XCTAssertEqual(plan.connectTimeout, 60)
        XCTAssertEqual(plan.reconnectDelay, 1)
    }

    func testAttemptZeroUsesHistoryP90PlusMarginWhenPingIsMedium() {
        XCTAssertEqual(MachineConnectHistory.percentile90([11_194, 24_100]), 24_100)
        let history = MachineConnectHistory.percentile90([24_100])
        let plan = SessionAutoPolicy.retryPlan(serverLatencyMs: 127, previousConnectMs: history, attempt: 0)
        XCTAssertEqual(plan.band, .medium)
        XCTAssertEqual(plan.connectTimeout, 60)
        let pingOnly = SessionAutoPolicy.retryPlan(serverLatencyMs: 127, previousConnectMs: nil, attempt: 0)
        XCTAssertEqual(pingOnly.connectTimeout, 15)
    }

    func testOneHighPingStartsBalancedInsteadOfLowBandwidth() {
        XCTAssertEqual(SessionAutoPolicy.initialQuality(serverLatencyMs: 158), .balanced)
        XCTAssertEqual(SessionAutoPolicy.initialQuality(serverLatencyMs: 220), .balanced)
        XCTAssertEqual(SessionAutoPolicy.initialQuality(serverLatencyMs: 30), .crisp)
    }

    func testMissingPingUsesNeutralFallbackInsteadOfAPoorConnection() {
        let plan = SessionAutoPolicy.retryPlan(serverLatencyMs: nil, previousConnectMs: nil, attempt: 0)
        XCTAssertEqual(plan.band, .medium)
        XCTAssertEqual(plan.connectTimeout, 15)
        XCTAssertEqual(SessionAutoPolicy.initialQuality(serverLatencyMs: nil), .balanced)
    }

    func testSlowMachineHistoryStartsLowBandwidthThenCanStepUp() {
        XCTAssertEqual(SessionAutoPolicy.initialQuality(serverLatencyMs: 128, previousConnectMs: 34_793), .lowBandwidth)
        XCTAssertEqual(SessionAutoPolicy.initialQuality(serverLatencyMs: 30, previousConnectMs: 1_500), .crisp)
        XCTAssertEqual(SessionAutoPolicy.evaluationInterval(lowPowerMode: false, thermalSeriousOrWorse: false, initialSample: true), 5)
        XCTAssertEqual(
            SessionConnectPolicy.waitingForMachineStatus(title: "AES1", elapsedSeconds: 12),
            "Waiting for AES1 to accept… 12s"
        )
    }

    func testLaterRetriesGetMoreTimeUpToSixtySeconds() {
        let firstRetry = SessionAutoPolicy.retryPlan(serverLatencyMs: 30, previousConnectMs: nil, attempt: 1)
        let secondRetry = SessionAutoPolicy.retryPlan(serverLatencyMs: 30, previousConnectMs: nil, attempt: 2)
        XCTAssertEqual(firstRetry.connectTimeout, 30)
        XCTAssertEqual(secondRetry.connectTimeout, 50)
        let capped = SessionAutoPolicy.retryPlan(serverLatencyMs: 220, previousConnectMs: 58_000, attempt: 2)
        XCTAssertEqual(capped.connectTimeout, 60)
    }

    func testRecentHistoryCanExtendARetryWithoutUsingAnOldMaximumForever() {
        let suite = "simplehelp.history.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let now = Date()
        XCTAssertTrue(MachineConnectHistory.record(machineID: "SG_DEMO", connectMs: 20_000, now: now.addingTimeInterval(-31 * 24 * 60 * 60), defaults: defaults))
        XCTAssertNil(MachineConnectHistory.previousConnectMs(for: "SG_DEMO", now: now, defaults: defaults))
        XCTAssertTrue(MachineConnectHistory.record(machineID: "SG_DEMO", connectMs: 4_000, now: now, defaults: defaults))
        XCTAssertFalse(MachineConnectHistory.record(machineID: "SG_DEMO", connectMs: 4_000, now: now, defaults: defaults))
        XCTAssertEqual(MachineConnectHistory.previousConnectMs(for: "SG_DEMO", now: now, defaults: defaults), 4_000)
        let retry = SessionAutoPolicy.retryPlan(serverLatencyMs: 30, previousConnectMs: 20_000, attempt: 1)
        XCTAssertGreaterThanOrEqual(retry.connectTimeout, 22)
        defaults.removePersistentDomain(forName: suite)
    }

    func testAutoRetryStopsForApprovalLicenseAndUserCancel() {
        XCTAssertTrue(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: false, waitingForRemoteAccept: false, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 2, limit: 2, userEnded: false, waitingForRemoteAccept: false, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: true, waitingForRemoteAccept: false, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: false, waitingForRemoteAccept: true, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: false, waitingForRemoteAccept: false, licenseOrPermissionFailure: true))
    }

    func testIdleTrafficAndFrameGapsDoNotDowngradeQuality() {
        XCTAssertEqual(
            SessionAutoPolicy.recommendedQuality(
                current: .crisp,
                drawMs: 4,
                inputResponseMs: nil,
                backlog: false,
                conservePower: false
            ),
            .crisp
        )
        XCTAssertNil(
            SessionAutoPolicy.recommendedQuality(
                current: .balanced,
                drawMs: nil,
                inputResponseMs: nil,
                backlog: false,
                conservePower: false
            )
        )
    }

    func testCongestionDowngradesAndAGoodSampleCanRecover() {
        XCTAssertEqual(
            SessionAutoPolicy.recommendedQuality(
                current: .crisp,
                drawMs: 48,
                inputResponseMs: 420,
                backlog: true,
                conservePower: false
            ),
            .lowBandwidth
        )
        XCTAssertEqual(
            SessionAutoPolicy.recommendedQuality(
                current: .lowBandwidth,
                drawMs: 5,
                inputResponseMs: 40,
                backlog: false,
                conservePower: false
            ),
            .crisp
        )
    }

    func testEvaluationWindowClearsStaleInputResponse() {
        var counters = SessionLinkCounters()
        counters.noteFrame(drawMs: 6, inputResponseMs: 480)
        XCTAssertEqual(counters.inputResponseMs, 480)
        counters.resetWindow()
        XCTAssertEqual(counters.inputResponseMs, 0)
        XCTAssertNil(counters.averageDrawMs())
    }

    func testInconclusiveSamplesKeepTheCurrentMode() {
        let decision = SessionAutoPolicy.nextQuality(
            current: .balanced,
            recommended: nil,
            pending: nil,
            pendingCount: 0,
            secondsSinceLastSwitch: 60
        )
        XCTAssertEqual(decision.quality, .balanced)
        XCTAssertFalse(decision.switched)
    }

    func testModeChangesStepGraduallyAndNeedConfirmation() {
        let first = SessionAutoPolicy.nextQuality(
            current: .crisp,
            recommended: .lowBandwidth,
            pending: nil,
            pendingCount: 0,
            secondsSinceLastSwitch: 30
        )
        XCTAssertFalse(first.switched)
        let second = SessionAutoPolicy.nextQuality(
            current: .crisp,
            recommended: .lowBandwidth,
            pending: first.pending,
            pendingCount: first.pendingCount,
            secondsSinceLastSwitch: 30
        )
        XCTAssertTrue(second.switched)
        XCTAssertEqual(second.quality, .balanced)
    }

    func testLowPowerReducesCheckFrequencyWithoutPausingDowngrades() {
        XCTAssertFalse(SessionAutoPolicy.shouldPauseAutomaticChecks(backgrounded: false, disconnected: false))
        XCTAssertTrue(SessionAutoPolicy.shouldPauseAutomaticChecks(backgrounded: true, disconnected: false))
        XCTAssertEqual(SessionAutoPolicy.evaluationInterval(lowPowerMode: false, thermalSeriousOrWorse: false), 8)
        XCTAssertEqual(SessionAutoPolicy.evaluationInterval(lowPowerMode: true, thermalSeriousOrWorse: false), 24)
        XCTAssertEqual(
            SessionAutoPolicy.recommendedQuality(
                current: .crisp,
                drawMs: 4,
                inputResponseMs: 30,
                backlog: false,
                conservePower: true
            ),
            .balanced
        )
    }

    func testManualModeAndPausedSessionsDoNotCollectLinkSamples() {
        XCTAssertFalse(SessionAutoPolicy.shouldCollectLinkSamples(autoMode: false, paused: false, sessionReady: true))
        XCTAssertFalse(SessionAutoPolicy.shouldCollectLinkSamples(autoMode: true, paused: true, sessionReady: true))
        XCTAssertTrue(SessionAutoPolicy.shouldCollectLinkSamples(autoMode: true, paused: false, sessionReady: true))
    }

    func testPassiveCountersEvaluateFarLessOftenThanPackets() {
        var counters = SessionLinkCounters()
        for _ in 0..<1_000 {
            counters.notePacket(bytes: 1_200)
            counters.noteFrame(drawMs: 4, inputResponseMs: 40)
        }
        XCTAssertEqual(counters.packetsNoted, 1_000)
        XCTAssertEqual(counters.evaluations, 0)
    }

    func testGrabAreaStaysAtTheRemoteDisplaySizeForEveryQuality() {
        let display = RemoteDisplay(
            index: 0,
            logicalBounds: DisplayBounds(x: 0, y: 0, width: 1920, height: 1080),
            physicalWidth: 1920,
            physicalHeight: 1080
        )
        for quality in [SessionQuality.crisp, .balanced, .lowBandwidth, .auto] {
            let grab = DisplayGeometry.grabPayload(for: display, quality: quality)
            let area = grab["grabArea"] as? [String: Int]
            XCTAssertEqual(area?["width"], 1920)
            XCTAssertEqual(area?["height"], 1080)
        }
    }

    func testSavedManualQualitySurvivesReloadAfterAutoMigration() {
        let suite = "simplehelp.auto.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(SessionQuality.load(from: defaults), .auto)
        SessionQuality.balanced.save(to: defaults)
        XCTAssertEqual(SessionQuality.load(from: defaults), .balanced)
        defaults.removePersistentDomain(forName: suite)
    }

    @MainActor
    func testEndingSessionCancelsAPendingRetry() async throws {
        var mocks: [MockWebSocketTransport] = []
        let model = AppModel()
        let session = SessionClient(
            launch: SessionLaunch(targetID: "SG_DEMO", title: "Demo Server", viewOnly: false),
            settings: model.settings,
            auth: model.authClient,
            urlSession: model.urlSession,
            transportFactory: { _ in
                let mock = MockWebSocketTransport()
                mocks.append(mock)
                return mock
            },
            connectToTimeout: 0.2,
            setupTimeout: 2,
            automaticRetryLimit: 2
        )
        session.connect()
        try await waitUntil(timeout: 1) { mocks.first?.sent.count ?? 0 >= 1 }
        mocks[0].enqueue(.text(#"{"code":1}"#))
        mocks[0].enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Demo","username":"demo","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
        try await waitUntil(timeout: 2) { session.status == "Retrying connection…" }
        session.closeByUser()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(mocks.count, 1)
        XCTAssertTrue(session.isTerminated)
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
