import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showDiagnostics = false
    @State private var integrationToken = ""
    @State private var tokenSaved = false

    var body: some View {
        Form {
            Section("Account") {
                Text(model.console.user?.displayName ?? model.keychain.readCredentials()?.username ?? "Technician")
                Text(model.settings.normalizedServerURL.absoluteString)
                    .foregroundStyle(.secondary)
                Button("Sign Out", role: .destructive) {
                    Task { await model.logout() }
                }
            }
            Section("Security") {
                Toggle("Require \(model.biometrics.biometryName())", isOn: Binding(
                    get: { model.settings.biometricLockEnabled },
                    set: { model.settings.biometricLockEnabled = $0 }
                ))
                if model.settings.biometricLockEnabled {
                    Picker("Lock", selection: Binding(
                        get: { model.settings.biometricLockTimeout },
                        set: { model.settings.biometricLockTimeout = $0 }
                    )) {
                        ForEach(BiometricLockTimeout.allCases) { timeout in
                            Text(timeout.title).tag(timeout)
                        }
                    }
                }
                Toggle("Remember password", isOn: Binding(
                    get: { model.settings.rememberPassword },
                    set: { model.settings.rememberPassword = $0 }
                ))
                Toggle("Remember machine password", isOn: Binding(
                    get: { model.settings.rememberMachinePassword },
                    set: { model.settings.rememberMachinePassword = $0 }
                ))
                Text("Face ID / Touch ID lock is off by default. When enabled, a grace period keeps quick app switches from prompting every time. Remembered passwords stay in the iOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Integration API") {
                SecureField("Server API token", text: $integrationToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save Token") {
                    model.keychain.saveIntegrationAPIToken(integrationToken)
                    tokenSaved = true
                }
                if !(model.keychain.readIntegrationAPIToken() ?? "").isEmpty {
                    Button("Clear Token", role: .destructive) {
                        integrationToken = ""
                        model.keychain.deleteIntegrationAPIToken()
                        tokenSaved = false
                    }
                }
                Text(tokenSaved || !(model.keychain.readIntegrationAPIToken() ?? "").isEmpty
                     ? "Token is stored in the iOS Keychain and is used for Toolbox and Custom Machine Properties."
                     : "Create a token in SimpleHelp Administration to load Toolbox items and server machine properties.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("About") {
                HStack {
                    Text("Version")
                    Spacer()
                    Text(AppVersion.label)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Diagnostics") {
                Toggle("Keep protocol diagnostics", isOn: Binding(
                    get: { model.settings.diagnosticsEnabled },
                    set: { model.settings.diagnosticsEnabled = $0 }
                ))
                Button("Open Protocol Diagnostics") { showDiagnostics = true }
            }
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
        .onAppear {
            integrationToken = model.keychain.readIntegrationAPIToken() ?? ""
            tokenSaved = !integrationToken.isEmpty
        }
    }
}
