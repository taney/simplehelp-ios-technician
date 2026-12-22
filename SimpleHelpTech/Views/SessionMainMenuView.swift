import SwiftUI

struct SessionMainMenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: SessionClient
    @State private var tab: MenuTab = .machines
    @State private var search = ""

    private enum MenuTab: String, CaseIterable, Identifiable {
        case machines, sessions, toolbox
        var id: String { rawValue }
        var title: String {
            switch self {
            case .machines: return "Machines"
            case .sessions: return "Sessions"
            case .toolbox: return "Toolbox"
            }
        }
    }

    var body: some View {
        let _ = model.consoleTick
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Menu", selection: $tab) {
                    ForEach(MenuTab.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding()

                switch tab {
                case .machines:
                    machineList
                case .sessions:
                    sessionList
                case .toolbox:
                    ToolboxBrowserView(machineID: session.launch.targetID)
                }
            }
            .background(Color(red: 0.09, green: 0.11, blue: 0.15))
            .navigationTitle(session.machineTitle.isEmpty ? session.launch.title : session.machineTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Console") {
                        dismiss()
                        model.closeSessionUI()
                    }
                }
            }
            .searchable(text: $search, prompt: "Search machines")
        }
        .task {
            await model.console.reloadMachines()
            await model.reloadToolbox()
        }
    }

    private var machineList: some View {
        List(machineRows) { row in
            switch row {
            case .folder(let node):
                Text(node.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.leading, CGFloat(node.depth) * 12)
            case .machine(let machine, let depth):
                machineRow(machine, depth: depth)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var machineRows: [MachineBrowserRow] {
        let roots = MachineGrouping.tree(from: filteredMachines)
        let matchingPaths = Set(MachineGrouping.allPaths(in: roots))
        return MachineGrouping.visibleRows(
            nodes: roots,
            collapsed: [],
            search: search,
            matchingPaths: matchingPaths
        )
    }

    private func machineRow(_ machine: RemoteMachine, depth: Int) -> some View {
        Button {
            dismiss()
            model.connect(to: machine)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(machine.displayName)
                        .foregroundStyle(.white)
                    Text(machine.os.isEmpty ? machine.groupPath : machine.os)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Text(machine.online ? "Online" : "Offline")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(machine.online ? Color.green : Color.secondary)
            }
            .padding(.leading, CGFloat(depth) * 12)
        }
        .disabled(!machine.online)
    }

    private var sessionList: some View {
        List {
            ForEach(model.localSessions) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).foregroundStyle(.white)
                        Text(item.status).font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Button(item.targetID == session.launch.targetID ? "Current" : "Switch") {
                        dismiss()
                        model.openSession(targetID: item.targetID, title: item.title)
                    }
                    .disabled(item.targetID == session.launch.targetID)
                    Button("End", role: .destructive) {
                        model.endLocalSession(item)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if model.localSessions.isEmpty {
                ContentUnavailableView("No active sessions", systemImage: "rectangle.on.rectangle")
            }
        }
    }

    private var filteredMachines: [RemoteMachine] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.console.machines }
        return model.console.machines.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.groupPath.localizedCaseInsensitiveContains(query)
                || $0.hostname.localizedCaseInsensitiveContains(query)
        }
    }
}

struct ToolboxBrowserView: View {
    @Environment(AppModel.self) private var model
    var machineID: String?
    @State private var selectedMachineID: String = ""
    @State private var machineSearch = ""
    @State private var showSettings = false
    @State private var picker: ToolboxPicker?
    @State private var cachedGroups: [String] = [MachineGrouping.allGroups]
    @State private var cachedSubgroups: [String] = []
    @AppStorage("toolbox.selectedGroup") private var selectedGroup = "All Groups"
    @AppStorage("toolbox.selectedSubgroup") private var selectedSubgroup = "All Sub-groups"

    private enum ToolboxPicker: String, Identifiable {
        case group, subgroup, machine
        var id: String { rawValue }
    }

    var body: some View {
        let _ = model.consoleTick
        List {
            if machineID == nil {
                Section("Target") {
                    pickerRow("Group", value: selectedGroup) { picker = .group }
                    if selectedGroup != MachineGrouping.allGroups {
                        pickerRow("Sub-group", value: selectedSubgroup) { picker = .subgroup }
                    }
                    TextField("Search machines", text: $machineSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    pickerRow("Machine", value: selectedMachineLabel) { picker = .machine }
                }
            }
            if !model.hasIntegrationAPIToken {
                Section {
                    Text("Add an Integration API token in Settings to load and run Toolbox items.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                    Button("Open Settings") { showSettings = true }
                }
            } else {
                Section {
                    Text(model.toolbox.status)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                    if let run = model.toolbox.lastRun {
                        Text(run.status).foregroundStyle(.white)
                        if !run.output.isEmpty {
                            Text(run.output)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
            }
            Section("Tools") {
                if model.toolbox.items.isEmpty && !model.toolbox.isLoading {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("No tools loaded", systemImage: "wrench.and.screwdriver")
                            .foregroundStyle(.white)
                        Text(model.toolbox.status)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(.vertical, 6)
                }
                ForEach(model.toolbox.items) { item in
                    Button {
                        let target = machineID ?? selectedMachineID
                        guard !target.isEmpty else { return }
                        Task { await model.runToolboxItem(item, machineID: target) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).foregroundStyle(.white)
                            Text([item.folder, item.type, item.targetOperatingSystem, item.notes, item.parameters].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    .disabled((machineID ?? selectedMachineID).isEmpty)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(red: 0.09, green: 0.11, blue: 0.15))
        .navigationTitle("Toolbox")
        .refreshable { await model.reloadToolbox() }
        .task {
            refreshCachedFilters()
            syncSelectedMachine()
            await model.reloadToolbox()
        }
        .onChange(of: model.console.machines.map { MachineGrouping.normalizedPath($0) }) { _, _ in
            refreshCachedFilters()
        }
        .onChange(of: selectedGroup) { _, _ in
            selectedSubgroup = MachineGrouping.defaultSubgroup(in: selectedGroup, from: model.console.machines)
            refreshCachedFilters()
            syncSelectedMachine()
        }
        .onChange(of: selectedSubgroup) { _, _ in
            syncSelectedMachine()
        }
        .onChange(of: machineSearch) { _, _ in
            syncSelectedMachine()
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
            case .machine:
                SearchableMachineSheet(machines: filteredTargetMachines, selection: selectedMachineID) { choice in
                    selectedMachineID = choice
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
    }

    private var selectedMachineLabel: String {
        filteredTargetMachines.first(where: { $0.machineID == selectedMachineID })?.displayName ?? "Choose a machine"
    }

    private var filteredTargetMachines: [RemoteMachine] {
        MachineGrouping.machines(
            model.console.machines,
            group: selectedGroup,
            subgroup: selectedGroup == MachineGrouping.allGroups ? MachineGrouping.allSubgroups : selectedSubgroup,
            search: machineSearch
        )
    }

    private func pickerRow(_ title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.white)
                Spacer()
                Text(value)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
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

    private func syncSelectedMachine() {
        if !selectedMachineID.isEmpty,
           filteredTargetMachines.contains(where: { $0.machineID == selectedMachineID }) {
            return
        }
        selectedMachineID = filteredTargetMachines.first(where: \.online)?.machineID ?? ""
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
                        Text(option).foregroundStyle(.white)
                        Spacer()
                        if option == selection {
                            Image(systemName: "checkmark").foregroundStyle(.white)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.09, green: 0.11, blue: 0.15))
            .navigationTitle(title)
            .searchable(text: $query, prompt: "Search \(title.lowercased())")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
        .preferredColorScheme(.dark)
    }

    private var filtered: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return options }
        return options.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }
}

private struct SearchableMachineSheet: View {
    let machines: [RemoteMachine]
    let selection: String
    var onChoose: (String) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(filtered) { machine in
                Button {
                    onChoose(machine.machineID)
                    dismiss()
                } label: {
                    HStack {
                        Circle()
                            .fill(machine.online ? Color.green : Color.secondary)
                            .frame(width: 8, height: 8)
                        Text(machine.displayName).foregroundStyle(.white)
                        Spacer()
                        Text(machine.online ? "Online" : "Offline")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                        if machine.machineID == selection {
                            Image(systemName: "checkmark").foregroundStyle(.white)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.09, green: 0.11, blue: 0.15))
            .navigationTitle("Machine")
            .searchable(text: $query, prompt: "Search machines")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
        .preferredColorScheme(.dark)
    }

    private var filtered: [RemoteMachine] {
        MachineGrouping.filteredMachines(machines, search: query, onlineOnly: false)
    }
}
