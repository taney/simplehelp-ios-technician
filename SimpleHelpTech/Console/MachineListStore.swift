import Foundation

struct MachineRowProjection: Equatable {
    var machineID: String
    var displayName: String
    var groupPath: String
    var isOnline: Bool
    var osIconKey: String
    var subtitle: String

    init(machine: RemoteMachine) {
        machineID = machine.machineID
        displayName = machine.displayName
        groupPath = machine.groupPath
        isOnline = machine.online
        osIconKey = Self.osIconKey(for: machine.os)
        subtitle = Self.subtitle(for: machine)
    }

    static func osIconKey(for os: String) -> String {
        let value = os.lowercased()
        if value.contains("win") { return "pc" }
        if value.contains("mac") || value.contains("os x") { return "laptopcomputer" }
        if value.contains("linux") { return "terminal" }
        return "desktopcomputer"
    }

    static func subtitle(for machine: RemoteMachine) -> String {
        var parts: [String] = []
        if !machine.os.isEmpty { parts.append(machine.os) }
        if !machine.consoleUser.isEmpty { parts.append(machine.consoleUser) }
        if machine.sessionCount > 0 { parts.append("In session") }
        return parts.isEmpty ? machine.hostname : parts.joined(separator: " · ")
    }
}

struct MachineListStore: Equatable {
    static let flushInterval: TimeInterval = 3
    static let reloadDebounce: TimeInterval = 2.5

    private(set) var live: [String: RemoteMachine] = [:]
    private(set) var published: [RemoteMachine] = []
    private(set) var publishedProjection: [MachineRowProjection] = []
    private(set) var scrolling = false
    private(set) var pendingVisibleFlush = false
    private(set) var lastFlushAt: Date?
    private(set) var lastFallbackReloadAt: Date?
    private(set) var uiFlushCount = 0

    var liveMachines: [RemoteMachine] {
        Self.sorted(Array(live.values))
    }

    func liveMachine(id: String) -> RemoteMachine? {
        live[id]
    }

    mutating func replaceAll(_ machines: [RemoteMachine]) {
        live = Dictionary(uniqueKeysWithValues: machines.map { ($0.machineID, $0) })
        pendingVisibleFlush = true
    }

    mutating func ingest(_ machine: RemoteMachine) {
        live[machine.machineID] = machine
        pendingVisibleFlush = true
    }

    mutating func remove(id: String) {
        live.removeValue(forKey: id)
        pendingVisibleFlush = true
    }

    mutating func setScrolling(_ active: Bool) {
        scrolling = active
    }

    /// Publishes the live store to the UI snapshot when the visible row projection changed.
    /// Returns true only when the published snapshot changed and the UI should redraw.
    @discardableResult
    mutating func flushVisible(now: Date = Date(), force: Bool = false) -> Bool {
        if scrolling && !force {
            pendingVisibleFlush = true
            return false
        }
        if !force, let lastFlushAt, now.timeIntervalSince(lastFlushAt) < Self.flushInterval {
            pendingVisibleFlush = true
            return false
        }
        let next = liveMachines
        let projection = next.map(MachineRowProjection.init(machine:))
        lastFlushAt = now
        pendingVisibleFlush = false
        guard projection != publishedProjection else {
            published = next
            return false
        }
        published = next
        publishedProjection = projection
        uiFlushCount += 1
        return true
    }

    mutating func flushAfterScroll(now: Date = Date()) -> Bool {
        guard !scrolling, pendingVisibleFlush else { return false }
        return flushVisible(now: now, force: true)
    }

    func shouldReloadFromNotification(now: Date = Date()) -> Bool {
        guard let lastFallbackReloadAt else { return true }
        return now.timeIntervalSince(lastFallbackReloadAt) >= Self.reloadDebounce
    }

    mutating func noteFallbackReload(now: Date = Date()) {
        lastFallbackReloadAt = now
    }

    static func sorted(_ machines: [RemoteMachine]) -> [RemoteMachine] {
        machines.sorted { lhs, rhs in
            let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.machineID < rhs.machineID
        }
    }
}

enum MachineListCache {
    static func directory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folder = base.appendingPathComponent("MachineListCache", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func fileURL(server: URL, directory: URL) -> URL {
        let key = server.absoluteString
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "/", with: "_")
        let safe = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "server"
        return directory.appendingPathComponent("\(safe).json")
    }

    static func save(_ machines: [RemoteMachine], server: URL, directory: URL) {
        let url = fileURL(server: server, directory: directory)
        guard let data = try? JSONEncoder().encode(MachineListStore.sorted(machines)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(server: URL, directory: URL) -> [RemoteMachine] {
        let url = fileURL(server: server, directory: directory)
        guard let data = try? Data(contentsOf: url),
              let machines = try? JSONDecoder().decode([RemoteMachine].self, from: data) else {
            return []
        }
        return MachineListStore.sorted(machines)
    }
}
