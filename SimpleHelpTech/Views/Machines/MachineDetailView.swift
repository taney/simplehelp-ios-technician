import SwiftUI
import UIKit

struct MachineDetailView: View {
    @Environment(AppModel.self) private var model
    let machine: Machine

    @State private var detail: Machine
    @State private var hardware: HardwareInfo?
    @State private var monitoring: MonitoringInfo?
    @State private var notes = MachineNotes()
    @State private var properties: [MachineProperty] = []
    @State private var screenImage: UIImage?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var notesDraft = ""
    @State private var warningsDraft = ""
    @State private var isSavingNotes = false
    @State private var newPropertyKey = ""
    @State private var newPropertyValue = ""
    @State private var showToolRunner = false

    init(machine: Machine) {
        self.machine = machine
        _detail = State(initialValue: machine)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                actionRow
                screenPreview
                monitoringSection
                hardwareSection
                notesSection
                propertiesSection
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
            .padding()
        }
        .navigationTitle(detail.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $showToolRunner) {
            NavigationStack {
                ToolRunView(preselectedMachineIDs: [detail.machineID])
            }
        }
        .task {
            await load()
        }
        .refreshable {
            await load()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                OnlineBadge(online: detail.online)
                StatusBadge(text: detail.state, color: .cyan)
                if detail.sessionCount > 0 {
                    StatusBadge(text: "\(detail.sessionCount) active", color: .orange)
                }
            }
            labeled("Group", detail.groupPath)
            labeled("Hostname", detail.hostname)
            labeled("OS", detail.os)
            labeled("User", detail.consoleUser)
            labeled("WAN IP", detail.wanIP)
            labeled("Last seen", TimeFormat.relative(milliseconds: detail.lastRegistrationTime))
            labeled("Machine ID", detail.machineID)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                model.openRemote(machine: detail)
            } label: {
                Label("Remote Control", systemImage: "display")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button {
                model.openRemote(machine: detail, terminal: true)
            } label: {
                Label("Terminal", systemImage: "terminal")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                showToolRunner = true
            } label: {
                Label("Run Tool", systemImage: "wrench.and.screwdriver")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .labelStyle(.titleAndIcon)
    }

    private var screenPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Screen Preview")
                .font(.headline)
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.35))
                    .frame(minHeight: 180)
                if let screenImage {
                    Image(uiImage: screenImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Text(detail.online ? "No screen image yet" : "Machine is offline")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var monitoringSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Monitoring")
                .font(.headline)
            HStack(spacing: 10) {
                MetricGauge(title: "CPU", value: monitoring?.latestCpuPc, tint: .orange)
                MetricGauge(title: "Memory", value: monitoring?.latestMemoryPc, tint: .blue)
            }
            if let disks = monitoring?.disks, !disks.isEmpty {
                ForEach(disks, id: \.self) { disk in
                    MetricGauge(
                        title: disk.name,
                        value: disk.usedPercentage.map { Int($0.rounded()) },
                        tint: .purple
                    )
                }
            }
            if monitoring == nil {
                Text("Monitoring data is unavailable for this machine.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var hardwareSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hardware")
                .font(.headline)
            if let hardware {
                labeled("Manufacturer", hardware.manufacturer)
                labeled("Model", [hardware.modelName, hardware.modelIdentifier].filter { !$0.isEmpty }.joined(separator: " · "))
                labeled("Serial", hardware.serial)
                labeled("Memory", ByteFormat.string(hardware.totalMemory))
                ForEach(hardware.processors, id: \.self) { cpu in
                    labeled("CPU", "\(cpu.name)\(cpu.cores.map { " · \($0) cores" } ?? "")")
                }
                ForEach(hardware.disks, id: \.self) { disk in
                    labeled(disk.deviceName.isEmpty ? "Disk" : disk.deviceName, "\(ByteFormat.string(disk.capacity)) \(disk.type)")
                }
                ForEach(hardware.gpus, id: \.self) { gpu in
                    labeled("GPU", gpu.name)
                }
            } else {
                Text("Hardware inventory is unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
                .font(.headline)
            TextField("Warnings", text: $warningsDraft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $notesDraft)
                .frame(minHeight: 110)
                .padding(8)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button(isSavingNotes ? "Saving…" : "Save Notes") {
                Task { await saveNotes() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSavingNotes)
        }
    }

    private var propertiesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Properties")
                .font(.headline)
            if properties.isEmpty {
                Text("No machine properties.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(properties) { property in
                HStack {
                    VStack(alignment: .leading) {
                        Text(property.key).font(.subheadline.weight(.semibold))
                        Text(property.value).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        Task { await removeProperty(property.key) }
                    } label: {
                        Image(systemName: "trash")
                    }
                }
                .padding(.vertical, 4)
            }
            HStack {
                TextField("Key", text: $newPropertyKey)
                    .textFieldStyle(.roundedBorder)
                TextField("Value", text: $newPropertyValue)
                    .textFieldStyle(.roundedBorder)
                Button("Add") {
                    Task { await addProperty() }
                }
                .disabled(newPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
            Spacer()
        }
        .font(.subheadline)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            detail = try await model.apiClient.getMachine(id: machine.machineID)
        } catch {
            detail = machine
        }

        async let hardwareTask = model.apiClient.hardware(machineID: machine.machineID)
        async let monitoringTask = model.apiClient.monitoring(machineID: machine.machineID)
        async let notesTask = model.apiClient.notes(machineID: machine.machineID)
        async let propertiesTask = model.apiClient.properties(machineID: machine.machineID)
        async let screenTask = model.apiClient.screen(machineID: machine.machineID)

        hardware = try? await hardwareTask
        monitoring = try? await monitoringTask
        if let fetchedNotes = try? await notesTask {
            notes = fetchedNotes
            notesDraft = fetchedNotes.notes
            warningsDraft = fetchedNotes.warnings
        }
        properties = (try? await propertiesTask) ?? []
        if let screen = try? await screenTask {
            screenImage = ImageDecoder.image(from: screen)
        }
    }

    private func saveNotes() async {
        isSavingNotes = true
        defer { isSavingNotes = false }
        do {
            try await model.apiClient.setNotes(machineID: detail.machineID, notes: notesDraft, warnings: warningsDraft)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addProperty() async {
        let key = newPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try await model.apiClient.setProperty(machineID: detail.machineID, key: key, value: newPropertyValue)
            newPropertyKey = ""
            newPropertyValue = ""
            properties = (try? await model.apiClient.properties(machineID: detail.machineID)) ?? properties
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeProperty(_ key: String) async {
        do {
            try await model.apiClient.removeProperty(machineID: detail.machineID, key: key)
            properties.removeAll { $0.key == key }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
