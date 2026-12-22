import Foundation

struct ToolboxMachineSelection: Equatable {
    var selectedIDs: Set<String> = []
    var includeOffline = false
    var search = ""

    var selectedCount: Int { selectedIDs.count }

    var runButtonTitle: String {
        Self.runButtonTitle(count: selectedCount)
    }

    static func runButtonTitle(count: Int) -> String {
        count == 1 ? "Run on 1 machine" : "Run on \(count) machines"
    }

    func visibleMachines(
        from machines: [RemoteMachine],
        group: String,
        subgroup: String
    ) -> [RemoteMachine] {
        MachineGrouping.machines(
            machines,
            group: group,
            subgroup: subgroup,
            search: search
        )
    }

    func selectableMachines(from visible: [RemoteMachine]) -> [RemoteMachine] {
        includeOffline ? visible : visible.filter(\.online)
    }

    mutating func toggle(_ machine: RemoteMachine) {
        if selectedIDs.contains(machine.machineID) {
            selectedIDs.remove(machine.machineID)
            return
        }
        guard includeOffline || machine.online else { return }
        selectedIDs.insert(machine.machineID)
    }

    mutating func selectAllOnline(from visible: [RemoteMachine]) {
        selectedIDs.formUnion(visible.filter(\.online).map(\.machineID))
    }

    mutating func clear() {
        selectedIDs.removeAll()
    }

    mutating func setIncludeOffline(_ enabled: Bool, visible: [RemoteMachine]) {
        includeOffline = enabled
        guard !enabled else { return }
        let offlineIDs = Set(visible.filter { !$0.online }.map(\.machineID))
        selectedIDs.subtract(offlineIDs)
    }

    /// Background machine-list refreshes must keep the technician's chosen IDs.
    mutating func preserveAcrossRefresh(_ machines: [RemoteMachine]) {
        _ = machines
    }

    func orderedSelectedIDs(from machines: [RemoteMachine]) -> [String] {
        let known = machines.map(\.machineID).filter { selectedIDs.contains($0) }
        let extras = selectedIDs.subtracting(known).sorted()
        return known + extras
    }
}
