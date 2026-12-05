import XCTest
@testable import ALifeClient

/// How a task is getting on, from a snapshot of its character's session.
final class ErrandProgressTests: XCTestCase {
    private let errand = Errand(
        sessionID: "builder", conversationID: "c1", messageID: "m1", task: "Build a cafe", agentName: "Builder"
    )

    /// A session in conversation `c1` after `events`.
    private func session(_ events: [SessionEvent], conversation: String = "c1") -> SessionState {
        var state = SessionState(id: "builder", name: "Builder")
        var seq = 1
        for event in [SessionEvent.conversationStarted(conversationID: conversation)] + events {
            state.apply(EventEnvelope(seq: seq, event: event))
            seq += 1
        }
        return state
    }

    private let task = SessionEvent.message(Message(id: "m1", kind: .user, speaker: "You", text: "Build a cafe", via: .siri))
    private let running = SessionEvent.statusChanged(.running, stopReason: nil)
    private let done = SessionEvent.statusChanged(.idle, stopReason: .endTurn)

    func testSentButNotInTheConversationYet() {
        XCTAssertEqual(ErrandProgress.of(errand, in: session([])), .sent)
        // Somebody else's message isn't it.
        let other = SessionEvent.message(Message(id: "other", kind: .user, speaker: "You", text: "Something else"))
        XCTAssertEqual(ErrandProgress.of(errand, in: session([other, running])), .sent)
    }

    func testInTheConversationButNotTakenUpYetIsStillSent() {
        XCTAssertEqual(ErrandProgress.of(errand, in: session([task])), .sent)
    }

    func testWorkingWithWhatItIsDoingItsHelpersAndItsSteps() {
        let state = session([
            task, running, .toolUsed(ToolUse(id: "t1", toolName: "Read", input: "lot.md")),
            .toolUsed(ToolUse(id: "t2", toolName: "Edit", input: "buildings/cafe.md")),
            .activityChanged("Edit"), .subagentStarted(Subagent(id: "s1", task: "Dig")),
            .subagentStarted(Subagent(id: "s2", task: "Paint")),
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .working(activity: "Edit", helpers: 2, steps: 2))
    }

    func testStepsOnlyCountSinceTheTaskWasSent() {
        let state = session([
            .toolUsed(ToolUse(id: "before", toolName: "Read", input: "x")), task, running,
            .toolUsed(ToolUse(id: "t1", toolName: "Read", input: "y")),
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .working(activity: nil, helpers: 0, steps: 1))
    }

    func testAToolThatAskedStillCountsAsAStep() {
        let state = session([
            task, running, .toolUsed(ToolUse(id: "t1", toolName: "Edit", input: "x")),
            .approvalRequested(Approval(id: "p1", toolName: "Edit", input: "x", toolUseID: "t1")),
            .approvalResolved(approvalID: "p1", outcome: .allowed),
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .working(activity: nil, helpers: 0, steps: 1))
    }

    func testWaitingForYouWithTheToolsName() {
        let state = session([
            task, running, .approvalRequested(Approval(id: "p1", toolName: "Write", input: "buildings/cafe.md")),
            .statusChanged(.idle, stopReason: .requiresAction),
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .waitingForYou(tool: "Write"))
    }

    func testWaitingWithAutoApproveOnIsStillWorking() {
        let state = session([
            task, .autoApproveChanged(true), running,
            .approvalRequested(Approval(id: "p1", toolName: "Write", input: "x")),
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .working(activity: nil, helpers: 0, steps: 1))
    }

    func testPausedUntilTheUsageLimitResets() {
        let back = Date(timeIntervalSince1970: 1_800_000_000)
        let state = session([task, running, .statusChanged(.idle, stopReason: .usageLimit, resumesAt: back)])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .paused(until: back))
    }

    func testStoppedWhenInterrupted() {
        let state = session([task, running, .statusChanged(.idle, stopReason: .interrupted)])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .stopped)
    }

    func testFinishedWithItsLastReply() {
        let state = session([
            task, running,
            .message(Message(id: "r1", kind: .agent, speaker: "Builder", text: "On it.")),
            .message(Message(id: "r2", kind: .agent, speaker: "Builder", text: "The cafe is built.")),
            done,
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .finished(reply: "The cafe is built."))
    }

    func testFinishedWithNothingToSay() {
        XCTAssertEqual(ErrandProgress.of(errand, in: session([task, running, done])), .finished(reply: nil))
    }

    func testFailedWithAnErrorAsItsLastWord() {
        let state = session([
            task, running,
            .message(Message(id: "r1", kind: .agent, speaker: "Builder", text: "On it.")),
            .message(Message(id: "e1", kind: .error, speaker: "Builder", text: "Claude Code stopped.")),
            done,
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .failed(reason: "Claude Code stopped."))
    }

    func testAMessageOfYoursAfterItLeavesTheTasksOwnOutcome() {
        // Finished, and then you said something else, which is under way.
        let state = session([
            task, running, .message(Message(id: "r1", kind: .agent, speaker: "Builder", text: "The cafe is built.")), done,
            .message(Message(id: "m2", kind: .user, speaker: "You", text: "Now a pond")), running,
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .finished(reply: "The cafe is built."))
    }

    func testAMessageOfYoursAfterAnErrorStillSaysItFailed() {
        let state = session([
            task, running, .message(Message(id: "e1", kind: .error, speaker: "Builder", text: "Nope.")), done,
            .message(Message(id: "m2", kind: .user, speaker: "You", text: "Try again")),
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .failed(reason: "Nope."))
    }

    func testAlifesOwnPleaseContinueIsNotSomethingYouSaid() {
        let state = session([
            task, running, .statusChanged(.idle, stopReason: .usageLimit),
            .message(Message(id: "c1", kind: .user, speaker: Message.aLife, text: "please continue")), running,
            .message(Message(id: "r1", kind: .agent, speaker: "Builder", text: "Built.")), done,
        ])
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .finished(reply: "Built."))
    }

    func testStartedOverWhenTheConversationIsAnother() {
        let state = session([task, running], conversation: "c2")
        XCTAssertEqual(ErrandProgress.of(errand, in: state), .startedOver)
        XCTAssertTrue(ErrandProgress.of(errand, in: state).isOver)
    }

    func testATaskWithoutIdsIsFoundByItsText() {
        let unknown = Errand(sessionID: "builder", task: "Build a cafe", agentName: "Builder")
        let state = session([
            .message(Message(id: "older", kind: .user, speaker: "You", text: "Build a cafe")), running,
            .message(Message(id: "r0", kind: .agent, speaker: "Builder", text: "First one.")), done,
            .message(Message(id: "newer", kind: .user, speaker: "You", text: "Build a cafe")), running,
            .message(Message(id: "r1", kind: .agent, speaker: "Builder", text: "Second one.")), done,
        ])
        XCTAssertEqual(ErrandProgress.of(unknown, in: state), .finished(reply: "Second one."))
        XCTAssertEqual(ErrandProgress.of(unknown, in: session([])), .sent)
    }

    func testWhichStatesAreOver() {
        XCTAssertTrue(ErrandProgress.finished(reply: nil).isOver)
        XCTAssertTrue(ErrandProgress.failed(reason: nil).isOver)
        XCTAssertTrue(ErrandProgress.stopped.isOver)
        XCTAssertFalse(ErrandProgress.sent.isOver)
        XCTAssertFalse(ErrandProgress.working(activity: nil, helpers: 0, steps: 0).isOver)
        XCTAssertFalse(ErrandProgress.waitingForYou(tool: "Edit").isOver)
        XCTAssertFalse(ErrandProgress.paused(until: nil).isOver)
    }
}
