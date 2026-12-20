import ALifeFakes
import Foundation
import Observation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ALifeClient

/// That an event, a snapshot or a call that leaves a value as it was tells
/// nobody reading it, and one that changes it tells only those reading that
/// value, so a view is only drawn again when what it shows has changed.
@MainActor
final class ObservationTests: XCTestCase {
    /// Set once, from whichever thread Observation says a change on.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false

        func raise() { lock.withLock { raised = true } }
        var isRaised: Bool { lock.withLock { raised } }
    }

    /// Whether whoever reads what `read` reads is told of a change when
    /// `change` happens.
    private func notifies(_ read: () -> Void, when change: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking(read, onChange: { flag.raise() })
        change()
        return flag.isRaised
    }

    /// The same, for a change that takes a while.
    private func notifiesAfterWaiting(_ read: () -> Void, when change: () async -> Void) async -> Bool {
        let flag = Flag()
        withObservationTracking(read, onChange: { flag.raise() })
        await change()
        return flag.isRaised
    }

    private let started = SessionEvent.conversationStarted(conversationID: "c1")
    private let running = SessionEvent.statusChanged(.running, stopReason: nil)
    private let asking = SessionEvent.approvalRequested(Approval(id: "p1", toolName: "Bash", input: "swift test"))

    // MARK: A session

    func testAContextChangeOnlyTellsThoseReadingTheContext() async {
        let ada = AgentSession.character("ada", "Ada", started, running)
        let context = SessionEvent.contextChanged(SessionContext(usedTokens: 84_000))
        XCTAssertFalse(notifies({ _ = ada.status }, when: { ada.happen(context) }))
        XCTAssertFalse(notifies({ _ = ada.name }, when: { ada.happen(.contextChanged(SessionContext(usedTokens: 85_000))) }))
        XCTAssertFalse(notifies({ _ = ada.conversation }, when: { ada.happen(.contextChanged(SessionContext(usedTokens: 86_000))) }))
        XCTAssertTrue(notifies({ _ = ada.context }, when: { ada.happen(.contextChanged(SessionContext(usedTokens: 87_000))) }))
    }

    func testAnActivityChangeDoesntTellThoseReadingTheConversation() async {
        let ada = AgentSession.character("ada", "Ada", started, running)
        XCTAssertFalse(notifies({ _ = ada.conversation }, when: { ada.happen(.activityChanged("Bash")) }))
        XCTAssertTrue(notifies({ _ = ada.activity }, when: { ada.happen(.activityChanged("Edit")) }))
    }

    func testAMessageDoesntTellThoseReadingTheStatus() async {
        let ada = AgentSession.character("ada", "Ada", started, running)
        let message = SessionEvent.message(Message(kind: .agent, speaker: "Ada", text: "Halfway there."))
        XCTAssertFalse(notifies({ _ = ada.status; _ = ada.statusText }, when: { ada.happen(message) }))
        XCTAssertTrue(notifies({ _ = ada.conversation }, when: { ada.happen(.message(Message(kind: .agent, speaker: "Ada", text: "Done."))) }))
    }

    func testTheSameStatusAgainTellsNobody() async {
        let ada = AgentSession.character("ada", "Ada", started, running)
        XCTAssertFalse(notifies({
            _ = ada.status
            _ = ada.stopReason
            _ = ada.hasJobUnderWay
            _ = ada.isWaitingForYou
            _ = ada.conversation
        }, when: { ada.happen(running) }))
    }

    func testASnapshotLikeWhatIsThereTellsNobody() async {
        let ada = AgentSession.character("ada", "Ada", started, running, .statusChanged(.idle, stopReason: .endTurn))
        ada.catchUp(to: ada.state)
        XCTAssertFalse(notifies({
            _ = ada.status
            _ = ada.conversation
            _ = ada.isCatchingUp
            _ = ada.finishedWhileAway
            _ = ada.helpers.ids
        }, when: { ada.catchUp(to: ada.state) }))
    }

    func testOnlyTheHelperComingBackIsTold() async {
        let ada = AgentSession.character(
            "ada", "Ada", started, running,
            .subagentStarted(Subagent(id: "h1", task: "Measure")), .subagentStarted(Subagent(id: "h2", task: "Search"))
        )
        let first = ada.helpers.helper("h1")!
        let second = ada.helpers.helper("h2")!
        XCTAssertFalse(notifies({ _ = second.isOut; _ = ada.helpers.ids }, when: { ada.happen(.subagentFinished(subagentID: "h1")) }))
        XCTAssertTrue(notifies({ _ = second.isOut }, when: { ada.happen(.subagentFinished(subagentID: "h2")) }))
        XCTAssertFalse(first.isOut)
    }

    func testASecondCallThatWorksDoesntTellThoseReadingTheError() async throws {
        StubServer.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let ada = AgentSession.character("gardener", "Gardener", started, running)
        ada.client = ALifeServerClient(baseURL: try XCTUnwrap(URL(string: "https://stub.invalid")), urlSession: URLSession(configuration: configuration))
        await ada.interrupt()
        XCTAssertNil(ada.lastError)
        let told = await notifiesAfterWaiting({ _ = ada.lastError }, when: { await ada.interrupt() })
        XCTAssertFalse(told)
    }

    // MARK: The cast

    func testWorkingIsOnlyToldWhenSomeoneStartsOrFinishesWork() async throws {
        let server = FakeServer.connection()
        let engineer = try XCTUnwrap(server.session("engineer"))
        let gardener = try XCTUnwrap(server.session("gardener"))
        let read = { _ = server.cast.working; _ = server.cast.idle }
        XCTAssertFalse(notifies(read, when: { engineer.happen(.toolUsed(ToolUse(toolName: "Read", input: "World.swift"))) }))
        XCTAssertFalse(notifies(read, when: { engineer.happen(.contextChanged(SessionContext(usedTokens: 90_000))) }))
        XCTAssertFalse(notifies(read, when: { engineer.happen(.activityChanged("Read")) }))
        XCTAssertFalse(notifies(read, when: {
            engineer.happen(asking)
            engineer.happen(.statusChanged(.idle, stopReason: .requiresAction))
        }))
        XCTAssertFalse(notifies(read, when: {
            engineer.happen(.approvalResolved(approvalID: "p1", outcome: .allowed))
            engineer.happen(running)
            engineer.happen(.statusChanged(.idle, stopReason: .usageLimit, resumesAt: Date()))
        }))
        XCTAssertFalse(notifies(read, when: { engineer.happen(running) })) // the limit reset
        XCTAssertTrue(notifies(read, when: { gardener.happen(running) }))
        XCTAssertTrue(notifies(read, when: { gardener.happen(.statusChanged(.idle, stopReason: .endTurn)) }))
    }

    func testTheWaitingCountIsOnlyToldWhenItChanges() async throws {
        let server = FakeServer.connection()
        let builder = try XCTUnwrap(server.session("builder"))
        let engineer = try XCTUnwrap(server.session("engineer"))
        XCTAssertEqual(server.cast.waitingCount, 1)
        // A second request from someone already waiting.
        XCTAssertFalse(notifies({ _ = server.cast.waitingCount; _ = server.cast.waiting }, when: {
            builder.happen(.approvalRequested(Approval(id: "builder-p2", toolName: "Edit", input: "World.swift")))
        }))
        XCTAssertTrue(notifies({ _ = server.cast.waitingCount }, when: { engineer.happen(asking) }))
        XCTAssertEqual(server.cast.waitingCount, 2)
    }

    func testReconnectingToTheSameCharactersDoesntTellThoseReadingTheSessions() async {
        let server = FakeServer.connection()
        XCTAssertFalse(notifies({ _ = server.sessions; _ = server.sessionsByName }, when: {
            FakeServer.show(SampleCharacters.all, on: server)
        }))
        XCTAssertTrue(notifies({ _ = server.sessions }, when: {
            FakeServer.show(Array(SampleCharacters.all.dropLast()), on: server)
        }))
    }

    // MARK: Calls and the log

    func testOneCharactersCallDoesntTellThoseReadingAnothers() async {
        let narrator = Narrator(engine: RecordingSpeechEngine())
        let builder = narrator.callState(for: "builder")
        let gardener = narrator.callState(for: "gardener")
        let reply = Message(id: "m1", kind: .agent, speaker: "Builder", text: "The barn is up.")
        // It finished a job while you were away: a missed call, not a ringing one.
        let away = [Narrator.Speaker(id: "builder", messages: [], finishedWhileAway: [reply]), Narrator.Speaker(id: "gardener", messages: [])]
        XCTAssertFalse(notifies({ _ = gardener.isCalling; _ = gardener.hasMissedCall }, when: {
            narrator.listen(to: away, inEarshot: [])
        }))
        XCTAssertTrue(builder.hasMissedCall)
        XCTAssertTrue(notifies({ _ = builder.hasMissedCall }, when: { narrator.clearMissedCall(from: "builder") }))
        XCTAssertFalse(builder.hasMissedCall)
    }

    func testTheLogsBadgeIsOnlyToldWhenItsCountChanges() async {
        let log = EventLog(seenStore: InMemoryLogSeenStore())
        XCTAssertFalse(notifies({ _ = log.unseenWhileAwayCount }, when: {
            log.record(.reply, "Halfway there.", sessionID: "ada", name: "Ada")
        }))
        XCTAssertTrue(notifies({ _ = log.unseenWhileAwayCount }, when: {
            log.record(.jobDone, "Finished the job", sessionID: "ada", name: "Ada", isWhileAway: true)
        }))
        XCTAssertEqual(log.unseenWhileAwayCount, log.unseenWhileAway.count)
        log.markSeen()
        XCTAssertEqual(log.unseenWhileAwayCount, 0)
    }
}
