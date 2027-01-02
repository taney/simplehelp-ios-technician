import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showDiagnostics = false
    @State private var logCopyConfirmation = ""
    @State private var logExportURL: URL?
    @State private var integrationToken = ""
    @State private var tokenSaved = false
    @AppStorage(ViewOnlySettings.defaultsKey) private var connectViewOnlyByDefault = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance Mode", selection: Binding(
                    get: { model.settings.appearanceMode },
                    set: { model.settings.appearanceMode = $0 }
                )) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                ForEach(ColorTheme.allCases) { theme in
                    Button {
                        model.settings.colorTheme = theme
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(theme.accent)
                                .frame(width: 18, height: 18)
                                .overlay {
                                    Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                                }
                            Text(theme.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            if model.settings.colorTheme == theme {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                }
                Text("Heart Pressed is the default palette. Appearance Mode follows the iPhone when set to System.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Account") {
                Text(model.console.user?.displayName ?? model.keychain.readCredentials()?.username ?? "Technician")
                Text(model.settings.normalizedServerURL.absoluteString)
                    .foregroundStyle(.secondary)
                Button("Sign Out", role: .destructive) {
                    Task { await model.logout() }
                }
            }
            Section("Remote Sessions") {
                Toggle("Always start sessions in View-Only mode", isOn: $connectViewOnlyByDefault)
                Text("Off by default. New sessions start with control unless you turn this on or choose Connect View-Only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                Button(logCopyConfirmation.isEmpty ? "Copy All Diagnostic Logs" : logCopyConfirmation) {
                    DiagnosticExport.refreshHeader(serverHost: model.settings.host)
                    UIPasteboard.general.string = DiagnosticsLog.shared.exportText()
                    let count = DiagnosticsLog.shared.copyLineCount()
                    logCopyConfirmation = "Copied \(count) lines"
                    DiagnosticsLog.shared.log("diagnostics", "Copied \(count) diagnostic lines from Settings")
                }
                Button("Copy Logs for Export") {
                    DiagnosticExport.refreshHeader(serverHost: model.settings.host)
                    UIPasteboard.general.string = DiagnosticsLog.shared.exportText()
                    let count = DiagnosticsLog.shared.copyLineCount()
                    logCopyConfirmation = "Copied \(count) lines"
                    DiagnosticsLog.shared.log("diagnostics", "Copied \(count) diagnostic lines for export from Settings")
                }
                Button("View Logs") { showDiagnostics = true }
                Button("Clear Logs", role: .destructive) {
                    DiagnosticsLog.shared.clear()
                    logCopyConfirmation = ""
                    logExportURL = DiagnosticExport.writeTemporaryFile()
                }
                Text("Logs stay on this device across disconnects. Passwords, session tokens, and auth headers are removed before copy or export.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .fullScreenCover(isPresented: $showDiagnostics) { DiagnosticsView() }
        .onAppear {
            integrationToken = model.keychain.readIntegrationAPIToken() ?? ""
            tokenSaved = !integrationToken.isEmpty
            logExportURL = DiagnosticExport.writeTemporaryFile()
        }
    }
}
