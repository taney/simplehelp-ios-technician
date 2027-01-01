import Foundation
import Security

struct StoredCredentials: Equatable {
    var serverURL: String
    var username: String
    var password: String
}

struct VaultEntry: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var label: String
    var value: String
    var maskAsPassword: Bool

    init(id: String = UUID().uuidString, label: String, value: String, maskAsPassword: Bool) {
        self.id = id
        self.label = label
        self.value = value
        self.maskAsPassword = maskAsPassword
    }
}

struct StoredCookie: Codable, Equatable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var secure: Bool
    var expires: Date?

    init(cookie: HTTPCookie) {
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        secure = cookie.isSecure
        expires = cookie.expiresDate
    }

    func makeCookie() -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path.isEmpty ? "/" : path,
            .secure: secure
        ]
        if let expires {
            properties[.expires] = expires
        }
        return HTTPCookie(properties: properties)
    }
}

struct KeychainStore: Sendable {
    let service: String

    init(service: String = "me.hpconnect.SimpleHelpTech.v2") {
        self.service = service
    }

    @discardableResult
    func saveCredentials(_ credentials: StoredCredentials) -> Bool {
        let serverOK = save(account: "serverURL", value: credentials.serverURL)
        let userOK = save(account: "username", value: credentials.username)
        let passwordOK = save(account: "password", value: credentials.password)
        return serverOK && userOK && passwordOK
    }

    func readCredentials() -> StoredCredentials? {
        guard let username = read(account: "username"), !username.isEmpty else {
            return nil
        }
        return StoredCredentials(
            serverURL: read(account: "serverURL") ?? "",
            username: username,
            password: read(account: "password") ?? ""
        )
    }

    func deleteCredentials() {
        delete(account: "serverURL")
        delete(account: "username")
        delete(account: "password")
    }

    func saveDeviceKey(_ key: String, host: String) {
        saveDeviceKey(key, server: host, username: "")
    }

    func readDeviceKey(host: String) -> String? {
        readDeviceKey(server: host, username: "")
    }

    func saveDeviceKey(_ key: String, server: String, username: String) {
        let account = deviceKeyAccount(server: server, username: username)
        save(account: account, value: key)
        let legacyAccount = "deviceKey.\(normalizedHost(server))"
        if account == legacyAccount || read(account: legacyAccount) == nil {
            save(account: legacyAccount, value: key)
        }
    }

    func readDeviceKey(server: String, username: String) -> String? {
        let account = deviceKeyAccount(server: server, username: username)
        if let key = read(account: account), !key.isEmpty {
            return key
        }
        let legacy = read(account: "deviceKey.\(normalizedHost(server))")
        if let legacy, !legacy.isEmpty, !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            save(account: account, value: legacy)
        }
        return legacy
    }

    func stableDeviceIdentifier() -> String {
        if let existing = read(account: "clientDeviceID"), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        save(account: "clientDeviceID", value: created)
        return created
    }

    func saveConnectHistory(_ json: String) {
        save(account: "connectHistory", value: json)
    }

    func readConnectHistory() -> String? {
        read(account: "connectHistory")
    }

    @discardableResult
    func saveCookies(_ cookies: [StoredCookie], host: String) -> Bool {
        guard let data = try? JSONEncoder().encode(cookies),
              let json = String(data: data, encoding: .utf8) else { return false }
        return save(account: "cookies.\(normalizedHost(host))", value: json)
    }

    func readCookies(host: String) -> [StoredCookie] {
        guard let json = read(account: "cookies.\(normalizedHost(host))"),
              let data = json.data(using: .utf8),
              let cookies = try? JSONDecoder().decode([StoredCookie].self, from: data) else {
            return []
        }
        return cookies
    }

    func deleteCookies(host: String) {
        delete(account: "cookies.\(normalizedHost(host))")
    }

    private func normalizedHost(_ host: String) -> String {
        host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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

    @discardableResult
    func saveMachinePassword(_ password: String, machineID: String) -> Bool {
        save(account: machinePasswordAccount(machineID), value: password)
    }

    func readMachinePassword(machineID: String) -> String? {
        read(account: machinePasswordAccount(machineID))
    }

    func deleteMachinePassword(machineID: String) {
        delete(account: machinePasswordAccount(machineID))
    }

    @discardableResult
    func saveIntegrationAPIToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteIntegrationAPIToken()
            return true
        }
        return save(account: "integrationAPIToken", value: trimmed)
    }

    func readIntegrationAPIToken() -> String? {
        read(account: "integrationAPIToken")
    }

    func deleteIntegrationAPIToken() {
        delete(account: "integrationAPIToken")
    }

    @discardableResult
    func saveVault(_ entries: [VaultEntry], machineID: String) -> Bool {
        guard let data = try? JSONEncoder().encode(entries),
              let json = String(data: data, encoding: .utf8) else { return false }
        return save(account: vaultAccount(machineID), value: json)
    }

    func readVault(machineID: String) -> [VaultEntry] {
        guard let json = read(account: vaultAccount(machineID)),
              let data = json.data(using: .utf8),
              let entries = try? JSONDecoder().decode([VaultEntry].self, from: data) else {
            return []
        }
        return entries
    }

    func deleteVault(machineID: String) {
        delete(account: vaultAccount(machineID))
    }

    @discardableResult
    func save(account: String, value: String) -> Bool {
        let data = Data(value.utf8)
        let query = baseQuery(account: account)
        var existing: CFTypeRef?
        let lookup = SecItemCopyMatching(query as CFDictionary, &existing)
        let status: OSStatus
        if lookup == errSecSuccess {
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        } else {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
            if status == errSecDuplicateItem {
                let attributes: [String: Any] = [
                    kSecValueData as String: data,
                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                ]
                let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
                logStatus(updateStatus, operation: "SecItemUpdate", account: account)
                return updateStatus == errSecSuccess
            }
        }
        logStatus(status, operation: lookup == errSecSuccess ? "SecItemUpdate" : "SecItemAdd", account: account)
        return status == errSecSuccess
    }

    func read(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        logStatus(status, operation: "SecItemCopyMatching", account: account)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func delete(account: String) {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            logStatus(status, operation: "SecItemDelete", account: account)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        // Default app keychain only. Do not set kSecAttrAccessGroup: a team-prefixed
        // group changes when an unsigned IPA is re-signed, which drops the item.
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func deviceKeyAccount(server: String, username: String) -> String {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if user.isEmpty {
            return "deviceKey.\(normalizedHost(server))"
        }
        return "deviceKey.\(normalizedHost(server)).\(user)"
    }

    private func machinePasswordAccount(_ machineID: String) -> String {
        "machinePassword.\(machineID)"
    }

    private func vaultAccount(_ machineID: String) -> String {
        "vault.\(machineID)"
    }

    private func logStatus(_ status: OSStatus, operation: String, account: String) {
        guard status != errSecSuccess else { return }
        let message = "\(operation) account=\(account) OSStatus=\(status)"
        Task { @MainActor in
            DiagnosticsLog.shared.error("keychain", message)
        }
    }
}
