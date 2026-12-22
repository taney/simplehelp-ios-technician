import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var serverURL = SettingsStore.defaultServerURL
    @State private var username = ""
    @State private var password = ""
    @State private var mfaCode = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var showDiagnostics = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    BrandHeaderView(serverURL: serverURL)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                }
                Section("Server") {
                    TextField("https://hpconnect.me", text: $serverURL, prompt: Text("https://hpconnect.me"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }

                switch model.authStep {
                case .credentials:
                    Section("Account") {
                        TextField("Username", text: $username, prompt: Text("Username"))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                        SecureField("Password", text: $password, prompt: Text("Password"))
                            .textContentType(.password)
                        Toggle("Remember password", isOn: Binding(
                            get: { model.settings.rememberPassword },
                            set: { model.settings.rememberPassword = $0 }
                        ))
                    }
                    Section {
                        Button(model.isAuthenticating ? "Signing in…" : "Sign In") {
                            model.settings.serverURL = serverURL
                            Task { await model.login(username: username, password: password) }
                        }
                        .disabled(model.isAuthenticating || username.isEmpty || password.isEmpty)

                        if let stored = model.keychain.readCredentials(), !stored.password.isEmpty {
                            Button("Sign in with \(model.biometrics.biometryName())") {
                                Task { await model.quickSignIn() }
                            }
                        }
                    }
                case .mfa(let challenge):
                    Section(mfaTitle(challenge)) {
                        if let email = challenge.emailAddress {
                            Text("A code was sent to \(email).")
                                .foregroundStyle(.secondary)
                        }
                        if challenge.type == SHMFAType.appSetupRequired, let secret = challenge.secret {
                            Text("Add this secret to your authenticator app:")
                            Text(secret).font(.body.monospaced())
                        }
                        SecureField("Authentication code", text: $mfaCode, prompt: Text("Authentication code"))
                        Button("Verify") {
                            Task { await model.submitMFA(code: mfaCode) }
                        }
                    }
                case .passwordReset(let minimum):
                    Section("Choose a new password") {
                        SecureField("New password", text: $newPassword, prompt: Text("New password"))
                        SecureField("Confirm password", text: $confirmPassword, prompt: Text("Confirm password"))
                        Text("Minimum length: \(minimum)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Update Password") {
                            Task { await model.resetPassword(newPassword) }
                        }
                        .disabled(newPassword != confirmPassword || newPassword.count < minimum)
                    }
                case .waitingForApproval:
                    Section {
                        Text("This device is waiting for administrator approval.")
                    }
                }

                if let error = model.authError {
                    Section { Text(error).foregroundStyle(.red) }
                }

                if !model.loginOptions.isEmpty {
                    Section("Single Sign-On") {
                        ForEach(model.loginOptions) { option in
                            Text(option.name)
                        }
                    }
                }
            }
            .navigationTitle("Technician Console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Diagnostics") { showDiagnostics = true }
                }
            }
            .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
            .onAppear {
                serverURL = model.settings.serverURL
                if let stored = model.keychain.readCredentials() {
                    username = stored.username
                    if model.settings.rememberPassword {
                        password = stored.password
                    }
                    if !stored.serverURL.isEmpty {
                        serverURL = stored.serverURL
                    }
                }
                Task { await model.prepareLogin() }
            }
            .safeAreaInset(edge: .bottom) {
                Text(AppVersion.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mfaTitle(_ challenge: MFAChallenge) -> String {
        switch challenge.type {
        case SHMFAType.emailRequired, SHMFAType.emailResend: return "Email Code"
        case SHMFAType.appSetupRequired: return "Set Up Authenticator"
        default: return "Authenticator Code"
        }
    }
}
