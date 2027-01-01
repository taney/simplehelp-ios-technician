import Foundation

final class AuthClient {
    let serverURL: URL
    let session: URLSession
    let keychain: KeychainStore

    init(serverURL: URL, session: URLSession = CookieSession.makeURLSession(), keychain: KeychainStore = KeychainStore()) {
        self.serverURL = serverURL
        self.session = session
        self.keychain = keychain
    }

    static func makeRequest(url: URL, method: String, body: Data?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.httpBody = body
        return request
    }

    func restorePersistedCookies() {
        CookieSession.restoreCookies(for: serverURL, keychain: keychain)
        Task { await logCookieState(prefix: "Restored") }
    }

    func status() async throws -> AuthStatus {
        restorePersistedCookies()
        let json = try await get("/auth/v1/account/status")
        persistSession(from: nil)
        return AuthStatus(code: json["code"].int ?? 0)
    }

    func loginOptions() async throws -> [LoginOption] {
        let json = try await get("/auth/v1/account/login_options")
        return (json.array ?? []).compactMap { item in
            guard let name = item["name"].string else { return nil }
            return LoginOption(name: name, type: item["type"].string ?? "oidc")
        }
    }

    func login(username: String, password: String) async throws -> LoginResult {
        restorePersistedCookies()
        let host = serverURL.host ?? ""
        let trustFound = keychain.readDeviceKey(server: host, username: username) != nil
        let deviceIDPresent = !keychain.stableDeviceIdentifier().isEmpty
        await log("Login trust token found=\(trustFound) sentOnHTTPLogin=false deviceIDPresent=\(deviceIDPresent)")
        let json = try await post("/auth/v1/account/login", body: AuthPayloads.login(username: username, password: password))
        let result = parseLogin(json)
        persistSession(from: result.sessionToken)
        await logLoginFlags(result)
        return result
    }

    func startMFA() async throws -> MFAChallenge {
        await log("Calling startMFA")
        let json = try await post("/auth/v1/account/mfa", body: AuthPayloads.mfaStart())
        persistSession(from: json["sessionToken"].string)
        let challenge = parseMFA(json)
        await log("MFA challenge type=\(challenge.type)")
        return challenge
    }

    func submitMFA(code: String) async throws -> LoginResult {
        let json = try await post("/auth/v1/account/mfa", body: AuthPayloads.mfaSubmit(code: code))
        if json["success"].bool == false {
            throw AuthError.invalidMFA
        }
        let result = parseLogin(json)
        persistSession(from: result.sessionToken ?? json["sessionToken"].string)
        await logLoginFlags(result)
        return result
    }

    func resetPassword(_ newPassword: String) async throws -> LoginResult {
        let json = try await post("/auth/v1/account/resetpwd", body: AuthPayloads.resetPassword(newPassword))
        if json["success"].bool == false {
            throw AuthError.unexpected("The new password was rejected.")
        }
        let result = parseLogin(json)
        persistSession(from: result.sessionToken)
        await logLoginFlags(result)
        return result
    }

    func logout() async {
        _ = try? await post("/auth/v1/account/logout", body: AuthPayloads.logout())
        CookieSession.clearSessionCookie(for: serverURL)
        keychain.deleteSessionToken()
        CookieSession.persistAllCookies(for: serverURL, keychain: keychain)
        await logCookieState(prefix: "Logout kept trusted-device cookies")
    }

    func currentSessionToken() -> String? {
        currentSessionTokenWithSource().token
    }

    func currentSessionTokenWithSource() -> (token: String?, source: String) {
        if let cookie = CookieSession.currentToken(for: serverURL), !cookie.isEmpty {
            return (cookie, "cookie")
        }
        if let stored = keychain.readSessionToken(), !stored.isEmpty {
            return (stored, "keychain")
        }
        return (nil, "none")
    }

    private func persistSession(from token: String?) {
        if let token, !token.isEmpty, CookieSession.currentToken(for: serverURL) == nil {
            CookieSession.persistToken(token, for: serverURL)
        }
        CookieSession.persistAllCookies(for: serverURL, keychain: keychain)
        Task { await logCookieState(prefix: "Saved") }
    }

    private func parseLogin(_ json: JSONValue) -> LoginResult {
        LoginResult(
            success: json["success"].bool ?? (json["sessionToken"].string != nil || json["passwordResetRequired"].bool == true || json["emailMFARequired"].bool == true || json["appMFARequired"].bool == true || json["mfaSetupSecret"].string != nil),
            sessionToken: json["sessionToken"].string,
            passwordResetRequired: json["passwordResetRequired"].bool ?? false,
            minimumPasswordLength: json["minimumPasswordLength"].int ?? 1,
            mfaSetupSecret: json["mfaSetupSecret"].string,
            emailMFARequired: json["emailMFARequired"].bool ?? false,
            appMFARequired: json["appMFARequired"].bool ?? false
        )
    }

    private func parseMFA(_ json: JSONValue) -> MFAChallenge {
        MFAChallenge(
            type: json["type"].int ?? 0,
            emailAddress: json["emailAddress"].string,
            login: json["login"].string,
            hostname: json["hostname"].string,
            secret: json["secret"].string,
            codeLength: json["codeLength"].int,
            issuer: json["issuer"].string,
            sessionToken: json["sessionToken"].string,
            success: json["success"].bool
        )
    }

    private func get(_ path: String) async throws -> JSONValue {
        try await send(path: path, method: "GET", body: nil)
    }

    private func post(_ path: String, body: [String: Any]) async throws -> JSONValue {
        try await send(path: path, method: "POST", body: body)
    }

    private func send(path: String, method: String, body: [String: Any]?) async throws -> JSONValue {
        guard let url = URL(string: serverURL.absoluteString + path) else {
            throw AuthError.invalidServer
        }
        let encodedBody = try body.map { try JSONDict.encode($0) }
        let request = Self.makeRequest(url: url, method: method, body: encodedBody)

        do {
            return try await perform(request, method: method, path: path, session: session)
        } catch let error as AuthError {
            throw error
        } catch {
            if shouldRetry(error) {
                await log("Retrying \(method) \(path) after \(describe(error))")
                let fresh = CookieSession.makeFreshURLSession()
                defer { fresh.finishTasksAndInvalidate() }
                do {
                    return try await perform(request, method: method, path: path, session: fresh)
                } catch let retryError as AuthError {
                    throw retryError
                } catch let retryError {
                    await logError(error: retryError)
                    throw AuthError.transport(describe(retryError))
                }
            }
            await logError(error: error)
            throw AuthError.transport(describe(error))
        }
    }

    private func perform(_ request: URLRequest, method: String, path: String, session: URLSession) async throws -> JSONValue {
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? -1
        if let http {
            CookieSession.persistResponseCookies(from: http, for: serverURL, keychain: keychain)
        }
        await log("\(method) \(path) -> \(status)")
        if status == 401 {
            throw AuthError.rejected
        }
        if data.isEmpty { return .object([:]) }
        return try JSONValue.parse(data)
    }

    private func shouldRetry(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        return nsError.code == URLError.networkConnectionLost.rawValue
            || nsError.code == URLError.cannotParseResponse.rawValue
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }

    private func logLoginFlags(_ result: LoginResult) async {
        await log(
            "emailMFA=\(result.emailMFARequired) appMFA=\(result.appMFARequired) setupMFA=\(result.mfaSetupSecret != nil) pwdReset=\(result.passwordResetRequired) hasToken=\(result.sessionToken != nil || currentSessionToken() != nil)"
        )
    }

    private func logCookieState(prefix: String) async {
        let names = CookieSession.cookieNames(for: serverURL)
        let host = serverURL.host ?? ""
        let username = keychain.readCredentials()?.username ?? ""
        let hasDeviceKey = keychain.readDeviceKey(server: host, username: username) != nil
        await log("\(prefix) cookies=[\(names.joined(separator: ","))] totpDeviceTokenSaved=\(hasDeviceKey) trustTokenFound=\(hasDeviceKey)")
    }

    private func log(_ message: String) async {
        await MainActor.run {
            DiagnosticsLog.shared.log("auth", message)
        }
    }

    private func logError(error: Error) async {
        await MainActor.run {
            DiagnosticsLog.shared.error("auth", describe(error))
        }
    }
}
