import Foundation
import Observation

/// Everyone on the server, as the list of characters shows them: who has a
/// job under way and who is idle, and who of them is waiting for your
/// answer, each in alphabetical order of their names.
///
/// The order goes by names and slots only, never by what a character is
/// doing, so a row only moves when its character starts or finishes work.
/// Waiting for you, being answered, auto approve and running into the usage
/// limit change what a row shows, never where it is.
///
/// The connection keeps one, worked out again as the characters change;
/// each list is only set when it is different, so a view reading one is
/// only drawn again when there is something new to show.
@MainActor
@Observable
public final class Cast: SetsIfChanged {
    /// The characters with a job under way, by session id: running, stopped
    /// to ask you something, or paused by the usage limit.
    public private(set) var working: [String] = []
    /// Everyone else, by session id: done, stopped, never started, or whose
    /// session has ended.
    public private(set) var idle: [String] = []
    /// The characters waiting for your answer, by session id, in the same
    /// order. Never one only paused by the usage limit: that needs nothing
    /// from you.
    public private(set) var waiting: [String] = []
    /// How many are waiting for your answer.
    public private(set) var waitingCount = 0

    public init() {}

    /// Works the lists out again from `sessions`, in the server's order.
    public func update(from sessions: [AgentSession]) {
        update(byName: Self.byName(sessions))
    }

    /// Works the lists out again from the sessions in alphabetical order,
    /// as `byName(_:)` gives them.
    func update(byName: [(slot: Int, session: AgentSession)]) {
        let sessions = byName.map(\.session)
        setIfChanged(\.working, sessions.filter(\.hasJobUnderWay).map(\.id))
        setIfChanged(\.idle, sessions.filter { !$0.hasJobUnderWay }.map(\.id))
        let waiting = sessions.filter(\.isWaitingForYou).map(\.id)
        setIfChanged(\.waiting, waiting)
        setIfChanged(\.waitingCount, waiting.count)
    }

    /// `sessions` in alphabetical order of their names, as the Finder sorts
    /// them, so "Engineer II" comes after "Engineer", each with its slot,
    /// its place in the server's order, which breaks a tie between equal
    /// names, and which its room and shirt on the lot go by.
    public static func byName(_ sessions: [AgentSession]) -> [(slot: Int, session: AgentSession)] {
        sessions.enumerated()
            .map { (slot: $0.offset, session: $0.element) }
            .sorted {
                switch $0.session.name.localizedStandardCompare($1.session.name) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return $0.slot < $1.slot
                }
            }
    }

    /// Whether the character in `state` has a job under way: running,
    /// stopped in the middle of its work to ask you something (whatever
    /// auto approve says, so turning it on doesn't send the character to
    /// Idle and back), or paused by the usage limit, waiting for it to reset
    /// so it can carry on by itself. Never once its session has ended.
    public static func hasJobUnderWay(_ state: SessionState) -> Bool {
        guard state.status != .terminated else { return false }
        return state.status == .running
            || state.stopReason == .requiresAction
            || !state.approvals.isEmpty
            || state.stopReason == .usageLimit
    }
}
