import Foundation

enum SessionConnectPolicy {
    static let connectToTimeout: TimeInterval = 20
    static let setupTimeout: TimeInterval = 30
    static let remoteAcceptTimeout: TimeInterval = 90

    static let timedOutStatus =
        "Connection timed out. The remote machine did not respond. Tap Reconnect."
    static let setupTimedOutStatus =
        "Connection timed out before the remote desktop started. Tap Reconnect."

    static func timeout(forTestingConnectTo connectTo: TimeInterval?, setup: TimeInterval?) -> (connectTo: TimeInterval, setup: TimeInterval) {
        (connectTo ?? connectToTimeout, setup ?? setupTimeout)
    }

    static func unhandledSummary(_ value: JSONValue) -> String {
        setupSummary(value)
    }

    static func setupSummary(_ value: JSONValue) -> String {
        let plane = value["plane"].int.map(String.init) ?? "none"
        let payload = value["payload"]
        let type = payload["type"].int ?? payload["payload"]["type"].int ?? value["type"].int
        let conv = payload["conv"].int ?? payload["conv"].string.flatMap(Int.init) ?? value["conv"].int
        let nestedPlane = payload["plane"].int
        let keys = (payload.object?.keys.sorted() ?? value.object?.keys.sorted() ?? []).joined(separator: ",")
        let nestedTypes = nestedNotificationTypes(payload)
        var parts = [
            "plane=\(plane)",
            "type=\(type.map(String.init) ?? "none")",
            "conv=\(conv.map(String.init) ?? "none")",
            "keys=\(keys)"
        ]
        if let nestedPlane {
            parts.append("nestedPlane=\(nestedPlane)")
        }
        if !nestedTypes.isEmpty {
            parts.append("nestedTypes=\(nestedTypes.map(String.init).joined(separator: ","))")
            parts.append("nestedCount=\(nestedTypes.count)")
        }
        return parts.joined(separator: " ")
    }

    static func batchMessages(from payload: JSONValue) -> [JSONValue] {
        payload["messages"].array ?? payload["msgs"].array ?? []
    }

    static func nestedNotificationTypes(_ payload: JSONValue) -> [Int] {
        var types: [Int] = []
        collectNotificationTypes(payload, into: &types, depth: 0)
        return types
    }

    private static func collectNotificationTypes(_ value: JSONValue, into types: inout [Int], depth: Int) {
        guard depth < 6 else { return }
        if let type = value["type"].int {
            types.append(type)
        }
        for message in batchMessages(from: value) {
            collectNotificationTypes(message, into: &types, depth: depth + 1)
        }
        if value["payload"].object != nil {
            collectNotificationTypes(value["payload"], into: &types, depth: depth + 1)
        }
    }
}

enum SessionToolbarPolicy {
    static let hideAfter: TimeInterval = 3.5

    static func shouldKeepExpanded(
        sessionReady: Bool,
        connectionFailed: Bool,
        menuOpen: Bool
    ) -> Bool {
        !sessionReady || connectionFailed || menuOpen
    }

    static func shouldAutoHide(
        sessionReady: Bool,
        connectionFailed: Bool,
        menuOpen: Bool,
        idleFor: TimeInterval
    ) -> Bool {
        guard !shouldKeepExpanded(
            sessionReady: sessionReady,
            connectionFailed: connectionFailed,
            menuOpen: menuOpen
        ) else {
            return false
        }
        return idleFor > hideAfter
    }
}
