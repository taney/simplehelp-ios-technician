import SwiftUI

struct ToolboxView: View {
    var body: some View {
        ToolRunView(preselectedMachineIDs: [])
    }
}

struct ToolRunView: View {
    @Environment(AppModel.self) private var model
    var preselectedMachineIDs: [String]

    @State private var technicians: [TechnicianAccount] = []
    @State private var tools: [ToolboxItem] = []
    @State private var machines: [Machine] = []
    @State private var selectedTool: ToolboxItem?
    @State private var selectedMachineIDs: Set<String> = []
    @State private var username = ""
    @State private var search = ""
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var isRunning = false
    @State private var runID: String?
    @State private var status: ToolRunStatus?
    @State private var output: ToolRunOutput?
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section("Technician") {
                if technicians.isEmpty {
                    TextField("Technician username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    Picker("Run as", selection: $username) {
                        ForEach(technicians.filter(\.enabled)) { tech in
                            Text(tech.displayName.isEmpty ? tech.username : "\(tech.displayName) (\(tech.username))")
                                .tag(tech.username)
                        }
                    }
                }
            }

            Section("Tool") {
                if tools.isEmpty {
                    Text("No toolbox scripts are visible for this technician.")
                        .foregroundStyle(.secondary)
                }
                ForEach(filteredTools) { tool in
                    Button {
                        selectedTool = tool
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tool.name).foregroundStyle(.primary)
                                Text([tool.type, tool.targetOperatingSystem].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedTool?.id == tool.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }

            Section("Target Machines") {
                ForEach(filteredMachines) { machine in
                    Button {
                        if selectedMachineIDs.contains(machine.machineID) {
                            selectedMachineIDs.remove(machine.machineID)
                        } else {
                            selectedMachineIDs.insert(machine.machineID)
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(machine.displayName).foregroundStyle(.primary)
                                Text(machine.groupPath).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            OnlineBadge(online: machine.online)
                            Image(systemName: selectedMachineIDs.contains(machine.machineID) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedMachineIDs.contains(machine.machineID) ? Color.accentColor : Color.secondary)
                        }
                    }
                }
            }

            Section {
                Button(isRunning ? "Running…" : "Run Tool") {
                    Task { await runSelectedTool() }
                }
                .disabled(isRunning || selectedTool == nil || selectedMachineIDs.isEmpty || username.isEmpty)
            }

            if let status {
                Section("Status") {
                    Text(status.complete ? "Complete" : "Running")
                    Text("Elapsed \(TimeFormat.duration(milliseconds: status.elapsedTimeMs))")
                        .foregroundStyle(.secondary)
                    ForEach(status.machines) { machine in
                        HStack {
                            Text(machine.machineName)
                            Spacer()
                            if machine.complete {
                                Text(machine.returnCode.map { "exit \($0)" } ?? "done")
                                    .foregroundStyle((machine.returnCode ?? 0) == 0 ? .green : .orange)
                            } else {
                                ProgressView()
                            }
                        }
                    }
                }
            }

            if let output {
                Section("Console Output") {
                    ForEach(output.machines) { machine in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(machine.machineID).font(.caption.weight(.semibold))
                            if !machine.preLaunchError.isEmpty {
                                Text(machine.preLaunchError).foregroundStyle(.red)
                            }
                            if !machine.stdout.isEmpty {
                                Text(machine.stdout)
                                    .font(.system(.caption, design: .monospaced))
                            }
                            if !machine.stderr.isEmpty {
                                Text(machine.stderr)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(preselectedMachineIDs.isEmpty ? "Toolbox" : "Run Tool")
        .searchable(text: $search, prompt: "Filter tools or machines")
        .refreshable { await load() }
        .task {
            selectedMachineIDs = Set(preselectedMachineIDs)
            username = model.settings.technicianUsername
            await load()
        }
        .onDisappear {
            pollTask?.cancel()
        }
        .onChange(of: username) { _, newValue in
            model.settings.technicianUsername = newValue
            Task { await loadTools() }
        }
    }

    private var filteredTools: [ToolboxItem] {
        guard !search.isEmpty else { return tools }
        return tools.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.notes.localizedCaseInsensitiveContains(search) }
    }

    private var filteredMachines: [Machine] {
        let onlineFirst = machines.sorted { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
        guard !search.isEmpty else { return onlineFirst }
        return onlineFirst.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) || $0.machineID.localizedCaseInsensitiveContains(search)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            technicians = (try? await model.apiClient.listTechnicians()) ?? []
            if username.isEmpty {
                username = technicians.first(where: \.enabled)?.username ?? technicians.first?.username ?? ""
            }
            machines = try await model.apiClient.listMachines()
            await loadTools()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadTools() async {
        guard !username.isEmpty else {
            tools = []
            return
        }
        do {
            tools = try await model.apiClient.listTools(username: username)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSelectedTool() async {
        guard let selectedTool else { return }
        isRunning = true
        errorMessage = nil
        status = nil
        output = nil
        defer { isRunning = false }
        do {
            let id = try await model.apiClient.runTool(
                username: username,
                toolID: selectedTool.toolID,
                machineIDs: Array(selectedMachineIDs)
            )
            runID = id
            await poll(runID: id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func poll(runID: String) async {
        pollTask?.cancel()
        for _ in 0..<90 {
            do {
                let latest = try await model.apiClient.toolStatus(runID: runID)
                status = latest
                output = try? await model.apiClient.toolOutput(runID: runID)
                if latest.complete { return }
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
