import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    nonisolated static let defaultServerURL = "https://hpconnect.me"

    private let defaults: UserDefaults

    var serverURL: String {
        didSet { defaults.set(serverURL, forKey: "settings.serverURL") }
    }

    var biometricLockEnabled: Bool {
        didSet { defaults.set(biometricLockEnabled, forKey: "settings.biometricLockEnabled") }
    }

    var biometricLockTimeout: BiometricLockTimeout {
        didSet { defaults.set(biometricLockTimeout.rawValue, forKey: "settings.biometricLockTimeout") }
    }

    var diagnosticsEnabled: Bool {
        didSet { defaults.set(diagnosticsEnabled, forKey: "settings.diagnosticsEnabled") }
    }

    var rememberPassword: Bool {
        didSet { defaults.set(rememberPassword, forKey: "settings.rememberPassword") }
    }

    var rememberMachinePassword: Bool {
        didSet { defaults.set(rememberMachinePassword, forKey: "settings.rememberMachinePassword") }
    }

    var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: AppAppearance.modeKey) }
    }

    var colorTheme: ColorTheme {
        didSet { defaults.set(colorTheme.rawValue, forKey: AppAppearance.themeKey) }
    }

    var normalizedServerURL: URL {
        Self.normalize(serverURL) ?? URL(string: Self.defaultServerURL)!
    }

    var websocketURL: URL {
        var components = URLComponents(url: normalizedServerURL, resolvingAgainstBaseURL: false)!
        components.scheme = (components.scheme == "http") ? "ws" : "wss"
        components.path = "/"
        components.query = nil
        return components.url ?? URL(string: "wss://hpconnect.me/")!
    }

    var host: String {
        normalizedServerURL.host ?? "hpconnect.me"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        serverURL = defaults.string(forKey: "settings.serverURL") ?? Self.defaultServerURL
        biometricLockEnabled = defaults.object(forKey: "settings.biometricLockEnabled") as? Bool ?? false
        let timeoutRaw = defaults.object(forKey: "settings.biometricLockTimeout") as? Int ?? BiometricLockTimeout.fiveMinutes.rawValue
        biometricLockTimeout = BiometricLockTimeout(rawValue: timeoutRaw) ?? .fiveMinutes
        diagnosticsEnabled = defaults.object(forKey: "settings.diagnosticsEnabled") as? Bool ?? true
        rememberPassword = defaults.object(forKey: "settings.rememberPassword") as? Bool ?? true
        rememberMachinePassword = defaults.object(forKey: "settings.rememberMachinePassword") as? Bool ?? true
        appearanceMode = AppAppearance.mode(from: defaults)
        colorTheme = AppAppearance.theme(from: defaults)
    }

    nonisolated static func normalize(_ raw: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = defaultServerURL }
        if !value.contains("://") { value = "https://\(value)" }
        while value.hasSuffix("/") { value.removeLast() }
        return URL(string: value)
    }
}
