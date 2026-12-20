import ALifeClient
import Foundation

/// What the voice conversation says when you ask after the characters,
/// without bothering any of them: who's working, who's waiting, what one is
/// doing and what its helpers are doing. Read from the same places the
/// screen shows them from, in the same order.
///
/// `time` says a time of day, for when a paused character carries on, as
/// "15:01". It is handed in so the tests don't depend on the device's
/// settings.
@MainActor
public enum VoiceReplies {
    /// The time of day as the device says it, such as "15:01".
    public nonisolated static func timeOfDay(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// Everyone waiting for your answer, in `cast.waiting`'s order, the
    /// same as Waiting for you shows: "Builder wants to write barn.md.
    /// Engineer wants to run Bash. Talk to which?", "…Talk to it?" for
    /// one, or "Nobody's waiting for you."
    public static func whoIsWaiting(in server: ServerConnection) -> String {
        let waiting = server.cast.waiting.compactMap { server.session($0) }
        guard !waiting.isEmpty else { return "Nobody's waiting for you." }
        let lines = waiting.map { session -> String in
            guard let oldest = session.pendingApprovals.first else { return "\(session.name) is waiting for you." }
            let more = session.pendingApprovals.count - 1
            let andMore = more > 0 ? ", and \(counted(more, "more thing", "more things"))" : ""
            return "\(session.name) wants to \(SpokenText.wish(oldest, withInput: false))\(andMore)."
        }
        return (lines + [waiting.count == 1 ? "Talk to it?" : "Talk to which?"]).joined(separator: " ")
    }

    /// Everyone with a job under way, in `cast.working`'s order, the same
    /// as the Working section: "Engineer is working, using Bash. Builder is
    /// waiting for you. Conservationist is paused until 15:01.", or
    /// "Nobody's working."
    public static func whoIsWorking(in server: ServerConnection, time: (Date) -> String = timeOfDay) -> String {
        let working = server.cast.working.compactMap { server.session($0) }
        guard !working.isEmpty else { return "Nobody's working." }
        return working.map { session -> String in
            if session.isPausedByUsageLimit {
                return session.resumesAt.map { "\(session.name) is paused until \(time($0))." }
                    ?? "\(session.name) is paused for the usage limit."
            }
            if session.isWaitingForYou { return "\(session.name) is waiting for you." }
            var parts = ["\(session.name) is working"]
            if let activity = session.activity { parts.append("using \(activity)") }
            if !session.subagents.isEmpty { parts.append("with \(helpersOut(session.subagents.count))") }
            return parts.joined(separator: ", ") + "."
        }.joined(separator: " ")
    }

    /// What `session`'s character is doing, as it would say it: "Working:
    /// running Bash, with 2 helpers out", "Waiting for you: I'd like to run
    /// Bash…", "Paused for the usage limit until 15:01", "Idle".
    public static func whatIsItDoing(_ session: AgentSession, time: (Date) -> String = timeOfDay) -> String {
        let helpers = session.subagents.isEmpty ? "" : ", with \(helpersOut(session.subagents.count))"
        if session.isWaitingForYou, let oldest = session.pendingApprovals.first {
            return "Waiting for you: \(SpokenText.request(oldest))"
        }
        if session.isPausedByUsageLimit {
            let until = session.resumesAt.map { " until \(time($0))" } ?? ""
            return "Paused for the usage limit\(until)\(helpers)."
        }
        switch session.status {
        case .running:
            let doing = session.activity.map { ": running \($0)" } ?? ""
            return "Working\(doing)\(helpers)."
        case .terminated:
            return "My session has ended."
        default:
            return session.stopReason == .interrupted ? "Stopped." : "Idle."
        }
    }

    /// What `roster`'s helpers are doing at `now`: "Two helpers out: Search
    /// the flower beds, for 4 minutes, and Check the hedges. One is back:
    /// Measure the north corner.", or "No helpers out."
    public static func helpers(_ roster: HelperRoster, at now: Date) -> String {
        let out = roster.all.filter(\.isOut)
        let back = roster.all.filter { !$0.isOut }
        var sentences: [String] = []
        if out.isEmpty {
            sentences.append("No helpers out.")
        } else {
            let tasks = out.map { helper -> String in
                let task = brief(helper.task)
                guard let time = helper.spokenTimeOut(at: now) else { return task }
                return time == "under a minute" ? "\(task), just sent" : "\(task), for \(time)"
            }
            sentences.append("\(capitalised(helpersOut(out.count))): \(list(tasks)).")
        }
        if !back.isEmpty {
            let isAre = back.count == 1 ? "is" : "are"
            sentences.append("\(capitalised(number(back.count))) \(isAre) back: \(list(back.map { brief($0.task) })).")
        }
        return sentences.joined(separator: " ")
    }

    // MARK: Words

    /// "one helper out", "2 helpers out": as `number(_:)` says it.
    static func helpersOut(_ count: Int) -> String {
        "\(number(count)) \(count == 1 ? "helper" : "helpers") out"
    }

    /// `count` and the thing counted, as "one more thing" or "3 more
    /// things".
    private static func counted(_ count: Int, _ one: String, _ many: String) -> String {
        "\(number(count)) \(count == 1 ? one : many)"
    }

    /// Small numbers in words, the rest in figures, as they're said either
    /// way.
    static func number(_ count: Int) -> String {
        let words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return words.indices.contains(count) ? words[count] : "\(count)"
    }

    private static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// `items` as a list said out loud: "A", "A and B", "A, B and C", or
    /// with `conjunction` "or", "A or B". Once an item has a comma of its
    /// own, there's a comma before the last "and" too, so it is clear where
    /// one ends: "A, for 4 minutes, and B".
    static func list(_ items: [String], joinedBy conjunction: String = "and") -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        let rest = items.dropLast().joined(separator: ", ")
        let comma = items.dropLast().contains { $0.contains(",") } ? "," : ""
        return "\(rest)\(comma) \(conjunction) \(last)"
    }

    /// What a helper was sent to do, in a few words: its first line, plain,
    /// and at most twelve words.
    static func brief(_ task: String) -> String {
        let line = task.split(whereSeparator: \.isNewline).first.map(String.init) ?? task
        let words = SpokenText.from(line).split(separator: " ")
        let kept = words.prefix(12).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".,;: "))
        return words.count > 12 ? kept + " and so on" : kept
    }
}
