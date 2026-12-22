import SwiftUI

struct MachineBrowserView: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedMachine: RemoteMachine?
    @State private var search = ""
    @State private var onlineOnly = false
    @State private var groupFilter = "All groups"

    var body: some View {
        let _ = model.consoleTick
        List(selection: $selectedMachine) {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(model.console.connectionDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !model.console.isReady {
                        Button("Retry") {
                            model.console.retry()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            ForEach(filtered) { machine in
                NavigationLink(value: machine) {
                    MachineCard(machine: machine)
                }
                .tag(machine)
                .swipeActions {
                    Button("Connect") {
                        model.openSession(targetID: machine.machineID, title: machine.displayName)
                    }
                    .tint(.accentColor)
                }
            }
        }
        .navigationTitle("Machines")
        .navigationDestination(for: RemoteMachine.self) { machine in
            MachineInspectorView(machine: machine)
        }
        .searchable(text: $search, prompt: "Search machines")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Online only", isOn: $onlineOnly)
                    Picker("Group", selection: $groupFilter) {
                        Text("All groups").tag("All groups")
                        ForEach(groups, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .refreshable { await model.console.reloadMachines() }
        .overlay {
            if model.console.machines.isEmpty {
                ContentUnavailableView("No machines", systemImage: "desktopcomputer", description: Text(model.console.connectionDetail))
            }
        }
    }

    private var statusTitle: String {
        if model.console.isReady { return "Console connected" }
        if model.console.connectionDetail.localizedCaseInsensitiveContains("fail")
            || model.console.connectionDetail.localizedCaseInsensitiveContains("closed")
            || model.console.connectionDetail.localizedCaseInsensitiveContains("error") {
            return "Connection error"
        }
        if model.console.connectionDetail.localizedCaseInsensitiveContains("auth")
            || model.console.connectionDetail.localizedCaseInsensitiveContains("credential") {
            return "Authenticating"
        }
        return "Connecting"
    }

    private var groups: [String] {
        Array(Set(model.console.machines.map(\.groupPath))).sorted()
    }

    private var filtered: [RemoteMachine] {
        model.console.machines.filter { machine in
            if onlineOnly && !machine.online { return false }
            if groupFilter != "All groups" && machine.groupPath != groupFilter { return false }
            if search.isEmpty { return true }
            return [machine.displayName, machine.hostname, machine.os, machine.consoleUser, machine.machineID, machine.groupPath]
                .joined(separator: " ")
                .localizedCaseInsensitiveContains(search)
        }
        .sorted { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }
}

struct MachineCard: View {
    let machine: RemoteMachine

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: osIcon)
                .font(.title2)
                .foregroundStyle(machine.online ? Color.accentColor : .secondary)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(machine.displayName).font(.headline)
                    Spacer()
                    Text(machine.online ? "Online" : "Offline")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(machine.online ? .green : .secondary)
                }
                Text(machine.groupPath).font(.caption).foregroundStyle(.secondary)
                HStack {
                    if !machine.os.isEmpty { Text(machine.os) }
                    if !machine.consoleUser.isEmpty { Text(machine.consoleUser) }
                    if machine.sessionCount > 0 { Text("In session") }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var osIcon: String {
        let os = machine.os.lowercased()
        if os.contains("win") { return "pc"}
        if os.contains("mac") || os.contains("os x") { return "laptopcomputer" }
        if os.contains("linux") { return "terminal" }
        return "desktopcomputer"
    }
}

struct MachineInspectorView: View {
    @Environment(AppModel.self) private var model
    let machine: RemoteMachine

    var body: some View {
        List {
            Section {
                Button {
                    model.openSession(targetID: machine.machineID, title: machine.displayName)
                } label: {
                    Label("Connect", systemImage: "display")
                }
                .disabled(!machine.online)
            }
            Section("Details") {
                labeled("Status", machine.online ? "Online" : "Offline")
                labeled("Group", machine.groupPath)
                labeled("OS", machine.os)
                labeled("User", machine.consoleUser)
                labeled("Hostname", machine.hostname)
                labeled("WAN IP", machine.wanIP)
                labeled("Machine ID", machine.machineID)
            }
        }
        .navigationTitle(machine.displayName)
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value.isEmpty ? "—" : value)
        }
    }
}
