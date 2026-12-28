import Foundation

enum SessionLatencyBand: String, Equatable {
    case low
    case medium
    case high
    case unknown

    static func band(for latencyMs: Int?) -> SessionLatencyBand {
        guard let latencyMs, latencyMs > 0 else { return .unknown }
        if latencyMs < 50 { return .low }
        if latencyMs <= 150 { return .medium }
        return .high
    }
}

struct SessionRetryPlan: Equatable {
    var connectTimeout: TimeInterval
    var reconnectDelay: TimeInterval
    var band: SessionLatencyBand
}

enum SessionAutoPolicy {
    static let automaticRetryLimit = 2
    static let evaluationInterval: TimeInterval = 8
    static let minimumSwitchInterval: TimeInterval = 20
    static let downgradeConfirmations = 2
    static let upgradeConfirmations = 3
    static let slowMachineFloor: TimeInterval = 60

    static func retryPlan(serverLatencyMs: Int?, previousConnectMs: Int?) -> SessionRetryPlan {
        let band = SessionLatencyBand.band(for: serverLatencyMs)
        let baseTimeout: TimeInterval
        let delay: TimeInterval
        switch band {
        case .low:
            baseTimeout = 10
            delay = 0.5
        case .medium:
            baseTimeout = 15
            delay = 1
        case .high:
            baseTimeout = 25
            delay = 2
        case .unknown:
            baseTimeout = slowMachineFloor
            delay = 1
        }

        let historyTimeout: TimeInterval
        if let previousConnectMs, previousConnectMs > 0 {
            historyTimeout = min(slowMachineFloor, max(baseTimeout, Double(previousConnectMs) / 1000 * 1.5 + 2))
        } else {
            // No machine history yet. A fast server reply does not mean the remote machine is fast.
            historyTimeout = slowMachineFloor
        }
        return SessionRetryPlan(
            connectTimeout: max(baseTimeout, historyTimeout),
            reconnectDelay: delay,
            band: band
        )
    }

    static func initialQuality(serverLatencyMs: Int?) -> SessionQuality {
        switch SessionLatencyBand.band(for: serverLatencyMs) {
        case .low: return .crisp
        case .medium, .unknown: return .balanced
        case .high: return .lowBandwidth
        }
    }

    static func recommendedQuality(
        serverLatencyMs: Int?,
        downloadBytesPerSecond: Double?,
        frameGapMs: Int?,
        drawMs: Double?,
        inputResponseMs: Int?
    ) -> SessionQuality? {
        var votes: [SessionQuality] = []
        if let serverLatencyMs, serverLatencyMs > 0 {
            votes.append(initialQuality(serverLatencyMs: serverLatencyMs))
        }
        if let downloadBytesPerSecond {
            if downloadBytesPerSecond < 80_000 {
                votes.append(.lowBandwidth)
            } else if downloadBytesPerSecond < 250_000 {
                votes.append(.balanced)
            } else {
                votes.append(.crisp)
            }
        }
        if let frameGapMs, frameGapMs > 0 {
            if frameGapMs > 400 {
                votes.append(.lowBandwidth)
            } else if frameGapMs > 180 {
                votes.append(.balanced)
            } else {
                votes.append(.crisp)
            }
        }
        if let drawMs {
            if drawMs > 40 {
                votes.append(.lowBandwidth)
            } else if drawMs > 18 {
                votes.append(.balanced)
            }
        }
        if let inputResponseMs, inputResponseMs > 0 {
            if inputResponseMs > 350 {
                votes.append(.lowBandwidth)
            } else if inputResponseMs > 160 {
                votes.append(.balanced)
            }
        }
        guard votes.count >= 2 else { return nil }
        let low = votes.filter { $0 == .lowBandwidth }.count
        let balanced = votes.filter { $0 == .balanced }.count
        if low >= 2 || (low >= 1 && balanced >= 1 && votes.count >= 3) {
            return .lowBandwidth
        }
        if balanced >= 2 || low >= 1 {
            return .balanced
        }
        return .crisp
    }

    static func nextQuality(
        current: SessionQuality,
        recommended: SessionQuality?,
        pending: SessionQuality?,
        pendingCount: Int,
        secondsSinceLastSwitch: TimeInterval
    ) -> (quality: SessionQuality, pending: SessionQuality?, pendingCount: Int, switched: Bool) {
        guard let recommended, recommended != current else {
            return (current, nil, 0, false)
        }
        guard secondsSinceLastSwitch >= minimumSwitchInterval else {
            return (current, recommended, pending == recommended ? pendingCount + 1 : 1, false)
        }
        let count = pending == recommended ? pendingCount + 1 : 1
        let needed = rank(recommended) < rank(current) ? downgradeConfirmations : upgradeConfirmations
        guard count >= needed else {
            return (current, recommended, count, false)
        }
        let stepped = step(from: current, toward: recommended)
        return (stepped, nil, 0, stepped != current)
    }

    static func shouldAutoRetry(
        automaticRetriesUsed: Int,
        limit: Int,
        userEnded: Bool,
        waitingForRemoteAccept: Bool,
        licenseOrPermissionFailure: Bool
    ) -> Bool {
        guard !userEnded, !waitingForRemoteAccept, !licenseOrPermissionFailure else { return false }
        return automaticRetriesUsed < limit
    }

    static func shouldPauseAutomaticChecks(
        backgrounded: Bool,
        disconnected: Bool,
        lowPowerMode: Bool,
        thermalSeriousOrWorse: Bool
    ) -> Bool {
        backgrounded || disconnected || lowPowerMode || thermalSeriousOrWorse
    }

    private static func rank(_ quality: SessionQuality) -> Int {
        switch quality {
        case .lowBandwidth: return 0
        case .balanced: return 1
        case .crisp, .auto: return 2
        }
    }

    private static func step(from current: SessionQuality, toward recommended: SessionQuality) -> SessionQuality {
        let currentRank = rank(current)
        let targetRank = rank(recommended)
        if targetRank < currentRank {
            return currentRank == 2 ? .balanced : .lowBandwidth
        }
        if targetRank > currentRank {
            return currentRank == 0 ? .balanced : .crisp
        }
        return current
    }
}

enum MachineConnectHistory {
    static let defaultsKey = "session.connectHistoryMs"

    static func previousConnectMs(for machineID: String, defaults: UserDefaults = .standard) -> Int? {
        let stored = defaults.dictionary(forKey: defaultsKey) as? [String: Int]
        return stored?[machineID]
    }

    static func record(machineID: String, connectMs: Int, defaults: UserDefaults = .standard) {
        guard connectMs > 0 else { return }
        var stored = defaults.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:]
        let previous = stored[machineID] ?? 0
        stored[machineID] = max(previous, connectMs)
        defaults.set(stored, forKey: defaultsKey)
    }
}

struct SessionLinkCounters: Equatable {
    var bytesIn = 0
    var frames = 0
    var maxFrameGapMs = 0
    var drawMilliseconds = 0.0
    var inputResponseMs = 0
    var windowStartedAt = Date()
    var evaluations = 0
    var packetsNoted = 0

    mutating func notePacket(bytes: Int) {
        packetsNoted += 1
        bytesIn += max(bytes, 0)
    }

    mutating func noteFrame(gapMs: Int, drawMs: Double, inputResponseMs: Int?) {
        frames += 1
        maxFrameGapMs = max(maxFrameGapMs, gapMs)
        drawMilliseconds += max(drawMs, 0)
        if let inputResponseMs, inputResponseMs > 0 {
            self.inputResponseMs = inputResponseMs
        }
    }

    func downloadBytesPerSecond(now: Date = Date()) -> Double? {
        let elapsed = now.timeIntervalSince(windowStartedAt)
        guard elapsed >= 1, bytesIn > 0 else { return nil }
        return Double(bytesIn) / elapsed
    }

    func averageDrawMs() -> Double? {
        guard frames > 0 else { return nil }
        return drawMilliseconds / Double(frames)
    }

    mutating func resetWindow(now: Date = Date()) {
        bytesIn = 0
        frames = 0
        maxFrameGapMs = 0
        drawMilliseconds = 0
        windowStartedAt = now
    }
}
