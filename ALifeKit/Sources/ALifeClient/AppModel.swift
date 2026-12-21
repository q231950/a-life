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

/// Whose helpers are open, and where they were opened from, so they open
/// by what you clicked: the character's row in the list, or its
/// conversation.
public struct ShownHelpers: Equatable, Identifiable, Sendable {
    /// Where a character's helpers were opened from.
    public enum Place: Equatable, Sendable {
        /// The character's row in the list: its count of helpers out, or its
        /// context menu.
        case list
        /// The character's conversation: its Helpers button, or the menu.
        case conversation
    }

    /// The character's session id.
    public let sessionID: String
    /// Where they were opened from.
    public let place: Place

    public init(sessionID: String, place: Place) {
        self.sessionID = sessionID
        self.place = place
    }

    /// The character's, wherever they were opened from.
    public var id: String { sessionID }
}

/// What the app is doing, whichever way it shows the characters: who you're
/// talking to, what is open, and the `Narrator`, which says the characters'
/// lines and keeps their calls, fed from here where there's no lot to stand
/// on.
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
    /// Whether Waiting for you is open: everyone waiting for your answer,
    /// with what each is asking.
    public var showsWaitingForYou = false
    /// Whose helpers are open, and from where, or `nil` while nobody's are.
    /// Opened with `showHelpers(of:from:)`.
    public var shownHelpers: ShownHelpers?
    /// Says the characters' lines out loud and keeps their calls.
    public let narrator: Narrator
    /// Whether the character whose conversation is open says its new lines
    /// out loud, in its voice, while the narrator is fed from here
    /// (`startNarrating()`), as in Minimal. Off, they're only read there.
    /// The app sets it from Settings' Read the open conversation aloud.
    public var readsOpenConversationAloud = false
    /// The character you're talking to out loud, by session id, set by the
    /// voice conversation while it is on, or `nil`. It is in earshot,
    /// whatever is open, so its new lines are said at once, in its voice,
    /// and only its.
    public var voicePartnerID: String?

    @ObservationIgnored private let server: ServerConnection
    @ObservationIgnored private let notifications: any NotificationClearing
    /// Counts each start and stop of feeding the narrator, so that what an
    /// earlier one left waiting to happen knows it's over.
    @ObservationIgnored private var narration = 0
    /// What the narrator was last told, while it's fed from here.
    @ObservationIgnored private var narrated: Narrated?

    /// What the narrator was told: who said what, and who was in earshot
    /// and in sight then.
    private struct Narrated: Equatable {
        let speakers: [Narrator.Speaker]
        let earshot: Set<String>
        let inSight: Set<String>
    }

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

    /// Opens the helpers of the character with `id`, from `place`, if it
    /// has sent any off in this conversation. Returns whether it did: with
    /// none, there is nothing to open.
    @discardableResult
    public func showHelpers(of id: String, from place: ShownHelpers.Place) -> Bool {
        guard let session = server.session(id), !session.helpers.ids.isEmpty else { return false }
        let shown = ShownHelpers(sessionID: id, place: place)
        if shownHelpers != shown { shownHelpers = shown }
        return true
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

    // MARK: Earshot without a lot

    /// The character whose conversation is open, where there's no lot to
    /// stand on: what it says is in front of you, so it is read rather than
    /// kept for a call.
    public var inSight: Set<String> {
        selectedID.map { [$0] } ?? []
    }

    /// Who you hear where there's no lot to stand on: the character you're
    /// talking to out loud, or else the one whose conversation is open,
    /// while it is read aloud, and otherwise nobody.
    public var earshot: Set<String> {
        if let voicePartnerID { return [voicePartnerID] }
        return readsOpenConversationAloud ? inSight : []
    }

    /// Feeds the narrator from here, for an interface without a lot, as
    /// Minimal is: what the characters say, with `earshot` and `inSight`,
    /// each time any of them changes, until `stopNarrating()`. Picking
    /// another character moves earshot over: what the first was saying is
    /// cut off and kept, and it calls you once its job is done, as walking
    /// away from it on the lot does. The lot feeds the narrator itself,
    /// from where you stand.
    public func startNarrating() {
        narration += 1
        narrated = nil
        follow(narration)
    }

    /// Stops feeding the narrator from here, and hushes it: the lot takes
    /// over, or nothing is shown.
    public func stopNarrating() {
        narration += 1
        narrated = nil
        narrator.hush()
    }

    /// Tells the narrator what changed since it was last told, and follows
    /// what it was told this time for the next change, for as long as
    /// `narration` is the one going.
    private func follow(_ narration: Int) {
        guard narration == self.narration else { return }
        let now = withObservationTracking {
            Narrated(speakers: speakers, earshot: earshot, inSight: inSight)
        } onChange: { [weak self] in
            // Told before the change; the change is in by the time this runs.
            Task { @MainActor [weak self] in self?.follow(narration) }
        }
        let moved = narrated.map { $0.earshot != now.earshot || $0.inSight != now.inSight } ?? true
        if moved {
            narrator.listenerMoved(inEarshot: now.earshot, inSight: now.inSight)
        }
        if moved || narrated?.speakers != now.speakers {
            narrator.listen(to: now.speakers, inEarshot: now.earshot, inSight: now.inSight)
        }
        narrated = now
    }
}
