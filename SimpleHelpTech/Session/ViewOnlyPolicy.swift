import Foundation

enum ViewOnlySettings {
    static let defaultsKey = "session.connectViewOnlyByDefault"

    static func isEnabledByDefault(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    static func setEnabledByDefault(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: defaultsKey)
    }

    static func initialViewOnly(requested: Bool?, defaults: UserDefaults = .standard) -> Bool {
        requested ?? isEnabledByDefault(in: defaults)
    }
}

enum RemoteInputKind: String, CaseIterable {
    case mouseMove
    case mouseClick
    case drag
    case scroll
    case keyboard
    case shortcut
    case controlAltDelete
    case paste
    case typedText
    case terminal
}

enum ViewOnlyPolicy {
    static func allowsRemoteInput(viewOnly: Bool) -> Bool {
        !viewOnly
    }

    static func blocks(_ kind: RemoteInputKind, viewOnly: Bool) -> Bool {
        _ = kind
        return viewOnly
    }

    static func allowsMonitorSwitch(viewOnly: Bool) -> Bool {
        _ = viewOnly
        return true
    }

    static func allowsLocalViewportChange(viewOnly: Bool) -> Bool {
        _ = viewOnly
        return true
    }
}
