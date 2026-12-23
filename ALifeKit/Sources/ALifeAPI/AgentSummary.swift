import Foundation

/// One character on the lot, in brief: what `GET /v1/agents` lists, for
/// Siri, Shortcuts and widgets, which want to know who is there and what
/// they are doing without every conversation `GET /v1/sessions` sends.
public struct AgentSummary: Codable, Equatable, Identifiable, Sendable {
    /// The session's id, such as `builder`. It never changes.
    public let id: String
    public var name: String
    /// The shirt, as `#RRGGBB`. `nil` leaves it to the front end.
    public var color: String?
    /// The avatar it wears, by its id (see `Avatar`). `nil` if it wears none.
    public var avatar: String?
    /// What the character is for, in a line. `nil` if it has none.
    public var about: String?
    public var status: RunStatus
    public var stopReason: StopReason?
    /// When a character that stopped on the usage limit carries on by itself.
    public var resumesAt: Date?
    /// What it is doing right now, such as the name of a tool.
    public var activity: String?
    /// How many tool calls wait for a yes or no.
    public var approvals: Int
    /// How many helpers (sheep) it has out.
    public var subagents: Int
    /// Whether its tool calls are allowed without asking. While it is on, a
    /// waiting call doesn't wait for you.
    public var autoApprove: Bool
    /// The conversation going on in its session.
    public var conversationID: String?
    /// The sequence number of the last event in it.
    public var lastSeq: Int

    public init(
        id: String, name: String, color: String? = nil, avatar: String? = nil, about: String? = nil, status: RunStatus = .idle,
        stopReason: StopReason? = nil, resumesAt: Date? = nil, activity: String? = nil, approvals: Int = 0,
        subagents: Int = 0, autoApprove: Bool = false, conversationID: String? = nil, lastSeq: Int = 0
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.avatar = avatar
        self.about = about
        self.status = status
        self.stopReason = stopReason
        self.resumesAt = resumesAt
        self.activity = activity
        self.approvals = approvals
        self.subagents = subagents
        self.autoApprove = autoApprove
        self.conversationID = conversationID
        self.lastSeq = lastSeq
    }

    /// The summary of a session as it is now.
    public init(_ state: SessionState) {
        self.init(
            id: state.id, name: state.name, color: state.color, avatar: state.avatar, about: state.about, status: state.status,
            stopReason: state.stopReason, resumesAt: state.resumesAt, activity: state.activity,
            approvals: state.approvals.count, subagents: state.subagents.count, autoApprove: state.autoApprove,
            conversationID: state.conversationID, lastSeq: state.lastSeq
        )
    }

    /// Whether the character waits for you to answer a request.
    public var isWaitingForYou: Bool { !autoApprove && approvals > 0 }

    enum CodingKeys: String, CodingKey {
        case id, name, color, avatar, about, status, activity, approvals, subagents
        case stopReason = "stop_reason"
        case resumesAt = "resumes_at"
        case autoApprove = "auto_approve"
        case conversationID = "conversation_id"
        case lastSeq = "last_seq"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        color = try container.decodeIfPresent(String.self, forKey: .color)
        avatar = try container.decodeIfPresent(String.self, forKey: .avatar)
        about = try container.decodeIfPresent(String.self, forKey: .about)
        status = try container.decode(RunStatus.self, forKey: .status)
        stopReason = try container.decodeIfPresent(StopReason.self, forKey: .stopReason)
        // In seconds since 1970, whatever the decoder's own date strategy.
        resumesAt = try container.decodeIfPresent(Double.self, forKey: .resumesAt).map(Date.init(timeIntervalSince1970:))
        activity = try container.decodeIfPresent(String.self, forKey: .activity)
        approvals = try container.decodeIfPresent(Int.self, forKey: .approvals) ?? 0
        subagents = try container.decodeIfPresent(Int.self, forKey: .subagents) ?? 0
        autoApprove = try container.decodeIfPresent(Bool.self, forKey: .autoApprove) ?? false
        conversationID = try container.decodeIfPresent(String.self, forKey: .conversationID)
        lastSeq = try container.decodeIfPresent(Int.self, forKey: .lastSeq) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(avatar, forKey: .avatar)
        try container.encodeIfPresent(about, forKey: .about)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(stopReason, forKey: .stopReason)
        try container.encodeIfPresent(resumesAt?.timeIntervalSince1970, forKey: .resumesAt)
        try container.encodeIfPresent(activity, forKey: .activity)
        try container.encode(approvals, forKey: .approvals)
        try container.encode(subagents, forKey: .subagents)
        try container.encode(autoApprove, forKey: .autoApprove)
        try container.encodeIfPresent(conversationID, forKey: .conversationID)
        try container.encode(lastSeq, forKey: .lastSeq)
    }
}
