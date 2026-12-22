import Foundation

struct Machine: Identifiable, Hashable, Sendable, Decodable {
    var machineID: String
    var online: Bool
    var groups: [String]
    var name: String
    var state: String
    var protocolName: String
    var lastRegistrationTime: Int64?
    var sessionCount: Int
    var monitoringEnabled: Bool
    var hasLoggedInUser: Bool
    var consoleUser: String
    var os: String
    var hostname: String
    var domain: String
    var workgroup: String
    var wanIP: String
    var build: String
    var uptimeMS: Int64?
    var properties: [MachineProperty]

    var id: String { machineID }

    var displayName: String {
        if !name.isEmpty { return name }
        if !hostname.isEmpty { return hostname }
        return machineID
    }

    var groupPath: String {
        groups.isEmpty ? "Ungrouped" : groups.joined(separator: " / ")
    }

    enum CodingKeys: String, CodingKey {
        case machineID, online, groups, name, state, os, hostname, domain, workgroup, wanIP, build
        case protocolName = "protocol"
        case lastRegistrationTime, sessionCount, monitoringEnabled, hasLoggedInUser, consoleUser
        case uptimeMS, properties
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? UUID().uuidString
        online = FlexibleDecoding.bool(container, .online) ?? false
        groups = (try? container.decodeIfPresent([String].self, forKey: .groups)) ?? []
        name = FlexibleDecoding.string(container, .name) ?? ""
        state = FlexibleDecoding.string(container, .state) ?? "Unknown"
        protocolName = FlexibleDecoding.string(container, .protocolName) ?? ""
        lastRegistrationTime = FlexibleDecoding.int64(container, .lastRegistrationTime)
        sessionCount = FlexibleDecoding.int(container, .sessionCount) ?? 0
        monitoringEnabled = FlexibleDecoding.bool(container, .monitoringEnabled) ?? false
        hasLoggedInUser = FlexibleDecoding.bool(container, .hasLoggedInUser) ?? false
        consoleUser = FlexibleDecoding.string(container, .consoleUser) ?? ""
        os = FlexibleDecoding.string(container, .os) ?? ""
        hostname = FlexibleDecoding.string(container, .hostname) ?? ""
        domain = FlexibleDecoding.string(container, .domain) ?? ""
        workgroup = FlexibleDecoding.string(container, .workgroup) ?? ""
        wanIP = FlexibleDecoding.string(container, .wanIP) ?? ""
        build = FlexibleDecoding.string(container, .build) ?? ""
        uptimeMS = FlexibleDecoding.int64(container, .uptimeMS)
        properties = (try? container.decodeIfPresent([MachineProperty].self, forKey: .properties)) ?? []
    }
}

struct MachineProperty: Identifiable, Hashable, Sendable, Decodable {
    var key: String
    var value: String
    var id: String { key }

    enum CodingKeys: String, CodingKey { case key, value }

    init(key: String, value: String) {
        self.key = key
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = FlexibleDecoding.string(container, .key) ?? ""
        value = FlexibleDecoding.string(container, .value) ?? ""
    }
}

struct MachineProperties: Sendable, Decodable {
    var machineID: String
    var properties: [MachineProperty]

    enum CodingKeys: String, CodingKey { case machineID, properties }

    init(from decoder: Decoder) throws {
        if let array = try? decoder.singleValueContainer().decode([MachineProperty].self) {
            machineID = ""
            properties = array
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? ""
        properties = (try? container.decodeIfPresent([MachineProperty].self, forKey: .properties)) ?? []
    }
}

struct MachineNotes: Sendable, Decodable {
    var machineID: String
    var notes: String
    var warnings: String

    enum CodingKeys: String, CodingKey { case machineID, notes, warnings, warning }

    init(machineID: String = "", notes: String = "", warnings: String = "") {
        self.machineID = machineID
        self.notes = notes
        self.warnings = warnings
    }

    init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            machineID = ""
            notes = text
            warnings = ""
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? ""
        notes = FlexibleDecoding.string(container, .notes) ?? ""
        warnings = FlexibleDecoding.string(container, .warnings)
            ?? FlexibleDecoding.string(container, .warning)
            ?? ""
    }
}

struct HardwareInfo: Sendable, Decodable {
    var machineID: String
    var totalMemory: Int64?
    var modelName: String
    var modelIdentifier: String
    var manufacturer: String
    var serial: String
    var processors: [ProcessorInfo]
    var disks: [DiskInfo]
    var gpus: [GPUInfo]
    var memory: [MemoryModule]

    enum CodingKeys: String, CodingKey {
        case machineID, totalMemory, modelName, modelIdentifier, manufacturer, serial
        case processors, disks, gpus, memory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? ""
        totalMemory = FlexibleDecoding.int64(container, .totalMemory)
        modelName = FlexibleDecoding.string(container, .modelName) ?? ""
        modelIdentifier = FlexibleDecoding.string(container, .modelIdentifier) ?? ""
        manufacturer = FlexibleDecoding.string(container, .manufacturer) ?? ""
        serial = FlexibleDecoding.string(container, .serial) ?? ""
        processors = (try? container.decodeIfPresent([ProcessorInfo].self, forKey: .processors)) ?? []
        disks = (try? container.decodeIfPresent([DiskInfo].self, forKey: .disks)) ?? []
        gpus = (try? container.decodeIfPresent([GPUInfo].self, forKey: .gpus)) ?? []
        memory = (try? container.decodeIfPresent([MemoryModule].self, forKey: .memory)) ?? []
    }
}

struct ProcessorInfo: Hashable, Sendable, Decodable {
    var name: String
    var cores: Int?
    var speedHz: Int64?

    enum CodingKeys: String, CodingKey { case name, cores, speedHz }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = FlexibleDecoding.string(container, .name) ?? "Processor"
        cores = FlexibleDecoding.int(container, .cores)
        speedHz = FlexibleDecoding.int64(container, .speedHz)
    }
}

struct DiskInfo: Hashable, Sendable, Decodable {
    var disk: String
    var deviceName: String
    var capacity: Int64?
    var type: String

    enum CodingKeys: String, CodingKey { case disk, deviceName, mediaName, capacity, type }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        disk = FlexibleDecoding.string(container, .disk) ?? ""
        deviceName = FlexibleDecoding.string(container, .deviceName)
            ?? FlexibleDecoding.string(container, .mediaName)
            ?? disk
        capacity = FlexibleDecoding.int64(container, .capacity)
        type = FlexibleDecoding.string(container, .type) ?? ""
    }
}

struct GPUInfo: Hashable, Sendable, Decodable {
    var name: String
    var vendor: String
    var vramBytes: Int64?

    enum CodingKeys: String, CodingKey { case name, vendor, vramBytes }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = FlexibleDecoding.string(container, .name) ?? "GPU"
        vendor = FlexibleDecoding.string(container, .vendor) ?? ""
        vramBytes = FlexibleDecoding.int64(container, .vramBytes)
    }
}

struct MemoryModule: Hashable, Sendable, Decodable {
    var capacity: Int64?
    var type: String
    var manufacturer: String

    enum CodingKeys: String, CodingKey { case capacity, type, manufacturer }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        capacity = FlexibleDecoding.int64(container, .capacity)
        type = FlexibleDecoding.string(container, .type) ?? ""
        manufacturer = FlexibleDecoding.string(container, .manufacturer) ?? ""
    }
}

struct MonitoringInfo: Sendable, Decodable {
    var machineID: String
    var latestCpuPc: Int?
    var latestMemoryPc: Int?
    var os: String
    var hostname: String
    var currentUser: String
    var wanIP: String
    var disks: [DiskMonitor]
    var cpuOffenders: [CPUOffender]

    enum CodingKeys: String, CodingKey {
        case machineID, latestCpuPc, latestMemoryPc, os, hostname, currentUser, wanIP, disks, cpuOffenders
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        machineID = FlexibleDecoding.string(container, .machineID) ?? ""
        latestCpuPc = FlexibleDecoding.int(container, .latestCpuPc)
        latestMemoryPc = FlexibleDecoding.int(container, .latestMemoryPc)
        os = FlexibleDecoding.string(container, .os) ?? ""
        hostname = FlexibleDecoding.string(container, .hostname) ?? ""
        currentUser = FlexibleDecoding.string(container, .currentUser) ?? ""
        wanIP = FlexibleDecoding.string(container, .wanIP) ?? ""
        disks = (try? container.decodeIfPresent([DiskMonitor].self, forKey: .disks)) ?? []
        cpuOffenders = (try? container.decodeIfPresent([CPUOffender].self, forKey: .cpuOffenders)) ?? []
    }
}

struct DiskMonitor: Hashable, Sendable, Decodable {
    var name: String
    var usedPercentage: Double?

    enum CodingKeys: String, CodingKey { case name, usedPercentage }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = FlexibleDecoding.string(container, .name) ?? "Disk"
        usedPercentage = FlexibleDecoding.double(container, .usedPercentage)
    }
}

struct CPUOffender: Hashable, Sendable, Decodable {
    var name: String
    var usedPercentage: Double?

    enum CodingKeys: String, CodingKey { case name, usedPercentage }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = FlexibleDecoding.string(container, .name) ?? "Process"
        usedPercentage = FlexibleDecoding.double(container, .usedPercentage)
    }
}
