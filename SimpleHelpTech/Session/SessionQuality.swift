import Foundation

enum SessionQuality: String, CaseIterable, Identifiable {
    case crisp
    case balanced
    case lowBandwidth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .crisp: return "Crisp"
        case .balanced: return "Balanced"
        case .lowBandwidth: return "Low-Bandwidth"
        }
    }

    var shortTitle: String {
        switch self {
        case .crisp: return "Crisp"
        case .balanced: return "Balanced"
        case .lowBandwidth: return "Low BW"
        }
    }

    /// SCREEN_GRAB `enc`. WebTech uses ENC_RGB = 3.
    var encoding: Int { 3 }

    /// SCREEN_GRAB `fil`. FIL_LARGE = 53 uses 128 px chunks. FIL_SMALL = 52 is the tighter fallback.
    var filter: Int {
        self == .lowBandwidth ? 52 : 53
    }

    /// SCREEN_GRAB `comp`. WebTech sends COMP_NONE = 100. Lower values ask the server for stronger compression.
    var compression: Int {
        switch self {
        case .crisp: return 100
        case .balanced: return 70
        case .lowBandwidth: return 40
        }
    }

    var colorDepth: Int {
        self == .lowBandwidth ? 64 : 256
    }

    /// SCREEN_GRAB `suggested_delay` in milliseconds. Higher values request fewer updates.
    var suggestedDelay: Int {
        switch self {
        case .crisp: return 0
        case .balanced: return 40
        case .lowBandwidth: return 120
        }
    }

    /// Client-side publish throttle used when the server ignores grab quality fields.
    var clientPublishInterval: TimeInterval {
        switch self {
        case .crisp: return 0
        case .balanced: return 1.0 / 20.0
        case .lowBandwidth: return 1.0 / 8.0
        }
    }

    static let defaultsKey = "session.quality"
    static let `default`: SessionQuality = .crisp

    static func load(from defaults: UserDefaults = .standard) -> SessionQuality {
        SessionQuality(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .default
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

struct SessionPerformance: Equatable {
    var framesPerSecond: Double = 0
    var latencyMs: Int = 0
    private var frameTimes: [Date] = []
    private var lastInputAt: Date?

    var pillTitle: String {
        let fps = framesPerSecond > 0 ? String(format: "%.0f fps", framesPerSecond) : "— fps"
        let latency = latencyMs > 0 ? "\(latencyMs) ms" : "— ms"
        return "\(latency) · \(fps)"
    }

    mutating func noteInput(at date: Date = Date()) {
        lastInputAt = date
    }

    mutating func noteFrame(at date: Date = Date()) {
        frameTimes.append(date)
        frameTimes.removeAll { date.timeIntervalSince($0) > 1.0 }
        framesPerSecond = Double(frameTimes.count)
        if let lastInputAt {
            latencyMs = max(Int(date.timeIntervalSince(lastInputAt) * 1000), 1)
            self.lastInputAt = nil
        }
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
