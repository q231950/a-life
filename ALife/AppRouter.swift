import ALifeClient
import ALifeSharedUI
import Foundation
import Observation

/// Where the app is asked to go from outside it: a tapped notification
/// (the character it is about, and the reply to open its conversation at)
/// and an "open" intent from Siri, Shortcuts or Spotlight (a character's
/// conversation, or talking to one out loud). The app delegate and the
/// intents hand it the request, whether the app was open, in the background
/// or launched by it, and `RouterFollowing` follows it once the server has
/// listed that character; `RootView` starts the talking.
/// Only the iPhone and iPad app gets notifications.
@MainActor
@Observable
final class AppRouter {
    /// The one router, which the intents can reach without the view tree.
    static let shared = AppRouter()

    /// A conversation to open, as an intent asked for it.
    struct Opening: Equatable {
        /// The character's session id.
        let session: String
    }

    /// A tapped notification, until it has been followed.
    var pending: PushRoute?
    /// The reply the conversation scrolls to once it has it from the
    /// server, rather than to the latest. The lot hands it to the
    /// conversation as the `requestedReply` environment value.
    var reply: RequestedReply?
    /// A conversation an intent asked to open, until it has been followed.
    var opening: Opening?

    /// Talking out loud, as an intent asked for it.
    struct Talking: Equatable {
        /// The character's session id, or `nil` to be asked who.
        let session: String?
        /// Told apart from an earlier ask to talk to the same character.
        let id = UUID()
    }

    /// Talking out loud an intent asked for, until it has been followed.
    var talking: Talking?

    /// Asks the app to open `session`'s conversation.
    func open(session: String) {
        opening = Opening(session: session)
    }

    /// Asks the app to start talking out loud with `session`, or, with
    /// none, hands-free, asking who you'd like to talk to.
    func talk(to session: String?) {
        talking = Talking(session: session)
    }
}
