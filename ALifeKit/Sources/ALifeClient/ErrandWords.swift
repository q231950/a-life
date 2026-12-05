import Foundation

extension ErrandProgress {
    /// How the task is getting on, as a sentence Siri can say and a card can
    /// show: "Builder is still on “Build a cafe next to the office”, using
    /// Edit, with 2 helpers out." `task` is how to call it (its summary), and
    /// `time` says a time of day for when a paused character carries on.
    public func sentence(agent: String, task: String, time: (Date) -> String) -> String {
        switch self {
        case .startedOver:
            return "\(agent)'s conversation was started over after “\(task)” was sent, so there is nothing to follow."
        case .sent:
            return "“\(task)” has been sent to \(agent), who hasn't started yet."
        case .waitingForYou(let tool):
            return "\(agent) is waiting for you to answer a request to use \(tool) for “\(task)”."
        case .working(let activity, let helpers, let steps):
            var parts = ["\(agent) is still on “\(task)”"]
            if let activity { parts.append("using \(activity)") }
            if helpers > 0 { parts.append("with \(helpers) \(helpers == 1 ? "helper" : "helpers") out") }
            if steps > 0 { parts.append("\(steps) \(steps == 1 ? "step" : "steps") so far") }
            return parts.joined(separator: ", ") + "."
        case .paused(let until):
            let back = until.map { ", and carries on by itself at \(time($0))" } ?? ""
            return "\(agent) ran into the usage limit on “\(task)”\(back)."
        case .stopped:
            return "\(agent) was stopped before finishing “\(task)”."
        case .finished:
            return "\(agent) has finished “\(task)”."
        case .failed(let reason):
            return "\(agent) ran into a problem with “\(task)”" + (reason.map { ": " + Self.firstSentences(of: $0, upTo: 1) } ?? ".")
        }
    }

    /// The first `count` sentences of `text`, plain, for reading out: Markdown
    /// and line breaks gone, and no more than `limit` characters, cut at a
    /// word with "…" if it has to be.
    public static func firstSentences(of text: String, upTo count: Int = 2, limit: Int = 300) -> String {
        var plain = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        plain = plain.replacingOccurrences(of: #"(?m)^\s*(?:[-*+>#]+|\d+[.)])\s+"#, with: "", options: .regularExpression)
        plain = plain.components(separatedBy: CharacterSet(charactersIn: "`*_#~")).joined()
        plain = plain.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")

        var sentences: [String] = []
        var rest = Substring(plain)
        while sentences.count < count, !rest.isEmpty {
            if let end = rest.range(of: #"[.!?]+(?=\s|$)"#, options: .regularExpression) {
                sentences.append(String(rest[..<end.upperBound]))
                rest = rest[end.upperBound...].drop { $0 == " " }
            } else {
                sentences.append(String(rest))
                rest = ""
            }
        }
        let joined = sentences.joined(separator: " ")
        guard joined.count > limit else { return joined }
        let cut = joined.prefix(limit)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")) + "…"
    }
}
