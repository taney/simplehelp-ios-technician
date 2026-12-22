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

struct RemoteMachine: Identifiable, Hashable {
    var machineID: String
    var name: String
    var online: Bool
    var sessionCount: Int
    var os: String
    var consoleUser: String
    var groups: [String]
    var hostname: String
    var wanIP: String

    var id: String { machineID }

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
            wanIP: json["wanIP"].string ?? ""
        )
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
    var targetID: String
    var title: String
    var id: String { targetID }
}

enum ConsoleSection: String, CaseIterable, Identifiable {
    case machines
    case queue
    case sessions
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .machines: return "Machines"
        case .queue: return "Queue"
        case .sessions: return "Sessions"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .machines: return "desktopcomputer"
        case .queue: return "person.2.wave.2"
        case .sessions: return "rectangle.on.rectangle"
        case .settings: return "gearshape"
        }
    }
}
