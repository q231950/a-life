import ALifeClient
import SwiftUI

extension EnvironmentValues {
    /// Each character's shirt, by session, for the panels to show them in.
    /// The lot fills it from its characters; a character missing from it
    /// hasn't reached the lot yet.
    @Entry public var shirts: [String: PlatformColor] = [:]
    /// Says the characters' lines out loud, and keeps their calls.
    @Entry public var narrator: Narrator? = nil
    /// What a character's conversation was asked to show: the reply a
    /// tapped notification is about, a request waiting for your answer, or
    /// the call that sent a helper off. The conversation it is in scrolls to
    /// it, from its start, once it has it from the server, and then sets it
    /// back to `nil`. The app hands it in from where it follows
    /// notifications.
    @Entry public var requestedReply: Binding<RequestedReply?> = .constant(nil)
}

/// Something to show in a character's conversation: a reply, as a tapped
/// notification asks for it, or any other entry in it, such as a request
/// waiting for your answer.
public struct RequestedReply: Equatable, Sendable {
    /// The character's session id.
    public let session: String
    /// The entry's id in the conversation (`ConversationEntry.id`).
    public let entry: String

    /// The reply with the message id `message`.
    public init(session: String, message: String) {
        self.init(session: session, entry: ConversationEntry.message(Message(id: message, kind: .agent, speaker: "", text: "")).id)
    }

    /// The entry with the id `entry` (`ConversationEntry.id`).
    public init(session: String, entry: String) {
        self.session = session
        self.entry = entry
    }
}
