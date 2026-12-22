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

    func status() async throws -> AuthStatus {
        let json = try await get("/auth/v1/account/status")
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
        let json = try await post("/auth/v1/account/login", body: AuthPayloads.login(username: username, password: password))
        let result = parseLogin(json)
        persistSession(from: result.sessionToken)
        return result
    }

    func startMFA() async throws -> MFAChallenge {
        let json = try await post("/auth/v1/account/mfa", body: AuthPayloads.mfaStart())
        return parseMFA(json)
    }

    func submitMFA(code: String) async throws -> LoginResult {
        let json = try await post("/auth/v1/account/mfa", body: AuthPayloads.mfaSubmit(code: code))
        if json["success"].bool == false {
            throw AuthError.invalidMFA
        }
        let result = parseLogin(json)
        persistSession(from: result.sessionToken ?? json["sessionToken"].string)
        return result
    }

    func resetPassword(_ newPassword: String) async throws -> LoginResult {
        let json = try await post("/auth/v1/account/resetpwd", body: AuthPayloads.resetPassword(newPassword))
        if json["success"].bool == false {
            throw AuthError.unexpected("The new password was rejected.")
        }
        let result = parseLogin(json)
        persistSession(from: result.sessionToken)
        return result
    }

    func logout() async {
        _ = try? await post("/auth/v1/account/logout", body: AuthPayloads.logout())
        CookieSession.clear(for: serverURL)
        keychain.deleteSessionToken()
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
        if let cookie = CookieSession.currentToken(for: serverURL), !cookie.isEmpty {
            keychain.saveSessionToken(cookie)
            return
        }
        if let token, !token.isEmpty {
            CookieSession.persistToken(token, for: serverURL)
            keychain.saveSessionToken(token)
        }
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
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try JSONDict.encode(body)
        }
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 401 {
                throw AuthError.rejected
            }
            if data.isEmpty { return .object([:]) }
            return try JSONValue.parse(data)
        } catch let error as AuthError {
            throw error
        } catch {
            throw AuthError.transport(error.localizedDescription)
        }
    }
}
