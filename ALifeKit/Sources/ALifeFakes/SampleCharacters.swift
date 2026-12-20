import ALifeAPI
import Foundation

/// Characters to try things on, as the server would send them: one in each
/// state the list of characters tells apart. For tests and previews only.
public enum SampleCharacters {
    /// When the paused character carries on, as a fixed time, so what it
    /// shows doesn't change from run to run.
    public static let resumesAt = Date(timeIntervalSince1970: 1_800_000_000)

    /// Running a tool: "Working: Bash".
    public static let running = state(id: "engineer", name: "Engineer", color: "#4A90D9", [
        .conversationStarted(conversationID: "engineer-1"),
        .message(Message(id: "engineer-m1", kind: .user, speaker: "You", text: "Run the tests, please.")),
        .statusChanged(.running, stopReason: nil),
        .toolUsed(ToolUse(id: "engineer-t1", toolName: "Bash", input: "swift test --package-path ALifeKit")),
        .activityChanged("Bash"),
        .contextChanged(SessionContext(model: "claude-opus-4-5", usedTokens: 84_000, compactsAt: 167_000, contextWindow: 200_000)),
    ])

    /// Stopped in the middle of its work to ask you something.
    public static let waitingForYou = state(id: "builder", name: "Builder", color: "#F2A633", [
        .conversationStarted(conversationID: "builder-1"),
        .message(Message(id: "builder-m1", kind: .user, speaker: "You", text: "Build a barn by the pond.")),
        .statusChanged(.running, stopReason: nil),
        .message(Message(id: "builder-m2", kind: .agent, speaker: "Builder", text: "A barn it is. I'll write it down first.")),
        .approvalRequested(Approval(id: "builder-p1", toolName: "Write", input: "buildings/barn.md", toolUseID: "builder-t1")),
        .statusChanged(.idle, stopReason: .requiresAction),
    ])

    /// Ran into the 5-hour usage limit mid-job, and carries on by itself at
    /// `resumesAt`.
    public static let pausedByUsageLimit = state(id: "conservationist", name: "Conservationist", color: "#5BA55B", [
        .conversationStarted(conversationID: "conservationist-1"),
        .message(Message(id: "conservationist-m1", kind: .user, speaker: "You", text: "Plant some roses.")),
        .statusChanged(.running, stopReason: nil),
        .statusChanged(.idle, stopReason: .usageLimit, resumesAt: resumesAt),
    ])

    /// Finished its job.
    public static let idle = state(id: "gardener", name: "Gardener", color: "#9B6BD6", [
        .conversationStarted(conversationID: "gardener-1"),
        .message(Message(id: "gardener-m1", kind: .user, speaker: "You", text: "How are the tulips?")),
        .statusChanged(.running, stopReason: nil),
        .message(Message(id: "gardener-m2", kind: .agent, speaker: "Gardener", text: "The tulips are up, and the roses need water.")),
        .statusChanged(.idle, stopReason: .endTurn),
    ])

    /// Working, with one helper back and two out.
    public static let withHelpers = state(id: "scout", name: "Scout", color: "#D9534F", [
        .conversationStarted(conversationID: "scout-1"),
        .message(Message(id: "scout-m1", kind: .user, speaker: "You", text: "Look around the lot.")),
        .statusChanged(.running, stopReason: nil),
        .toolUsed(ToolUse(id: "scout-h1", toolName: "Agent", input: "Measure the north corner")),
        .subagentStarted(Subagent(id: "scout-h1", task: "Measure the north corner")),
        .subagentFinished(subagentID: "scout-h1"),
        .toolUsed(ToolUse(id: "scout-h2", toolName: "Agent", input: "Search the flower beds")),
        .subagentStarted(Subagent(id: "scout-h2", task: "Search the flower beds")),
        .toolUsed(ToolUse(id: "scout-h3", toolName: "Agent", input: "Check the hedges")),
        .subagentStarted(Subagent(id: "scout-h3", task: "Check the hedges")),
        .activityChanged("Agent"),
    ])

    /// Every sample character, in the order a server would list them.
    public static let all = [running, waitingForYou, pausedByUsageLimit, idle, withHelpers]

    /// A session as the server would have it after `events`, in order.
    public static func state(id: String, name: String, color: String? = nil, _ events: [SessionEvent]) -> SessionState {
        var state = SessionState(id: id, name: name, color: color)
        for (index, event) in events.enumerated() {
            state.apply(EventEnvelope(seq: index + 1, event: event))
        }
        return state
    }
}
