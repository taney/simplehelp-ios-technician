import XCTest
@testable import SimpleHelpTech

final class SessionAutoPolicyTests: XCTestCase {
    func testLatencyBandsChooseRetryWaitsAndReconnectDelays() {
        let low = SessionAutoPolicy.retryPlan(serverLatencyMs: 30, previousConnectMs: 800)
        XCTAssertEqual(low.band, .low)
        XCTAssertEqual(low.connectTimeout, 10)
        XCTAssertEqual(low.reconnectDelay, 0.5)

        let medium = SessionAutoPolicy.retryPlan(serverLatencyMs: 90, previousConnectMs: 900)
        XCTAssertEqual(medium.connectTimeout, 15)
        XCTAssertEqual(medium.reconnectDelay, 1)

        let high = SessionAutoPolicy.retryPlan(serverLatencyMs: 220, previousConnectMs: 900)
        XCTAssertEqual(high.connectTimeout, 25)
        XCTAssertEqual(high.reconnectDelay, 2)
    }

    func testSlowMachineHistoryKeepsTheWaitLongerThanTheLatencyBand() {
        let plan = SessionAutoPolicy.retryPlan(serverLatencyMs: 30, previousConnectMs: 20_030)
        XCTAssertEqual(plan.band, .low)
        XCTAssertGreaterThan(plan.connectTimeout, 20)
        XCTAssertLessThanOrEqual(plan.connectTimeout, 60)
    }

    func testUnknownMachineKeepsTheSlowMachineFloor() {
        let plan = SessionAutoPolicy.retryPlan(serverLatencyMs: 20, previousConnectMs: nil)
        XCTAssertEqual(plan.connectTimeout, 60)
    }

    func testAutoRetryStopsForApprovalLicenseAndUserCancel() {
        XCTAssertTrue(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: false, waitingForRemoteAccept: false, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 2, limit: 2, userEnded: false, waitingForRemoteAccept: false, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: true, waitingForRemoteAccept: false, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: false, waitingForRemoteAccept: true, licenseOrPermissionFailure: false))
        XCTAssertFalse(SessionAutoPolicy.shouldAutoRetry(automaticRetriesUsed: 0, limit: 2, userEnded: false, waitingForRemoteAccept: false, licenseOrPermissionFailure: true))
    }

    func testInconclusiveSamplesKeepTheCurrentMode() {
        XCTAssertNil(SessionAutoPolicy.recommendedQuality(
            serverLatencyMs: nil,
            downloadBytesPerSecond: nil,
            frameGapMs: nil,
            drawMs: nil,
            inputResponseMs: nil
        ))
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
        XCTAssertEqual(first.pendingCount, 1)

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

    func testUpgradeNeedsMoreConfirmationsThanDowngrade() {
        var pending: SessionQuality?
        var count = 0
        var current = SessionQuality.lowBandwidth
        for _ in 0..<2 {
            let decision = SessionAutoPolicy.nextQuality(
                current: current,
                recommended: .crisp,
                pending: pending,
                pendingCount: count,
                secondsSinceLastSwitch: 30
            )
            XCTAssertFalse(decision.switched)
            pending = decision.pending
            count = decision.pendingCount
            current = decision.quality
        }
        let third = SessionAutoPolicy.nextQuality(
            current: current,
            recommended: .crisp,
            pending: pending,
            pendingCount: count,
            secondsSinceLastSwitch: 30
        )
        XCTAssertTrue(third.switched)
        XCTAssertEqual(third.quality, .balanced)
    }

    func testAutomaticChecksPauseWhenBackgroundedOrConstrained() {
        XCTAssertTrue(SessionAutoPolicy.shouldPauseAutomaticChecks(backgrounded: true, disconnected: false, lowPowerMode: false, thermalSeriousOrWorse: false))
        XCTAssertTrue(SessionAutoPolicy.shouldPauseAutomaticChecks(backgrounded: false, disconnected: false, lowPowerMode: true, thermalSeriousOrWorse: false))
        XCTAssertFalse(SessionAutoPolicy.shouldPauseAutomaticChecks(backgrounded: false, disconnected: false, lowPowerMode: false, thermalSeriousOrWorse: false))
    }

    func testPassiveCountersEvaluateFarLessOftenThanPackets() {
        var counters = SessionLinkCounters()
        for _ in 0..<1_000 {
            counters.notePacket(bytes: 1_200)
            counters.noteFrame(gapMs: 16, drawMs: 4, inputResponseMs: 40)
        }
        XCTAssertEqual(counters.packetsNoted, 1_000)
        XCTAssertEqual(counters.evaluations, 0)

        let started = Date()
        var evaluations = 0
        var last = Date.distantPast
        for _ in 0..<1_000 {
            let now = Date()
            if now.timeIntervalSince(last) >= SessionAutoPolicy.evaluationInterval {
                evaluations += 1
                last = now
            }
        }
        XCTAssertLessThan(evaluations, 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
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
        XCTAssertEqual(SessionQuality.auto.compression, SessionQuality.balanced.compression)
        XCTAssertEqual(SessionQuality.lowBandwidth.compression, 40)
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
}
