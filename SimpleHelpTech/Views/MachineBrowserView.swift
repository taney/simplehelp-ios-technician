import SwiftUI
import UIKit

struct MachineBrowserView: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedMachine: RemoteMachine?
    @State private var search = ""
    @State private var onlineOnly = false
    @State private var inspectorMachine: RemoteMachine?
    @State private var collapsedGroups: Set<String> = []
    @State private var groupsInitialized = false

    var body: some View {
        let _ = model.consoleTick
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(model.console.connectionDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(AppVersion.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.console.lastError != nil || (!model.console.isReady && !model.console.isReconnecting && !model.console.isPaused) {
                        Button("Retry") {
                            model.console.retry()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            if !model.localSessions.isEmpty {
                Section("Open Sessions") {
                    ForEach(model.localSessions) { session in
                        Button {
                            model.switchToSession(session)
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(sessionStatusColor(session))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(session.status)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("Switch")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .swipeActions {
                            Button("Close", role: .destructive) {
                                model.endLocalSession(session)
                            }
                        }
                    }
                    if let message = model.sessionLimitMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let pinned = model.favorites.pinnedMachines(from: model.console.machines)
                let recent = model.favorites.recentMachines(from: model.console.machines)
                if !pinned.isEmpty || !recent.isEmpty {
                    Section("Pinned & Recent") {
                        ForEach(pinned) { machine in
                            compactMachineRow(machine, pinned: true)
                        }
                        ForEach(recent) { machine in
                            compactMachineRow(machine, pinned: false)
                        }
                    }
                }
            }
            ForEach(visibleRows) { row in
                switch row {
                case .folder(let node):
                    Button {
                        toggle(node.path)
                    } label: {
                        HStack(spacing: 8) {
                            Color.clear.frame(width: CGFloat(node.depth) * 16)
                            Image(systemName: isExpanded(node.path) ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 12)
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.secondary)
                            Text(node.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer()
                            Text(node.badge)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.18), in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                case .machine(let machine, let depth):
                    MachineRow(
                        machine: machine,
                        pinned: model.favorites.isPinned(machine.machineID),
                        onConnect: {
                            selectedMachine = machine
                            model.connect(to: machine)
                        },
                        onConnectViewOnly: {
                            selectedMachine = machine
                            model.connect(to: machine, viewOnly: true)
                        },
                        onDetails: {
                            selectedMachine = machine
                            inspectorMachine = model.console.liveMachine(id: machine.machineID) ?? machine
                        },
                        onTogglePin: {
                            model.favorites.togglePin(machine.machineID)
                        }
                    )
                    .padding(.leading, CGFloat(depth) * 16)
                    .contextMenu {
                        if machine.online {
                            Button("Connect") {
                                selectedMachine = machine
                                model.connect(to: machine)
                            }
                            Button("Connect View-Only") {
                                selectedMachine = machine
                                model.connect(to: machine, viewOnly: true)
                            }
                        }
                        Button("Details") {
                            selectedMachine = machine
                            inspectorMachine = model.console.liveMachine(id: machine.machineID) ?? machine
                        }
                    }
                }
            }
        }
        .navigationTitle("Machines")
        .navigationDestination(item: $inspectorMachine) { machine in
            MachineInspectorView(machine: model.console.liveMachine(id: machine.machineID) ?? machine)
        }
        .searchable(text: $search, prompt: "Search machines")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Online only", isOn: $onlineOnly)
                    Button("Expand All") { expandAll() }
                    Button("Collapse All") { collapseAll() }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .refreshable { await model.console.reloadMachines(force: true) }
        .modifier(MachineListScrollPause())
        .overlay {
            if model.console.machines.isEmpty {
                ContentUnavailableView("No machines", systemImage: "desktopcomputer", description: Text(model.console.connectionDetail))
            }
        }
        .onAppear { initializeCollapsedStateIfNeeded() }
        .onChange(of: model.console.machines.count) { _, _ in
            initializeCollapsedStateIfNeeded()
        }
        .animation(.easeInOut(duration: 0.2), value: collapsedGroups)
        .animation(.easeInOut(duration: 0.2), value: search)
    }

    private var filteredMachines: [RemoteMachine] {
        MachineGrouping.filteredMachines(model.console.machines, search: search, onlineOnly: onlineOnly)
    }

    private var tree: [MachineGroupNode] {
        MachineGrouping.tree(from: filteredMachines)
    }

    private var matchingPaths: Set<String> {
        Set(MachineGrouping.allPaths(in: tree))
    }

    private var visibleRows: [MachineBrowserRow] {
        MachineGrouping.visibleRows(nodes: tree, collapsed: collapsedGroups, search: search, matchingPaths: matchingPaths)
    }

    private func isExpanded(_ path: String) -> Bool {
        MachineGrouping.isExpanded(path: path, collapsed: collapsedGroups, search: search, matchingPaths: matchingPaths)
    }

    private func toggle(_ path: String) {
        if collapsedGroups.contains(path) {
            collapsedGroups.remove(path)
        } else {
            collapsedGroups.insert(path)
        }
        MachineGrouping.saveCollapsedPaths(collapsedGroups)
    }

    private func expandAll() {
        collapsedGroups.removeAll()
        MachineGrouping.saveCollapsedPaths(collapsedGroups)
    }

    private func collapseAll() {
        collapsedGroups = Set(MachineGrouping.allPaths(in: MachineGrouping.tree(from: model.console.machines)))
        MachineGrouping.saveCollapsedPaths(collapsedGroups)
    }

    private func initializeCollapsedStateIfNeeded() {
        guard !model.console.machines.isEmpty else { return }
        if let stored = MachineGrouping.loadCollapsedPaths() {
            collapsedGroups = stored
            groupsInitialized = true
            return
        }
        guard !groupsInitialized else { return }
        collapsedGroups = MachineGrouping.defaultCollapsedPaths(for: MachineGrouping.tree(from: model.console.machines))
        MachineGrouping.saveCollapsedPaths(collapsedGroups)
        groupsInitialized = true
    }

    private func compactMachineRow(_ machine: RemoteMachine, pinned: Bool) -> some View {
        Button {
            selectedMachine = machine
            model.connect(to: machine)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: pinned ? "pin.fill" : "clock")
                    .foregroundStyle(pinned ? Color.accentColor : .secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(machine.groupPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(machine.online ? "Online" : "Offline")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(machine.online ? .green : .secondary)
            }
        }
        .disabled(!machine.online)
        .swipeActions {
            Button(pinned ? "Unpin" : "Pin") {
                model.favorites.togglePin(machine.machineID)
            }
            .tint(.accentColor)
        }
    }

    private func sessionStatusColor(_ session: LocalRemoteSession) -> Color {
        let live = model.liveSessions[session.targetID]
        if live?.connectionFailed == true { return .red }
        if live?.status == "Connected" { return .green }
        return .orange
    }

    private var statusTitle: String {
        if model.console.isReady { return "Console connected" }
        if model.console.isReconnecting { return "Reconnecting" }
        if model.console.isPaused { return "Console paused" }
        if model.console.lastError != nil { return "Connection error" }
        if model.console.connectionDetail.localizedCaseInsensitiveContains("auth")
            || model.console.connectionDetail.localizedCaseInsensitiveContains("credential") {
            return "Authenticating"
        }
        return "Connecting"
    }
}

private struct MachineListScrollPause: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                let scrolling = phase == .interacting || phase == .decelerating
                model.console.setMachineListScrolling(scrolling)
            }
        } else {
            content
        }
    }
}

struct MachineRow: View {
    let machine: RemoteMachine
    var pinned: Bool = false
    let onConnect: () -> Void
    var onConnectViewOnly: () -> Void = {}
    let onDetails: () -> Void
    var onTogglePin: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Button(action: onConnect) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: osIcon)
                            .font(.title3)
                            .foregroundStyle(machine.online ? Color.accentColor : .secondary)
                            .frame(width: 28)
                        Text(machine.displayName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!machine.online)
                Button(action: onTogglePin) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.accentColor : .secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(pinned ? "Unpin \(machine.displayName)" : "Pin \(machine.displayName)")
                Text(machine.online ? "Online" : "Offline")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(machine.online ? .green : .secondary)
            }

            HStack(spacing: 8) {
                Text(metaLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if machine.online {
                    Button("Connect", action: onConnect)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                Button(action: onDetails) {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Details for \(machine.displayName)")
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button(pinned ? "Unpin" : "Pin", action: onTogglePin)
                .tint(.accentColor)
            if machine.online {
                Button("Connect", action: onConnect)
                    .tint(.green)
            }
        }
        .contextMenu {
            if machine.online {
                Button("Connect", action: onConnect)
                Button("Connect View-Only", action: onConnectViewOnly)
            }
        }
    }

    private var metaLine: String {
        var parts: [String] = []
        if !machine.os.isEmpty { parts.append(machine.os) }
        if !machine.consoleUser.isEmpty { parts.append(machine.consoleUser) }
        if machine.sessionCount > 0 { parts.append("In session") }
        return parts.isEmpty ? machine.hostname : parts.joined(separator: " · ")
    }

    private var osIcon: String {
        let os = machine.os.lowercased()
        if os.contains("win") { return "pc" }
        if os.contains("mac") || os.contains("os x") { return "laptopcomputer" }
        if os.contains("linux") { return "terminal" }
        return "desktopcomputer"
    }
}

struct MachineInspectorView: View {
    @Environment(AppModel.self) private var model
    let machine: RemoteMachine
    @State private var liveMachine: RemoteMachine?
    @State private var lanIPs: [String] = []
    @State private var lanStatus = ""
    @State private var copiedLabel = ""
    @State private var disks: [DiskVolume] = []
    @State private var diskStatus = ""

    private var current: RemoteMachine {
        liveMachine ?? model.console.liveMachine(id: machine.machineID) ?? machine
    }

    var body: some View {
        List {
            Section {
                Button {
                    model.connect(to: current)
                } label: {
                    Label("Connect", systemImage: "display")
                }
                .disabled(!current.online)
                Button {
                    model.connect(to: current, viewOnly: true)
                } label: {
                    Label("Connect View-Only", systemImage: "eye")
                }
                .disabled(!current.online)
                Button {
                    model.favorites.togglePin(machine.machineID)
                } label: {
                    Label(
                        model.favorites.isPinned(current.machineID) ? "Unpin Machine" : "Pin Machine",
                        systemImage: model.favorites.isPinned(current.machineID) ? "pin.slash" : "pin"
                    )
                }
            }
            Section("Device Information") {
                labeled("Status", current.online ? "Online" : "Offline")
                labeled("Group", current.groupPath)
                labeled("OS", current.os)
                labeled("User", current.consoleUser)
                copyable("Hostname", current.hostname)
                lanIPRows
                copyable("WAN IP", current.wanIP)
                diskRows
                labeled("Machine ID", current.machineID)
                if !copiedLabel.isEmpty {
                    Text("Copied \(copiedLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !lanStatus.isEmpty {
                    Text(lanStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !diskStatus.isEmpty {
                    Text(diskStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(current.displayName)
        .task {
            liveMachine = model.console.liveMachine(id: machine.machineID) ?? machine
            lanIPs = current.lanIPs
            if lanIPs.isEmpty {
                lanStatus = model.hasIntegrationAPIToken ? "Looking up LAN IP…" : ""
            }
            disks = await model.fetchMachineDisks(machineID: machine.machineID)
            if disks.isEmpty {
                diskStatus = model.hasIntegrationAPIToken
                    ? "No disk size or usage was returned for this machine."
                    : "Disk usage appears when monitoring or machine properties report volumes."
            } else {
                diskStatus = ""
            }
            let remote = await model.fetchMachineLANIPs(machineID: machine.machineID)
            lanIPs = MachineNetworkInfo.merging(current.lanIPs, remote)
            if lanIPs.isEmpty {
                lanStatus = model.hasIntegrationAPIToken
                    ? "No LAN IP was returned for this machine."
                    : "LAN IP appears when the machine list or Integration API reports local adapters."
            } else {
                lanStatus = ""
            }
        }
        .task {
            while !Task.isCancelled {
                liveMachine = model.console.liveMachine(id: machine.machineID) ?? machine
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    @ViewBuilder
    private var diskRows: some View {
        if disks.isEmpty {
            labeled("Disk Size & Usage", "")
        } else {
            ForEach(disks) { volume in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(disks.count == 1 ? "Disk Size & Usage" : volume.name)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(volume.summary)
                    }
                    if let percent = volume.resolvedUsedPercent {
                        ProgressView(value: percent, total: 100)
                            .tint(percent >= 90 ? .red : Color.accentColor)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var lanIPRows: some View {
        if lanIPs.isEmpty {
            labeled("LAN IP", "")
        } else if lanIPs.count == 1 {
            copyable("LAN IP", lanIPs[0])
        } else {
            ForEach(Array(lanIPs.enumerated()), id: \.offset) { index, ip in
                copyable(index == 0 ? "LAN IP" : "LAN IP \(index + 1)", ip)
            }
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value.isEmpty ? "—" : value)
        }
    }

    private func copyable(_ title: String, _ value: String) -> some View {
        Button {
            guard !value.isEmpty else { return }
            UIPasteboard.general.string = value
            copiedLabel = title
        } label: {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(value.isEmpty ? "—" : value)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)
                if !value.isEmpty {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(value.isEmpty)
        .accessibilityLabel(value.isEmpty ? title : "Copy \(title) \(value)")
    }
}
