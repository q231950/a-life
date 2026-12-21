import XCTest
@testable import ALifeClient

/// The helpers a character has sent off in this conversation, in the order
/// they went, each out or back, and what opens when you look at them.
@MainActor
final class HelperRosterTests: XCTestCase {
    private let started = SessionEvent.conversationStarted(conversationID: "c1")
    private let running = SessionEvent.statusChanged(.running, stopReason: nil)

    /// The `Agent` call that sends a helper off, as the character makes it.
    private func call(_ id: String, _ task: String, tool: String = "Agent") -> SessionEvent {
        .toolUsed(ToolUse(id: id, toolName: tool, input: task))
    }

    private func sendOff(_ id: String, _ task: String) -> SessionEvent {
        .subagentStarted(Subagent(id: id, task: task))
    }

    private func back(_ id: String) -> SessionEvent {
        .subagentFinished(subagentID: id)
    }

    private func out(_ session: AgentSession) -> [String] {
        session.helpers.all.filter(\.isOut).map(\.id)
    }

    // MARK: Order

    func testHelpersAreListedInTheOrderTheyWentAndANewOneAtTheEnd() async {
        let builder = AgentSession.character(
            "builder", "Builder", started, running,
            call("h1", "Measure the north corner"), sendOff("h1", "Measure the north corner"),
            call("h2", "Search the flower beds"), sendOff("h2", "Search the flower beds")
        )
        XCTAssertEqual(builder.helpers.ids, ["h1", "h2"])
        XCTAssertEqual(builder.helpers.all.map(\.task), ["Measure the north corner", "Search the flower beds"])
        builder.happen(call("h3", "Check the hedges"))
        builder.happen(sendOff("h3", "Check the hedges"))
        XCTAssertEqual(builder.helpers.ids, ["h1", "h2", "h3"])
    }

    func testOneComingBackKeepsItsPlaceAndTurnsBack() async {
        let builder = AgentSession.character(
            "builder", "Builder", started, running,
            call("h1", "Measure"), sendOff("h1", "Measure"),
            call("h2", "Search"), sendOff("h2", "Search"),
            call("h3", "Check"), sendOff("h3", "Check")
        )
        builder.happen(back("h2"))
        XCTAssertEqual(builder.helpers.ids, ["h1", "h2", "h3"])
        XCTAssertEqual(out(builder), ["h1", "h3"])
        XCTAssertEqual(builder.helpers.helper("h2")?.isOut, false)
    }

    func testAnAgentAndAnOlderTaskCallBothCount() async {
        let builder = AgentSession.character(
            "builder", "Builder", started, running,
            call("h1", "Measure"), call("h2", "Search", tool: "Task"), call("t1", "swift test", tool: "Bash")
        )
        XCTAssertEqual(builder.helpers.ids, ["h1", "h2"])
        XCTAssertTrue(builder.helpers.all.allSatisfy(\.isInConversation))
    }

    func testACallThatBecameARequestCountsByItsToolUse() async {
        let request = Approval(id: "p1", toolName: "Agent", input: "Measure the north corner", toolUseID: "h1")
        let builder = AgentSession.character("builder", "Builder", started, running, call("h1", "Measure the north corner"), .approvalRequested(request))
        XCTAssertEqual(builder.helpers.ids, ["h1"])
        // One asked about before its call showed counts too.
        let asking = AgentSession.character("builder", "Builder", started, running, .approvalRequested(request))
        XCTAssertEqual(asking.helpers.ids, ["h1"])
        XCTAssertEqual(asking.helpers.helper("h1")?.isOut, false)
    }

    func testAHelperWithNoCallInTheConversationIsListedOnceAndKeptOnceBack() async {
        // A helper's own helper, or the dummy backend's.
        let builder = AgentSession.character("builder", "Builder", started, running, sendOff("d1", "Measure the north corner"))
        XCTAssertEqual(builder.helpers.ids, ["d1"])
        XCTAssertEqual(builder.helpers.helper("d1")?.isInConversation, false)
        builder.happen(sendOff("d1", "Measure the north corner"))
        builder.happen(back("d1"))
        XCTAssertEqual(builder.helpers.ids, ["d1"])
        XCTAssertEqual(builder.helpers.helper("d1")?.isOut, false)
    }

    func testTheCallAndTheHelperGoingAreOneHelper() async {
        let builder = AgentSession.character("builder", "Builder", started, running, call("h1", "Measure"), sendOff("h1", "Measure the north corner"))
        XCTAssertEqual(builder.helpers.ids, ["h1"])
        XCTAssertEqual(builder.helpers.helper("h1")?.task, "Measure the north corner")
        XCTAssertEqual(builder.helpers.helper("h1")?.isInConversation, true)
    }

    func testTheCountOutIsAlwaysTheHelpersOut() async {
        let builder = AgentSession.character("builder", "Builder", started, running)
        let steps = [
            call("h1", "Measure"), sendOff("h1", "Measure"), sendOff("d1", "Look"), call("h2", "Search"),
            sendOff("h2", "Search"), back("h1"), back("d1"), back("h2"),
        ]
        for step in steps {
            builder.happen(step)
            XCTAssertEqual(builder.helpers.outCount, builder.subagents.count, "\(step)")
            XCTAssertEqual(out(builder), builder.subagents.map(\.id), "\(step)")
        }
    }

    // MARK: Times

    func testTimesComeFromTheEvents() async {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let returned = sent.addingTimeInterval(420)
        let builder = AgentSession.character("builder", "Builder", started, running)
        builder.happen(call("h1", "Measure"), at: sent)
        builder.happen(sendOff("h1", "Measure"), at: sent.addingTimeInterval(1))
        builder.happen(back("h1"), at: returned)
        let helper = builder.helpers.helper("h1")
        XCTAssertEqual(helper?.sentOffAt, sent)
        XCTAssertEqual(helper?.cameBackAt, returned)
    }

    func testASnapshotHasNoTimesButKeepsThoseSeen() async {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let builder = AgentSession.character("builder", "Builder", started, running)
        builder.happen(call("h1", "Measure"), at: sent)
        builder.happen(sendOff("h1", "Measure"), at: sent)
        var snapshot = builder.state
        // While the front end was away, another went and came back.
        snapshot.apply(EventEnvelope(seq: snapshot.lastSeq + 1, event: call("h2", "Search"), time: sent))
        snapshot.apply(EventEnvelope(seq: snapshot.lastSeq + 1, event: sendOff("h2", "Search"), time: sent))
        snapshot.apply(EventEnvelope(seq: snapshot.lastSeq + 1, event: back("h2"), time: sent))
        builder.catchUp(to: snapshot)
        XCTAssertEqual(builder.helpers.ids, ["h1", "h2"])
        XCTAssertEqual(builder.helpers.helper("h1")?.sentOffAt, sent)
        XCTAssertNil(builder.helpers.helper("h2")?.sentOffAt)
        XCTAssertNil(builder.helpers.helper("h2")?.cameBackAt)
    }

    func testASnapshotListsTheConversationsHelpersThenThoseOut() async {
        var snapshot = SessionState(id: "builder", name: "Builder")
        let events = [started, running, sendOff("d1", "Look about"), call("h1", "Measure"), sendOff("h1", "Measure"), call("h2", "Search")]
        for (index, event) in events.enumerated() {
            snapshot.apply(EventEnvelope(seq: index + 1, event: event))
        }
        let builder = AgentSession(SessionState(id: "builder", name: "Builder"))
        builder.catchUp(to: snapshot)
        XCTAssertEqual(builder.helpers.ids, ["h1", "h2", "d1"])
        XCTAssertEqual(builder.helpers.all.map(\.isOut), [true, false, true])
        XCTAssertEqual(builder.helpers.outCount, 2)
    }

    func testStartingOverEmptiesIt() async {
        let builder = AgentSession.character("builder", "Builder", started, running, call("h1", "Measure"), sendOff("h1", "Measure"))
        builder.happen(.conversationStarted(conversationID: "c2"))
        XCTAssertEqual(builder.helpers.ids, [])
        XCTAssertEqual(builder.helpers.outCount, 0)
        XCTAssertNil(builder.helpers.start)
    }

    func testHowLongItHasBeenOut() async {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let builder = AgentSession.character("builder", "Builder", started, running)
        builder.happen(call("h1", "Measure"), at: sent)
        builder.happen(sendOff("h1", "Measure"), at: sent)
        let helper = builder.helpers.helper("h1")
        XCTAssertEqual(helper?.timeOut(at: sent.addingTimeInterval(30)), "under a minute")
        XCTAssertEqual(helper?.timeOut(at: sent.addingTimeInterval(4 * 60 + 10)), "4 min")
        XCTAssertEqual(helper?.timeOut(at: sent.addingTimeInterval(60 * 60)), "1 h")
        XCTAssertEqual(helper?.timeOut(at: sent.addingTimeInterval(65 * 60)), "1 h 5 min")
        XCTAssertEqual(helper?.spokenTimeOut(at: sent.addingTimeInterval(4 * 60)), "4 minutes")
        XCTAssertEqual(helper?.spokenTimeOut(at: sent.addingTimeInterval(61 * 60)), "1 hour 1 minute")
        XCTAssertEqual(helper?.spokenTimeOut(at: sent.addingTimeInterval(10)), "under a minute")
        // Once it is back, it isn't out for anything.
        builder.happen(back("h1"), at: sent.addingTimeInterval(300))
        XCTAssertNil(helper?.timeOut(at: sent.addingTimeInterval(400)))
        XCTAssertNil(helper?.spokenTimeOut(at: sent.addingTimeInterval(400)))
    }

    func testNobodySawItGoSoItIsOutForNoTimeAtAll() async {
        let builder = AgentSession.character("builder", "Builder", started, running, call("h1", "Measure"), sendOff("h1", "Measure"))
        XCTAssertNil(builder.helpers.helper("h1")?.timeOut(at: Date()))
    }

    // MARK: Where it is in the conversation

    func testTheEntryOfTheCallThatSentItOff() async {
        let request = Approval(id: "p2", toolName: "Agent", input: "Search", toolUseID: "h2")
        let builder = AgentSession.character(
            "builder", "Builder", started, running,
            call("h1", "Measure"), sendOff("h1", "Measure"),
            call("h2", "Search"), .approvalRequested(request),
            sendOff("d1", "Look about")
        )
        XCTAssertEqual(HelperRoster.entryID(of: "h1", in: builder.conversation), "tool-h1")
        // A call that became a request is the request.
        XCTAssertEqual(HelperRoster.entryID(of: "h2", in: builder.conversation), "approval-p2")
        // A helper's own helper, or the dummy backend's, has no call.
        XCTAssertNil(HelperRoster.entryID(of: "d1", in: builder.conversation))
    }

    // MARK: What opens

    func testNothingOpensWithNoHelpers() async {
        XCTAssertNil(AgentSession.character("builder", "Builder", started, running).helpers.start)
    }

    func testExactlyOneOutOpensStraightToIt() async {
        let alone = AgentSession.character("builder", "Builder", started, running, call("h1", "Measure"), sendOff("h1", "Measure"))
        XCTAssertEqual(alone.helpers.start, .helper(id: "h1", overPicker: false))
        // Over the list, with a way back to those back.
        let withOthers = AgentSession.character(
            "builder", "Builder", started, running,
            call("h1", "Measure"), sendOff("h1", "Measure"), back("h1"),
            call("h2", "Search"), sendOff("h2", "Search")
        )
        XCTAssertEqual(withOthers.helpers.start, .helper(id: "h2", overPicker: true))
    }

    func testNoneOutAndOneBackOpensStraightToIt() async {
        let builder = AgentSession.character("builder", "Builder", started, running, call("h1", "Measure"), sendOff("h1", "Measure"), back("h1"))
        XCTAssertEqual(builder.helpers.start, .helper(id: "h1", overPicker: false))
    }

    func testSeveralOutOrSeveralBackOpensTheList() async {
        let twoOut = AgentSession.character(
            "builder", "Builder", started, running,
            call("h1", "Measure"), sendOff("h1", "Measure"), call("h2", "Search"), sendOff("h2", "Search")
        )
        XCTAssertEqual(twoOut.helpers.start, .picker)
        twoOut.happen(back("h1"))
        twoOut.happen(back("h2"))
        XCTAssertEqual(twoOut.helpers.start, .picker)
    }
}
