import Foundation

extension AgentSession {
    /// Working, or waiting for you in the middle of its work. The lot keeps
    /// a character at its desk while it is; the list of characters goes by
    /// `hasJobUnderWay` instead, which doesn't change with auto approve or
    /// the usage limit.
    public var isOnTheJob: Bool { status == .running || isWaitingForYou }

    /// What the character is up to, in a few words: "Working: Bash",
    /// "Waiting for you", "Back at 15:01", "Stopped" or "Idle".
    public var statusText: String {
        if isWaitingForYou { return "Waiting for you" }
        switch status {
        case .running: return activity.map { "Working: \($0)" } ?? "Working"
        case .terminated: return "Session ended"
        default:
            if let resumesAt { return "Back at \(resumesAt.formatted(date: .omitted, time: .shortened))" }
            if isPausedByUsageLimit { return "Paused for the usage limit" }
            return stopReason == .interrupted ? "Stopped" : "Idle"
        }
    }

    /// An SF Symbol for the status, for menus and lists, where the symbol
    /// is drawn in the character's colour rather than the status's.
    public var statusSymbol: String {
        if isWaitingForYou { return "exclamationmark.circle.fill" }
        if isPausedByUsageLimit { return "hourglass.circle" }
        return status == .running ? "circle.fill" : "circle"
    }
}
