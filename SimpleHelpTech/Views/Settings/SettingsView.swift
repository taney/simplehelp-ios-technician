import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var serverURL = ""
    @State private var token = ""
    @State private var biometricLockEnabled = false

    var body: some View {
        Form {
            Section("Server") {
                TextField("https://hpconnect.me", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Integration API token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save") {
                    model.settings.serverURL = serverURL
                    model.saveToken(token)
                }
                Button(model.isTestingConnection ? "Testing…" : "Test Connection") {
                    model.settings.serverURL = serverURL
                    model.saveToken(token)
                    Task { await model.testConnection() }
                }
                .disabled(model.isTestingConnection)
                if let message = model.connectionMessage {
                    Text(message)
                        .foregroundStyle(model.connectionSucceeded == true ? .green : .red)
                }
            }

            Section("Security") {
                Toggle("Require \(model.biometrics.biometryName())", isOn: $biometricLockEnabled)
                    .onChange(of: biometricLockEnabled) { _, enabled in
                        model.settings.biometricLockEnabled = enabled
                    }
                Text("The API token is stored in the iOS Keychain. Face ID / Touch ID locks the app when enabled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Toolbox") {
                TextField("Technician username", text: Binding(
                    get: { model.settings.technicianUsername },
                    set: { model.settings.technicianUsername = $0 }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Text("Toolbox scripts run as this SimpleHelp technician account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("WebTech") {
                Button("Open WebTech Console") {
                    model.openConsole()
                }
                Text("Remote sessions use the SimpleHelp web technician console, including login and TOTP/email 2FA. Cookies persist across launches.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Remove API Token", role: .destructive) {
                    token = ""
                    model.saveToken("")
                }
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            serverURL = model.settings.serverURL
            token = model.apiToken
            biometricLockEnabled = model.settings.biometricLockEnabled
        }
    }
}
