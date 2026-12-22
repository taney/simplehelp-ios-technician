import SwiftUI
import UIKit

struct ClipboardVaultSheet: View {
    @Environment(AppModel.self) private var model
    @ObservedObject var session: SessionClient
    var onDone: () -> Void

    @State private var typedValue = ""
    @State private var serverProperties: [MachineProperty] = []
    @State private var serverStatus = ""
    @State private var revealedKeys: Set<String> = []
    @State private var vaultEntries: [VaultEntry] = []
    @State private var editingEntry: VaultEntry?
    @State private var showEditor = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    clipboardAction("Send", icon: "arrow.up.doc") { session.sendClipboard(paste: false) }
                    clipboardAction("Send & Paste", icon: "doc.on.clipboard") { session.sendClipboard(paste: true) }
                    clipboardAction("Fetch", icon: "arrow.down.doc") { session.fetchClipboard() }
                    clipboardAction("Enter as Typed", icon: "keyboard") {
                        session.typeText(UIPasteboard.general.string ?? "")
                    }
                }
                Section("Type any value") {
                    TextField("Value to type on the remote machine", text: $typedValue, axis: .vertical)
                        .foregroundStyle(.white)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Enter as Typed") {
                        session.typeText(typedValue)
                    }
                    .disabled(typedValue.isEmpty)
                    .foregroundStyle(.white)
                }
                Section("Local clipboard") {
                    Text(localClipboardPreview)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                }
                if !session.clipboardText.isEmpty {
                    Section("Remote clipboard") {
                        Text(session.clipboardText)
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .textSelection(.enabled)
                    }
                }
                Section("Machine Properties (Server)") {
                    if !model.hasIntegrationAPIToken {
                        Text("Add an Integration API token in Settings to load Custom Machine Properties.")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.75))
                    } else if !serverStatus.isEmpty {
                        Text(serverStatus)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    ForEach(serverProperties) { property in
                        propertyRow(
                            title: property.key,
                            value: property.value,
                            secret: property.isSecret,
                            revealID: "server.\(property.key)"
                        )
                    }
                }
                Section("Saved for This Machine") {
                    if vaultEntries.isEmpty {
                        Text("No saved values for this machine yet.")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    ForEach(vaultEntries) { entry in
                        propertyRow(
                            title: entry.label,
                            value: entry.value,
                            secret: entry.maskAsPassword,
                            revealID: "vault.\(entry.id)"
                        )
                        .swipeActions {
                            Button("Edit") {
                                editingEntry = entry
                                showEditor = true
                            }
                            Button("Delete", role: .destructive) {
                                vaultEntries.removeAll { $0.id == entry.id }
                                model.keychain.saveVault(vaultEntries, machineID: session.launch.targetID)
                            }
                        }
                    }
                    Button("Add Saved Value") {
                        editingEntry = VaultEntry(label: "", value: "", maskAsPassword: true)
                        showEditor = true
                    }
                    .foregroundStyle(.white)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.09, green: 0.11, blue: 0.15))
            .navigationTitle("Clipboard & Vault")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: onDone)
                        .foregroundStyle(.white)
                }
            }
            .toolbarBackground(Color(red: 0.09, green: 0.11, blue: 0.15), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .presentationDetents([.large])
        .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
        .preferredColorScheme(.dark)
        .task { await load() }
        .sheet(isPresented: $showEditor) {
            VaultEntryEditor(entry: editingEntry ?? VaultEntry(label: "", value: "", maskAsPassword: true)) { saved in
                if let index = vaultEntries.firstIndex(where: { $0.id == saved.id }) {
                    vaultEntries[index] = saved
                } else {
                    vaultEntries.append(saved)
                }
                model.keychain.saveVault(vaultEntries, machineID: session.launch.targetID)
            }
        }
    }

    private var localClipboardPreview: String {
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Clipboard is empty" : text
    }

    private func load() async {
        vaultEntries = model.keychain.readVault(machineID: session.launch.targetID)
        guard model.hasIntegrationAPIToken else {
            serverProperties = []
            serverStatus = ""
            return
        }
        serverStatus = "Loading machine properties…"
        do {
            serverProperties = try await model.fetchServerMachineProperties(machineID: session.launch.targetID)
            serverStatus = serverProperties.isEmpty ? "No server properties for this machine." : ""
        } catch {
            serverProperties = []
            serverStatus = error.localizedDescription
        }
    }

    private func propertyRow(title: String, value: String, secret: Bool, revealID: String) -> some View {
        let revealed = revealedKeys.contains(revealID)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                if secret {
                    Button {
                        if revealed {
                            revealedKeys.remove(revealID)
                        } else {
                            revealedKeys.insert(revealID)
                        }
                    } label: {
                        Image(systemName: revealed ? "eye.slash" : "eye")
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealed ? "Hide value" : "Reveal value")
                }
            }
            Text(MachinePropertyMasking.displayValue(value, secret: secret, revealed: revealed))
                .font(.footnote.monospaced())
                .foregroundStyle(.white.opacity(0.9))
                .textSelection(.enabled)
            HStack {
                Button("Enter as Typed") { session.typeText(value) }
                Button("Copy") { UIPasteboard.general.string = value }
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .listRowBackground(Color(red: 0.14, green: 0.17, blue: 0.22))
    }

    private func clipboardAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .foregroundStyle(.white)
                Spacer()
            }
        }
        .listRowBackground(Color(red: 0.14, green: 0.17, blue: 0.22))
    }
}

private struct VaultEntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: VaultEntry
    var onSave: (VaultEntry) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Label", text: $entry.label)
                if entry.maskAsPassword {
                    SecureField("Value", text: $entry.value)
                } else {
                    TextField("Value", text: $entry.value)
                }
                Toggle("Mask as password", isOn: $entry.maskAsPassword)
            }
            .navigationTitle(entry.label.isEmpty ? "Saved Value" : entry.label)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(entry)
                        dismiss()
                    }
                    .disabled(entry.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
