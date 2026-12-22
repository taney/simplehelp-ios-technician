import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showDiagnostics = false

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
                Text("Username and password stay in the iOS Keychain for Face ID quick sign-in.")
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
    }
}
