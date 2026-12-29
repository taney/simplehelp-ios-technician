import Foundation

enum SessionQuality: String, CaseIterable, Identifiable {
    case auto
    case crisp
    case balanced
    case lowBandwidth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .crisp: return "Crisp"
        case .balanced: return "Balanced"
        case .lowBandwidth: return "Low-Bandwidth"
        }
    }

    var shortTitle: String {
        switch self {
        case .auto: return "Auto"
        case .crisp: return "Crisp"
        case .balanced: return "Balanced"
        case .lowBandwidth: return "Low BW"
        }
    }

    var isManual: Bool { self != .auto }

    /// SCREEN_GRAB `enc`. WebTech uses ENC_RGB = 3.
    var encoding: Int { 3 }

    /// SCREEN_GRAB `fil`. FIL_LARGE = 53 uses 128 px chunks. FIL_SMALL = 52 is the tighter fallback.
    var filter: Int {
        grabQuality == .lowBandwidth ? 52 : 53
    }

    /// SCREEN_GRAB `comp`. WebTech sends COMP_NONE = 100. Lower values ask the server for stronger compression.
    var compression: Int {
        switch grabQuality {
        case .crisp, .auto: return 100
        case .balanced: return 70
        case .lowBandwidth: return 40
        }
    }

    var colorDepth: Int {
        grabQuality == .lowBandwidth ? 64 : 256
    }

    /// SCREEN_GRAB `suggested_delay` in milliseconds. Higher values request fewer updates.
    var suggestedDelay: Int {
        switch grabQuality {
        case .crisp, .auto: return 0
        case .balanced: return 40
        case .lowBandwidth: return 120
        }
    }

    /// Client-side publish throttle used when the server ignores grab quality fields.
    var clientPublishInterval: TimeInterval {
        switch grabQuality {
        case .crisp, .auto: return 0
        case .balanced: return 1.0 / 20.0
        case .lowBandwidth: return 1.0 / 8.0
        }
    }

    /// Auto itself is not a grab preset. Until Auto picks a mode, use Balanced rather than claiming Crisp.
    var grabQuality: SessionQuality {
        self == .auto ? .balanced : self
    }

    static let defaultsKey = "session.quality"
    static let migrationKey = "session.quality.autoDefaultApplied"
    static let `default`: SessionQuality = .auto

    static func load(from defaults: UserDefaults = .standard) -> SessionQuality {
        if !defaults.bool(forKey: migrationKey) {
            defaults.set(true, forKey: migrationKey)
            let saved = defaults.string(forKey: defaultsKey)
            if saved == nil || saved == SessionQuality.crisp.rawValue {
                SessionQuality.auto.save(to: defaults)
                return .auto
            }
        }
        return SessionQuality(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .default
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

struct SessionPerformance: Equatable {
    var framesPerSecond: Double = 0
    var latencyMs: Int = 0
    /// True before the first measured frame, and after a quiet gap with no input.
    /// Updated only when a frame arrives, so the pill needs no extra timer.
    var frameRateIdle = true
    private var frameTimes: [Date] = []
    private var lastInputAt: Date?
    private var lastFrameAt: Date?
    private var lastInputForActivity: Date?

    var pillTitle: String {
        SessionHUDLayout.telemetryText(latencyMs: latencyMs, framesPerSecond: framesPerSecond)
    }

    mutating func noteInput(at date: Date = Date()) {
        lastInputAt = date
        lastInputForActivity = date
    }

    mutating func noteFrame(at date: Date = Date()) {
        let previousFrameAt = lastFrameAt
        frameTimes.append(date)
        frameTimes.removeAll { date.timeIntervalSince($0) > 1.0 }
        framesPerSecond = Double(frameTimes.count)
        if let lastInputAt {
            latencyMs = max(Int(date.timeIntervalSince(lastInputAt) * 1000), 1)
            self.lastInputAt = nil
        }
        let inputSincePreviousFrame: Bool
        if let previousFrameAt, let lastInputForActivity {
            inputSincePreviousFrame = lastInputForActivity > previousFrameAt && lastInputForActivity <= date
        } else {
            inputSincePreviousFrame = lastInputForActivity != nil && previousFrameAt == nil
        }
        if let previousFrameAt {
            let gap = date.timeIntervalSince(previousFrameAt)
            frameRateIdle = gap > 1.0 && !inputSincePreviousFrame
        } else {
            frameRateIdle = !inputSincePreviousFrame
        }
        lastFrameAt = date
    }
}

enum TechnicianRemoteControl: String {
    case blankScreen
    case lockInput

    /// WebTech defines these command IDs, but the shipped session client never sends them
    /// and server support over the WebTech bridge is unverified. The iOS app does not fake the toggles.
    var commandType: Int {
        switch self {
        case .blankScreen: return -1061158873
        case .lockInput: return -1061158872
        }
    }

    static let webTechSupported = false

    static let unsupportedReason =
        "Blank Remote Screen and Lock Remote Input are not exposed by the SimpleHelp WebTech session protocol. The desktop Technician client can send COMMAND_BLANK_SCREEN and COMMAND_BLOCK_CONTROL, but WebTech never uses those commands and this app does not fake the toggles."
}
