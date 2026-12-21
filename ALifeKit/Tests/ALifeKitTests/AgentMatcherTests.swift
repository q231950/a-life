import XCTest
@testable import ALifeClient

/// Finding the characters someone meant by what they said.
final class AgentMatcherTests: XCTestCase {
    private let lot = [
        LotAgent(id: "builder", name: "Builder"),
        LotAgent(id: "engineer", name: "a*life Engineer"),
        LotAgent(id: "team-lead", name: "Team Lead"),
        LotAgent(id: "conservationist", name: "Conservationist"),
        LotAgent(id: "zoe", name: "Zoë Bergström"),
    ]

    private func ids(_ query: String, in agents: [LotAgent]? = nil) -> [String] {
        AgentMatcher.match(query, in: agents ?? lot).map(\.id)
    }

    func testNamesWithAndWithoutTheAndInAnyCase() {
        XCTAssertEqual(ids("Builder"), ["builder"])
        XCTAssertEqual(ids("the Builder"), ["builder"])
        XCTAssertEqual(ids("THE BUILDER"), ["builder"])
        XCTAssertEqual(ids("  builder  "), ["builder"])
    }

    func testALifeIsLeftOutOnBothSides() {
        XCTAssertEqual(ids("engineer"), ["engineer"])
        XCTAssertEqual(ids("a*life Engineer"), ["engineer"])
        XCTAssertEqual(ids("the a*life engineer"), ["engineer"])
        XCTAssertEqual(ids("alife engineer"), ["engineer"])
        XCTAssertEqual(ids("a life engineer"), ["engineer"])
    }

    func testAccentsAreIgnored() {
        XCTAssertEqual(ids("zoe"), ["zoe"])
        XCTAssertEqual(ids("Zoë Bergstrom"), ["zoe"])
        XCTAssertEqual(ids("bergström"), ["zoe"])
    }

    func testPrefixesOfWords() {
        XCTAssertEqual(ids("conservation"), ["conservationist"])
        XCTAssertEqual(ids("cons"), ["conservationist"])
        XCTAssertEqual(ids("lea"), ["team-lead"])
        XCTAssertEqual(ids("build"), ["builder"])
    }

    func testSeveralWordsAllHaveToFit() {
        XCTAssertEqual(ids("team lead"), ["team-lead"])
        XCTAssertEqual(ids("teamlead"), ["team-lead"])
        XCTAssertEqual(ids("team builder"), [])
    }

    func testTwoCloseMatchesAreBothReturnedBestFirst() {
        let agents = [
            LotAgent(id: "build-bot", name: "Build Bot"),
            LotAgent(id: "builder", name: "Builder"),
            LotAgent(id: "builder-two", name: "Builder"),
        ]
        // "builder" is a whole word of two and the start of nothing else.
        XCTAssertEqual(ids("builder", in: agents), ["builder", "builder-two"])
        // "build" is the start of a word in each: all three, in the order given.
        XCTAssertEqual(ids("build", in: agents), ["build-bot", "builder", "builder-two"])
        // A whole word beats the start of one.
        let more = [LotAgent(id: "engine", name: "Engine Room"), LotAgent(id: "engineer", name: "Engineer")]
        XCTAssertEqual(ids("engine", in: more), ["engine", "engineer"])
        XCTAssertEqual(ids("engineer", in: more), ["engineer"])
    }

    func testNothingForNonsense() {
        XCTAssertEqual(ids("zzzz"), [])
        XCTAssertEqual(ids("pancakes"), [])
        XCTAssertEqual(ids("builder pancakes"), [])
    }

    func testNothingSaidIsEveryoneInTheirOrder() {
        XCTAssertEqual(ids(""), lot.map(\.id))
        XCTAssertEqual(ids("the"), lot.map(\.id))
        XCTAssertEqual(ids("a*life"), lot.map(\.id))
    }

    func testTalkToSwitchToAndAgentAfterANameAreLeftOut() {
        XCTAssertEqual(ids("the Builder agent"), ["builder"])
        XCTAssertEqual(ids("talk to the engineer"), ["engineer"])
        XCTAssertEqual(ids("Switch to Team Lead"), ["team-lead"])
        XCTAssertEqual(ids("talk to the conservation agent"), ["conservationist"])
        // "Agent" on its own is a name like any other.
        XCTAssertEqual(ids("agent"), [])
        XCTAssertEqual(ids("agent", in: [LotAgent(id: "agent", name: "Agent")]), ["agent"])
    }

    private let candidates = [
        AgentMatcher.Candidate(id: "builder", name: "Builder"),
        AgentMatcher.Candidate(id: "engineer", name: "Engineer"),
        AgentMatcher.Candidate(id: "engineer-ii", name: "Engineer II"),
    ]

    private func closest(_ query: String) -> [String] {
        AgentMatcher.closest(query, among: candidates).map(\.id)
    }

    func testAnyIdsAndNamesMatchAsAgentsDo() {
        XCTAssertEqual(AgentMatcher.match("engineer", among: candidates).map(\.id), ["engineer", "engineer-ii"])
        XCTAssertEqual(AgentMatcher.match("the Builder agent", among: candidates).map(\.id), ["builder"])
        XCTAssertEqual(AgentMatcher.match("pancakes", among: candidates), [])
        XCTAssertEqual(AgentMatcher.match("", among: candidates), candidates)
    }

    func testTheClosestIsOneForAClearMatchAndSeveralForCloseOnes() {
        // Said in full, the Engineer is clearly the one.
        XCTAssertEqual(closest("engineer"), ["engineer"])
        XCTAssertEqual(closest("talk to the engineer"), ["engineer"])
        XCTAssertEqual(closest("Engineer II"), ["engineer-ii"])
        // The start of both fits both as well.
        XCTAssertEqual(closest("engin"), ["engineer", "engineer-ii"])
        XCTAssertEqual(closest("pancakes"), [])
        XCTAssertEqual(closest(""), ["builder", "engineer", "engineer-ii"])
    }
}
