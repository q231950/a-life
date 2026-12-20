import Foundation
import Observation

/// Takes a character's notifications away once you've opened its
/// conversation: you've seen what they were about. The iPhone and iPad app
/// clears them from Notification Centre; a Mac, the tests and the previews
/// have none to clear.
public protocol NotificationClearing {
    /// Takes away the notifications delivered about the character with
    /// this session id.
    @MainActor func clearNotifications(about sessionID: String)
}

/// Clears nothing, for where there are no notifications.
public struct NoNotifications: NotificationClearing {
    public init() {}
    public func clearNotifications(about sessionID: String) {}
}

/// What the app is doing, whichever way it shows the characters: who you're
/// talking to, what is open, and the `Narrator`, which says the characters'
/// lines and keeps their calls.
///
/// The app makes one and puts it in the environment, beside the
/// `ServerConnection`. What only the platform can do comes in through
/// `init`, so tests and previews can hand in their own. Who you're talking
/// to and what's open are values of their own, so picking someone doesn't
/// draw what's open again, nor the other way round.
@MainActor
@Observable
public final class AppModel {
    /// The character you're talking to, by session id, or `nil` for nobody
    /// picked yet. The lot falls back to the first character for `nil`
    /// (`ServerConnection.session(selectedBy:)`). Set with `select(_:)`.
    public private(set) var selectedID: String?
    /// Whether Settings is open.
    public var showsSettings = false
    /// Whether the log is open.
    public var showsLog = false
    /// Says the characters' lines out loud and keeps their calls.
    public let narrator: Narrator

    @ObservationIgnored private let server: ServerConnection
    @ObservationIgnored private let notifications: any NotificationClearing

    /// `speechEngine` says the characters' lines, `heardStore` keeps which
    /// of them you've heard between launches, and `notifications` clears
    /// a character's notifications once you open it.
    public init(
        server: ServerConnection,
        speechEngine: any SpeechEngine,
        heardStore: any HeardRepliesStoring = InMemoryHeardRepliesStore(),
        notifications: any NotificationClearing = NoNotifications()
    ) {
        self.server = server
        self.notifications = notifications
        narrator = Narrator(engine: speechEngine, log: server.log, heardStore: heardStore)
    }

    /// Talks to the character with `id`, or to nobody for `nil`. Opening a
    /// character's conversation shows what it said, so its missed call goes,
    /// and its notifications with it. Nobody else's.
    public func select(_ id: String?) {
        if selectedID != id { selectedID = id }
        guard let id else { return }
        narrator.clearMissedCall(from: id)
        notifications.clearNotifications(about: id)
    }

    /// Ends the call from the character with `id`, ringing or missed,
    /// without hearing it or opening its conversation, so the next one
    /// shows. Its notifications go too: you've dealt with what they were
    /// about.
    public func decline(callFrom id: String) {
        narrator.decline(callFrom: id)
        notifications.clearNotifications(about: id)
    }

    /// Talks to the character with `id` once the server has listed it, as
    /// for a tapped notification or Siri: on a cold launch that waits for
    /// the connection, for `timeout` at most. Returns whether it did.
    @discardableResult
    public func select(waitingFor id: String, within timeout: Duration = .seconds(10)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while server.session(id) == nil {
            guard ContinuousClock.now < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled else { return false }
        select(id)
        return true
    }

    /// What each character has said lately, and whether it's still on the
    /// job, for the narrator, in the server's order, which gives each its
    /// voice. Only what it said since you came: what it did while you were
    /// away, or while finishing a job it had before, is left out of
    /// `newMessages`, and only goes to the log. A job it finished while you
    /// were away is a missed call.
    public var speakers: [Narrator.Speaker] {
        server.sessions.map {
            Narrator.Speaker(
                id: $0.id, name: $0.name, messages: $0.newMessages, isWorking: $0.isOnTheJob,
                finishedWhileAway: $0.finishedWhileAway
            )
        }
    }
}
