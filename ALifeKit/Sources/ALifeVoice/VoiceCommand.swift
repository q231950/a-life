import ALifeClient
import Foundation

/// What something you said out loud means: a message to send to the
/// character you're talking to, or one of the things the voice conversation
/// does itself.
///
/// A command is only a command when it is all you said, give or take
/// "please" and the like, so "stop" stops speaking but "stop the tests from
/// failing" is a message. Telling a character to stop, or picking someone
/// to talk to, only counts when what follows "stop" or "talk to" is the
/// name of one of the characters.
public enum VoiceCommand: Equatable, Sendable {
    /// Anything else: what you said, to send as it was said.
    case message(String)
    /// "Stop" or "quiet": stop speaking, and send nothing.
    case stopSpeaking
    /// "Stop working", or "stop the Builder": interrupt the character you're
    /// talking to, or the one named, after asking.
    case stopWorking(name: String?)
    /// "Say that again".
    case sayAgain
    /// "Read it all": a request's whole input.
    case readItAll
    /// "Talk to the Engineer", or "switch to" it: move the conversation
    /// over, with the name as said.
    case talkTo(name: String)
    /// "Who's working?": the Working section, read out.
    case whoIsWorking
    /// "Who's waiting?": everyone waiting for your answer, read out.
    case whoIsWaiting
    /// "What are you doing?" or "how's it going?", answered without
    /// bothering the character.
    case whatAreYouDoing
    /// "What are your helpers doing?", answered from its helpers.
    case whatAreYourHelpersDoing
    /// "What did I miss?": every call and missed call, in turn.
    case whatDidIMiss
    /// "Approve everything": turn auto approve on, after asking.
    case approveEverything
    /// "Ask me first": turn auto approve off, after asking.
    case askMeFirst
    /// "Hang up": end the call being said.
    case hangUp
    /// "Try again": send what didn't send again.
    case tryAgain
    /// "Goodbye", "that's all" or "stop listening": end the voice
    /// conversation.
    case goodbye

    /// An answer to a yes-or-no question.
    public enum Answer: Equatable, Sendable {
        case yes
        case no
    }

    // MARK: Reading what was said

    /// What `text` means, with `names` the characters' names, for "stop the
    /// Builder" and "talk to the Engineer".
    public static func reading(_ text: String, names: [String]) -> VoiceCommand {
        let said = plain(text)
        if let command = phrases[said] { return command }
        let candidates = names.map { AgentMatcher.Candidate(id: $0, name: $0) }
        func isName(_ words: String) -> Bool {
            !words.isEmpty && !AgentMatcher.match(words, among: candidates).isEmpty
        }
        for lead in ["talk to ", "switch to ", "speak to ", "go to ", "let me talk to "] where said.hasPrefix(lead) {
            let name = String(said.dropFirst(lead.count))
            if isName(name) { return .talkTo(name: name) }
        }
        if said.hasPrefix("stop ") {
            let name = String(said.dropFirst("stop ".count))
            if isName(name) { return .stopWorking(name: name) }
        }
        return .message(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The commands said in so many words, as `plain(_:)` has them.
    private static let phrases: [String: VoiceCommand] = {
        var phrases: [String: VoiceCommand] = [:]
        func add(_ command: VoiceCommand, _ said: [String]) {
            for phrase in said { phrases[phrase] = command }
        }
        add(.stopSpeaking, ["stop", "quiet", "be quiet", "hush", "shush", "stop talking", "stop speaking", "enough", "that's enough"])
        add(.stopWorking(name: nil), ["stop working", "stop what you're doing", "stop your work", "stop the job"])
        add(.sayAgain, ["say that again", "say it again", "repeat that", "repeat it", "again", "pardon", "come again", "what was that"])
        add(.readItAll, ["read it all", "read all of it", "read the whole thing", "read me all of it", "read it in full"])
        add(.whoIsWorking, ["who's working", "who's busy", "who's at work", "who's on a job"])
        add(.whoIsWaiting, ["who's waiting", "who's waiting for me", "who's waiting for you", "who needs me", "who needs an answer"])
        add(.whatAreYouDoing, [
            "what are you doing", "how's it going", "what are you up to", "how are you getting on", "what's happening",
            "what's going on", "status",
        ])
        add(.whatAreYourHelpersDoing, [
            "what are your helpers doing", "how are your helpers", "what's the helper doing", "what's your helper doing",
            "what are the helpers doing", "how are the helpers", "how's your helper", "how's the helper", "helpers",
        ])
        add(.whatDidIMiss, ["what did i miss", "what have i missed", "any calls", "did i miss anything"])
        add(.approveEverything, ["approve everything", "allow everything", "turn on auto approve", "turn auto approve on"])
        add(.askMeFirst, ["ask me first", "ask first", "turn off auto approve", "turn auto approve off", "stop approving everything"])
        add(.hangUp, ["hang up", "end the call"])
        add(.tryAgain, ["try again", "send it again", "try that again"])
        add(.goodbye, ["goodbye", "good bye", "bye", "bye bye", "that's all", "that's all for now", "stop listening"])
        return phrases
    }()

    /// What `text` answers to a yes-or-no question, from a closed set of
    /// answers, or `nil` for anything else, which is asked again.
    public static func answer(_ text: String) -> Answer? {
        let said = plain(text)
        if yeses.contains(said) { return .yes }
        if noes.contains(said) { return .no }
        return nil
    }

    private static let yeses: Set<String> = [
        "yes", "yeah", "yep", "yes please", "allow", "allow it", "go ahead", "do it", "go on", "sure", "ok", "okay",
    ]
    private static let noes: Set<String> = [
        "no", "nope", "no thanks", "no thank you", "deny", "deny it", "don't", "don't do it", "do not",
    ]

    /// Whether `text` takes back what you just said, in the moment before
    /// it is sent: "cancel", "scratch that" or "no, wait".
    public static func takesBack(_ text: String) -> Bool {
        ["cancel", "cancel that", "scratch that", "no wait", "wait", "never mind", "forget it", "forget that"].contains(plain(text))
    }

    /// `text` without "over" or "send it" at its end, and whether it had
    /// one, which sends it at once. Nothing is left of "send it" on its own.
    public static func ending(_ text: String) -> (text: String, sendsNow: Bool) {
        let pattern = #"(?i)[\s,.;:!?]*\b(over|send it)[\s.!?]*$"#
        guard let range = text.range(of: pattern, options: .regularExpression) else {
            return (text.trimmingCharacters(in: .whitespacesAndNewlines), false)
        }
        return (String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines), true)
    }

    // MARK: Plain words

    /// `text` as a command is looked up: lower case, with curly
    /// apostrophes straight, "who is" as "who's" and so on, no punctuation
    /// but apostrophes, and without a leading "okay", "hey" or "um", or a
    /// trailing "please", "now" or "thanks".
    static func plain(_ text: String) -> String {
        var said = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        said = said.replacingOccurrences(of: #"[^\p{L}\p{N}' ]+"#, with: " ", options: .regularExpression)
        var words = said.split(separator: " ").map(String.init)
        let contractions = ["who is": "who's", "what is": "what's", "how is": "how's", "that is": "that's", "you are": "you're"]
        var index = 0
        while index + 1 < words.count {
            if let joined = contractions[words[index] + " " + words[index + 1]] {
                words[index] = joined
                words.remove(at: index + 1)
            }
            index += 1
        }
        while let first = words.first, ["okay", "ok", "hey", "um", "uh", "erm", "so", "oh"].contains(first), words.count > 1 {
            words.removeFirst()
        }
        while let last = words.last, ["please", "now", "thanks", "then"].contains(last), words.count > 1 {
            words.removeLast()
        }
        return words.joined(separator: " ")
    }
}
