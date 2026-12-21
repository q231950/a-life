import Foundation

/// When what you said is over, so it can be sent: once you've been quiet
/// for a moment after the last settled word. The moment is longer if what
/// you said so far sounds unfinished, ending in "and", "but", "so" or
/// "then", or in a comma, where the listener marks a pause; and while the
/// listener is still guessing at words, they hold it open a while longer,
/// in case they settle. Saying "over" or "send it" at the end ends it at
/// once (`VoiceCommand.ending(_:)`).
public enum EndOfUtterance {
    /// How long a pause ends what you said, as set in Settings, for people
    /// who speak with longer pauses.
    public enum Pause: String, CaseIterable, Sendable {
        case short
        case normal
        case long

        /// The quiet after the last settled word that ends what you said.
        public var afterWords: Duration {
            switch self {
            case .short: return .milliseconds(800)
            case .normal: return .milliseconds(1200)
            case .long: return .milliseconds(1800)
            }
        }

        /// The quiet that ends it when it sounds unfinished.
        public var afterUnfinished: Duration {
            switch self {
            case .short: return .milliseconds(1400)
            case .normal: return .seconds(2)
            case .long: return .seconds(3)
            }
        }

        /// How long words still being guessed at hold it open after they
        /// were last heard. If they haven't settled by then, they are taken
        /// as they are.
        public var afterGuesses: Duration {
            afterUnfinished + afterWords
        }

        /// Its name in Settings.
        public var title: String {
            switch self {
            case .short: return "Short"
            case .normal: return "Normal"
            case .long: return "Long"
            }
        }
    }

    /// The words that leave a sentence open when it ends in them.
    static let unfinishedEndings: Set<String> = ["and", "but", "so", "then"]

    /// When what you said is over, on the voice conversation's clock, if
    /// you say nothing more: `settled` are the words settled so far,
    /// `guess` the ones still being guessed at, and `lastHeardAt` when
    /// either last changed. `nil` while you've said nothing.
    public static func deadline(settled: String, guess: String, lastHeardAt: Duration, pause: Pause) -> Duration? {
        let settled = settled.trimmingCharacters(in: .whitespacesAndNewlines)
        let guess = guess.trimmingCharacters(in: .whitespacesAndNewlines)
        if !guess.isEmpty {
            return lastHeardAt + pause.afterGuesses
        }
        guard !settled.isEmpty else { return nil }
        return lastHeardAt + (sounds(unfinished: settled) ? pause.afterUnfinished : pause.afterWords)
    }

    /// Whether what you said is over at `now`, as `deadline(...)` says.
    public static func isOver(settled: String, guess: String, lastHeardAt: Duration, pause: Pause, at now: Duration) -> Bool {
        guard let deadline = deadline(settled: settled, guess: guess, lastHeardAt: lastHeardAt, pause: pause) else { return false }
        return now >= deadline
    }

    /// Whether `text` sounds as if more is coming: it ends in a comma, or
    /// in one of `unfinishedEndings` without a full stop after it, as in
    /// "I think so."
    public static func sounds(unfinished text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(",") || trimmed.hasSuffix("…") || trimmed.hasSuffix("-") { return true }
        if let last = trimmed.last, ".?!".contains(last) { return false }
        let lastWord = trimmed.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .last(where: { !$0.isEmpty })
        return lastWord.map { unfinishedEndings.contains($0) } ?? false
    }
}
