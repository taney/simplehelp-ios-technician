import Foundation

struct TechnicianAccount: Identifiable, Hashable, Sendable, Decodable {
    var uniqueID: Int
    var displayName: String
    var username: String
    var emailAddress: String
    var enabled: Bool

    var id: Int { uniqueID }

    enum CodingKeys: String, CodingKey {
        case uniqueID, displayName, username, emailAddress, enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uniqueID = FlexibleDecoding.int(container, .uniqueID) ?? 0
        displayName = FlexibleDecoding.string(container, .displayName) ?? ""
        username = FlexibleDecoding.string(container, .username) ?? ""
        emailAddress = FlexibleDecoding.string(container, .emailAddress) ?? ""
        enabled = FlexibleDecoding.bool(container, .enabled) ?? true
    }
}

struct ToolboxItem: Identifiable, Hashable, Sendable, Decodable {
    var toolID: String
    var name: String
    var type: String
    var notes: String
    var targetOperatingSystem: String

    var id: String { toolID.isEmpty ? name : toolID }

    enum CodingKeys: String, CodingKey {
        case toolID, name, type, notes, targetOperatingSystem
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        toolID = FlexibleDecoding.string(container, .toolID) ?? ""
        name = FlexibleDecoding.string(container, .name) ?? "Untitled tool"
        type = FlexibleDecoding.string(container, .type) ?? "script"
        notes = FlexibleDecoding.string(container, .notes) ?? ""
        targetOperatingSystem = FlexibleDecoding.string(container, .targetOperatingSystem) ?? ""
    }
}

struct ToolRunStart: Sendable, Decodable {
    var runID: String

    enum CodingKeys: String, CodingKey { case runID }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runID = FlexibleDecoding.string(container, .runID) ?? ""
    }
}

struct ToolRunStatus: Sendable, Decodable {
    var runID: String
    var toolID: String
    var toolName: String
    var complete: Bool
    var elapsedTimeMs: Int64?
    var machines: [ToolRunMachineStatus]

    enum CodingKeys: String, CodingKey {
        case runID, toolID, toolName, complete, elapsedTimeMs, machines
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runID = FlexibleDecoding.string(container, .runID) ?? ""
        toolID = FlexibleDecoding.string(container, .toolID) ?? ""
        toolName = FlexibleDecoding.string(container, .toolName) ?? ""
        complete = FlexibleDecoding.bool(container, .complete) ?? false
        elapsedTimeMs = FlexibleDecoding.int64(container, .elapsedTimeMs)
        machines = (try? container.decodeIfPresent([ToolRunMachineStatus].self, forKey: .machines)) ?? []
    }
}

struct ToolRunMachineStatus: Identifiable, Hashable, Sendable, Decodable {
    var machineID: String
    var machineName: String
    var returnCode: Int?
    var complete: Bool

    var id: String { machineID }

    enum CodingKeys: String, CodingKey { case machineID, machineName, returnCode, complete }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? UUID().uuidString
        machineName = FlexibleDecoding.string(container, .machineName) ?? machineID
        returnCode = FlexibleDecoding.int(container, .returnCode)
        complete = FlexibleDecoding.bool(container, .complete) ?? false
    }
}

struct ToolRunOutput: Sendable, Decodable {
    var runID: String
    var machines: [ToolRunMachineOutput]

    enum CodingKeys: String, CodingKey { case runID, machines }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runID = FlexibleDecoding.string(container, .runID) ?? ""
        machines = (try? container.decodeIfPresent([ToolRunMachineOutput].self, forKey: .machines)) ?? []
    }
}

struct ToolRunMachineOutput: Identifiable, Hashable, Sendable, Decodable {
    var machineID: String
    var returnCode: Int?
    var stdout: String
    var stderr: String
    var preLaunchError: String

    var id: String { machineID }

    enum CodingKeys: String, CodingKey { case machineID, returnCode, stdout, stderr, preLaunchError }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? UUID().uuidString
        returnCode = FlexibleDecoding.int(container, .returnCode)
        stdout = FlexibleDecoding.string(container, .stdout) ?? ""
        stderr = FlexibleDecoding.string(container, .stderr) ?? ""
        preLaunchError = FlexibleDecoding.string(container, .preLaunchError) ?? ""
    }
}

struct AlertItem: Identifiable, Hashable, Sendable, Decodable {
    var name: String
    var groupPath: String
    var active: Bool
    var triggered: Bool
    var triggeredMachineIDs: [String]
    var reason: String
    var shortReason: String
    var severity: String
    var lastReportMS: Int64?

    var id: String { "\(groupPath)/\(name)" }

    enum CodingKeys: String, CodingKey {
        case name, active, triggered, triggeredMachineIDs, reason, shortReason, severity, lastReportMS
    }

    enum NameKeys: String, CodingKey { case name, group }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.nestedContainer(keyedBy: NameKeys.self, forKey: .name) {
            name = FlexibleDecoding.string(nested, .name) ?? "Alert"
            let groups = (try? nested.decodeIfPresent([String].self, forKey: .group)) ?? []
            groupPath = groups.joined(separator: " / ")
        } else {
            name = FlexibleDecoding.string(container, .name) ?? "Alert"
            groupPath = ""
        }
        active = FlexibleDecoding.bool(container, .active) ?? false
        triggered = FlexibleDecoding.bool(container, .triggered) ?? false
        triggeredMachineIDs = (try? container.decodeIfPresent([String].self, forKey: .triggeredMachineIDs)) ?? []
        reason = FlexibleDecoding.string(container, .reason) ?? ""
        shortReason = FlexibleDecoding.string(container, .shortReason) ?? ""
        severity = FlexibleDecoding.string(container, .severity) ?? "information"
        lastReportMS = FlexibleDecoding.int64(container, .lastReportMS)
    }
}
