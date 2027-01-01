import Foundation
import UIKit

protocol SessionClock: AnyObject, Sendable {
    func now() -> Date
    func sleep(seconds: TimeInterval) async
}

final class SystemSessionClock: SessionClock, @unchecked Sendable {
    func now() -> Date { Date() }

    func sleep(seconds: TimeInterval) async {
        let nanoseconds = UInt64(max(seconds, 0) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }
}

/// Test clock. Sleepers resume when the test advances time, or when the task is cancelled.
final class ManualSessionClock: SessionClock, @unchecked Sendable {
    private struct Waiter {
        let id: UUID
        let deadline: Date
        let continuation: CheckedContinuation<Void, Never>
    }

    private let lock = NSLock()
    private var current: Date
    private var waiters: [Waiter] = []
    private var cancelledBeforeEnqueue: Set<UUID> = []

    init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = now
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    var pendingWaiterCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return waiters.count
    }

    func sleep(seconds: TimeInterval) async {
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.enqueue(waiterID: waiterID, seconds: seconds, continuation: continuation)
            }
        } onCancel: {
            self.cancel(waiterID: waiterID)
        }
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        let ready = waiters.filter { $0.deadline <= current }
        waiters.removeAll { $0.deadline <= current }
        lock.unlock()
        ready.forEach { $0.continuation.resume() }
    }

    private func enqueue(waiterID: UUID, seconds: TimeInterval, continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        let deadline = current.addingTimeInterval(max(seconds, 0))
        if cancelledBeforeEnqueue.remove(waiterID) != nil || deadline <= current || Task.isCancelled {
            lock.unlock()
            continuation.resume()
            return
        }
        waiters.append(Waiter(id: waiterID, deadline: deadline, continuation: continuation))
        lock.unlock()
    }

    private func cancel(waiterID: UUID) {
        lock.lock()
        if let index = waiters.firstIndex(where: { $0.id == waiterID }) {
            let waiter = waiters.remove(at: index)
            lock.unlock()
            waiter.continuation.resume()
            return
        }
        cancelledBeforeEnqueue.insert(waiterID)
        lock.unlock()
    }
}

protocol BackgroundTaskHolding: AnyObject {
    func begin(name: String, expiration: @escaping () -> Void) -> Int
    func end(_ identifier: Int)
}

final class SystemBackgroundTasks: BackgroundTaskHolding {
    func begin(name: String, expiration: @escaping () -> Void) -> Int {
        Int(UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: expiration).rawValue)
    }

    func end(_ identifier: Int) {
        UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: identifier))
    }
}
