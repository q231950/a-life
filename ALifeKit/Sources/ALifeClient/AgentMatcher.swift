import Foundation

/// Finds the characters someone meant by what they said: "engineer" for
/// "a*life Engineer", "conservation" for the Conservationist, "the Builder"
/// for the Builder. Case and accents are ignored, "the" and "a*life" don't
/// count, and a word can be the start of one.
public enum AgentMatcher {
    /// The agents that fit `query`, best first, and in the order given
    /// among equals. Nothing for a query that fits none of them; every
    /// agent for one with nothing in it.
    public static func match(_ query: String, in agents: [LotAgent]) -> [LotAgent] {
        let wanted = words(of: query)
        guard !wanted.isEmpty else { return agents }
        let joinedQuery = wanted.joined()
        let scored: [(agent: LotAgent, score: Int, order: Int)] = agents.enumerated().compactMap { order, agent in
            let score = self.score(wanted, joined: joinedQuery, against: agent)
            return score > 0 ? (agent, score, order) : nil
        }
        return scored.sorted { ($0.score, $1.order) > ($1.score, $0.order) }.map(\.agent)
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

    /// How well `agent` fits every one of `wanted`: 0 if some word of it
    /// fits nothing about the agent.
    private static func score(_ wanted: [String], joined: String, against agent: LotAgent) -> Int {
        let nameWords = words(of: agent.name)
        let idWords = words(of: agent.id)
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
