import Foundation
import Observation

/// The helpers a character has sent off in this conversation, out and back
/// alike, in the order they were first seen: every `Agent` (or older `Task`)
/// call in the conversation, one that became a request too, and every helper
/// the server says is out, each once, by id.
///
/// Each helper is one errand: what it was sent to do, whether it is out or
/// back, and when it was sent off and came back, where this front end saw it
/// happen. The server sends no updates while a helper works.
///
/// Ids are only ever added, at the end, so the order can't change while the
/// front end follows the session, and each helper's out or back is observed
/// on its own, so one coming back redraws its own row and nothing else. It is
/// built again from the conversation, then the helpers out, when a snapshot
/// comes in, and emptied when the conversation starts over. Its
/// `AgentSession` keeps it up to date.
@MainActor
@Observable
public final class HelperRoster: SetsIfChanged {
    /// One helper, as the roster knows it.
    @MainActor
    @Observable
    public final class Helper: Identifiable, SetsIfChanged {
        /// Claude Code's id for the call that sent it off, which the server's
        /// helpers go by too.
        public let id: String
        /// What it was sent to do, in a few words.
        public internal(set) var task: String
        /// Whether it is still out; once it isn't, it is back, whether it
        /// reported back, failed or was called back, which nobody can tell.
        public internal(set) var isOut: Bool
        /// When it was sent off, if this front end saw it happen.
        public internal(set) var sentOffAt: Date?
        /// When it came back, if this front end saw it happen.
        public internal(set) var cameBackAt: Date?
        /// Whether the call that sent it off is in the conversation, so the
        /// conversation can be scrolled to it. Not for a helper's own
        /// helpers, nor the dummy backend's.
        public internal(set) var isInConversation: Bool

        init(id: String, task: String, isOut: Bool = false, isInConversation: Bool = false) {
            self.id = id
            self.task = task
            self.isOut = isOut
            self.isInConversation = isInConversation
        }

        /// How long it has been out at `date`, to show: "4 min", "1 h 5 min"
        /// or "under a minute". `nil` once it is back, or when nobody saw it
        /// go.
        public func timeOut(at date: Date) -> String? {
            guard let (hours, minutes) = hoursAndMinutesOut(at: date) else { return nil }
            switch (hours, minutes) {
            case (0, 0): return "under a minute"
            case (0, _): return "\(minutes) min"
            default: return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
            }
        }

        /// The same, to be read out: "4 minutes", "1 hour 5 minutes".
        public func spokenTimeOut(at date: Date) -> String? {
            guard let (hours, minutes) = hoursAndMinutesOut(at: date) else { return nil }
            var parts: [String] = []
            if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
            if minutes > 0 { parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes") }
            return parts.isEmpty ? "under a minute" : parts.joined(separator: " ")
        }

        private func hoursAndMinutesOut(at date: Date) -> (Int, Int)? {
            guard isOut, let sentOffAt else { return nil }
            let minutes = Int(max(0, date.timeIntervalSince(sentOffAt)) / 60)
            return (minutes / 60, minutes % 60)
        }
    }

    /// What opens first when you look at a character's helpers.
    public enum Start: Equatable, Sendable {
        /// The list of them, to pick one from.
        case picker
        /// That helper's page, straight away: over the list, with a way back
        /// to the others, or on its own when it is the only one.
        case helper(id: String, overPicker: Bool)
    }

    /// Every helper in this conversation, by id, in the order first seen.
    public private(set) var ids: [String] = []
    /// How many are out right now: as many as the session's `subagents`.
    public private(set) var outCount = 0
    @ObservationIgnored private var helpers: [String: Helper] = [:]

    public init() {}

    /// The helper with `id`, if it is in this conversation.
    public func helper(_ id: String) -> Helper? {
        helpers[id]
    }

    /// Every helper in this conversation, in the order first seen.
    public var all: [Helper] {
        ids.compactMap { helpers[$0] }
    }

    /// What to open: with exactly one helper out, straight to it, over the
    /// list if others are back; with none out and exactly one back, straight
    /// to that one; with two or more out, or none out and two or more back,
    /// the list. `nil` with none at all.
    public var start: Start? {
        let out = ids.filter { helpers[$0]?.isOut == true }
        switch (out.count, ids.count) {
        case (1, _): return .helper(id: out[0], overPicker: ids.count > 1)
        case (0, 0): return nil
        case (0, 1): return .helper(id: ids[0], overPicker: false)
        default: return .picker
        }
    }

    /// Whether a tool by this name sends a helper off.
    public static func sendsHelper(_ toolName: String) -> Bool {
        toolName == "Agent" || toolName == "Task"
    }

    /// The id of the entry in `conversation` for the call that sent the
    /// helper with `id` off (`ConversationEntry.id`), for the conversation to
    /// scroll to: the call itself, or the request it became. `nil` if it
    /// isn't in the conversation.
    public static func entryID(of id: String, in conversation: [ConversationEntry]) -> String? {
        conversation.first { entry in
            switch entry {
            case .toolUse(let toolUse): return toolUse.id == id
            case .approval(let approval, _): return approval.toolUseID == id
            case .message, .upload: return false
            }
        }?.id
    }

    // MARK: Kept up to date by the session

    /// Takes in one of the session's events, as it happens: `state` is the
    /// session after it. Times come from the envelope, where the server
    /// said when.
    func take(_ envelope: EventEnvelope, in state: SessionState) {
        switch envelope.event {
        case .conversationStarted:
            helpers = [:]
            setIfChanged(\.ids, [])
        case .toolUsed(let toolUse) where Self.sendsHelper(toolUse.toolName):
            let helper = note(toolUse.id, task: toolUse.input, isInConversation: true)
            if helper.sentOffAt == nil { helper.sentOffAt = envelope.time }
        case .approvalRequested(let approval) where Self.sendsHelper(approval.toolName):
            // It isn't out until the request is answered and it goes.
            if let id = approval.toolUseID { note(id, task: approval.input, isInConversation: true) }
        case .subagentStarted(let subagent):
            let helper = note(subagent.id, task: subagent.task)
            helper.setIfChanged(\.task, subagent.task)
            if helper.sentOffAt == nil { helper.sentOffAt = envelope.time }
        case .subagentFinished(let subagentID):
            if let helper = helpers[subagentID], helper.isOut, let time = envelope.time {
                helper.cameBackAt = time
            }
        default:
            break
        }
        follow(state.subagents)
    }

    /// Takes on the session as it is in a snapshot: the helpers in its
    /// conversation in order, then those out that aren't in it. Helpers
    /// already known keep what was seen of them, such as when they went.
    func rebuild(from state: SessionState) {
        var order: [String] = []
        var kept: [String: Helper] = [:]
        func list(_ id: String, task: String, isInConversation: Bool) {
            guard kept[id] == nil else { return }
            let helper = helpers[id] ?? Helper(id: id, task: task)
            if isInConversation { helper.setIfChanged(\.isInConversation, true) }
            kept[id] = helper
            order.append(id)
        }
        for entry in state.conversation {
            switch entry {
            case .toolUse(let toolUse) where Self.sendsHelper(toolUse.toolName):
                list(toolUse.id, task: toolUse.input, isInConversation: true)
            case .approval(let approval, _) where Self.sendsHelper(approval.toolName):
                if let id = approval.toolUseID { list(id, task: approval.input, isInConversation: true) }
            default:
                continue
            }
        }
        for subagent in state.subagents {
            list(subagent.id, task: subagent.task, isInConversation: false)
            kept[subagent.id]?.setIfChanged(\.task, subagent.task)
        }
        helpers = kept
        setIfChanged(\.ids, order)
        follow(state.subagents)
    }

    /// The helper with `id`, added at the end if it is new.
    @discardableResult
    private func note(_ id: String, task: String, isInConversation: Bool = false) -> Helper {
        if let helper = helpers[id] {
            if isInConversation { helper.setIfChanged(\.isInConversation, true) }
            return helper
        }
        let helper = Helper(id: id, task: task, isInConversation: isInConversation)
        helpers[id] = helper
        ids.append(id)
        return helper
    }

    /// Marks out the helpers in `subagents`, which are the ones out right
    /// now, and back the rest. One out that wasn't seen yet is added.
    private func follow(_ subagents: [Subagent]) {
        for subagent in subagents where helpers[subagent.id] == nil {
            note(subagent.id, task: subagent.task)
        }
        let out = Set(subagents.map(\.id))
        for id in ids {
            helpers[id]?.setIfChanged(\.isOut, out.contains(id))
        }
        setIfChanged(\.outCount, out.count)
    }
}
