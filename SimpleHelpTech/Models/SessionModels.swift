import Foundation

struct Customer: Identifiable, Hashable, Sendable, Decodable {
    var customerID: String
    var username: String
    var hostname: String
    var os: String
    var wanIP: String
    var country: String
    var timeInQueue: Int64?
    var details: [String: String]

    var id: String { customerID }

    var displayName: String {
        if let name = details["Name"], !name.isEmpty { return name }
        if let name = details["name"], !name.isEmpty { return name }
        if !hostname.isEmpty { return hostname }
        if !username.isEmpty { return username }
        return customerID
    }

    enum CodingKeys: String, CodingKey {
        case customerID, username, hostname, os, wanIP, country, timeInQueue, details
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        customerID = FlexibleDecoding.string(container, .customerID) ?? UUID().uuidString
        username = FlexibleDecoding.string(container, .username) ?? ""
        hostname = FlexibleDecoding.string(container, .hostname) ?? ""
        os = FlexibleDecoding.string(container, .os) ?? ""
        wanIP = FlexibleDecoding.string(container, .wanIP) ?? ""
        country = FlexibleDecoding.string(container, .country) ?? ""
        timeInQueue = FlexibleDecoding.int64(container, .timeInQueue)
        details = (try? container.decodeIfPresent([String: String].self, forKey: .details)) ?? [:]
    }
}

struct SupportSession: Identifiable, Hashable, Sendable, Decodable {
    var sessionID: String
    var customer: Customer?
    var technicianDisplayName: String
    var technicianUsername: String
    var elapsedTime: Int64?
    var startTime: Int64?

    var id: String { sessionID }

    enum CodingKeys: String, CodingKey {
        case sessionID, customer, technicianDisplayName, technicianUsername, elapsedTime, startTime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = FlexibleDecoding.string(container, .sessionID) ?? UUID().uuidString
        customer = try? container.decodeIfPresent(Customer.self, forKey: .customer)
        technicianDisplayName = FlexibleDecoding.string(container, .technicianDisplayName) ?? ""
        technicianUsername = FlexibleDecoding.string(container, .technicianUsername) ?? ""
        elapsedTime = FlexibleDecoding.int64(container, .elapsedTime)
        startTime = FlexibleDecoding.int64(container, .startTime)
    }
}

struct AccessSession: Identifiable, Hashable, Sendable, Decodable {
    var sessionID: String
    var machine: Machine?
    var technicianDisplayName: String
    var technicianUsername: String
    var elapsedTime: Int64?
    var startTime: Int64?

    var id: String { sessionID }

    enum CodingKeys: String, CodingKey {
        case sessionID, machine, technicianDisplayName, technicianUsername, elapsedTime, startTime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = FlexibleDecoding.string(container, .sessionID) ?? UUID().uuidString
        machine = try? container.decodeIfPresent(Machine.self, forKey: .machine)
        technicianDisplayName = FlexibleDecoding.string(container, .technicianDisplayName) ?? ""
        technicianUsername = FlexibleDecoding.string(container, .technicianUsername) ?? ""
        elapsedTime = FlexibleDecoding.int64(container, .elapsedTime)
        startTime = FlexibleDecoding.int64(container, .startTime)
    }
}

struct HistoryEntry: Identifiable, Hashable, Sendable, Decodable {
    var sessionID: String
    var type: String
    var technicianName: String
    var technicianUsername: String
    var start: Int64?
    var duration: Int64?
    var mode: String
    var comments: String
    var machine: Machine?
    var customer: Customer?

    var id: String { sessionID }

    var subject: String {
        if let machine { return machine.displayName }
        if let customer { return customer.displayName }
        return sessionID
    }

    enum CodingKeys: String, CodingKey {
        case sessionID, type, technicianName, technicianUsername, start, duration, mode, comments, machine, customer
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = FlexibleDecoding.string(container, .sessionID) ?? UUID().uuidString
        type = FlexibleDecoding.string(container, .type) ?? ""
        technicianName = FlexibleDecoding.string(container, .technicianName) ?? ""
        technicianUsername = FlexibleDecoding.string(container, .technicianUsername) ?? ""
        start = FlexibleDecoding.int64(container, .start)
        duration = FlexibleDecoding.int64(container, .duration)
        mode = FlexibleDecoding.string(container, .mode) ?? ""
        comments = FlexibleDecoding.string(container, .comments) ?? ""
        machine = try? container.decodeIfPresent(Machine.self, forKey: .machine)
        customer = try? container.decodeIfPresent(Customer.self, forKey: .customer)
    }
}
