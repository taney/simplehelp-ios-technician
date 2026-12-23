import Foundation

struct MachineFavoritesSnapshot: Equatable {
    var pinnedIDs: [String]
    var recentIDs: [String]
}

enum MachineFavorites {
    static let pinnedKey = "machines.pinnedIDs"
    static let recentKey = "machines.recentIDs"
    static let recentLimit = 8

    static func load(from defaults: UserDefaults = .standard) -> MachineFavoritesSnapshot {
        MachineFavoritesSnapshot(
            pinnedIDs: defaults.stringArray(forKey: pinnedKey) ?? [],
            recentIDs: defaults.stringArray(forKey: recentKey) ?? []
        )
    }

    static func save(_ snapshot: MachineFavoritesSnapshot, to defaults: UserDefaults = .standard) {
        defaults.set(unique(snapshot.pinnedIDs), forKey: pinnedKey)
        defaults.set(Array(unique(snapshot.recentIDs).prefix(recentLimit)), forKey: recentKey)
    }

    static func isPinned(_ machineID: String, in snapshot: MachineFavoritesSnapshot) -> Bool {
        snapshot.pinnedIDs.contains(machineID)
    }

    static func togglePin(_ machineID: String, snapshot: MachineFavoritesSnapshot) -> MachineFavoritesSnapshot {
        var next = snapshot
        if let index = next.pinnedIDs.firstIndex(of: machineID) {
            next.pinnedIDs.remove(at: index)
        } else {
            next.pinnedIDs.insert(machineID, at: 0)
        }
        next.pinnedIDs = unique(next.pinnedIDs)
        return next
    }

    static func recordRecent(_ machineID: String, snapshot: MachineFavoritesSnapshot) -> MachineFavoritesSnapshot {
        var next = snapshot
        next.recentIDs.removeAll { $0 == machineID }
        next.recentIDs.insert(machineID, at: 0)
        next.recentIDs = Array(unique(next.recentIDs).prefix(recentLimit))
        return next
    }

    static func pinnedMachines(from machines: [RemoteMachine], snapshot: MachineFavoritesSnapshot) -> [RemoteMachine] {
        ordered(ids: snapshot.pinnedIDs, machines: machines)
    }

    static func recentMachines(from machines: [RemoteMachine], snapshot: MachineFavoritesSnapshot) -> [RemoteMachine] {
        let pinned = Set(snapshot.pinnedIDs)
        return ordered(ids: snapshot.recentIDs.filter { !pinned.contains($0) }, machines: machines)
    }

    static func quickAccess(from machines: [RemoteMachine], snapshot: MachineFavoritesSnapshot) -> (pinned: [RemoteMachine], recent: [RemoteMachine]) {
        (
            pinnedMachines(from: machines, snapshot: snapshot),
            recentMachines(from: machines, snapshot: snapshot)
        )
    }

    private static func ordered(ids: [String], machines: [RemoteMachine]) -> [RemoteMachine] {
        let lookup = Dictionary(uniqueKeysWithValues: machines.map { ($0.machineID, $0) })
        return ids.compactMap { lookup[$0] }
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

@MainActor
@Observable
final class MachineFavoritesStore {
    private let defaults: UserDefaults
    var snapshot: MachineFavoritesSnapshot

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.snapshot = MachineFavorites.load(from: defaults)
    }

    func isPinned(_ machineID: String) -> Bool {
        MachineFavorites.isPinned(machineID, in: snapshot)
    }

    func togglePin(_ machineID: String) {
        snapshot = MachineFavorites.togglePin(machineID, snapshot: snapshot)
        MachineFavorites.save(snapshot, to: defaults)
    }

    func recordRecent(_ machineID: String) {
        snapshot = MachineFavorites.recordRecent(machineID, snapshot: snapshot)
        MachineFavorites.save(snapshot, to: defaults)
    }

    func pinnedMachines(from machines: [RemoteMachine]) -> [RemoteMachine] {
        MachineFavorites.pinnedMachines(from: machines, snapshot: snapshot)
    }

    func recentMachines(from machines: [RemoteMachine]) -> [RemoteMachine] {
        MachineFavorites.recentMachines(from: machines, snapshot: snapshot)
    }
}
