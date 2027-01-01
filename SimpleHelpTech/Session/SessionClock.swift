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

/// Test clock. Sleepers resume only when the test advances time.
final class ManualSessionClock: SessionClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var waiters: [(deadline: Date, continuation: CheckedContinuation<Void, Never>)] = []

    init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = now
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func sleep(seconds: TimeInterval) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            let deadline = current.addingTimeInterval(max(seconds, 0))
            if deadline <= current {
                lock.unlock()
                continuation.resume()
                return
            }
            waiters.append((deadline, continuation))
            lock.unlock()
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
