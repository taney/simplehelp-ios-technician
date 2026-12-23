import Foundation

enum MultiSessionError: Equatable, Error {
    case limitReached(Int)
}

struct MultiSessionManager: Equatable {
    static let maxConcurrent = 4

    private(set) var sessions: [LocalRemoteSession] = []

    var count: Int { sessions.count }

    func contains(_ targetID: String) -> Bool {
        sessions.contains { $0.targetID == targetID }
    }

    func canOpen(_ targetID: String) -> Bool {
        contains(targetID) || sessions.count < Self.maxConcurrent
    }

    @discardableResult
    mutating func open(targetID: String, title: String, startedAt: Date = Date()) throws -> LocalRemoteSession {
        if let index = sessions.firstIndex(where: { $0.targetID == targetID }) {
            sessions[index].title = title
            sessions[index].startedAt = startedAt
            let existing = sessions.remove(at: index)
            sessions.insert(existing, at: 0)
            return existing
        }
        guard sessions.count < Self.maxConcurrent else {
            throw MultiSessionError.limitReached(Self.maxConcurrent)
        }
        let session = LocalRemoteSession(
            id: UUID().uuidString,
            targetID: targetID,
            title: title,
            startedAt: startedAt,
            status: "Connecting"
        )
        sessions.insert(session, at: 0)
        return session
    }

    mutating func updateStatus(targetID: String, status: String) {
        guard let index = sessions.firstIndex(where: { $0.targetID == targetID }) else { return }
        sessions[index].status = status
    }

    mutating func close(targetID: String) {
        sessions.removeAll { $0.targetID == targetID }
    }

    mutating func closeAll() {
        sessions.removeAll()
    }
}
