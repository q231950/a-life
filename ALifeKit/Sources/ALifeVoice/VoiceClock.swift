import Foundation

/// The time, as the voice conversation tells it: how long it has been since
/// the clock started, and a way to wait for a later time. The app's goes by
/// the device's clock; the tests' only moves when they move it, so the
/// pauses in a conversation can be tested without waiting for them.
public protocol VoiceClock: Sendable {
    /// How long it has been since the clock started.
    var now: Duration { get }
    /// Returns once `now` has got to `deadline`, at once if it has already.
    /// Throws if the task waiting is cancelled first.
    func sleep(until deadline: Duration) async throws
}

/// The device's clock, which goes on while the device sleeps.
public struct ContinuousVoiceClock: VoiceClock {
    private let start = ContinuousClock.now

    public init() {}

    public var now: Duration {
        start.duration(to: .now)
    }

    public func sleep(until deadline: Duration) async throws {
        try await Task.sleep(until: start.advanced(by: deadline), clock: .continuous)
    }
}
