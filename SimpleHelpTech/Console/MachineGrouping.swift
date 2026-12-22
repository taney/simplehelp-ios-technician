import Foundation

struct MachineGroupSection: Identifiable, Equatable {
    var path: String
    var machines: [RemoteMachine]

    var id: String { path }

    var title: String {
        path.isEmpty ? "Ungrouped" : path
    }

    var onlineCount: Int {
        machines.filter(\.online).count
    }

    var totalCount: Int {
        machines.count
    }

    var badge: String {
        "\(onlineCount) / \(totalCount)"
    }
}

enum MachineGrouping {
    static let ungroupedPath = ""
    static let collapsedDefaultsKey = "settings.collapsedMachineGroups"
    static let initializedDefaultsKey = "settings.machineGroupsInitialized"

    static func filteredMachines(
        _ machines: [RemoteMachine],
        search: String,
        onlineOnly: Bool
    ) -> [RemoteMachine] {
        machines.filter { machine in
            if onlineOnly && !machine.online { return false }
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

    static func sections(from machines: [RemoteMachine]) -> [MachineGroupSection] {
        var buckets: [String: [RemoteMachine]] = [:]
        for machine in machines {
            let path = normalizedPath(machine)
            buckets[path, default: []].append(machine)
        }
        let grouped = buckets.keys
            .filter { $0 != ungroupedPath }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { MachineGroupSection(path: $0, machines: buckets[$0] ?? []) }
        if let ungrouped = buckets[ungroupedPath], !ungrouped.isEmpty {
            return grouped + [MachineGroupSection(path: ungroupedPath, machines: ungrouped)]
        }
        return grouped
    }

    static func normalizedPath(_ machine: RemoteMachine) -> String {
        let parts = machine.groups
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.joined(separator: " / ")
    }

    static func defaultCollapsedPaths(for sections: [MachineGroupSection]) -> Set<String> {
        if sections.count > 8 {
            return Set(sections.map(\.path))
        }
        return []
    }

    static func isExpanded(
        path: String,
        collapsed: Set<String>,
        search: String,
        matchingPaths: Set<String>
    ) -> Bool {
        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return matchingPaths.contains(path)
        }
        return !collapsed.contains(path)
    }

    static func loadCollapsedPaths(defaults: UserDefaults = .standard) -> Set<String>? {
        guard defaults.bool(forKey: initializedDefaultsKey) else { return nil }
        return Set(defaults.stringArray(forKey: collapsedDefaultsKey) ?? [])
    }

    static func saveCollapsedPaths(_ paths: Set<String>, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: initializedDefaultsKey)
        defaults.set(Array(paths).sorted(), forKey: collapsedDefaultsKey)
    }
}
