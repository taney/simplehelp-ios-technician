import Foundation
import Observation
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case machines
    case queue
    case toolbox
    case alerts
    case history
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .machines: return "Machines"
        case .queue: return "Queue"
        case .toolbox: return "Toolbox"
        case .alerts: return "Alerts"
        case .history: return "History"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .machines: return "desktopcomputer"
        case .queue: return "person.2.wave.2"
        case .toolbox: return "wrench.and.screwdriver"
        case .alerts: return "exclamationmark.triangle"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

struct SessionLaunch: Identifiable, Hashable {
    enum Kind: Hashable {
        case console
        case remote(targetID: String, terminal: Bool)
    }

    let id: UUID
    let kind: Kind
    let title: String

    init(kind: Kind, title: String) {
        self.id = UUID()
        self.kind = kind
        self.title = title
    }

    static func console() -> SessionLaunch {
        SessionLaunch(kind: .console, title: "WebTech Console")
    }

    static func remote(machine: Machine, terminal: Bool = false) -> SessionLaunch {
        SessionLaunch(
            kind: .remote(targetID: machine.machineID, terminal: terminal),
            title: terminal ? "Terminal · \(machine.displayName)" : machine.displayName
        )
    }

    static func support(customerID: String, title: String) -> SessionLaunch {
        SessionLaunch(kind: .remote(targetID: customerID, terminal: false), title: title)
    }
}

@MainActor
@Observable
final class AppModel {
    let settings = SettingsStore()
    let keychain = KeychainStore()
    let biometrics = BiometricLock()

    var apiToken: String = ""
    var isLocked: Bool = false
    var connectionMessage: String?
    var connectionSucceeded: Bool?
    var isTestingConnection = false
    var sessionLaunch: SessionLaunch?

    var hasAPIToken: Bool {
        !apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var apiClient: SimpleHelpAPIClient {
        SimpleHelpAPIClient(serverURL: settings.normalizedServerURL, apiToken: apiToken)
    }

    init() {
        apiToken = keychain.readToken() ?? ""
        isLocked = settings.biometricLockEnabled
    }

    func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        apiToken = trimmed
        if trimmed.isEmpty {
            keychain.deleteToken()
        } else {
            keychain.saveToken(trimmed)
        }
    }

    func testConnection() async {
        isTestingConnection = true
        connectionMessage = nil
        connectionSucceeded = nil
        defer { isTestingConnection = false }

        guard hasAPIToken else {
            connectionSucceeded = false
            connectionMessage = "Add an Integration API token before testing the connection."
            return
        }

        do {
            let machines = try await apiClient.listMachines()
            connectionSucceeded = true
            connectionMessage = "Connected to \(settings.normalizedServerURL.host ?? settings.serverURL). \(machines.count) machine\(machines.count == 1 ? "" : "s") visible."
        } catch {
            connectionSucceeded = false
            connectionMessage = error.localizedDescription
        }
    }

    func unlock() async {
        guard settings.biometricLockEnabled else {
            isLocked = false
            return
        }
        let success = await biometrics.authenticate(reason: "Unlock SimpleHelp Technician")
        if success {
            isLocked = false
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .background, settings.biometricLockEnabled {
            isLocked = true
        }
    }

    func openConsole() {
        sessionLaunch = .console()
    }

    func openRemote(machine: Machine, terminal: Bool = false) {
        sessionLaunch = .remote(machine: machine, terminal: terminal)
    }

    func openSupport(customerID: String, title: String) {
        sessionLaunch = .support(customerID: customerID, title: title)
    }
}
