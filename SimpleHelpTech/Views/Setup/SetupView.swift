import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var serverURL = SettingsStore.defaultServerURL
    @State private var token = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Connect this iPhone or iPad to SimpleHelp 6.5 at hpconnect.me. The Integration API token is stored in the iOS Keychain. Remote sessions still use the WebTech login and 2FA.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("Server") {
                    TextField("https://hpconnect.me", text: $serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                Section("Integration API Token") {
                    SecureField("Bearer token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("Generate a token in the SimpleHelp Technician Console under Administration → Integrations.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let message = model.connectionMessage {
                    Section {
                        Text(message)
                            .foregroundStyle(model.connectionSucceeded == true ? .green : .red)
                    }
                }

                Section {
                    Button("Save and Continue") {
                        model.settings.serverURL = serverURL
                        model.saveToken(token)
                    }
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Test Connection") {
                        model.settings.serverURL = serverURL
                        model.saveToken(token)
                        Task { await model.testConnection() }
                    }
                    .disabled(model.isTestingConnection || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Open WebTech Console") {
                        model.settings.serverURL = serverURL
                        model.openConsole()
                    }
                }
            }
            .navigationTitle("Setup")
            .onAppear {
                serverURL = model.settings.serverURL
                token = model.apiToken
            }
        }
    }
}
