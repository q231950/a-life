import Foundation

/// A task sent to a character, and where to find what came of it: the
/// message it was sent as, in the conversation it was sent in. (In the app
/// and to Siri it is a task; `Task` is Swift's, and the server's `JobWatch`
/// already uses "job" for one run of a character.)
public struct Errand: Codable, Equatable, Identifiable, Sendable {
    /// The session's id, such as `builder`.
    public var sessionID: String
    /// The conversation it was sent in. `nil` if the server didn't say and
    /// it couldn't be found.
    public var conversationID: String?
    /// The message it was sent as. `nil` as for `conversationID`.
    public var messageID: String?
    /// The task as it was said, in full.
    public var task: String
    /// The character's name and shirt colour when it was sent.
    public var agentName: String
    public var agentColor: String?
    public var sentAt: Date
    /// The task in at most eight words (see `TaskSummary`), once made.
    public var summary: String?

    public init(
        sessionID: String, conversationID: String? = nil, messageID: String? = nil, task: String,
        agentName: String, agentColor: String? = nil, sentAt: Date = Date(), summary: String? = nil
    ) {
        self.sessionID = sessionID
        self.conversationID = conversationID
        self.messageID = messageID
        self.task = task
        self.agentName = agentName
        self.agentColor = agentColor
        self.sentAt = sentAt
        self.summary = summary
    }

    /// `session/conversation/message`, with a `-` for what isn't known.
    public var id: String {
        [sessionID, conversationID ?? "-", messageID ?? "-"].joined(separator: "/")
    }

    /// What to call it where there is room for a few words.
    public var title: String { summary ?? TaskSummary.fallback(from: task, agentName: agentName) }
}
