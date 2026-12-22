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

struct MachineGroupNode: Identifiable, Equatable {
    var path: String
    var name: String
    var depth: Int
    var machines: [RemoteMachine]
    var children: [MachineGroupNode]

    var id: String { path.isEmpty ? "__ungrouped__" : path }

    var title: String {
        path.isEmpty ? "Ungrouped" : name
    }

    var onlineCount: Int {
        machines.filter(\.online).count + children.reduce(0) { $0 + $1.onlineCount }
    }

    var totalCount: Int {
        machines.count + children.reduce(0) { $0 + $1.totalCount }
    }

    var badge: String {
        "\(onlineCount) / \(totalCount)"
    }
}

enum MachineBrowserRow: Identifiable, Equatable {
    case folder(MachineGroupNode)
    case machine(RemoteMachine, depth: Int)

    var id: String {
        switch self {
        case .folder(let node): return "folder:\(node.id)"
        case .machine(let machine, _): return "machine:\(machine.machineID)"
        }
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
            return [machine.displayName, machine.hostname, machine.os, machine.consoleUser, machine.machineID, machine.groupPath, machine.wanIP, machine.lanIPDisplay]
                .joined(separator: " ")
                .localizedCaseInsensitiveContains(search)
        }
        .sorted { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    static func pathComponents(_ machine: RemoteMachine) -> [String] {
        var parts: [String] = []
        for group in machine.groups {
            parts.append(contentsOf: splitGroupPath(group))
        }
        return parts
    }

    static func splitGroupPath(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func normalizedPath(_ machine: RemoteMachine) -> String {
        pathComponents(machine).joined(separator: " / ")
    }

    static let allGroups = "All Groups"
    static let allSubgroups = "All Sub-groups"
    static let rootSubgroup = "(root)"

    static func groupFilterOptions(from machines: [RemoteMachine]) -> [String] {
        topLevelGroups(from: machines)
    }

    static func topLevelGroups(from machines: [RemoteMachine]) -> [String] {
        let names = Set(machines.compactMap { pathComponents($0).first })
        return [allGroups] + names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func subgroupOptions(in group: String, from machines: [RemoteMachine]) -> [String] {
        let selected = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty, selected != allGroups else { return [] }
        let nested = Set(machines.compactMap { machine -> String? in
            let parts = pathComponents(machine)
            guard parts.first == selected, parts.count > 1 else { return nil }
            return parts.dropFirst().joined(separator: " / ")
        })
        let folders = nested.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if folders.isEmpty {
            return [rootSubgroup]
        }
        return [allSubgroups, rootSubgroup] + folders
    }

    static func defaultSubgroup(in group: String, from machines: [RemoteMachine]) -> String {
        let options = subgroupOptions(in: group, from: machines)
        if options.contains(allSubgroups) { return allSubgroups }
        return options.first ?? rootSubgroup
    }

    static func stableOptions(previous: [String], next: [String]) -> [String] {
        previous == next ? previous : next
    }

    static func machines(
        _ machines: [RemoteMachine],
        inGroup group: String,
        search: String
    ) -> [RemoteMachine] {
        Self.machines(machines, group: group, subgroup: allSubgroups, search: search)
    }

    static func machines(
        _ machines: [RemoteMachine],
        group: String,
        subgroup: String,
        search: String
    ) -> [RemoteMachine] {
        let selectedGroup = group.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedSubgroup = subgroup.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped = machines.filter { machine in
            if selectedGroup.isEmpty || selectedGroup == allGroups { return true }
            let parts = pathComponents(machine)
            guard parts.first == selectedGroup else { return false }
            if selectedSubgroup.isEmpty || selectedSubgroup == allSubgroups { return true }
            if selectedSubgroup == rootSubgroup { return parts.count == 1 }
            let relative = parts.dropFirst().joined(separator: " / ")
            return relative == selectedSubgroup || relative.hasPrefix(selectedSubgroup + " / ")
        }
        return filteredMachines(scoped, search: search, onlineOnly: false)
    }

    static func tree(from machines: [RemoteMachine]) -> [MachineGroupNode] {
        var roots: [String: MutableNode] = [:]
        var ungrouped: [RemoteMachine] = []
        for machine in machines {
            let parts = pathComponents(machine)
            if parts.isEmpty {
                ungrouped.append(machine)
                continue
            }
            insert(machine, parts: parts, into: &roots, parentPath: "", depth: 0)
        }
        var nodes = roots.values
            .map { $0.freeze() }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if !ungrouped.isEmpty {
            nodes.append(
                MachineGroupNode(
                    path: ungroupedPath,
                    name: "Ungrouped",
                    depth: 0,
                    machines: ungrouped,
                    children: []
                )
            )
        }
        return nodes
    }

    static func sections(from machines: [RemoteMachine]) -> [MachineGroupSection] {
        flattenLeaves(tree(from: machines)).map { node in
            MachineGroupSection(path: node.path, machines: collectMachines(node))
        }
    }

    static func allPaths(in nodes: [MachineGroupNode]) -> [String] {
        nodes.flatMap { node in [node.path] + allPaths(in: node.children) }
    }

    static func ancestorPaths(of path: String) -> [String] {
        let parts = path.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard parts.count > 1 else { return [] }
        return (1..<parts.count).map { parts.prefix($0).joined(separator: " / ") }
    }

    static func visibleRows(
        nodes: [MachineGroupNode],
        collapsed: Set<String>,
        search: String,
        matchingPaths: Set<String>
    ) -> [MachineBrowserRow] {
        var rows: [MachineBrowserRow] = []
        for node in nodes {
            rows.append(.folder(node))
            if isExpanded(path: node.path, collapsed: collapsed, search: search, matchingPaths: matchingPaths) {
                for machine in node.machines {
                    rows.append(.machine(machine, depth: node.depth + 1))
                }
                rows.append(contentsOf: visibleRows(nodes: node.children, collapsed: collapsed, search: search, matchingPaths: matchingPaths))
            }
        }
        return rows
    }

    static func defaultCollapsedPaths(for nodes: [MachineGroupNode]) -> Set<String> {
        let paths = allPaths(in: nodes)
        if nodes.count > 8 || paths.count > 8 {
            return Set(paths)
        }
        return []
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
            return matchingPaths.contains(path) || matchingPaths.contains(where: { $0.hasPrefix(path + " / ") || path.isEmpty && !$0.isEmpty })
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

    private static func insert(
        _ machine: RemoteMachine,
        parts: [String],
        into nodes: inout [String: MutableNode],
        parentPath: String,
        depth: Int
    ) {
        guard let name = parts.first else { return }
        let path = parentPath.isEmpty ? name : "\(parentPath) / \(name)"
        var node = nodes[path] ?? MutableNode(path: path, name: name, depth: depth)
        if parts.count == 1 {
            node.machines.append(machine)
        } else {
            insert(machine, parts: Array(parts.dropFirst()), into: &node.children, parentPath: path, depth: depth + 1)
        }
        nodes[path] = node
    }

    private static func flattenLeaves(_ nodes: [MachineGroupNode]) -> [MachineGroupNode] {
        nodes.flatMap { node -> [MachineGroupNode] in
            if node.children.isEmpty { return [node] }
            let nested = flattenLeaves(node.children)
            if node.machines.isEmpty { return nested }
            return [node] + nested
        }
    }

    private static func collectMachines(_ node: MachineGroupNode) -> [RemoteMachine] {
        node.machines + node.children.flatMap(collectMachines)
    }

    private struct MutableNode {
        var path: String
        var name: String
        var depth: Int
        var machines: [RemoteMachine] = []
        var children: [String: MutableNode] = [:]

        func freeze() -> MachineGroupNode {
            MachineGroupNode(
                path: path,
                name: name,
                depth: depth,
                machines: machines,
                children: children.values
                    .map { $0.freeze() }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            )
        }
    }
}
