import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    static let defaultServerURL = "https://hpconnect.me"

    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Keys.serverURL) }
    }

    var biometricLockEnabled: Bool {
        didSet { UserDefaults.standard.set(biometricLockEnabled, forKey: Keys.biometricLockEnabled) }
    }

    var technicianUsername: String {
        didSet { UserDefaults.standard.set(technicianUsername, forKey: Keys.technicianUsername) }
    }

    var normalizedServerURL: URL {
        Self.normalize(serverURL) ?? URL(string: Self.defaultServerURL)!
    }

    init() {
        let defaults = UserDefaults.standard
        serverURL = defaults.string(forKey: Keys.serverURL) ?? Self.defaultServerURL
        biometricLockEnabled = defaults.bool(forKey: Keys.biometricLockEnabled)
        technicianUsername = defaults.string(forKey: Keys.technicianUsername) ?? ""
    }

    static func normalize(_ raw: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            value = defaultServerURL
        }
        if !value.contains("://") {
            value = "https://\(value)"
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return URL(string: value)
    }

    func technicianConsoleURL() -> URL {
        URL(string: normalizedServerURL.absoluteString + "/webapps/technician/") ?? normalizedServerURL
    }

    func sessionURL(targetID: String) -> URL {
        var components = URLComponents(string: normalizedServerURL.absoluteString + "/webapps/technician/session.html")
        components?.queryItems = [URLQueryItem(name: "id", value: targetID)]
        return components?.url ?? technicianConsoleURL()
    }

    private enum Keys {
        static let serverURL = "settings.serverURL"
        static let biometricLockEnabled = "settings.biometricLockEnabled"
        static let technicianUsername = "settings.technicianUsername"
    }
}
