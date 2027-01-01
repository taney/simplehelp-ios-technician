import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppModel {
    let settings = SettingsStore()
    let keychain = KeychainStore()
    let biometrics = BiometricLock()
    let urlSession = CookieSession.makeURLSession()
    private let clock: SessionClock
    private let backgroundTasks: BackgroundTaskHolding

    var authClient: AuthClient
    var console: ConsoleClient
    var toolbox: ToolboxStore
    var integrationAPI: IntegrationAPIClient
    var favorites = MachineFavoritesStore()
    var liveSessions: [String: SessionClient] = [:]
    var sessionManager = MultiSessionManager()
    var sessionLimitMessage: String?
    var isAuthenticated = false
    var isLocked = false
    var isAuthenticating = false
    var isBootstrapping = true
    var authStep: AuthStep = .credentials
    var authError: String?
    var loginOptions: [LoginOption] = []
    var sessionLaunch: SessionLaunch?
    var localSessions: [LocalRemoteSession] = []
    var consoleTick = 0
    private var backgroundedAt: Date?
    private var pendingUsername = ""
    private var pendingPassword = ""
    private var silentReloginInFlight = false
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundHoldTask: Task<Void, Never>?
    var backgroundHoldSeconds: TimeInterval = 30

    init(
        clock: SessionClock = SystemSessionClock(),
        backgroundTasks: BackgroundTaskHolding = SystemBackgroundTasks()
    ) {
        self.clock = clock
        self.backgroundTasks = backgroundTasks
        let auth = AuthClient(serverURL: SettingsStore().normalizedServerURL, session: urlSession, keychain: keychain)
        self.authClient = auth
        self.console = ConsoleClient(settings: settings, auth: auth, urlSession: urlSession)
        self.toolbox = ToolboxStore(settings: settings, auth: auth, urlSession: urlSession)
        self.integrationAPI = IntegrationAPIClient(settings: settings, urlSession: urlSession)
        self.console.onChange = { [weak self] in
            self?.consoleTick += 1
        }
        self.toolbox.onChange = { [weak self] in
            self?.consoleTick += 1
        }
        if settings.biometricLockEnabled, keychain.readCredentials() != nil {
            isLocked = true
        }
    }

    func bootstrap() async {
        defer { isBootstrapping = false }
        DiagnosticExport.refreshHeader(serverHost: settings.host)
        DiagnosticsLog.shared.log("app", "Launched \(AppVersion.label)")
        authClient.restorePersistedCookies()
        await prepareLogin()
    }

    func prepareLogin() async {
        rebuildClients()
        authClient.restorePersistedCookies()
        do {
            let status = try await authClient.status()
            DiagnosticsLog.shared.log("auth", "Status code \(status.code)")
            if status.code == SHAuthStatus.loggedIn {
                await enterConsole()
                return
            }
            if status.code == SHAuthStatus.loggedOut {
                await silentReloginIfPossible(reason: "prepareLogin")
                if isAuthenticated { return }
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
        pendingUsername = username
        pendingPassword = password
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
            try await handleLoginResult(
                result,
                username: pendingUsername.isEmpty ? (keychain.readCredentials()?.username ?? "") : pendingUsername,
                password: pendingPassword.isEmpty ? (keychain.readCredentials()?.password ?? "") : pendingPassword
            )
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
            pendingPassword = password
            persistCredentialsIfNeeded(username: pendingUsername.isEmpty ? (keychain.readCredentials()?.username ?? "") : pendingUsername, password: password)
            try await handleLoginResult(
                result,
                username: pendingUsername.isEmpty ? (keychain.readCredentials()?.username ?? "") : pendingUsername,
                password: password
            )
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
            } else {
                await resumeConsoleIfNeeded(reason: "biometric unlock")
            }
        }
    }

    func logout() async {
        liveSessions.values.forEach { $0.disconnect() }
        liveSessions.removeAll()
        sessionManager.closeAll()
        console.disconnect()
        await authClient.logout()
        isAuthenticated = false
        authStep = .credentials
        sessionLaunch = nil
        localSessions = []
    }

    func connect(to machine: RemoteMachine, viewOnly: Bool? = nil) {
        if machine.online {
            openSession(
                targetID: machine.machineID,
                title: machine.displayName,
                osHint: machine.os,
                viewOnly: ViewOnlySettings.initialViewOnly(requested: viewOnly)
            )
        } else {
            DiagnosticsLog.shared.log("session", "Machine \(machine.displayName) is offline; showing details only")
        }
    }

    func sessionClient(for launch: SessionLaunch) -> SessionClient {
        if let existing = liveSessions[launch.targetID] {
            existing.applyLaunchViewOnly(launch.viewOnly)
            if existing.connectionFailed, !existing.isReconnecting {
                DiagnosticsLog.shared.log(
                    "session",
                    "Restarting failed session target=\(launch.targetID)"
                )
                existing.connect()
            }
            return existing
        }
        let session = SessionClient(
            launch: launch,
            settings: settings,
            auth: authClient,
            urlSession: urlSession,
            keychain: keychain
        )
        liveSessions[launch.targetID] = session
        session.connect()
        return session
    }

    func openSession(targetID: String, title: String, osHint: String = "", viewOnly: Bool? = nil) {
        do {
            let opened = try sessionManager.open(targetID: targetID, title: title)
            localSessions = sessionManager.sessions
            sessionLimitMessage = nil
            let launch = SessionLaunch(
                id: opened.id,
                targetID: targetID,
                title: title,
                osHint: osHint,
                viewOnly: ViewOnlySettings.initialViewOnly(requested: viewOnly)
            )
            favorites.recordRecent(targetID)
            DiagnosticsLog.shared.log("session", "Opening session UI for \(title) id=\(targetID) live=\(sessionManager.count)")
            sessionLaunch = launch
            consoleTick += 1
        } catch {
            sessionLimitMessage = "You can keep up to \(MultiSessionManager.maxConcurrent) live sessions. Close one before opening another machine."
            DiagnosticsLog.shared.log("session", sessionLimitMessage ?? "Session limit reached")
            consoleTick += 1
        }
    }

    func switchToSession(_ session: LocalRemoteSession) {
        openSession(targetID: session.targetID, title: session.title)
    }

    func closeSessionUI() {
        sessionLaunch = nil
    }

    func endLocalSession(_ session: LocalRemoteSession) {
        liveSessions[session.targetID]?.closeByUser()
        liveSessions.removeValue(forKey: session.targetID)
        sessionManager.close(targetID: session.targetID)
        localSessions = sessionManager.sessions
        if sessionLaunch?.targetID == session.targetID {
            if let next = localSessions.first {
                sessionLaunch = SessionLaunch(id: next.id, targetID: next.targetID, title: next.title)
            } else {
                sessionLaunch = nil
            }
        }
        consoleTick += 1
    }

    func reloadToolbox() async {
        let username = console.user?.username ?? keychain.readCredentials()?.username ?? ""
        await toolbox.reload(
            username: username,
            uniqueID: console.user?.uniqueID,
            token: keychain.readIntegrationAPIToken() ?? ""
        )
    }

    var hasIntegrationAPIToken: Bool {
        !(keychain.readIntegrationAPIToken() ?? "").isEmpty
    }

    func fetchServerMachineProperties(machineID: String) async throws -> [MachineProperty] {
        try await integrationAPI.fetchMachineProperties(
            machineID: machineID,
            token: keychain.readIntegrationAPIToken() ?? ""
        )
    }

    func fetchMachineDisks(machineID: String) async -> [DiskVolume] {
        guard hasIntegrationAPIToken else { return [] }
        let token = keychain.readIntegrationAPIToken() ?? ""
        var volumes: [DiskVolume] = []
        if let details = try? await integrationAPI.fetchMachineDetails(machineID: machineID, token: token) {
            volumes = MachineDiskInfo.merging(volumes, MachineDiskInfo.volumes(from: details))
        }
        if let monitoring = try? await integrationAPI.fetchMachineMonitoring(machineID: machineID, token: token) {
            volumes = MachineDiskInfo.merging(volumes, MachineDiskInfo.volumes(from: monitoring))
        }
        if volumes.isEmpty, let properties = try? await fetchServerMachineProperties(machineID: machineID) {
            volumes = MachineDiskInfo.volumes(fromProperties: properties)
        }
        return volumes
    }

    func fetchMachineLANIPs(machineID: String) async -> [String] {
        guard hasIntegrationAPIToken else { return [] }
        do {
            let details = try await integrationAPI.fetchMachineDetails(
                machineID: machineID,
                token: keychain.readIntegrationAPIToken() ?? ""
            )
            var ips = MachineNetworkInfo.lanIPs(from: details)
            if ips.isEmpty, let properties = try? await fetchServerMachineProperties(machineID: machineID) {
                ips = MachineNetworkInfo.lanIPs(fromProperties: properties)
            }
            return ips
        } catch {
            if Self.isCancellation(error) {
                DiagnosticsLog.shared.log("console", "LAN IP lookup cancelled")
            } else {
                DiagnosticsLog.shared.error("console", "LAN IP lookup failed: \(error.localizedDescription)")
            }
            if let properties = try? await fetchServerMachineProperties(machineID: machineID) {
                return MachineNetworkInfo.lanIPs(fromProperties: properties)
            }
            return []
        }
    }

    func runToolboxItem(_ item: ToolboxItem, machineID: String) async {
        let username = console.user?.username ?? keychain.readCredentials()?.username ?? ""
        await toolbox.run(
            item: item,
            machineID: machineID,
            username: username,
            uniqueID: console.user?.uniqueID,
            session: liveSessions[machineID],
            token: keychain.readIntegrationAPIToken() ?? ""
        )
    }

    func runToolboxBatch(_ item: ToolboxItem, machineIDs: [String]) async {
        let username = console.user?.username ?? keychain.readCredentials()?.username ?? ""
        let names = Dictionary(uniqueKeysWithValues: console.machines.map { ($0.machineID, $0.displayName) })
        let machines = machineIDs.map { (id: $0, name: names[$0] ?? $0) }
        await toolbox.runBatch(
            item: item,
            machines: machines,
            username: username,
            uniqueID: console.user?.uniqueID,
            sessions: liveSessions,
            token: keychain.readIntegrationAPIToken() ?? ""
        )
    }

    func retryFailedToolboxBatch(_ item: ToolboxItem) async {
        let username = console.user?.username ?? keychain.readCredentials()?.username ?? ""
        let names = Dictionary(uniqueKeysWithValues: console.machines.map { ($0.machineID, $0.displayName) })
        await toolbox.retryFailedBatch(
            item: item,
            names: names,
            username: username,
            uniqueID: console.user?.uniqueID,
            sessions: liveSessions,
            token: keychain.readIntegrationAPIToken() ?? ""
        )
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            DiagnosticsLog.shared.flushPendingWrites()
        case .background:
            DiagnosticsLog.shared.flushPendingWrites()
            backgroundedAt = Date()
            liveSessions.values.forEach { $0.pauseConnectForBackground() }
            beginConnectBackgroundHold()
            if settings.biometricLockEnabled, settings.biometricLockTimeout == .immediately {
                isLocked = true
            }
        case .active:
            endConnectBackgroundHold()
            let backgroundedFor = backgroundedAt.map { Date().timeIntervalSince($0) }
            liveSessions.values.forEach {
                $0.setAutomaticChecksPaused(false)
                $0.resumeConnectAfterForeground(backgroundedFor: backgroundedFor)
            }
            applyBiometricLockIfNeeded()
            if isAuthenticated, !isLocked {
                Task { await resumeConsoleIfNeeded(reason: "scene active") }
            }
        @unknown default:
            break
        }
    }

    func resumeConsoleIfNeeded(reason: String) async {
        guard isAuthenticated, !isLocked else { return }
        DiagnosticsLog.shared.log("console", "Resume requested (\(reason)) ready=\(console.isReady)")
        if console.isReady {
            console.clearLifecyclePause()
            consoleTick += 1
            return
        }
        if !liveSessions.isEmpty {
            DiagnosticsLog.shared.log("console", "Foreground session reconnect is not waiting for a console status check")
            console.resumeAfterForeground()
            consoleTick += 1
            return
        }
        do {
            let status = try await authClient.status()
            DiagnosticsLog.shared.log("auth", "Foreground status code \(status.code)")
            if status.code == SHAuthStatus.loggedOut {
                DiagnosticsLog.shared.log("auth", "Session expired while backgrounded")
                console.disconnect()
                sessionLaunch = nil
                let restored = await silentReloginIfPossible(reason: "foreground")
                if !restored {
                    isAuthenticated = false
                }
                consoleTick += 1
                return
            }
        } catch {
            DiagnosticsLog.shared.error("auth", "Foreground status check failed: \(describe(error))")
        }
        console.resumeAfterForeground()
        consoleTick += 1
    }

    private func applyBiometricLockIfNeeded() {
        guard settings.biometricLockEnabled else { return }
        guard let backgroundedAt else { return }
        let elapsed = Date().timeIntervalSince(backgroundedAt)
        if elapsed >= TimeInterval(settings.biometricLockTimeout.rawValue) {
            isLocked = true
        }
        self.backgroundedAt = nil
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
        persistCredentialsIfNeeded(username: username, password: password)
        pendingUsername = ""
        pendingPassword = ""
        await enterConsole()
    }

    @discardableResult
    func persistCredentialsIfNeeded(username: String, password: String) -> Bool {
        guard !username.isEmpty else { return false }
        let savedPassword = settings.rememberPassword ? password : ""
        let ok = keychain.saveCredentials(
            StoredCredentials(serverURL: settings.serverURL, username: username, password: savedPassword)
        )
        DiagnosticsLog.shared.log("keychain", "Saved login credentials rememberPassword=\(settings.rememberPassword) ok=\(ok)")
        return ok
    }

    @discardableResult
    private func silentReloginIfPossible(reason: String) async -> Bool {
        guard settings.rememberPassword, !silentReloginInFlight else { return false }
        guard let stored = keychain.readCredentials(), !stored.username.isEmpty, !stored.password.isEmpty else {
            return false
        }
        silentReloginInFlight = true
        defer { silentReloginInFlight = false }
        DiagnosticsLog.shared.log("auth", "Silent re-login (\(reason)) for \(stored.username)")
        if !stored.serverURL.isEmpty {
            settings.serverURL = stored.serverURL
        }
        await login(username: stored.username, password: stored.password)
        return isAuthenticated
    }

    private func enterConsole() async {
        rebuildClients()
        isAuthenticated = true
        authStep = .credentials
        DiagnosticsLog.shared.log("auth", "Entering console -> opening WebSocket")
        console.connect()
    }

    private func beginConnectBackgroundHold() {
        liveSessions.values.forEach {
            $0.setAutomaticChecksPaused(true)
            $0.holdConnectThroughBackground()
        }
        if backgroundTaskID == .invalid {
            backgroundTaskID = UIBackgroundTaskIdentifier(rawValue: backgroundTasks.begin(name: "simplehelp-connect") { [weak self] in
                Task { @MainActor in
                    self?.finishConnectBackgroundHold()
                }
            })
        }
        backgroundHoldTask?.cancel()
        let hold = backgroundHoldSeconds
        backgroundHoldTask = Task { [weak self] in
            guard let self else { return }
            await self.clock.sleep(seconds: hold)
            guard !Task.isCancelled else { return }
            self.finishConnectBackgroundHold()
        }
        DiagnosticsLog.shared.log("session", "Background hold started seconds=\(Int(hold))")
    }

    private func finishConnectBackgroundHold() {
        backgroundHoldTask?.cancel()
        backgroundHoldTask = nil
        liveSessions.values.forEach { $0.pauseConnectAfterBackgroundHold() }
        if isAuthenticated {
            console.suspendForBackground()
            consoleTick += 1
        }
        endBackgroundTask()
        DiagnosticsLog.shared.log("session", "Background hold ended; connection timers paused")
    }

    private func endConnectBackgroundHold() {
        backgroundHoldTask?.cancel()
        backgroundHoldTask = nil
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        backgroundTasks.end(backgroundTaskID.rawValue)
        backgroundTaskID = .invalid
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == URLError.cancelled.rawValue
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }

    private func rebuildClients() {
        authClient = AuthClient(serverURL: settings.normalizedServerURL, session: urlSession, keychain: keychain)
        DiagnosticExport.refreshHeader(serverHost: settings.host)
        console.disconnect()
        console = ConsoleClient(settings: settings, auth: authClient, urlSession: urlSession)
        console.onChange = { [weak self] in
            self?.consoleTick += 1
        }
        toolbox = ToolboxStore(settings: settings, auth: authClient, urlSession: urlSession)
        toolbox.onChange = { [weak self] in
            self?.consoleTick += 1
        }
        integrationAPI = IntegrationAPIClient(settings: settings, urlSession: urlSession)
    }
}
