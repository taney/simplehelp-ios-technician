import Foundation

enum AuthPayloads {
    static func login(username: String, password: String) -> [String: Any] {
        ["username": username, "password": password]
    }

    static func mfaStart() -> [String: Any] {
        [:]
    }

    static func mfaSubmit(code: String) -> [String: Any] {
        ["code": code]
    }

    static func resetPassword(_ newPassword: String) -> [String: Any] {
        ["newPassword": newPassword]
    }

    static func logout() -> [String: Any] {
        [:]
    }
}
