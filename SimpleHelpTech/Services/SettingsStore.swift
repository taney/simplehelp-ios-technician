import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    static let defaultServerURL = "https://hpconnect.me"

    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "settings.serverURL") }
    }

    var biometricLockEnabled: Bool {
        didSet { UserDefaults.standard.set(biometricLockEnabled, forKey: "settings.biometricLockEnabled") }
    }

    var diagnosticsEnabled: Bool {
        didSet { UserDefaults.standard.set(diagnosticsEnabled, forKey: "settings.diagnosticsEnabled") }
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

    init() {
        let defaults = UserDefaults.standard
        serverURL = defaults.string(forKey: "settings.serverURL") ?? Self.defaultServerURL
        biometricLockEnabled = defaults.bool(forKey: "settings.biometricLockEnabled")
        diagnosticsEnabled = defaults.object(forKey: "settings.diagnosticsEnabled") as? Bool ?? true
    }

    static func normalize(_ raw: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = defaultServerURL }
        if !value.contains("://") { value = "https://\(value)" }
        while value.hasSuffix("/") { value.removeLast() }
        return URL(string: value)
    }
}
