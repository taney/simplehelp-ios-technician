import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    let settings = SettingsStore()
    let keychain = KeychainStore()
    let biometrics = BiometricLock()
    let urlSession = CookieSession.makeURLSession()

    var authClient: AuthClient
    var console: ConsoleClient
    var isAuthenticated = false
    var isLocked = false
    var isAuthenticating = false
    var authStep: AuthStep = .credentials
    var authError: String?
    var loginOptions: [LoginOption] = []
    var sessionLaunch: SessionLaunch?
    var consoleTick = 0

    init() {
        let auth = AuthClient(serverURL: SettingsStore().normalizedServerURL, session: urlSession, keychain: keychain)
        self.authClient = auth
        self.console = ConsoleClient(settings: settings, auth: auth, urlSession: urlSession)
        self.console.onChange = { [weak self] in
            self?.consoleTick += 1
        }
        if settings.biometricLockEnabled, keychain.readCredentials() != nil {
            isLocked = true
        }
    }

    func prepareLogin() async {
        rebuildClients()
        do {
            let status = try await authClient.status()
            DiagnosticsLog.shared.log("auth", "Status code \(status.code)")
            if status.code == SHAuthStatus.loggedIn, authClient.currentSessionToken() != nil {
                await enterConsole()
                return
            }
            if status.code == SHAuthStatus.mfaPending {
                let challenge = try await authClient.startMFA()
                authStep = .mfa(challenge)
            }
            if status.code == SHAuthStatus.passwordResetRequired {
                authStep = .passwordReset(minimumLength: 1)
            }
            loginOptions = (try? await authClient.loginOptions()) ?? []
        } catch {
            DiagnosticsLog.shared.error("auth", describe(error))
        }
    }

    func login(username: String, password: String) async {
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }
        rebuildClients()
        do {
            let result = try await authClient.login(username: username, password: password)
            DiagnosticsLog.shared.log("auth", "Login success=\(result.success)")
            try await handleLoginResult(result, username: username, password: password)
        } catch {
            authError = error.localizedDescription
            DiagnosticsLog.shared.error("auth", describe(error))
        }
    }

    func submitMFA(code: String) async {
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }
        do {
            let result = try await authClient.submitMFA(code: code)
            try await handleLoginResult(result, username: keychain.readCredentials()?.username ?? "", password: keychain.readCredentials()?.password ?? "")
        } catch {
            authError = error.localizedDescription
            DiagnosticsLog.shared.error("auth", describe(error))
        }
    }

    func resetPassword(_ password: String) async {
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }
        do {
            let result = try await authClient.resetPassword(password)
            if var stored = keychain.readCredentials() {
                stored.password = password
                keychain.saveCredentials(stored)
            }
            try await handleLoginResult(result, username: keychain.readCredentials()?.username ?? "", password: password)
        } catch {
            authError = error.localizedDescription
            DiagnosticsLog.shared.error("auth", describe(error))
        }
    }

    func quickSignIn() async {
        guard let stored = keychain.readCredentials() else { return }
        let ok = await biometrics.authenticate(reason: "Sign in to SimpleHelp Technician")
        guard ok else { return }
        settings.serverURL = stored.serverURL
        isLocked = false
        await login(username: stored.username, password: stored.password)
    }

    func unlock() async {
        let ok = await biometrics.authenticate(reason: "Unlock SimpleHelp Technician")
        if ok {
            isLocked = false
            if !isAuthenticated {
                await quickSignIn()
            }
        }
    }

    func logout() async {
        console.disconnect()
        await authClient.logout()
        isAuthenticated = false
        authStep = .credentials
        sessionLaunch = nil
    }

    func openSession(targetID: String, title: String) {
        sessionLaunch = SessionLaunch(targetID: targetID, title: title)
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .background, settings.biometricLockEnabled {
            isLocked = true
        }
    }

    private func handleLoginResult(_ result: LoginResult, username: String, password: String) async throws {
        if !result.success && authClient.currentSessionToken() == nil && authStep == .credentials {
            throw AuthError.rejected
        }
        if result.passwordResetRequired {
            authStep = .passwordReset(minimumLength: result.minimumPasswordLength)
            return
        }
        if result.mfaSetupSecret != nil || result.emailMFARequired || result.appMFARequired {
            DiagnosticsLog.shared.log("auth", "Calling startMFA")
            let challenge = try await authClient.startMFA()
            DiagnosticsLog.shared.log("auth", "MFA challenge type=\(challenge.type)")
            authStep = .mfa(challenge)
            return
        }
        if !username.isEmpty {
            keychain.saveCredentials(StoredCredentials(serverURL: settings.serverURL, username: username, password: password))
        }
        await enterConsole()
    }

    private func enterConsole() async {
        rebuildClients()
        isAuthenticated = true
        authStep = .credentials
        DiagnosticsLog.shared.log("auth", "Entering console -> opening WebSocket")
        console.connect()
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }

    private func rebuildClients() {
        authClient = AuthClient(serverURL: settings.normalizedServerURL, session: urlSession, keychain: keychain)
        console.disconnect()
        console = ConsoleClient(settings: settings, auth: authClient, urlSession: urlSession)
        console.onChange = { [weak self] in
            self?.consoleTick += 1
        }
    }
}
