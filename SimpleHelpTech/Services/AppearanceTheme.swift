import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static let `default`: AppearanceMode = .dark
}

enum ColorTheme: String, CaseIterable, Identifiable {
    case heartPressed
    case slate
    case ocean
    case emerald
    case amber

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heartPressed: return "Heart Pressed"
        case .slate: return "Slate"
        case .ocean: return "Ocean"
        case .emerald: return "Emerald"
        case .amber: return "Amber"
        }
    }

    var accent: Color {
        switch self {
        case .heartPressed:
            return Color(red: 0.071, green: 0.659, blue: 0.659)
        case .slate:
            return Color(red: 0.42, green: 0.49, blue: 0.58)
        case .ocean:
            return Color(red: 0.12, green: 0.46, blue: 0.78)
        case .emerald:
            return Color(red: 0.13, green: 0.60, blue: 0.42)
        case .amber:
            return Color(red: 0.86, green: 0.56, blue: 0.12)
        }
    }

    static let `default`: ColorTheme = .heartPressed
}

enum AppAppearance {
    static let modeKey = "settings.appearanceMode"
    static let themeKey = "settings.colorTheme"

    static func mode(from defaults: UserDefaults) -> AppearanceMode {
        AppearanceMode(rawValue: defaults.string(forKey: modeKey) ?? "") ?? .default
    }

    static func theme(from defaults: UserDefaults) -> ColorTheme {
        ColorTheme(rawValue: defaults.string(forKey: themeKey) ?? "") ?? .default
    }
}
