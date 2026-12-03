import Foundation

/// A task in at most eight words, which is all Siri shows of it after
/// sending it, and what it is called in Spotlight and on the Lock Screen:
/// "Build a cafe next to the office", "Fix the sheep popping too early".
///
/// The device's own model, where there is one, says the task in few words;
/// this makes sure what it says fits, and says it without one.
public enum TaskSummary {
    /// The most words a summary has.
    public static let maxWords = 8

    /// What it is called when there is nothing to say.
    static let nothing = "Do the task"

    /// Words a summary shouldn't end on when it had to be cut short.
    private static let dangling: Set<String> = [
        "and", "or", "but", "the", "a", "an", "to", "of", "for", "in", "on", "at", "by", "with", "from", "into", "so", "that", "which", "then",
    ]

    /// How people start asking for something, which leaves the task itself.
    private static let politeness = [
        "i would like you to", "i'd like you to", "i want you to", "could you", "can you", "would you", "will you", "please",
        "hey", "hi", "hello", "okay", "ok",
    ]

    /// `text` made to fit: one line, without quotes or Markdown, at most
    /// `maxWords` words, no full stop at the end and a capital to start. A
    /// word is a run of characters between spaces that has a letter or a
    /// digit in it, so "buildings/cafe.md" is one. If it had to be cut, it is
    /// cut at the last word that fits, less any "and", "the", "to" and the
    /// like left hanging at the end. `""` if there is nothing in it.
    public static func cap(_ text: String) -> String {
        var words = wordsOf(text)
        if words.count > maxWords {
            words = Array(words.prefix(maxWords))
            while words.count > 1, let last = words.last, dangling.contains(last.lowercased()) {
                words.removeLast()
            }
        }
        guard !words.isEmpty else { return "" }
        words[words.count - 1] = trimmedEnd(words[words.count - 1])
        words = words.filter { !$0.isEmpty }
        guard let first = words.first else { return "" }
        words[0] = first.prefix(1).uppercased() + first.dropFirst()
        return words.joined(separator: " ")
    }

    /// The task said in few words without a model: its first sentence,
    /// without how it was asked for ("please", "could you", "I'd like you to")
    /// and without the character's name, capped. Never empty.
    public static func fallback(from task: String, agentName: String? = nil) -> String {
        var sentence = firstSentence(of: task).replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        let names = agentName.map(namesToDrop) ?? []
        var changed = true
        while changed {
            changed = false
            for phrase in politeness + names {
                if let rest = removing(prefix: phrase, from: sentence) {
                    sentence = rest
                    changed = true
                }
            }
        }
        // "… please" at the end, too.
        if let rest = removing(suffix: "please", from: sentence) { sentence = rest }
        let capped = cap(sentence)
        return capped.isEmpty ? nothing : capped
    }

    /// What to show for a task: what the model suggested, made to fit, if it
    /// gave something that isn't empty, or else `fallback(from:agentName:)`.
    /// Always between one and eight words.
    public static func make(task: String, agentName: String, suggested: String?) -> String {
        if let suggested {
            let capped = cap(suggested)
            if !capped.isEmpty { return capped }
        }
        return fallback(from: task, agentName: agentName)
    }

    // MARK: Plumbing

    /// The words in `text`, with Markdown and quotes taken off them.
    private static func wordsOf(_ text: String) -> [String] {
        var text = text
        // [a link](https://…) is its words.
        text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // A list's bullet or number, a heading's hashes and a quote's arrow, at the start of a line.
        text = text.replacingOccurrences(of: #"(?m)^\s*(?:[-*+>#]+|\d+[.)])\s+"#, with: "", options: .regularExpression)
        let edge = CharacterSet(charactersIn: "\"“”„‘’'`*_#~>()[]{}<")
        return text
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: edge) }
            .filter { word in word.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) } }
    }

    /// `word` without the punctuation that ends a sentence or a clause.
    private static func trimmedEnd(_ word: String) -> String {
        word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!…"))
    }

    /// The first sentence of `task`: up to a line's end, or a full stop,
    /// question mark or exclamation mark followed by a space or the end.
    private static func firstSentence(of task: String) -> String {
        let line = task.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        guard let end = line.range(of: #"[.!?]+(?=\s|$)"#, options: .regularExpression) else { return line }
        return String(line[..<end.lowerBound])
    }

    /// The ways the character may be addressed at the start of a task.
    private static func namesToDrop(_ name: String) -> [String] {
        let plain = name.lowercased()
        var names = [plain]
        for noise in ["a*life "] where plain.hasPrefix(noise) { names.append(String(plain.dropFirst(noise.count))) }
        return names.flatMap { [$0, "the " + $0] }.sorted { $0.count > $1.count }
    }

    /// `text` without `prefix` (whatever its case) if it starts with it as a
    /// whole word, and without the comma or space after it.
    private static func removing(prefix: String, from text: String) -> String? {
        guard text.lowercased().hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count)
        guard rest.isEmpty || !(rest.first!.isLetter || rest.first!.isNumber) else { return nil }
        return String(rest).trimmingCharacters(in: CharacterSet(charactersIn: " ,:;-–—").union(.whitespacesAndNewlines))
    }

    private static func removing(suffix: String, from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!").union(.whitespacesAndNewlines))
        guard trimmed.lowercased().hasSuffix(suffix) else { return nil }
        let rest = trimmed.dropLast(suffix.count)
        guard rest.isEmpty || !(rest.last!.isLetter || rest.last!.isNumber) else { return nil }
        return String(rest).trimmingCharacters(in: CharacterSet(charactersIn: " ,").union(.whitespacesAndNewlines))
    }
}
