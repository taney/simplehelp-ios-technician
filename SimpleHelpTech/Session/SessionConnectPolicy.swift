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
        let plane = value["plane"].int.map(String.init) ?? "none"
        let payload = value["payload"]
        let type = payload["type"].int ?? payload["payload"]["type"].int ?? value["type"].int
        let conv = payload["conv"].int ?? payload["conv"].string.flatMap(Int.init) ?? value["conv"].int
        let keys = (payload.object?.keys.sorted() ?? value.object?.keys.sorted() ?? []).joined(separator: ",")
        let typeText = type.map(String.init) ?? "none"
        let convText = conv.map(String.init) ?? "none"
        return "plane=\(plane) type=\(typeText) conv=\(convText) keys=\(keys)"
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
