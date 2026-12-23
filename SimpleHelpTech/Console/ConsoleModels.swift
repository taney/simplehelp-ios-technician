import Foundation

struct TechUser: Equatable {
    var uniqueID: Int
    var displayName: String
    var username: String
    var emailAddress: String
    var canRemoteAccess: Bool
    var canRemoteSupport: Bool
    var allowRemoteWork: Bool
    var allowRemoteWorkMachinePicking: Bool

    var canViewMachineList: Bool {
        if allowRemoteWork { return allowRemoteWorkMachinePicking }
        return canRemoteAccess
    }

    static func parse(_ json: JSONValue) -> TechUser {
        let permissions = json["permissions"]
        return TechUser(
            uniqueID: json["uniqueID"].int ?? 0,
            displayName: json["displayName"].string ?? "",
            username: json["username"].string ?? "",
            emailAddress: json["emailAddress"].string ?? "",
            canRemoteAccess: permissions["canRemoteAccess"].bool ?? true,
            canRemoteSupport: permissions["canRemoteSupport"].bool ?? true,
            allowRemoteWork: json["allowRemoteWork"].bool ?? false,
            allowRemoteWorkMachinePicking: json["allowRemoteWorkMachinePicking"].bool ?? false
        )
    }

    var basicTechUser: [String: Any] {
        [
            "uniqueID": uniqueID,
            "displayName": displayName,
            "username": username,
            "emailAddress": emailAddress,
            "isOnline": true
        ]
    }
}

struct RemoteMachine: Identifiable, Hashable, Codable {
    var machineID: String
    var name: String
    var online: Bool
    var sessionCount: Int
    var os: String
    var consoleUser: String
    var groups: [String]
    var hostname: String
    var wanIP: String
    var lanIPs: [String] = []

    var id: String { machineID }

    var lanIPDisplay: String {
        lanIPs.isEmpty ? "" : lanIPs.joined(separator: ", ")
    }

    var displayName: String {
        if !name.isEmpty { return name }
        if !hostname.isEmpty { return hostname }
        return machineID
    }

    var groupPath: String {
        groups.isEmpty ? "Ungrouped" : groups.joined(separator: " / ")
    }

    static func parse(_ json: JSONValue) -> RemoteMachine? {
        guard let machineID = json["machineID"].string, !machineID.isEmpty else { return nil }
        let groups = (json["groups"].array ?? []).compactMap(\.string)
        return RemoteMachine(
            machineID: machineID,
            name: json["name"].string ?? "",
            online: json["online"].bool ?? false,
            sessionCount: json["sessionCount"].int ?? 0,
            os: json["os"].string ?? "",
            consoleUser: json["consoleUser"].string ?? "",
            groups: groups,
            hostname: json["hostname"].string ?? "",
            wanIP: json["wanIP"].string ?? json["wan"].string ?? "",
            lanIPs: MachineNetworkInfo.lanIPs(from: json)
        )
    }
}

enum MachineNetworkInfo {
    static let lanPropertyKeys: Set<String> = [
        "lanip", "lan ip", "lan", "localip", "local ip", "internalip", "internal ip",
        "ipaddress", "ip address", "ipv4", "privateip", "private ip"
    ]

    static func lanIPs(from json: JSONValue) -> [String] {
        var values: [String] = []
        values.append(contentsOf: addresses(from: json["ipAddresses"]))
        values.append(contentsOf: addresses(from: json["networkAdapters"]))
        values.append(contentsOf: addresses(from: json["networkInterfaces"]))
        values.append(contentsOf: addresses(from: json["ips"]))
        for key in ["lanIP", "localIP", "internalIP", "lan", "privateIP"] {
            values.append(contentsOf: split(json[key].string ?? ""))
        }
        if let properties = json["properties"].array {
            values.append(contentsOf: lanIPs(fromProperties: properties.compactMap { item in
                let key = item["key"].string ?? item["name"].string ?? ""
                guard !key.isEmpty else { return nil }
                return MachineProperty(key: key, value: item["value"].string ?? "")
            }))
        } else if let properties = json["properties"].object {
            values.append(contentsOf: lanIPs(fromProperties: properties.keys.compactMap { key in
                guard let value = properties[key]?.string else { return nil }
                return MachineProperty(key: key, value: value)
            }))
        }
        return unique(values)
    }

    static func lanIPs(fromProperties properties: [MachineProperty]) -> [String] {
        unique(properties.flatMap { property -> [String] in
            let key = property.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard lanPropertyKeys.contains(key) else { return [] }
            return split(property.value)
        })
    }

    static func merging(_ primary: [String], _ extra: [String]) -> [String] {
        unique(primary + extra)
    }

    private static func addresses(from value: JSONValue) -> [String] {
        if let text = value.string {
            return split(text)
        }
        guard let array = value.array else { return [] }
        return array.flatMap { item -> [String] in
            if let text = item.string { return split(text) }
            let candidate = item["ip"].string
                ?? item["address"].string
                ?? item["lanIP"].string
                ?? item["localIP"].string
                ?? item["ipv4"].string
                ?? ""
            return split(candidate)
        }
    }

    private static func split(_ raw: String) -> [String] {
        raw.split { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { isUsableLANAddress($0) }
    }

    private static func isUsableLANAddress(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        let lowered = value.lowercased()
        if lowered == "127.0.0.1" || lowered == "::1" || lowered == "localhost" { return false }
        return true
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased()).inserted }
    }
}

struct SupportCustomer: Identifiable, Hashable {
    var customerID: String
    var os: String
    var username: String
    var hostname: String
    var details: [String: String]

    var id: String { customerID }

    var displayName: String {
        if let name = details["Name"], !name.isEmpty { return name }
        if let name = details["name"], !name.isEmpty { return name }
        if !hostname.isEmpty { return hostname }
        if !username.isEmpty { return username }
        return customerID
    }

    static func parse(_ json: JSONValue) -> SupportCustomer? {
        guard let customerID = json["customerID"].string, !customerID.isEmpty else { return nil }
        var details: [String: String] = [:]
        if let object = json["details"].object {
            for (key, value) in object {
                details[key] = value.string ?? ""
            }
        }
        return SupportCustomer(
            customerID: customerID,
            os: json["os"].string ?? "",
            username: json["username"].string ?? "",
            hostname: json["hostname"].string ?? "",
            details: details
        )
    }
}

struct SupportSessionInfo: Identifiable, Hashable {
    var sessionID: String
    var customer: SupportCustomer?

    var id: String { sessionID }

    static func parse(_ json: JSONValue) -> SupportSessionInfo? {
        guard let sessionID = json["sessionID"].string, !sessionID.isEmpty else { return nil }
        return SupportSessionInfo(sessionID: sessionID, customer: SupportCustomer.parse(json["customer"]))
    }
}

struct SessionLaunch: Identifiable, Hashable {
    var id: String
    var targetID: String
    var title: String
    var osHint: String
    var startedAt: Date
    var viewOnly: Bool

    init(id: String = UUID().uuidString, targetID: String, title: String, osHint: String = "", startedAt: Date = Date(), viewOnly: Bool = false) {
        self.id = id
        self.targetID = targetID
        self.title = title
        self.osHint = osHint
        self.startedAt = startedAt
        self.viewOnly = viewOnly
    }
}

struct LocalRemoteSession: Identifiable, Hashable {
    var id: String
    var targetID: String
    var title: String
    var startedAt: Date
    var status: String
}

enum BiometricLockTimeout: Int, CaseIterable, Identifiable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .immediately: return "Immediately"
        case .oneMinute: return "After 1 minute"
        case .fiveMinutes: return "After 5 minutes"
        }
    }
}

enum ConnectionLifecycle {
    static func isBackgroundAbort(_ detail: String) -> Bool {
        let lowered = detail.lowercased()
        return lowered.contains("nsposixerrordomain 53")
            || lowered.contains("software caused connection abort")
            || lowered.contains("connection abort")
            || lowered.contains("socket is not connected")
    }

    static func isBackgroundAbort(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == 53 {
            return true
        }
        return isBackgroundAbort(error.localizedDescription)
    }
}

enum ConsoleSection: String, CaseIterable, Identifiable {
    case machines
    case queue
    case sessions
    case toolbox
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .machines: return "Machines"
        case .queue: return "Queue"
        case .sessions: return "Sessions"
        case .toolbox: return "Toolbox"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .machines: return "desktopcomputer"
        case .queue: return "person.2.wave.2"
        case .sessions: return "rectangle.on.rectangle"
        case .toolbox: return "wrench.and.screwdriver"
        case .settings: return "gearshape"
        }
    }
}
