import ALifeClient
import SwiftUI

extension EnvironmentValues {
    /// Each character's shirt, by session, for the panels to show them in.
    /// The lot fills it from its characters; a character missing from it
    /// hasn't reached the lot yet.
    @Entry public var shirts: [String: PlatformColor] = [:]
    /// Says the characters' lines out loud, and keeps their calls.
    @Entry public var narrator: Narrator? = nil
    /// The reply a tapped notification asked to show, which the
    /// conversation it is in scrolls to, from its start, once it has it from
    /// the server, and then sets back to `nil`. The app hands it in from
    /// where it follows notifications.
    @Entry public var requestedReply: Binding<RequestedReply?> = .constant(nil)
}

/// A reply to show in a character's conversation, as a tapped notification
/// asks for it.
public struct RequestedReply: Equatable, Sendable {
    /// The character's session id.
    public let session: String
    /// The reply's message id.
    public let message: String

    public init(session: String, message: String) {
        self.session = session
        self.message = message
    }
}
