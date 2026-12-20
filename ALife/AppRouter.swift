import ALifeClient
import Observation

/// Where the app is asked to go from outside it: a tapped notification
/// (the character it is about, and the reply to open its conversation at)
/// and an "open" intent from Siri, Shortcuts or Spotlight (a character's
/// conversation). The app delegate and the intents hand it the request,
/// whether the app was open, in the background or launched by it, and
/// `RouterFollowing` follows it once the server has listed that character.
/// Only the iPhone and iPad app gets notifications.
@MainActor
@Observable
final class AppRouter {
    /// The one router, which the intents can reach without the view tree.
    static let shared = AppRouter()

    /// A reply to show in a character's conversation.
    struct Reply: Equatable {
        /// The character's session id.
        let session: String
        /// The reply's message id.
        let message: String
    }

    /// A conversation to open, as an intent asked for it.
    struct Opening: Equatable {
        /// The character's session id.
        let session: String
    }

    /// A tapped notification, until it has been followed.
    var pending: PushRoute?
    /// The reply the conversation scrolls to once it has it from the
    /// server, rather than to the latest.
    var reply: Reply?
    /// A conversation an intent asked to open, until it has been followed.
    var opening: Opening?

    /// Asks the app to open `session`'s conversation.
    func open(session: String) {
        opening = Opening(session: session)
    }
}
