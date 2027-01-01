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
    static let initialEvaluationInterval: TimeInterval = 5
    static let constrainedEvaluationInterval: TimeInterval = 24
    static let minimumSwitchInterval: TimeInterval = 20
    static let downgradeConfirmations = 2
    static let upgradeConfirmations = 3
    static let maximumConnectTimeout: TimeInterval = 60
    static let pingTimeout: TimeInterval = 0.35
    static let neutralLatencyMs = 100
    static let historySafetyMargin: TimeInterval = 15
    static let slowMachineFloor: TimeInterval = 60
    static let slowMachineConnectMs = 10_000

    static func retryPlan(
        serverLatencyMs: Int?,
        previousConnectMs: Int?,
        attempt: Int
    ) -> SessionRetryPlan {
        let measured = serverLatencyMs ?? neutralLatencyMs
        let band = SessionLatencyBand.band(for: serverLatencyMs == nil ? neutralLatencyMs : measured)
        let baseTimeout: TimeInterval
        let delay: TimeInterval
        switch band {
        case .low:
            baseTimeout = 10
            delay = 0.5
        case .medium, .unknown:
            baseTimeout = 15
            delay = 1
        case .high:
            baseTimeout = 25
            delay = 2
        }

        let stepped = min(maximumConnectTimeout, baseTimeout + Double(max(attempt, 0)) * 20)
        var timeout = attempt <= 0 ? baseTimeout : stepped
        if let previousConnectMs, previousConnectMs > 0 {
            let historyTimeout = Double(previousConnectMs) / 1000 + historySafetyMargin
            timeout = max(timeout, historyTimeout)
            if previousConnectMs >= slowMachineConnectMs {
                timeout = max(timeout, slowMachineFloor)
            }
        }
        return SessionRetryPlan(
            connectTimeout: min(maximumConnectTimeout, timeout),
            reconnectDelay: delay,
            band: band
        )
    }

    /// One ping can choose Crisp or Balanced. A machine with a recent slow connect starts Low-Bandwidth.
    static func initialQuality(serverLatencyMs: Int?, previousConnectMs: Int? = nil) -> SessionQuality {
        if let previousConnectMs, previousConnectMs >= slowMachineConnectMs {
            return .lowBandwidth
        }
        switch SessionLatencyBand.band(for: serverLatencyMs ?? neutralLatencyMs) {
        case .low: return .crisp
        case .medium, .unknown, .high: return .balanced
        }
    }

    static func recommendedQuality(
        current: SessionQuality,
        drawMs: Double?,
        inputResponseMs: Int?,
        backlog: Bool,
        conservePower: Bool
    ) -> SessionQuality? {
        if conservePower, current != .lowBandwidth {
            return current == .crisp ? .balanced : .lowBandwidth
        }
        let slowInput = (inputResponseMs ?? 0) > 350
        let delayedInput = (inputResponseMs ?? 0) > 160
        let slowDraw = (drawMs ?? 0) > 40
        let delayedDraw = (drawMs ?? 0) > 18
        if slowInput || slowDraw || backlog {
            return .lowBandwidth
        }
        if delayedInput || delayedDraw {
            return .balanced
        }
        if inputResponseMs != nil || drawMs != nil {
            return .crisp
        }
        return nil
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

    static func shouldPauseAutomaticChecks(backgrounded: Bool, disconnected: Bool) -> Bool {
        backgrounded || disconnected
    }

    static func evaluationInterval(lowPowerMode: Bool, thermalSeriousOrWorse: Bool, initialSample: Bool = false) -> TimeInterval {
        if initialSample, !lowPowerMode, !thermalSeriousOrWorse {
            return initialEvaluationInterval
        }
        return (lowPowerMode || thermalSeriousOrWorse) ? constrainedEvaluationInterval : evaluationInterval
    }

    static func shouldCollectLinkSamples(autoMode: Bool, paused: Bool, sessionReady: Bool) -> Bool {
        autoMode && !paused && sessionReady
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
    static let defaultsKey = "session.connectHistoryRecent"
    static let recentLimit = 8
    static let recentWindow: TimeInterval = 30 * 24 * 60 * 60

    static func previousConnectMs(
        for machineID: String,
        now: Date = Date(),
        defaults: UserDefaults = .standard,
        keychain: KeychainStore? = nil
    ) -> Int? {
        let samples = recentSamples(for: machineID, now: now, defaults: defaults, keychain: keychain)
        return percentile90(samples.map(\.ms))
    }

    static func percentile90(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let index = min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * 0.9)) - 1))
        return sorted[index]
    }

    @discardableResult
    static func record(
        machineID: String,
        connectMs: Int,
        now: Date = Date(),
        defaults: UserDefaults = .standard,
        keychain: KeychainStore? = nil
    ) -> Bool {
        guard connectMs > 0 else { return false }
        var stored = load(defaults, keychain: keychain)
        var samples = recentSamples(for: machineID, now: now, defaults: defaults, keychain: keychain)
        if samples.last?.ms == connectMs {
            return false
        }
        samples.append(Sample(ms: connectMs, at: now.timeIntervalSince1970))
        if samples.count > recentLimit {
            samples.removeFirst(samples.count - recentLimit)
        }
        stored[machineID] = samples.map { ["ms": $0.ms, "at": Int($0.at)] }
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: defaultsKey)
            if let json = String(data: data, encoding: .utf8) {
                keychain?.saveConnectHistory(json)
            }
        }
        return true
    }

    private struct Sample {
        var ms: Int
        var at: TimeInterval
    }

    private static func load(_ defaults: UserDefaults, keychain: KeychainStore?) -> [String: [[String: Int]]] {
        if let json = keychain?.readConnectHistory(),
           let data = json.data(using: .utf8),
           let stored = try? JSONDecoder().decode([String: [[String: Int]]].self, from: data) {
            return stored
        }
        guard let data = defaults.data(forKey: defaultsKey),
              let stored = try? JSONDecoder().decode([String: [[String: Int]]].self, from: data) else {
            return [:]
        }
        if let json = String(data: data, encoding: .utf8) {
            keychain?.saveConnectHistory(json)
        }
        return stored
    }

    private static func recentSamples(
        for machineID: String,
        now: Date,
        defaults: UserDefaults,
        keychain: KeychainStore?
    ) -> [Sample] {
        let raw = load(defaults, keychain: keychain)[machineID] ?? []
        let cutoff = now.timeIntervalSince1970 - recentWindow
        return raw.compactMap { item in
            guard let ms = item["ms"], let at = item["at"], TimeInterval(at) >= cutoff else { return nil }
            return Sample(ms: ms, at: TimeInterval(at))
        }
    }
}

struct SessionLinkCounters: Equatable {
    var frames = 0
    var drawMilliseconds = 0.0
    var inputResponseMs = 0
    var pendingFrames = 0
    var evaluations = 0
    var packetsNoted = 0

    mutating func notePacket(bytes: Int) {
        packetsNoted += 1
        _ = bytes
    }

    mutating func noteFrame(drawMs: Double, inputResponseMs: Int?) {
        frames += 1
        drawMilliseconds += max(drawMs, 0)
        if let inputResponseMs, inputResponseMs > 0 {
            self.inputResponseMs = inputResponseMs
        }
    }

    mutating func noteBacklog() {
        pendingFrames += 1
    }

    func averageDrawMs() -> Double? {
        guard frames > 0 else { return nil }
        return drawMilliseconds / Double(frames)
    }

    var hasBacklog: Bool { pendingFrames >= 3 }

    mutating func resetWindow() {
        frames = 0
        drawMilliseconds = 0
        inputResponseMs = 0
        pendingFrames = 0
    }
}
