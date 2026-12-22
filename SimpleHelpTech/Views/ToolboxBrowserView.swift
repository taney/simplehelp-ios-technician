import SwiftUI

struct ToolboxBrowserView: View {
    @Environment(AppModel.self) private var model
    var machineID: String?
    @State private var selection = ToolboxMachineSelection()
    @State private var selectedToolID = ""
    @State private var showSettings = false
    @State private var picker: ToolboxPicker?
    @State private var cachedGroups: [String] = [MachineGrouping.allGroups]
    @State private var cachedSubgroups: [String] = []
    @State private var confirmBatchRun = false
    @State private var showBatchResults = false
    @AppStorage("toolbox.selectedGroup") private var selectedGroup = "All Groups"
    @AppStorage("toolbox.selectedSubgroup") private var selectedSubgroup = "All Sub-groups"

    private enum ToolboxPicker: String, Identifiable {
        case group, subgroup
        var id: String { rawValue }
    }

    var body: some View {
        let _ = model.consoleTick
        Group {
            if machineID == nil {
                consoleToolbox
            } else {
                sessionToolbox
            }
        }
        .navigationTitle("Toolbox")
        .refreshable { await model.reloadToolbox() }
        .task {
            refreshCachedFilters()
            await model.reloadToolbox()
        }
        .onChange(of: model.console.machines.map { MachineGrouping.normalizedPath($0) }) { _, _ in
            refreshCachedFilters()
            selection.preserveAcrossRefresh(model.console.machines)
        }
        .onChange(of: selectedGroup) { _, _ in
            selectedSubgroup = MachineGrouping.defaultSubgroup(in: selectedGroup, from: model.console.machines)
            refreshCachedFilters()
        }
        .sheet(item: $picker) { kind in
            switch kind {
            case .group:
                SearchableOptionSheet(title: "Group", options: cachedGroups, selection: selectedGroup) { choice in
                    selectedGroup = choice
                    picker = nil
                }
            case .subgroup:
                SearchableOptionSheet(title: "Sub-group", options: cachedSubgroups, selection: selectedSubgroup) { choice in
                    selectedSubgroup = choice
                    picker = nil
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showSettings = false }
                        }
                    }
            }
            .environment(model)
        }
        .sheet(isPresented: $showBatchResults) {
            ToolboxBatchResultsView(tool: selectedTool)
                .environment(model)
        }
        .alert(batchConfirmTitle, isPresented: $confirmBatchRun) {
            Button("Cancel", role: .cancel) {}
            Button("Run") {
                Task { await startBatchRun() }
            }
        } message: {
            Text("This will run \(selectedTool?.name ?? "the selected tool") on \(selection.selectedCount) machines.")
        }
    }

    private var consoleToolbox: some View {
        List {
            targetSection
            tokenSection
            machineSection
            toolSection
        }
        .safeAreaInset(edge: .bottom) {
            runBar
        }
    }

    private var sessionToolbox: some View {
        List {
            tokenSection
            if let run = model.toolbox.lastRun {
                Section("Last Run") {
                    Text(run.status)
                    if !run.output.isEmpty {
                        Text(run.output)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            toolSection
        }
    }

    private var targetSection: some View {
        Section("Target") {
            pickerRow("Group", value: selectedGroup) { picker = .group }
            if selectedGroup != MachineGrouping.allGroups {
                pickerRow("Sub-group", value: selectedSubgroup) { picker = .subgroup }
            }
            TextField("Search machines", text: $selection.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button("Select All Online") {
                    selection.selectAllOnline(from: visibleMachines)
                }
                .disabled(visibleMachines.isEmpty)
                Spacer()
                Button("Clear") {
                    selection.clear()
                }
                .disabled(selection.selectedIDs.isEmpty)
            }
            Toggle("Include Offline", isOn: Binding(
                get: { selection.includeOffline },
                set: { selection.setIncludeOffline($0, visible: visibleMachines) }
            ))
        }
    }

    @ViewBuilder
    private var tokenSection: some View {
        if !model.hasIntegrationAPIToken {
            Section {
                Text("Add an Integration API token in Settings to load and run Toolbox items.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Open Settings") { showSettings = true }
            }
        } else if machineID != nil {
            Section {
                Text(model.toolbox.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var machineSection: some View {
        Section("Machines") {
            if visibleMachines.isEmpty {
                Text("No machines match the current Group, Sub-group, and search.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(visibleMachines) { machine in
                Button {
                    selection.toggle(machine)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selection.selectedIDs.contains(machine.machineID) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection.selectedIDs.contains(machine.machineID) ? Color.accentColor : .secondary)
                            .imageScale(.large)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(machine.displayName)
                                .foregroundStyle(.primary)
                            Text(machine.hostname.isEmpty ? machine.groupPath : machine.hostname)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(machine.online ? "Online" : "Offline")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((machine.online ? Color.green : Color.secondary).opacity(0.16), in: Capsule())
                            .foregroundStyle(machine.online ? Color.green : Color.secondary)
                    }
                }
                .disabled(!selection.includeOffline && !machine.online && !selection.selectedIDs.contains(machine.machineID))
            }
        }
    }

    private var toolSection: some View {
        Section("Tools") {
            if model.toolbox.items.isEmpty && !model.toolbox.isLoading {
                VStack(alignment: .leading, spacing: 8) {
                    Label("No tools loaded", systemImage: "wrench.and.screwdriver")
                    Text(model.toolbox.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            ForEach(model.toolbox.items) { item in
                Button {
                    if let machineID {
                        Task { await model.runToolboxItem(item, machineID: machineID) }
                    } else {
                        selectedToolID = item.id
                    }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .foregroundStyle(.primary)
                            Text([item.folder, item.type, item.targetOperatingSystem, item.notes, item.parameters].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if machineID == nil, selectedToolID == item.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .disabled(machineID == nil && !model.hasIntegrationAPIToken)
            }
        }
    }

    private var runBar: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selection.runButtonTitle)
                        .font(.headline)
                    Text(selectedTool?.name ?? "Choose a tool")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(selection.runButtonTitle) {
                    requestBatchRun()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canRunBatch)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var visibleMachines: [RemoteMachine] {
        selection.visibleMachines(
            from: model.console.machines,
            group: selectedGroup,
            subgroup: selectedGroup == MachineGrouping.allGroups ? MachineGrouping.allSubgroups : selectedSubgroup
        )
    }

    private var selectedTool: ToolboxItem? {
        model.toolbox.items.first(where: { $0.id == selectedToolID })
    }

    private var canRunBatch: Bool {
        model.hasIntegrationAPIToken && selectedTool != nil && selection.selectedCount > 0 && !model.toolbox.isBatchRunning
    }

    private var batchConfirmTitle: String {
        "Run \(selectedTool?.name ?? "tool") on \(selection.selectedCount) machines?"
    }

    private func pickerRow(_ title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func refreshCachedFilters() {
        cachedGroups = MachineGrouping.stableOptions(
            previous: cachedGroups,
            next: MachineGrouping.topLevelGroups(from: model.console.machines)
        )
        cachedSubgroups = MachineGrouping.stableOptions(
            previous: cachedSubgroups,
            next: MachineGrouping.subgroupOptions(in: selectedGroup, from: model.console.machines)
        )
        if selectedGroup != MachineGrouping.allGroups,
           !cachedSubgroups.contains(selectedSubgroup) {
            selectedSubgroup = MachineGrouping.defaultSubgroup(in: selectedGroup, from: model.console.machines)
        }
    }

    private func requestBatchRun() {
        guard canRunBatch else { return }
        if selection.selectedCount >= 2 {
            confirmBatchRun = true
        } else {
            Task { await startBatchRun() }
        }
    }

    private func startBatchRun() async {
        guard let tool = selectedTool else { return }
        let ids = selection.orderedSelectedIDs(from: model.console.machines)
        showBatchResults = true
        await model.runToolboxBatch(tool, machineIDs: ids)
    }
}

struct ToolboxBatchResultsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var tool: ToolboxItem?
    @State private var expanded: Set<String> = []

    var body: some View {
        let _ = model.consoleTick
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.toolbox.batchSummary)
                            .font(.title3.weight(.semibold))
                        if model.toolbox.isBatchRunning {
                            ProgressView(
                                value: Double(model.toolbox.batchCompletedCount),
                                total: Double(max(model.toolbox.batchRuns.count, 1))
                            )
                            Text("Running \(model.toolbox.batchToolName)…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(model.toolbox.batchToolName.isEmpty ? (tool?.name ?? "Toolbox") : model.toolbox.batchToolName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Machines") {
                    ForEach(model.toolbox.batchRuns) { run in
                        Button {
                            if expanded.contains(run.machineID) {
                                expanded.remove(run.machineID)
                            } else {
                                expanded.insert(run.machineID)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(run.displayName)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(run.state.rawValue.capitalized)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(stateColor(run.state))
                                }
                                if expanded.contains(run.machineID) {
                                    Text(run.detailText.isEmpty ? "No output yet." : run.detailText)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Batch Run Results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Retry Failed") {
                        guard let tool else { return }
                        Task { await model.retryFailedToolboxBatch(tool) }
                    }
                    .disabled(tool == nil || model.toolbox.batchFailedCount == 0 || model.toolbox.isBatchRunning)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func stateColor(_ state: ToolboxBatchMachineState) -> Color {
        switch state {
        case .queued: return .secondary
        case .running: return .accentColor
        case .succeeded: return .green
        case .failed: return .red
        }
    }
}

private struct SearchableOptionSheet: View {
    let title: String
    let options: [String]
    let selection: String
    var onChoose: (String) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(filtered, id: \.self) { option in
                Button {
                    onChoose(option)
                    dismiss()
                } label: {
                    HStack {
                        Text(option).foregroundStyle(.primary)
                        Spacer()
                        if option == selection {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .searchable(text: $query, prompt: "Search \(title.lowercased())")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var filtered: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return options }
        return options.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }
}
