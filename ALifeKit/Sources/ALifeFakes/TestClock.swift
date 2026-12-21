import ALifeVoice
import Foundation

/// A `VoiceClock` that only moves when it is moved, so a test can have a
/// pause go by without waiting for it. For tests and previews only.
public final class TestClock: VoiceClock, @unchecked Sendable {
    private struct Sleeper {
        let deadline: Duration
        let continuation: CheckedContinuation<Void, Error>
    }

    /// What happens to a sleeper when it starts sleeping.
    private enum Start {
        case wakes
        case cancelled
        case sleeps
    }

    private let lock = NSLock()
    private var current = Duration.zero
    private var sleepers: [Int: Sleeper] = [:]
    /// Sleepers cancelled before they had started sleeping.
    private var cancelled: Set<Int> = []
    private var nextID = 0

    public init() {}

    public var now: Duration {
        lock.withLock { current }
    }

    /// How many are sleeping, waiting for the clock to be moved.
    public var sleeping: Int {
        lock.withLock { sleepers.count }
    }

    public func sleep(until deadline: Duration) async throws {
        let id: Int = lock.withLock {
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let start: Start = lock.withLock {
                    if cancelled.remove(id) != nil { return .cancelled }
                    if deadline <= current { return .wakes }
                    sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                    return .sleeps
                }
                switch start {
                case .wakes: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .sleeps: break
                }
            }
        } onCancel: {
            let sleeper: Sleeper? = lock.withLock {
                if let sleeper = sleepers.removeValue(forKey: id) { return sleeper }
                cancelled.insert(id)
                return nil
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the clock on by `duration`, waking everyone sleeping until a
    /// time it has now got to, earliest first.
    public func advance(by duration: Duration) {
        let due: [Sleeper] = lock.withLock {
            current += duration
            let due = sleepers.filter { $0.value.deadline <= current }
            for id in due.keys { sleepers[id] = nil }
            return due.values.sorted { $0.deadline < $1.deadline }
        }
        for sleeper in due {
            sleeper.continuation.resume()
        }
    }
}
