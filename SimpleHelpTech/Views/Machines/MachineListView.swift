import SwiftUI
import UIKit

enum MachineOnlineFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case online = "Online"
    case offline = "Offline"

    var id: String { rawValue }
}

struct MachineListView: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedMachine: Machine?

    @State private var machines: [Machine] = []
    @State private var thumbnails: [String: UIImage] = [:]
    @State private var search = ""
    @State private var onlineFilter: MachineOnlineFilter = .all
    @State private var groupFilter = "All groups"
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List(selection: $selectedMachine) {
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
            }

            ForEach(filteredMachines) { machine in
                NavigationLink(value: machine) {
                    MachineRow(machine: machine, thumbnail: thumbnails[machine.machineID])
                }
                .tag(machine)
            }
        }
        .navigationTitle("Machines")
        .navigationDestination(for: Machine.self) { machine in
            MachineDetailView(machine: machine)
        }
        .searchable(text: $search, prompt: "Search name, host, user, IP")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Status", selection: $onlineFilter) {
                        ForEach(MachineOnlineFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    Picker("Group", selection: $groupFilter) {
                        Text("All groups").tag("All groups")
                        ForEach(groups, id: \.self) { group in
                            Text(group).tag(group)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.openConsole()
                } label: {
                    Image(systemName: "safari")
                }
                .accessibilityLabel("Open WebTech Console")
            }
        }
        .overlay {
            if isLoading && machines.isEmpty {
                ProgressView("Loading machines…")
            } else if !isLoading && filteredMachines.isEmpty {
                EmptyStateView(
                    title: "No machines",
                    systemImage: "desktopcomputer",
                    message: "No Remote Access machines match the current filters."
                )
            }
        }
        .refreshable {
            await load(force: true)
        }
        .task {
            await load(force: false)
        }
    }

    private var groups: [String] {
        Array(Set(machines.map(\.groupPath))).sorted()
    }

    private var filteredMachines: [Machine] {
        machines.filter { machine in
            switch onlineFilter {
            case .all: break
            case .online: if !machine.online { return false }
            case .offline: if machine.online { return false }
            }
            if groupFilter != "All groups", machine.groupPath != groupFilter {
                return false
            }
            if search.isEmpty { return true }
            let haystack = [
                machine.displayName,
                machine.hostname,
                machine.consoleUser,
                machine.wanIP,
                machine.os,
                machine.machineID,
                machine.groupPath
            ].joined(separator: " ").lowercased()
            return haystack.contains(search.lowercased())
        }
    }

    private func load(force: Bool) async {
        if isLoading && !force { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            machines = try await model.apiClient.listMachines()
            await loadThumbnails(for: machines.filter(\.online).prefix(40).map(\.machineID))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadThumbnails(for ids: [String]) async {
        guard !ids.isEmpty else { return }
        do {
            let values = try await model.apiClient.thumbnails(machineIDs: Array(ids))
            for (index, machineID) in ids.enumerated() where index < values.count {
                if let image = ImageDecoder.image(from: values[index]) {
                    thumbnails[machineID] = image
                }
            }
        } catch {
            // Thumbnails are optional; keep the list usable if they fail.
        }
    }
}

struct MachineRow: View {
    let machine: Machine
    let thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(image: thumbnail)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(machine.displayName)
                        .font(.headline)
                    Spacer()
                    OnlineBadge(online: machine.online)
                }
                Text(machine.groupPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if !machine.os.isEmpty {
                        Text(machine.os)
                    }
                    if !machine.consoleUser.isEmpty {
                        Text(machine.consoleUser)
                    }
                    if machine.sessionCount > 0 {
                        StatusBadge(text: "\(machine.sessionCount) session", color: .orange)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
