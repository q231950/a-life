import ALifeFakes
import Foundation
import Observation
import XCTest
@testable import ALifeClient

/// Who you're talking to, and what opening a character's conversation
/// clears.
@MainActor
final class AppModelTests: XCTestCase {
    /// Writes down whose notifications it was asked to clear.
    @MainActor
    private final class Notifications: NotificationClearing {
        var cleared: [String] = []
        func clearNotifications(about sessionID: String) { cleared.append(sessionID) }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false

        func raise() { lock.withLock { raised = true } }
        var isRaised: Bool { lock.withLock { raised } }
    }

    private func notifies(_ read: () -> Void, when change: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking(read, onChange: { flag.raise() })
        change()
        return flag.isRaised
    }

    /// An `AppModel` on `server`, or on the sample characters.
    private func makeModel(_ server: ServerConnection? = nil) -> (AppModel, Notifications) {
        let notifications = Notifications()
        let model = AppModel(server: server ?? FakeServer.connection(), speechEngine: RecordingSpeechEngine(), notifications: notifications)
        return (model, notifications)
    }

    /// Leaves each of `ids` a missed call, as a character that finished a
    /// job while you were away does.
    private func leaveMissedCalls(from ids: [String], on narrator: Narrator) {
        narrator.listen(to: ids.map { id in
            let reply = Message(id: "\(id)-reply", kind: .agent, speaker: id, text: "All done.")
            return Narrator.Speaker(id: id, messages: [], finishedWhileAway: [reply])
        }, inEarshot: [])
    }

    func testNobodyIsPickedAtFirst() async {
        let (model, _) = makeModel()
        XCTAssertNil(model.selectedID)
    }

    func testSelectingClearsThatCharactersMissedCallAndNotificationsAndNobodyElses() async {
        let (model, notifications) = makeModel()
        leaveMissedCalls(from: ["builder", "gardener"], on: model.narrator)
        XCTAssertTrue(model.narrator.hasMissedCall("builder"))
        model.select("builder")
        XCTAssertEqual(model.selectedID, "builder")
        XCTAssertFalse(model.narrator.hasMissedCall("builder"))
        XCTAssertTrue(model.narrator.hasMissedCall("gardener"))
        XCTAssertEqual(notifications.cleared, ["builder"])
    }

    func testNilStaysNobody() async {
        let (model, notifications) = makeModel()
        model.select("builder")
        model.select(nil)
        XCTAssertNil(model.selectedID)
        XCTAssertEqual(notifications.cleared, ["builder"])
    }

    func testDecliningACallClearsItAndItsNotificationsWithoutPickingAnyone() async {
        let (model, notifications) = makeModel()
        leaveMissedCalls(from: ["builder", "gardener"], on: model.narrator)
        model.decline(callFrom: "builder")
        XCTAssertNil(model.selectedID)
        XCTAssertFalse(model.narrator.hasMissedCall("builder"))
        XCTAssertTrue(model.narrator.hasMissedCall("gardener"))
        XCTAssertEqual(notifications.cleared, ["builder"])
    }

    func testWaitsForACharacterThatTurnsUp() async {
        let server = FakeServer.connection(with: [SampleCharacters.idle])
        let (model, notifications) = makeModel(server)
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            FakeServer.show([SampleCharacters.idle, SampleCharacters.running], on: server)
        }
        let found = await model.select(waitingFor: "engineer", within: .seconds(5))
        XCTAssertTrue(found)
        XCTAssertEqual(model.selectedID, "engineer")
        XCTAssertEqual(notifications.cleared, ["engineer"])
    }

    func testGivesUpOnACharacterThatDoesntTurnUp() async {
        let (model, notifications) = makeModel()
        model.select("builder")
        let found = await model.select(waitingFor: "nobody", within: .milliseconds(300))
        XCTAssertFalse(found)
        XCTAssertEqual(model.selectedID, "builder")
        XCTAssertEqual(notifications.cleared, ["builder"])
    }

    func testSelectingAndWhatIsOpenDontTellEachOther() async {
        let (model, _) = makeModel()
        XCTAssertFalse(notifies({ _ = model.showsSettings; _ = model.showsLog }, when: { model.select("builder") }))
        XCTAssertFalse(notifies({ _ = model.selectedID }, when: { model.showsLog = true }))
        XCTAssertFalse(notifies({ _ = model.selectedID }, when: { model.select("builder") })) // the same again
        XCTAssertTrue(notifies({ _ = model.selectedID }, when: { model.select("gardener") }))
    }

    func testHelpersOpenOnlyForACharacterWithAny() async {
        let (model, _) = makeModel()
        XCTAssertFalse(model.showHelpers(of: SampleCharacters.idle.id, from: .list))
        XCTAssertNil(model.shownHelpers)
        XCTAssertFalse(model.showHelpers(of: "nobody", from: .conversation))
        XCTAssertNil(model.shownHelpers)
        XCTAssertTrue(model.showHelpers(of: SampleCharacters.withHelpers.id, from: .list))
        XCTAssertEqual(model.shownHelpers, ShownHelpers(sessionID: SampleCharacters.withHelpers.id, place: .list))
        // From the conversation, they open there instead.
        XCTAssertTrue(model.showHelpers(of: SampleCharacters.withHelpers.id, from: .conversation))
        XCTAssertEqual(model.shownHelpers?.place, .conversation)
    }

    // MARK: Earshot without a lot

    /// A live connection with Ada and Grace, idle and having said nothing
    /// yet, so neither has a missed call.
    private func quietServer() -> ServerConnection {
        FakeServer.connection(with: ["ada", "grace"].map { id in
            SampleCharacters.state(id: id, name: id.capitalized, [
                .conversationStarted(conversationID: "\(id)-1"),
                .statusChanged(.idle, stopReason: .endTurn),
            ])
        })
    }

    /// Has the character with `id` start a job and say `text`, and, if
    /// `finishing`, finish it.
    private func work(_ id: String, saying text: String, finishing: Bool = true, on server: ServerConnection) {
        var events: [SessionEvent] = [
            .statusChanged(.running, stopReason: nil),
            .message(Message(id: "\(id)-\(text)", kind: .agent, speaker: id, text: text)),
        ]
        if finishing { events.append(.statusChanged(.idle, stopReason: .endTurn)) }
        FakeServer.happen(events, to: server.session(id)!, at: Date())
    }

    /// Has the character with `id` finish the job it is on.
    private func finish(_ id: String, on server: ServerConnection) {
        FakeServer.happen([.statusChanged(.idle, stopReason: .endTurn)], to: server.session(id)!, at: Date())
    }

    private func wait(
        for description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: () -> Bool
    ) async {
        for _ in 0..<500 where !condition() {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "timed out waiting for \(description)", file: file, line: line)
    }

    func testEarshotIsTheOpenConversationOnlyWhileItIsReadAloud() async {
        let (model, _) = makeModel()
        XCTAssertEqual(model.inSight, [])
        XCTAssertEqual(model.earshot, [])
        model.select("builder")
        XCTAssertEqual(model.inSight, ["builder"])
        XCTAssertEqual(model.earshot, [])
        model.readsOpenConversationAloud = true
        XCTAssertEqual(model.earshot, ["builder"])
        model.select(nil)
        XCTAssertEqual(model.earshot, [])
    }

    func testTheVoicePartnerIsInEarshotWhateverIsOpen() async {
        let (model, _) = makeModel()
        model.select("builder")
        model.voicePartnerID = "gardener"
        XCTAssertEqual(model.earshot, ["gardener"])
        model.readsOpenConversationAloud = true
        XCTAssertEqual(model.earshot, ["gardener"])
        model.voicePartnerID = nil
        XCTAssertEqual(model.earshot, ["builder"])
    }

    func testTheVoicePartnerIsSaidWithoutReadingAloud() async {
        let server = quietServer()
        let engine = RecordingSpeechEngine()
        let model = AppModel(server: server, speechEngine: engine)
        model.select("grace")
        model.voicePartnerID = "ada"
        model.startNarrating()
        work("ada", saying: "Hello.", on: server)
        await wait(for: "the line") { engine.isSaying }
        XCTAssertEqual(engine.said.map(\.text), ["Hello."])
        XCTAssertTrue(model.narrator.calls.isEmpty)
        model.stopNarrating()
    }

    func testTheOpenConversationIsReadAndOthersCallYou() async {
        let server = quietServer()
        let engine = RecordingSpeechEngine()
        let model = AppModel(server: server, speechEngine: engine)
        model.select("ada")
        model.startNarrating()
        work("ada", saying: "Ada's done.", on: server)
        work("grace", saying: "Grace's done.", on: server)
        await wait(for: "Grace to call") { model.narrator.isCalling("grace") }
        XCTAssertFalse(model.narrator.hasSomethingToSay("ada"))
        XCTAssertTrue(engine.said.isEmpty)
        model.stopNarrating()
    }

    func testTheOpenConversationIsSaidWhileItIsReadAloud() async {
        let server = quietServer()
        let engine = RecordingSpeechEngine()
        let model = AppModel(server: server, speechEngine: engine)
        model.readsOpenConversationAloud = true
        model.select("ada")
        model.startNarrating()
        work("ada", saying: "Hello.", on: server)
        await wait(for: "the line") { engine.isSaying }
        XCTAssertEqual(engine.said.map(\.text), ["Hello."])
        XCTAssertEqual(engine.said.map(\.voice), [0])
        XCTAssertTrue(model.narrator.calls.isEmpty)
        model.stopNarrating()
    }

    func testPickingSomeoneElseCutsTheFirstOffAndItCallsOnceDone() async {
        let server = quietServer()
        let engine = RecordingSpeechEngine()
        let model = AppModel(server: server, speechEngine: engine)
        model.readsOpenConversationAloud = true
        model.select("ada")
        model.startNarrating()
        work("ada", saying: "Still at it.", finishing: false, on: server)
        await wait(for: "the line") { engine.isSaying }

        model.select("grace")
        await wait(for: "Ada to be cut off") { engine.stops == 1 }
        finish("ada", on: server)
        await wait(for: "Ada to call") { model.narrator.isCalling("ada") }
        XCTAssertEqual(model.narrator.calls.first?.lines, ["Still at it."])
        model.stopNarrating()
    }

    func testTurningReadingAloudOffStopsTheLineWithoutACall() async {
        let server = quietServer()
        let engine = RecordingSpeechEngine()
        let model = AppModel(server: server, speechEngine: engine)
        model.readsOpenConversationAloud = true
        model.select("ada")
        model.startNarrating()
        work("ada", saying: "Still at it.", finishing: false, on: server)
        await wait(for: "the line") { engine.isSaying }

        model.readsOpenConversationAloud = false
        await wait(for: "Ada to stop") { engine.stops == 1 }
        finish("ada", on: server)
        work("grace", saying: "Grace's done.", on: server)
        await wait(for: "Grace to call") { model.narrator.isCalling("grace") }
        XCTAssertFalse(model.narrator.isCalling("ada"))
        model.stopNarrating()
    }

    func testStoppingHushesTheNarratorAndStopsFeedingIt() async {
        let server = quietServer()
        let engine = RecordingSpeechEngine()
        let model = AppModel(server: server, speechEngine: engine)
        model.readsOpenConversationAloud = true
        model.select("ada")
        model.startNarrating()
        work("ada", saying: "Hello.", finishing: false, on: server)
        await wait(for: "the line") { engine.isSaying }

        model.stopNarrating()
        XCTAssertEqual(engine.stops, 1)
        work("grace", saying: "Grace's done.", on: server)
        for _ in 0..<100 { await Task.yield() }
        XCTAssertTrue(model.narrator.calls.isEmpty) // nobody told it

        // Starting again catches up with what was said meanwhile.
        model.startNarrating()
        XCTAssertTrue(model.narrator.isCalling("grace"))
        model.stopNarrating()
    }

    func testOpeningWaitingForYouOrHelpersDoesntTellWhoIsPicked() async {
        let (model, _) = makeModel()
        XCTAssertFalse(notifies({ _ = model.selectedID }, when: { model.showsWaitingForYou = true }))
        XCTAssertFalse(notifies({ _ = model.selectedID }, when: { _ = model.showHelpers(of: SampleCharacters.withHelpers.id, from: .list) }))
        XCTAssertFalse(notifies({ _ = model.showsWaitingForYou; _ = model.shownHelpers }, when: { model.select("builder") }))
        // Opening the same helpers again tells nobody.
        XCTAssertFalse(notifies({ _ = model.shownHelpers }, when: { _ = model.showHelpers(of: SampleCharacters.withHelpers.id, from: .list) }))
    }
}
