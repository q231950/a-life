import Foundation

/// Finds the characters someone meant by what they said: "engineer" for
/// "a*life Engineer", "conservation" for the Conservationist, "the Builder"
/// for the Builder. Case and accents are ignored, "the" and "a*life" don't
/// count, nor do "talk to" or "switch to" before a name and "agent" after
/// one, and a word can be the start of one.
public enum AgentMatcher {
    /// A character to match, by its id and its name, whatever it comes as:
    /// an agent on the lot, a session, or one a voice conversation offers.
    public struct Candidate: Equatable, Sendable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// The agents that fit `query`, best first, and in the order given
    /// among equals. Nothing for a query that fits none of them; every
    /// agent for one with nothing in it.
    public static func match(_ query: String, in agents: [LotAgent]) -> [LotAgent] {
        scored(query, agents.map { Candidate(id: $0.id, name: $0.name) }).map { agents[$0.order] }
    }

    /// The candidates that fit `query`, best first, and in the order given
    /// among equals, as `match(_:in:)` finds agents.
    public static func match(_ query: String, among candidates: [Candidate]) -> [Candidate] {
        scored(query, candidates).map { candidates[$0.order] }
    }

    /// The candidates that fit `query` best, all of them if several fit as
    /// well as each other, in the order given: one for a clear match, two or
    /// more for close ones to choose between, nothing for none. Every
    /// candidate for a query with nothing in it.
    public static func closest(_ query: String, among candidates: [Candidate]) -> [Candidate] {
        let scored = scored(query, candidates)
        guard let best = scored.first?.score else { return [] }
        return scored.prefix { $0.score == best }.map { candidates[$0.order] }
    }

    /// The candidates that fit, by their place in `candidates`, with how
    /// well, best first.
    private static func scored(_ query: String, _ candidates: [Candidate]) -> [(order: Int, score: Int)] {
        let wanted = wordsMeant(by: query)
        guard !wanted.isEmpty else { return candidates.indices.map { (order: $0, score: 0) } }
        let joinedQuery = wanted.joined()
        let scored: [(order: Int, score: Int)] = candidates.enumerated().compactMap { order, candidate in
            let score = self.score(wanted, joined: joinedQuery, against: candidate)
            return score > 0 ? (order: order, score: score) : nil
        }
        return scored.sorted { ($0.score, $1.order) > ($1.score, $0.order) }
    }

    /// The words of `query` that name someone: its `words(of:)`, without
    /// "talk to" or "switch to" before them or "agent" after them, as in
    /// "talk to the Builder agent".
    static func wordsMeant(by query: String) -> [String] {
        var words = words(of: query)
        for lead in [["talk", "to"], ["switch", "to"]] where words.starts(with: lead) && words.count > lead.count {
            words.removeFirst(lead.count)
        }
        if words.count > 1, words.last == "agent" {
            words.removeLast()
        }
        return words
    }

    /// The words that count in `text`: lower case, without accents,
    /// "a*life" and "the".
    static func words(of text: String) -> [String] {
        var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        for noise in ["a*life", "a life", "alife"] {
            folded = folded.replacingOccurrences(of: noise, with: " ")
        }
        return folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0 != "the" }
    }

    /// How well `candidate` fits every one of `wanted`: 0 if some word of
    /// it fits nothing about the candidate.
    private static func score(_ wanted: [String], joined: String, against candidate: Candidate) -> Int {
        let nameWords = words(of: candidate.name)
        let idWords = words(of: candidate.id)
        let joinedName = nameWords.joined()
        var total = 0
        for word in wanted {
            let best = max(
                fit(of: word, in: nameWords, whole: 3, start: 2),
                fit(of: word, in: idWords, whole: 2, start: 1),
                joinedName.hasPrefix(word) ? 1 : 0
            )
            guard best > 0 else { return 0 }
            total += best
        }
        // Said in full, such as "team lead" or "teamlead".
        if joined == joinedName || joined == idWords.joined() { total += 5 }
        return total
    }

    private static func fit(of word: String, in candidates: [String], whole: Int, start: Int) -> Int {
        if candidates.contains(word) { return whole }
        if candidates.contains(where: { $0.hasPrefix(word) }) { return start }
        return 0
    }
}
