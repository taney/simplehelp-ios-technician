import Foundation
import Security

struct StoredCredentials: Equatable {
    var serverURL: String
    var username: String
    var password: String
}

struct KeychainStore: Sendable {
    private let service = "me.hpconnect.SimpleHelpTech.v2"

    func saveCredentials(_ credentials: StoredCredentials) {
        save(account: "serverURL", value: credentials.serverURL)
        save(account: "username", value: credentials.username)
        save(account: "password", value: credentials.password)
    }

    func readCredentials() -> StoredCredentials? {
        guard let server = read(account: "serverURL"),
              let username = read(account: "username"),
              let password = read(account: "password"),
              !username.isEmpty else {
            return nil
        }
        return StoredCredentials(serverURL: server, username: username, password: password)
    }

    func deleteCredentials() {
        delete(account: "serverURL")
        delete(account: "username")
        delete(account: "password")
    }

    func saveDeviceKey(_ key: String, host: String) {
        save(account: "deviceKey.\(host)", value: key)
    }

    func readDeviceKey(host: String) -> String? {
        read(account: "deviceKey.\(host)")
    }

    func saveSessionToken(_ token: String) {
        save(account: "sessionToken", value: token)
    }

    func readSessionToken() -> String? {
        read(account: "sessionToken")
    }

    func deleteSessionToken() {
        delete(account: "sessionToken")
    }

    private func save(account: String, value: String) {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: Data(value.utf8)
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
