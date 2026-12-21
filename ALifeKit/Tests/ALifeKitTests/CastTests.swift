import ALifeFakes
import XCTest
@testable import ALifeClient

/// Who the list of characters shows as working, idle and waiting for you,
/// and in which order: a row only moves when its character starts or
/// finishes work.
@MainActor
final class CastTests: XCTestCase {
    private let started = SessionEvent.conversationStarted(conversationID: "c1")
    private let running = SessionEvent.statusChanged(.running, stopReason: nil)
    private let done = SessionEvent.statusChanged(.idle, stopReason: .endTurn)
    private let asking = SessionEvent.approvalRequested(Approval(id: "p1", toolName: "Bash", input: "swift test"))
    private let stoppedToAsk = SessionEvent.statusChanged(.idle, stopReason: .requiresAction)
    private let answered = SessionEvent.approvalResolved(approvalID: "p1", outcome: .allowed)
    private let resumesAt = Date(timeIntervalSince1970: 1_800_000_000)
    private var paused: SessionEvent { .statusChanged(.idle, stopReason: .usageLimit, resumesAt: resumesAt) }

    private func cast(_ sessions: [AgentSession]) -> Cast {
        let cast = Cast()
        cast.update(from: sessions)
        return cast
    }

    // MARK: Which section

    func testRunningWaitingForYouAndPausedByTheUsageLimitAreWorking() async {
        let sessions = [
            AgentSession.character("ada", "Ada", started, running),
            .character("builder", "Builder", started, running, asking, stoppedToAsk),
            .character("cat", "Cat", started, running, paused),
            .character("dot", "Dot", started, running, .statusChanged(.idle, stopReason: .usageLimit)),
        ]
        let cast = cast(sessions)
        XCTAssertEqual(cast.working, ["ada", "builder", "cat", "dot"])
        XCTAssertEqual(cast.idle, [])
    }

    func testDoneStoppedNeverStartedUnknownAndEndedAreIdle() async {
        let sessions = [
            AgentSession.character("ada", "Ada", started, running, done),
            .character("builder", "Builder", started, running, .statusChanged(.idle, stopReason: .interrupted)),
            .character("cat", "Cat"),
            .character("dot", "Dot", started, running, .statusChanged(.idle, stopReason: .unknown)),
            .character("eve", "Eve", started, running, paused, .statusChanged(.terminated, stopReason: .usageLimit)),
        ]
        let cast = cast(sessions)
        XCTAssertEqual(cast.working, [])
        XCTAssertEqual(cast.idle, ["ada", "builder", "cat", "dot", "eve"])
        XCTAssertEqual(cast.waiting, [])
    }

    // MARK: The usage limit

    func testRunningIntoTheUsageLimitAndItResettingDontMoveAnyone() async {
        let ada = AgentSession.character("ada", "Ada", started, running)
        let sessions = [ada, .character("builder", "Builder", started, running), .character("cat", "Cat", started, running)]
        let cast = cast(sessions)
        let before = cast.working
        ada.happen(paused)
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, before)
        ada.happen(running) // the limit reset, and it carries on
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, before)
    }

    func testAPausedCharacterIsNeverWaitingForYou() async {
        let ada = AgentSession.character("ada", "Ada", started, running, paused)
        XCTAssertFalse(ada.autoApprove)
        let cast = cast([ada])
        XCTAssertEqual(cast.working, ["ada"])
        XCTAssertEqual(cast.waiting, [])
        XCTAssertEqual(cast.waitingCount, 0)
    }

    func testStoppingStartingOverOrFinishingMovesAPausedCharacterToIdleInItsPlace() async {
        for ending in [SessionEvent.statusChanged(.idle, stopReason: .interrupted), .conversationStarted(conversationID: "c2"), done] {
            let ada = AgentSession.character("ada", "Ada", started, running)
            let builder = AgentSession.character("builder", "Builder", started, running, paused)
            let sessions = [ada, builder, .character("cat", "Cat")]
            let cast = cast(sessions)
            XCTAssertEqual(cast.working, ["ada", "builder"])
            builder.happen(ending)
            cast.update(from: sessions)
            XCTAssertEqual(cast.working, ["ada"], "\(ending)")
            XCTAssertEqual(cast.idle, ["builder", "cat"], "\(ending)")
        }
    }

    func testAPausedCharacterSentAMessageStaysPut() async {
        let ada = AgentSession.character("ada", "Ada", started, running, paused)
        let sessions = [ada, .character("builder", "Builder", started, running)]
        let cast = cast(sessions)
        ada.happen(.message(Message(kind: .user, speaker: "You", text: "Carry on")))
        ada.happen(running)
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, ["ada", "builder"])
    }

    // MARK: Order

    func testEachSectionIsAlphabeticalWithTheSlotBreakingATie() async {
        let sessions = [
            AgentSession.character("engineer-2", "Engineer II", started, running),
            .character("engineer", "Engineer", started, running),
            .character("builder-b", "Builder", started, running),
            .character("builder-a", "Builder", started, running),
            .character("ada", "Ada"),
            .character("zoe", "Zoe"),
            .character("cat", "Cat"),
        ]
        let cast = cast(sessions)
        // The two Builders in the server's order, which is their slot.
        XCTAssertEqual(cast.working, ["builder-b", "builder-a", "engineer", "engineer-2"])
        XCTAssertEqual(cast.idle, ["ada", "cat", "zoe"])
    }

    func testWaitingForYouDoesntChangeTheOrder() async {
        let builder = AgentSession.character("builder", "Builder", started, running)
        let sessions = [AgentSession.character("ada", "Ada", started, running), builder, .character("cat", "Cat", started, running)]
        let cast = cast(sessions)
        let before = cast.working
        builder.happen(asking)
        builder.happen(stoppedToAsk)
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, before) // in its alphabetical place, not first
        XCTAssertEqual(cast.waiting, ["builder"])
        builder.happen(answered)
        builder.happen(running)
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, before)
        XCTAssertEqual(cast.waiting, [])
    }

    func testTurningAutoApproveOnWhileWaitingKeepsItWorkingAndTakesItOutOfWaiting() async {
        let builder = AgentSession.character("builder", "Builder", started, running, asking, stoppedToAsk)
        let cast = cast([builder])
        XCTAssertEqual(cast.waiting, ["builder"])
        // The moment before the server answers for you.
        builder.happen(.autoApproveChanged(true))
        cast.update(from: [builder])
        XCTAssertEqual(cast.working, ["builder"])
        XCTAssertEqual(cast.waiting, [])
        XCTAssertEqual(cast.waitingCount, 0)
    }

    func testMessagesActivityAndHelpersDontChangeEitherSection() async {
        let ada = AgentSession.character("ada", "Ada", started, running)
        let cat = AgentSession.character("cat", "Cat", started, running, done)
        let sessions = [ada, AgentSession.character("builder", "Builder"), cat]
        let cast = cast(sessions)
        let (working, idle) = (cast.working, cast.idle)
        ada.happen(.message(Message(kind: .agent, speaker: "Ada", text: "Halfway there.")))
        ada.happen(.activityChanged("Edit"))
        ada.happen(.subagentStarted(Subagent(id: "h1", task: "Check the hedges")))
        ada.happen(.subagentFinished(subagentID: "h1"))
        cat.happen(.message(Message(kind: .agent, speaker: "Cat", text: "One more thing.")))
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, working)
        XCTAssertEqual(cast.idle, idle)
    }

    func testStartingAndFinishingWorkMoveACharacterToItsAlphabeticalPlace() async {
        let builder = AgentSession.character("builder", "Builder", started, done)
        let sessions = [AgentSession.character("ada", "Ada", started, running), builder, .character("cat", "Cat", started, running), .character("dot", "Dot")]
        let cast = cast(sessions)
        XCTAssertEqual(cast.working, ["ada", "cat"])
        XCTAssertEqual(cast.idle, ["builder", "dot"])
        builder.happen(running)
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, ["ada", "builder", "cat"])
        XCTAssertEqual(cast.idle, ["dot"])
        builder.happen(done)
        cast.update(from: sessions)
        XCTAssertEqual(cast.working, ["ada", "cat"])
        XCTAssertEqual(cast.idle, ["builder", "dot"])
    }

    func testWaitingIsInTheSameOrderAsTheSections() async {
        let sessions = [
            AgentSession.character("zoe", "Zoe", started, running, asking, stoppedToAsk),
            .character("ada", "Ada", started, running, asking, stoppedToAsk),
            .character("max", "Max", started, running),
        ]
        let cast = cast(sessions)
        XCTAssertEqual(cast.working, ["ada", "max", "zoe"])
        XCTAssertEqual(cast.waiting, ["ada", "zoe"])
        XCTAssertEqual(cast.waitingCount, 2)
    }

    func testTheConnectionKeepsItsCastUpToDate() async throws {
        let server = FakeServer.connection()
        XCTAssertEqual(server.cast.working, ["builder", "conservationist", "engineer", "scout"])
        XCTAssertEqual(server.cast.idle, ["gardener"])
        XCTAssertEqual(server.cast.waiting, ["builder"])
        try XCTUnwrap(server.session("gardener")).happen(running)
        XCTAssertEqual(server.cast.working, ["builder", "conservationist", "engineer", "gardener", "scout"])
        XCTAssertEqual(server.cast.idle, [])
    }

    // MARK: Status

    func testWhatTheStatusSays() async {
        XCTAssertEqual(AgentSession.character("a", "A", started, running).statusText, "Working")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, .activityChanged("Bash")).statusText, "Working: Bash")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, asking, stoppedToAsk).statusText, "Waiting for you")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, done).statusText, "Idle")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, .statusChanged(.idle, stopReason: .interrupted)).statusText, "Stopped")
        XCTAssertEqual(AgentSession.character("a", "A", started, .statusChanged(.terminated, stopReason: nil)).statusText, "Session ended")
        XCTAssertEqual(
            AgentSession.character("a", "A", started, running, paused).statusText,
            "Back at \(resumesAt.formatted(date: .omitted, time: .shortened))"
        )
        XCTAssertEqual(
            AgentSession.character("a", "A", started, running, .statusChanged(.idle, stopReason: .usageLimit)).statusText,
            "Paused for the usage limit"
        )
    }

    func testPausedByTheUsageLimitGoesByTheStopReason() async {
        XCTAssertTrue(AgentSession.character("a", "A", started, running, paused).isPausedByUsageLimit)
        let withoutTime = AgentSession.character("a", "A", started, running, .statusChanged(.idle, stopReason: .usageLimit))
        XCTAssertTrue(withoutTime.isPausedByUsageLimit)
        XCTAssertNil(withoutTime.resumesAt)
        XCTAssertFalse(AgentSession.character("a", "A", started, running, paused, running).isPausedByUsageLimit)
        XCTAssertFalse(AgentSession.character("a", "A", started, running, paused, .statusChanged(.terminated, stopReason: .usageLimit)).isPausedByUsageLimit)
        XCTAssertFalse(AgentSession.character("a", "A", started, running, done).isPausedByUsageLimit)
    }

    func testTheStatusSymbol() async {
        XCTAssertEqual(AgentSession.character("a", "A", started, running).statusSymbol, "circle.fill")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, done).statusSymbol, "circle")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, asking, stoppedToAsk).statusSymbol, "exclamationmark.circle.fill")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, paused).statusSymbol, "hourglass.circle")
        XCTAssertEqual(AgentSession.character("a", "A", started, running, .statusChanged(.idle, stopReason: .usageLimit)).statusSymbol, "hourglass.circle")
    }

    func testOnTheJobIsRunningOrWaitingForYou() async {
        XCTAssertTrue(AgentSession.character("a", "A", started, running).isOnTheJob)
        XCTAssertTrue(AgentSession.character("a", "A", started, running, asking, stoppedToAsk).isOnTheJob)
        XCTAssertFalse(AgentSession.character("a", "A", started, running, paused).isOnTheJob)
        XCTAssertFalse(AgentSession.character("a", "A", started, running, done).isOnTheJob)
    }

    // MARK: Picking and sorting on the connection

    func testNobodyPickedOnTheLotIsTheFirstCharacter() async {
        let server = FakeServer.connection()
        XCTAssertEqual(server.session(selectedBy: nil)?.id, "engineer")
        XCTAssertEqual(server.session(selectedBy: "gardener")?.id, "gardener")
        XCTAssertEqual(server.session(selectedBy: "nobody")?.id, "engineer")
        XCTAssertNil(FakeServer.connection(with: []).session(selectedBy: nil))
    }

    func testSessionsByNameAreAlphabeticalWithTheirSlots() async {
        let server = FakeServer.connection()
        XCTAssertEqual(server.sessionsByName.map(\.session.id), ["builder", "conservationist", "engineer", "gardener", "scout"])
        XCTAssertEqual(server.sessionsByName.map(\.slot), [1, 2, 0, 3, 4])
    }
}
