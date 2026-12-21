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

    /// What the character is waiting for you to answer, in a line: its
    /// oldest request (`Approval.inALine`), and how many more it has, as
    /// "Run Bash: swift test and 2 more". `nil` while it isn't waiting for
    /// you.
    public var waitingRequestText: String? {
        guard isWaitingForYou, let oldest = pendingApprovals.first else { return nil }
        let more = pendingApprovals.count - 1
        return more > 0 ? "\(oldest.inALine) and \(more) more" : oldest.inALine
    }
}

extension Approval {
    /// The tools that write a file, which a request names by the file alone.
    private static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]

    /// What the request asks, in a line: "Run Bash: swift test", "Edit
    /// World.swift", "Use WebFetch: https://example.com". Only the first
    /// line of its input, which is in full in the conversation.
    public var inALine: String {
        let firstLine = input.split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: .whitespaces)
        } ?? ""
        if Self.fileTools.contains(toolName), !firstLine.isEmpty, !firstLine.contains(" ") {
            let file = firstLine.split(separator: "/").last.map(String.init) ?? firstLine
            return "\(toolName) \(file)"
        }
        let verb = toolName == "Bash" ? "Run" : "Use"
        return firstLine.isEmpty ? "\(verb) \(toolName)" : "\(verb) \(toolName): \(firstLine)"
    }
}
