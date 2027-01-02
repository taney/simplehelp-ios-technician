import Foundation

enum SessionConnectPolicy {
    /// Slow remote machines can take about 20 seconds to answer `connectTo`.
    /// Keep a hard stop, with enough margin for that reply to arrive.
    static let connectToTimeout: TimeInterval = 60
    static let setupTimeout: TimeInterval = 45
    static let remoteAcceptTimeout: TimeInterval = 90
    static let firstFrameWait: TimeInterval = 2.8
    static let slowFirstFrameWait: TimeInterval = 6
    static let firstFrameRetryLimit = 2

    static func firstFrameWait(previousConnectMs: Int?) -> TimeInterval {
        if let previousConnectMs, previousConnectMs >= SessionAutoPolicy.slowMachineConnectMs {
            return slowFirstFrameWait
        }
        return firstFrameWait
    }
    static let earlyFrameLimit = 48
    static let connectActivityWindow: TimeInterval = 8
    static let waitingForScreenStatus = "Waiting for the remote screen…"

    static func waitingForMachineStatus(title: String, elapsedSeconds: Int) -> String {
        "Waiting for \(title) to accept… \(max(elapsedSeconds, 0))s"
    }
    static let requestingScreenAgainStatus = "Requesting the remote screen again…"
    static let stillWaitingForMachineStatus = "Still waiting for the remote machine…"

    static let timedOutStatus =
        "Connection timed out. The remote machine did not respond. Tap Reconnect."
    static let setupTimedOutStatus =
        "Connection timed out before the remote desktop started. Tap Reconnect."

    static func timeout(forTestingConnectTo connectTo: TimeInterval?, setup: TimeInterval?) -> (connectTo: TimeInterval, setup: TimeInterval) {
        (connectTo ?? connectToTimeout, setup ?? setupTimeout)
    }

    static func shouldExtendConnectWait(
        socketAlive: Bool,
        secondsSinceLastInbound: TimeInterval?,
        elapsed: TimeInterval,
        ceiling: TimeInterval,
        activityWindow: TimeInterval = connectActivityWindow
    ) -> Bool {
        guard socketAlive, elapsed + 0.05 < ceiling else { return false }
        guard let secondsSinceLastInbound, secondsSinceLastInbound <= activityWindow else { return false }
        return true
    }

    static func extendedConnectWait(elapsed: TimeInterval, ceiling: TimeInterval) -> TimeInterval {
        max(0.2, ceiling - elapsed)
    }

    static func shouldRetryFirstFrame(retriesUsed: Int, tilesDrawn: Int, limit: Int = firstFrameRetryLimit) -> Bool {
        tilesDrawn == 0 && retriesUsed < limit
    }

    static func elapsedMilliseconds(since start: Date, now: Date = Date()) -> Int {
        max(0, Int((now.timeIntervalSince(start) * 1000).rounded()))
    }

    /// Console notifications that the WebTech session UI ignores. They are not a connect reply.
    static func isIgnoredConsoleNotification(_ type: Int) -> Bool {
        switch type {
        case SHPC.notifyListChanged, SHPC.notifyCustomerLiveChanged,
             SHPC.notifyMachineAdded, SHPC.notifyMachineOnline, SHPC.notifyMachineOffline,
             SHPC.notifyMachineRemoved, SHPC.notifyMachineRemovedByID,
             SHPC.notifyMachineFilterableChanged, SHPC.notifyMachineDataChanged,
             SHPC.notifySessionAdded, SHPC.notifySessionRemoved,
             SHPC.notifyTechPresence, SHPC.notifyUnknown23000,
             SHPC.notifyTechOnline, SHPC.notifyTechOffline:
            return true
        default:
            return false
        }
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
