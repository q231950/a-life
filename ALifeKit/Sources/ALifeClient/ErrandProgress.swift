import Foundation

/// How a task is getting on, worked out from a session as it is now. It
/// mirrors what the server's `JobWatch` decides from events, from a
/// snapshot instead, so Siri, Shortcuts and widgets can say how it is going
/// without following the session's stream.
public enum ErrandProgress: Equatable, Sendable {
    /// The conversation isn't the one the task was sent in any more: it was
    /// started over, or the server restarted.
    case startedOver
    /// Sent, but not yet in the conversation, or in it and not yet taken up.
    case sent
    /// The character waits for you to answer a request to use `tool`.
    case waitingForYou(tool: String)
    /// The character is on it: `activity` is what it is doing (the name of
    /// a tool), `helpers` how many helpers (sheep) are out, and `steps` how
    /// many tools it has used since the task was sent.
    case working(activity: String?, helpers: Int, steps: Int)
    /// It ran into the usage limit, and carries on by itself at `until`.
    case paused(until: Date?)
    /// Someone stopped the character.
    case stopped
    /// The character is done, with its last reply since the task, if it
    /// said one.
    case finished(reply: String?)
    /// The character stopped on an error, `reason`.
    case failed(reason: String?)

    /// Whether there is nothing more to wait for: it finished, failed, was
    /// stopped or lost when the conversation was started over.
    public var isOver: Bool {
        switch self {
        case .startedOver, .stopped, .finished, .failed: return true
        case .sent, .waitingForYou, .working, .paused: return false
        }
    }

    /// How `errand` is getting on in `state`, the snapshot of its character's
    /// session.
    public static func of(_ errand: Errand, in state: SessionState) -> ErrandProgress {
        // Another conversation than the one it was sent in.
        if let conversation = errand.conversationID, state.conversationID != conversation { return .startedOver }

        // Its message in the conversation, by its id, or, for a task whose id
        // wasn't known, the last of yours with these words.
        let messages = state.messages
        guard let index = messages.lastIndex(where: { message in
            if let id = errand.messageID { return message.id == id }
            return isYours(message) && message.text == errand.task
        }) else { return .sent }

        // What came after it, up to the next thing you said: that is the
        // task's own. Something you said later takes the character on to
        // another task, and its status isn't this one's any more.
        let after = messages[(index + 1)...]
        let next = after.firstIndex(where: isYours)
        let own = next.map { after[..<$0] } ?? after
        if next != nil { return outcome(of: own) ?? .finished(reply: nil) }

        if !state.autoApprove, let approval = state.approvals.first {
            return .waitingForYou(tool: approval.toolName)
        }
        switch state.status {
        case .running:
            return .working(activity: state.activity, helpers: state.subagents.count, steps: steps(since: messages[index].id, in: state))
        case .idle:
            switch state.stopReason {
            case .usageLimit: return .paused(until: state.resumesAt)
            case .interrupted: return .stopped
            case .endTurn: return outcome(of: own) ?? .finished(reply: nil)
            case .requiresAction, .unknown, nil: return .sent // not taken up yet
            }
        case .terminated, .unknown:
            return .sent
        }
    }

    /// Whether `message` is something you said, rather than a*life's own
    /// "please continue" after the usage limit, or the character's.
    private static func isYours(_ message: Message) -> Bool {
        message.kind == .user && message.speaker != Message.aLife
    }

    /// How a stretch of the conversation ended: with the character's last
    /// reply, or with an error if that is the last thing it said. `nil` if it
    /// said nothing.
    private static func outcome(of messages: ArraySlice<Message>) -> ErrandProgress? {
        guard let last = messages.last(where: { $0.kind != .user }) else { return nil }
        if last.kind == .error { return .failed(reason: last.text) }
        return .finished(reply: last.text)
    }

    /// The tools the character has used since `messageID`: its tool calls,
    /// which show as their approvals once they have asked.
    private static func steps(since messageID: String, in state: SessionState) -> Int {
        guard let start = state.conversation.firstIndex(where: { $0.id == "message-" + messageID }) else { return 0 }
        return state.conversation[(start + 1)...].filter { entry in
            switch entry {
            case .toolUse, .approval: return true
            case .message, .upload: return false
            }
        }.count
    }
}
