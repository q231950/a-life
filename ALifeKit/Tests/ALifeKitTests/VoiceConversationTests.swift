import ALifeFakes
import ALifeVoice
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ALifeClient

/// A conversation with the characters out loud, with a listener that
/// "hears" what the test says, an engine that writes down what it was asked
/// to say, and a clock that only moves when the test moves it.
@MainActor
final class VoiceConversationTests: XCTestCase {
    /// Writes down what the conversation did to the characters.
    @MainActor
    private final class Actions: CharacterActions {
        var sent: [(text: String, to: String)] = []
        var answers: [(approvalID: String, allow: Bool)] = []
        var interrupted: [String] = []
        var autoApprove: [(enabled: Bool, session: String)] = []

        func send(_ text: String, to session: AgentSession) async -> Bool {
            sent.append((text, session.id))
            return true
        }

        func respond(to approval: Approval, allow: Bool, in session: AgentSession) async {
            answers.append((approval.id, allow))
        }

        func interrupt(_ session: AgentSession) async {
            interrupted.append(session.id)
        }

        func setAutoApprove(_ enabled: Bool, for session: AgentSession) async {
            autoApprove.append((enabled, session.id))
        }
    }

    @MainActor
    private final class Flag {
        var isRaised = false
    }

    /// Everything a test works with.
    @MainActor
    private struct Talk {
        let server: ServerConnection
        let model: AppModel
        let engine: RecordingSpeechEngine
        let listener: ScriptedListener
        let clock: TestClock
        let actions: Actions
        let conversation: VoiceConversation
        let heardStore: InMemoryHeardRepliesStore

        /// What was said, in order.
        var said: [String] { engine.said.map(\.text) }
    }

    /// The voice the conversation's own words are said in.
    private let ownVoice = 9

    private func makeTalk(
        _ server: ServerConnection? = nil,
        hearsOverSpeech: Bool = false,
        actions: (any CharacterActions)? = nil
    ) -> Talk {
        let server = server ?? quietServer()
        let engine = RecordingSpeechEngine()
        let heardStore = InMemoryHeardRepliesStore()
        let model = AppModel(server: server, speechEngine: engine, heardStore: heardStore)
        model.startNarrating()
        let listener = ScriptedListener(hearsOverSpeech: hearsOverSpeech)
        let clock = TestClock()
        let recording = Actions()
        let conversation = VoiceConversation(
            server: server, model: model, listener: listener, clock: clock, actions: actions ?? recording,
            ownVoice: ownVoice, time: { _ in "15:01" }
        )
        return Talk(
            server: server, model: model, engine: engine, listener: listener, clock: clock, actions: recording,
            conversation: conversation, heardStore: heardStore
        )
    }

    private func stop(_ talk: Talk) {
        talk.conversation.end()
        talk.model.stopNarrating()
    }

    // MARK: Characters

    private func idle(_ id: String, _ name: String) -> SessionState {
        SampleCharacters.state(id: id, name: name, [
            .conversationStarted(conversationID: "\(id)-1"),
            .statusChanged(.idle, stopReason: .endTurn),
        ])
    }

    /// Ada and Grace, idle and having said nothing yet.
    private func quietServer() -> ServerConnection {
        FakeServer.connection(with: [idle("ada", "Ada"), idle("grace", "Grace")])
    }

    /// A character waiting for your answer to `tool` with `input`.
    private func asking(_ id: String, _ name: String, _ tool: String, _ input: String) -> SessionState {
        SampleCharacters.state(id: id, name: name, [
            .conversationStarted(conversationID: "\(id)-1"),
            .message(Message(id: "\(id)-m1", kind: .user, speaker: "You", text: "Get on with it.")),
            .statusChanged(.running, stopReason: nil),
            .approvalRequested(Approval(id: "\(id)-p1", toolName: tool, input: input)),
            .statusChanged(.idle, stopReason: .requiresAction),
        ])
    }

    private var lineNumber = 0

    /// Has the character with `id` start a job and say each of `lines`, and,
    /// if `finishing`, finish it.
    private func work(_ id: String, saying lines: [String], finishing: Bool = true, on server: ServerConnection) {
        var events: [SessionEvent] = [.statusChanged(.running, stopReason: nil)]
        for line in lines {
            lineNumber += 1
            events.append(.message(Message(id: "\(id)-said-\(lineNumber)", kind: .agent, speaker: id, text: line)))
        }
        if finishing { events.append(.statusChanged(.idle, stopReason: .endTurn)) }
        FakeServer.happen(events, to: server.session(id)!, at: Date())
    }

    private func happen(_ events: [SessionEvent], to id: String, on server: ServerConnection) {
        FakeServer.happen(events, to: server.session(id)!, at: Date())
    }

    // MARK: Time going by

    /// Lets whatever is waiting to happen on the main actor happen.
    private func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }

    private func wait(
        for description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: () -> Bool
    ) async {
        for _ in 0..<2000 where !condition() {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "timed out waiting for \(description)", file: file, line: line)
    }

    /// You say `text`, and stay quiet long enough for it to be over.
    private func say(_ text: String, to talk: Talk) async {
        talk.listener.hear(text)
        await settle()
        talk.clock.advance(by: .milliseconds(2500))
        await settle()
    }

    /// Lets everything being said, and waiting to be, be said to the end.
    private func hearOut(_ talk: Talk) async {
        for _ in 0..<20 {
            await settle()
            guard talk.engine.isSaying else { return }
            talk.engine.finishLine()
        }
    }

    /// Waits for `text` to be said, and returns the voice it was said in.
    @discardableResult
    private func waitToHear(_ text: String, in talk: Talk, file: StaticString = #filePath, line: UInt = #line) async -> Int? {
        await wait(for: "“\(text)”", file: file, line: line) { talk.said.contains(text) }
        return talk.engine.said.last(where: { $0.text == text })?.voice
    }

    // MARK: Starting and ending

    func testStartingWithACharacterListensToItAndPicksIt() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertEqual(talk.conversation.partnerID, "ada")
        XCTAssertEqual(talk.model.selectedID, "ada")
        XCTAssertEqual(talk.model.voicePartnerID, "ada")
        XCTAssertEqual(talk.model.earshot, ["ada"])
        XCTAssertTrue(talk.listener.isListening)
        XCTAssertEqual(talk.listener.names, ["Ada", "Grace"])
        await settle()
        XCTAssertTrue(talk.said.isEmpty)

        talk.conversation.end()
        XCTAssertEqual(talk.conversation.phase, .off)
        XCTAssertFalse(talk.listener.isListening)
        XCTAssertNil(talk.model.voicePartnerID)
        stop(talk)
    }

    func testARefusedMicrophoneSaysWhyAndDoesntStart() async {
        let talk = makeTalk()
        talk.listener.refusal = .notAllowed
        await talk.conversation.start(with: "ada")
        XCTAssertEqual(talk.conversation.phase, .off)
        XCTAssertEqual(talk.conversation.problem, SpeechListeningError.notAllowed.explanation)
        XCTAssertNil(talk.model.voicePartnerID)

        talk.conversation.dismissProblem()
        XCTAssertNil(talk.conversation.problem)
        stop(talk)
    }

    func testLosingTheMicrophoneEndsIt() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        talk.listener.loseTheMicrophone()
        await wait(for: "the end") { talk.conversation.phase == .off }
        XCTAssertNil(talk.model.voicePartnerID)
        stop(talk)
    }

    func testGoodbyeEndsIt() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Goodbye.", to: talk)
        let voice = await waitToHear("Talk to you later.", in: talk)
        XCTAssertEqual(voice, ownVoice)
        XCTAssertFalse(talk.listener.isListening)
        await hearOut(talk)
        await wait(for: "the end") { talk.conversation.phase == .off }
        XCTAssertTrue(talk.actions.sent.isEmpty)
        stop(talk)
    }

    // MARK: A turn

    func testATurnSendsWhatYouSaidAfterAMomentToTakeItBack() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Plant some roses by the pond.", to: talk)
        XCTAssertEqual(talk.conversation.phase, .holding("Plant some roses by the pond."))
        XCTAssertTrue(talk.actions.sent.isEmpty)

        talk.clock.advance(by: VoiceConversation.holdFor)
        await wait(for: "it to be sent") { !talk.actions.sent.isEmpty }
        XCTAssertEqual(talk.actions.sent.map(\.text), ["Plant some roses by the pond."])
        XCTAssertEqual(talk.actions.sent.map(\.to), ["ada"])
        await wait(for: "listening again") { talk.conversation.phase == .listening }
        XCTAssertTrue(talk.listener.isListening)
        stop(talk)
    }

    func testOverOrSendItSendsAtOnceAndIsLeftOff() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        talk.listener.hear("Plant some roses, over.")
        await wait(for: "it to be sent") { !talk.actions.sent.isEmpty }
        XCTAssertEqual(talk.actions.sent.map(\.text), ["Plant some roses"])

        // "Send it" while it is held sends it at once too.
        await say("Water the tulips.", to: talk)
        XCTAssertEqual(talk.conversation.phase, .holding("Water the tulips."))
        talk.listener.hear("Send it.")
        await wait(for: "the second") { talk.actions.sent.count == 2 }
        XCTAssertEqual(talk.actions.sent.last?.text, "Water the tulips.")
        stop(talk)
    }

    func testCancelTakesItBack() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Plant some roses.", to: talk)
        XCTAssertEqual(talk.conversation.phase, .holding("Plant some roses."))
        await say("Scratch that.", to: talk)
        XCTAssertEqual(talk.conversation.phase, .listening)
        talk.clock.advance(by: .seconds(5))
        await settle()
        XCTAssertTrue(talk.actions.sent.isEmpty)

        // And with the talk bar's Cancel.
        await say("Plant some tulips.", to: talk)
        talk.conversation.cancelHeld()
        talk.clock.advance(by: .seconds(5))
        await settle()
        XCTAssertTrue(talk.actions.sent.isEmpty)
        XCTAssertEqual(talk.conversation.phase, .listening)
        stop(talk)
    }

    func testMoreWordsWhileItIsHeldGoWithIt() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Plant some roses", to: talk)
        await say("by the pond.", to: talk)
        XCTAssertEqual(talk.conversation.phase, .holding("Plant some roses by the pond."))
        talk.clock.advance(by: VoiceConversation.holdFor)
        await wait(for: "it to be sent") { !talk.actions.sent.isEmpty }
        XCTAssertEqual(talk.actions.sent.map(\.text), ["Plant some roses by the pond."])
        stop(talk)
    }

    func testWordsStillBeingGuessedAtHoldItOpen() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        talk.listener.guess("Plant some")
        await settle()
        XCTAssertEqual(talk.conversation.heard.guess, "Plant some")
        talk.clock.advance(by: .milliseconds(1500))
        await settle()
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertEqual(talk.conversation.heard.text, "Plant some")

        talk.listener.hear("Plant some roses.")
        await settle()
        XCTAssertEqual(talk.conversation.heard.settled, "Plant some roses.")
        XCTAssertEqual(talk.conversation.heard.guess, "")
        talk.clock.advance(by: .milliseconds(1300))
        await wait(for: "it to be held") { talk.conversation.phase == .holding("Plant some roses.") }
        stop(talk)
    }

    func testAMessageThatDidntSendSaysWhyAndIsKeptToTryAgain() async {
        // Sent for real, to a connection with no server behind it.
        let talk = makeTalk(actions: SessionActions())
        await talk.conversation.start(with: "ada")
        await say("Plant some roses.", to: talk)
        talk.clock.advance(by: VoiceConversation.holdFor)
        await waitToHear("That didn't send: not connected to a server.", in: talk)
        XCTAssertEqual(talk.conversation.unsent, "Plant some roses.")
        XCTAssertEqual(talk.conversation.phase, .listening)

        await hearOut(talk)
        await say("Try again.", to: talk)
        await wait(for: "it to be said again") { talk.said.filter { $0.hasPrefix("That didn't send") }.count == 2 }
        stop(talk)
    }

    func testSessionActionsSendWhatYouSaidAsSpoken() async throws {
        StubServer.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        let server = ServerConnection(
            serverURLStore: InMemoryServerURLStore(URL(string: "https://stub.invalid")),
            urlSession: URLSession(configuration: configuration),
            logSeenStore: InMemoryLogSeenStore()
        )
        server.connect()
        for _ in 0..<500 where server.phase != .live {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(server.phase, .live)
        let gardener = try XCTUnwrap(server.session("gardener"))

        let sent = await SessionActions().send("Plant some roses.", to: gardener)
        XCTAssertTrue(sent)
        let post = try XCTUnwrap(StubServer.requests.last(where: { $0.method == "POST" && $0.url.path == "/v1/sessions/gardener/messages" }))
        let body = try JSONDecoder().decode(SendMessageRequest.self, from: XCTUnwrap(post.body))
        XCTAssertEqual(body.text, "Plant some roses.")
        XCTAssertEqual(body.via, .siri)
        server.disconnect()
    }

    // MARK: Replies

    func testAReplyIsSaidInTheCharactersVoiceAndListeningCarriesOn() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "grace")
        work("grace", saying: ["Planted."], on: talk.server)
        let voice = await waitToHear("Planted.", in: talk)
        XCTAssertEqual(voice, 1)
        XCTAssertTrue(talk.listener.isListening)
        XCTAssertEqual(talk.conversation.phase, .listening)
        // Someone else's isn't said: it calls you instead.
        work("ada", saying: ["Ada's done."], on: talk.server)
        await hearOut(talk)
        XCTAssertFalse(talk.said.contains("Ada's done."))
        stop(talk)
    }

    func testSayThatAgainRepeatsTheLastReplyOrWhatItLastSaid() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        work("ada", saying: ["Planted."], on: talk.server)
        await waitToHear("Planted.", in: talk)
        await hearOut(talk)

        await say("Say that again.", to: talk)
        await wait(for: "the reply again") { talk.said.filter { $0 == "Planted." }.count == 2 }
        await hearOut(talk)

        await say("Who's working?", to: talk)
        await waitToHear("Nobody's working.", in: talk)
        await hearOut(talk)
        await say("Say that again.", to: talk)
        await wait(for: "the answer again") { talk.said.filter { $0 == "Nobody's working." }.count == 2 }
        stop(talk)
    }

    // MARK: Barge-in

    func testSpeakingOverAReplyCutsItOffAndCountsTheRestAsHeard() async {
        let talk = makeTalk(hearsOverSpeech: true)
        await talk.conversation.start(with: "ada")
        work("ada", saying: ["First.", "Second."], on: talk.server)
        await waitToHear("First.", in: talk)

        talk.listener.guess("Stop")
        await wait(for: "it to stop") { talk.engine.stops == 1 }
        talk.listener.hear("Stop.")
        await settle()
        talk.clock.advance(by: .seconds(3))
        await hearOut(talk)
        XCTAssertEqual(talk.said, ["First."])
        XCTAssertFalse(talk.model.narrator.hasSomethingToSay("ada"))
        XCTAssertEqual(talk.heardStore.load()["ada"], "ada-said-\(lineNumber)")
        XCTAssertTrue(talk.model.narrator.calls.isEmpty)
        XCTAssertTrue(talk.actions.sent.isEmpty)
        stop(talk)
    }

    func testOnTheSpeakerOnlyStopIsHeardOverAReply() async {
        let talk = makeTalk(hearsOverSpeech: false)
        await talk.conversation.start(with: "ada")
        work("ada", saying: ["A long reply."], on: talk.server)
        await waitToHear("A long reply.", in: talk)

        await say("Plant some roses.", to: talk)
        talk.clock.advance(by: .seconds(2))
        await settle()
        XCTAssertEqual(talk.engine.stops, 0)
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertTrue(talk.actions.sent.isEmpty)

        await say("Stop!", to: talk)
        await wait(for: "it to stop") { talk.engine.stops == 1 }
        stop(talk)
    }

    // MARK: Requests

    func testARequestIsAskedInTheCharactersVoiceAndYesAllowsIt() async {
        let talk = makeTalk(FakeServer.connection(with: [asking("ada", "Ada", "Bash", "swift test"), idle("grace", "Grace")]))
        await talk.conversation.start(with: "ada")
        let voice = await waitToHear("I'd like to run Bash: swift test. Shall I?", in: talk)
        XCTAssertEqual(voice, 0)
        XCTAssertEqual(talk.conversation.phase, .asking(.approval(sessionID: "ada", approvalID: "ada-p1")))
        await hearOut(talk)

        await say("Yes.", to: talk)
        await wait(for: "the answer") { !talk.actions.answers.isEmpty }
        XCTAssertEqual(talk.actions.answers.map(\.approvalID), ["ada-p1"])
        XCTAssertEqual(talk.actions.answers.map(\.allow), [true])
        await waitToHear("Allowed.", in: talk)
        XCTAssertEqual(talk.conversation.phase, .listening)
        // Asked once only.
        await hearOut(talk)
        XCTAssertEqual(talk.said.filter { $0.hasPrefix("I'd like to") }.count, 1)
        stop(talk)
    }

    func testNoDeniesARequest() async {
        let talk = makeTalk(FakeServer.connection(with: [asking("ada", "Ada", "Bash", "swift test")]))
        await talk.conversation.start(with: "ada")
        await waitToHear("I'd like to run Bash: swift test. Shall I?", in: talk)
        await hearOut(talk)
        await say("No.", to: talk)
        await waitToHear("Denied.", in: talk)
        XCTAssertEqual(talk.actions.answers.map(\.allow), [false])
        stop(talk)
    }

    func testAnythingButYesOrNoIsAskedAgainTwiceThenLeftOnTheScreen() async {
        let talk = makeTalk(FakeServer.connection(with: [asking("ada", "Ada", "Bash", "swift test")]))
        await talk.conversation.start(with: "ada")
        await waitToHear("I'd like to run Bash: swift test. Shall I?", in: talk)
        await hearOut(talk)

        await say("Maybe.", to: talk)
        await waitToHear("Sorry, yes or no?", in: talk)
        await hearOut(talk)
        await say("Perhaps.", to: talk)
        await wait(for: "the second time") { talk.said.filter { $0 == "Sorry, yes or no?" }.count == 2 }
        await hearOut(talk)
        await say("I'm not sure.", to: talk)
        await waitToHear("I'll leave it waiting on the screen.", in: talk)
        await hearOut(talk)
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertTrue(talk.actions.answers.isEmpty)
        XCTAssertTrue(talk.actions.sent.isEmpty)
        XCTAssertEqual(talk.said.filter { $0.hasPrefix("I'd like to") }.count, 1)
        stop(talk)
    }

    func testReadItAllSaysTheWholeRequestAndAsksAgain() async {
        let input = "swift test --package-path ALifeKit\nswift test --package-path a-life-server"
        let talk = makeTalk(FakeServer.connection(with: [asking("ada", "Ada", "Bash", input)]))
        await talk.conversation.start(with: "ada")
        await waitToHear("I'd like to run Bash: swift test --package-path ALifeKit. Shall I?", in: talk)
        await hearOut(talk)
        await say("Read it all.", to: talk)
        let voice = await waitToHear("swift test --package-path ALifeKit. swift test --package-path a-life-server", in: talk)
        XCTAssertEqual(voice, 0)
        await hearOut(talk)
        XCTAssertEqual(talk.said.last, "Shall I?")
        XCTAssertEqual(talk.conversation.phase, .asking(.approval(sessionID: "ada", approvalID: "ada-p1")))
        stop(talk)
    }

    func testARequestAnsweredElsewhereIsntAskedAnyMore() async {
        let talk = makeTalk(FakeServer.connection(with: [asking("ada", "Ada", "Bash", "swift test")]))
        await talk.conversation.start(with: "ada")
        await waitToHear("I'd like to run Bash: swift test. Shall I?", in: talk)
        happen([.approvalResolved(approvalID: "ada-p1", outcome: .allowed)], to: "ada", on: talk.server)
        await wait(for: "the question to go") { talk.conversation.phase == .listening }
        stop(talk)
    }

    // MARK: Stopping and auto approve

    func testStoppingACharacterAsksFirst() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Stop Grace.", to: talk)
        await waitToHear("Stop Grace? It will drop whatever it is doing.", in: talk)
        XCTAssertEqual(talk.conversation.phase, .asking(.stop(sessionID: "grace")))
        XCTAssertTrue(talk.actions.interrupted.isEmpty)
        await hearOut(talk)
        await say("Yes.", to: talk)
        await waitToHear("Stopped Grace.", in: talk)
        XCTAssertEqual(talk.actions.interrupted, ["grace"])
        await hearOut(talk)

        // "Stop working" is the one you're talking to; anything else after
        // "stop" is a message.
        await say("Stop working.", to: talk)
        await waitToHear("Stop Ada? It will drop whatever it is doing.", in: talk)
        await hearOut(talk)
        await say("No.", to: talk)
        await waitToHear("All right, Ada carries on.", in: talk)
        await hearOut(talk)
        await say("Stop the tests from failing.", to: talk)
        XCTAssertEqual(talk.conversation.phase, .holding("Stop the tests from failing."))
        XCTAssertEqual(talk.actions.interrupted, ["grace"])
        stop(talk)
    }

    func testAutoApproveIsTurnedOnByVoiceAfterAsking() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Approve everything.", to: talk)
        await waitToHear("Approve everything Ada asks from now on, without asking you?", in: talk)
        await hearOut(talk)
        await say("Yes.", to: talk)
        await waitToHear("Ada's requests are approved from now on.", in: talk)
        XCTAssertEqual(talk.actions.autoApprove.map(\.enabled), [true])
        XCTAssertEqual(talk.actions.autoApprove.map(\.session), ["ada"])
        await hearOut(talk)
        await say("Ask me first.", to: talk)
        await waitToHear("Ada asks you first already.", in: talk)
        stop(talk)
    }

    // MARK: Who to talk to

    func testWithNobodyPickedItAsksWhoAndCloseNamesAreAskedBetween() async {
        let talk = makeTalk(FakeServer.connection(with: [
            idle("builder", "Builder"), idle("engineer", "Engineer"), idle("engineer-ii", "Engineer II"),
        ]))
        await talk.conversation.start()
        await waitToHear("Who would you like to talk to?", in: talk)
        XCTAssertEqual(talk.conversation.phase, .choosing)
        XCTAssertNil(talk.conversation.partnerID)
        await hearOut(talk)

        await say("Pancakes.", to: talk)
        await waitToHear("I don't know anyone called that. Who's here: Builder, Engineer and Engineer II.", in: talk)
        await hearOut(talk)
        await say("Engin", to: talk)
        await waitToHear("Engineer or Engineer II?", in: talk)
        await hearOut(talk)
        await say("Engineer II.", to: talk)
        await waitToHear("Here's Engineer II.", in: talk)
        XCTAssertEqual(talk.conversation.partnerID, "engineer-ii")
        XCTAssertEqual(talk.model.selectedID, "engineer-ii")
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertTrue(talk.actions.sent.isEmpty)
        stop(talk)
    }

    func testTalkToMovesOverAndSaysSoOfTheOneYoureTalkingToAlready() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("Talk to Ada.", to: talk)
        await waitToHear("You're talking to Ada already.", in: talk)
        await hearOut(talk)
        await say("Switch to Grace.", to: talk)
        await waitToHear("Here's Grace.", in: talk)
        XCTAssertEqual(talk.conversation.partnerID, "grace")
        XCTAssertEqual(talk.model.voicePartnerID, "grace")
        XCTAssertEqual(talk.model.selectedID, "grace")
        stop(talk)
    }

    func testWhoIsWaitingReadsTheListAndANameMovesThere() async {
        let talk = makeTalk(FakeServer.connection(with: [
            idle("ada", "Ada"),
            asking("builder", "Builder", "Write", "buildings/barn.md"),
            asking("engineer", "Engineer", "Bash", "swift test"),
        ]))
        await talk.conversation.start(with: "ada")
        await settle()
        // Those waiting already aren't announced: you can ask.
        XCTAssertTrue(talk.said.isEmpty)

        await say("Who's waiting?", to: talk)
        await waitToHear("Builder wants to write barn.md. Engineer wants to run Bash. Talk to which?", in: talk)
        XCTAssertEqual(talk.conversation.phase, .choosing)
        await hearOut(talk)
        await say("The Engineer.", to: talk)
        await waitToHear("Here's Engineer.", in: talk)
        XCTAssertEqual(talk.conversation.partnerID, "engineer")
        await hearOut(talk)
        // Its request is asked there, in its voice.
        let voice = await waitToHear("I'd like to run Bash: swift test. Shall I?", in: talk)
        XCTAssertEqual(voice, 2)
        stop(talk)
    }

    func testOneWaitingIsOfferedWithAYesOrNo() async {
        let talk = makeTalk(FakeServer.connection(with: [idle("ada", "Ada"), asking("builder", "Builder", "Write", "buildings/barn.md")]))
        await talk.conversation.start(with: "ada")
        await say("Who's waiting?", to: talk)
        await waitToHear("Builder wants to write barn.md. Talk to it?", in: talk)
        await hearOut(talk)
        await say("Yes.", to: talk)
        await waitToHear("Here's Builder.", in: talk)
        XCTAssertEqual(talk.conversation.partnerID, "builder")
        stop(talk)
    }

    func testAnotherCharacterStartingToWaitIsOfferedAtAPause() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        happen([
            .statusChanged(.running, stopReason: nil),
            .approvalRequested(Approval(id: "grace-p1", toolName: "Bash", input: "ls")),
            .statusChanged(.idle, stopReason: .requiresAction),
        ], to: "grace", on: talk.server)
        await waitToHear("Grace is waiting for you. Talk to it?", in: talk)
        await hearOut(talk)
        await say("No.", to: talk)
        await waitToHear("All right.", in: talk)
        XCTAssertEqual(talk.conversation.partnerID, "ada")
        stop(talk)
    }

    func testMovingToAnotherCharacterKeepsWhatTheFirstWasSayingForACall() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        work("ada", saying: ["Still at it."], finishing: false, on: talk.server)
        await waitToHear("Still at it.", in: talk)

        // Talk, pressed in Grace's conversation: only one runs at once.
        await talk.conversation.start(with: "grace")
        await waitToHear("Here's Grace.", in: talk)
        XCTAssertEqual(talk.engine.stops, 1)
        XCTAssertEqual(talk.conversation.partnerID, "grace")
        await hearOut(talk)

        // Once Ada is done, it calls, and that is asked at the next pause.
        happen([.statusChanged(.idle, stopReason: .endTurn)], to: "ada", on: talk.server)
        await waitToHear("Ada has finished and has something to tell you. Take it?", in: talk)
        XCTAssertEqual(talk.model.narrator.calls.first?.lines, ["Still at it."])
        await hearOut(talk)
        await say("Yes.", to: talk)
        await wait(for: "the call") { talk.said.filter { $0 == "Still at it." }.count == 2 }
        XCTAssertEqual(talk.engine.said.last?.voice, 0)
        stop(talk)
    }

    // MARK: Calls

    func testACallIsAnnouncedOnlyAtAPauseAndNoDeclinesIt() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        work("ada", saying: ["A long reply."], finishing: false, on: talk.server)
        await waitToHear("A long reply.", in: talk)
        work("grace", saying: ["Grace's done."], on: talk.server)
        await wait(for: "Grace to call") { talk.model.narrator.isCalling("grace") }
        await settle()
        XCTAssertEqual(talk.said, ["A long reply."])

        talk.engine.finishLine()
        await waitToHear("Grace has finished and has something to tell you. Take it?", in: talk)
        await hearOut(talk)
        await say("No.", to: talk)
        await wait(for: "the call to go") { talk.model.narrator.calls.isEmpty }
        XCTAssertEqual(talk.model.selectedID, "ada")
        XCTAssertFalse(talk.said.contains("Grace's done."))
        stop(talk)
    }

    func testAMissedCallIsAskedAboutBeforeTalking() async {
        let grace = SampleCharacters.state(id: "grace", name: "Grace", [
            .conversationStarted(conversationID: "grace-1"),
            .message(Message(id: "grace-m1", kind: .user, speaker: "You", text: "Weed the beds.")),
            .statusChanged(.running, stopReason: nil),
            .message(Message(id: "grace-m2", kind: .agent, speaker: "Grace", text: "All done.")),
            .statusChanged(.idle, stopReason: .endTurn),
        ])
        let talk = makeTalk(FakeServer.connection(with: [idle("ada", "Ada"), grace]))
        XCTAssertTrue(talk.model.narrator.hasMissedCall("grace"))
        await talk.conversation.start(with: "grace")
        await waitToHear("You have a missed call from Grace. Hear it?", in: talk)
        // Not picked yet, since picking it clears the call.
        XCTAssertNil(talk.model.selectedID)
        await hearOut(talk)

        await say("Yes.", to: talk)
        let voice = await waitToHear("All done.", in: talk)
        XCTAssertEqual(voice, 1)
        XCTAssertEqual(talk.model.selectedID, "grace")
        stop(talk)
    }

    func testWhatDidIMissTakesEveryCall() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        await say("What did I miss?", to: talk)
        await waitToHear("Nothing. You're all caught up.", in: talk)
        await hearOut(talk)

        work("grace", saying: ["The beds are weeded."], on: talk.server)
        await waitToHear("Grace has finished and has something to tell you. Take it?", in: talk)
        await hearOut(talk)
        await say("What did I miss?", to: talk)
        await waitToHear("One call, from Grace.", in: talk)
        await hearOut(talk)
        XCTAssertTrue(talk.said.contains("The beds are weeded."))
        XCTAssertTrue(talk.model.narrator.calls.isEmpty)
        stop(talk)
    }

    // MARK: Asking after the characters

    func testWhatAreYouDoingAndHelpersAreAnsweredWithoutBotheringTheCharacter() async {
        let talk = makeTalk(FakeServer.connection())
        await talk.conversation.start(with: "scout")
        await say("What are you doing?", to: talk)
        let voice = await waitToHear("Working: running Agent, with two helpers out.", in: talk)
        XCTAssertEqual(voice, 4)
        await hearOut(talk)
        await say("What are your helpers doing?", to: talk)
        await waitToHear("Two helpers out: Search the flower beds and Check the hedges. One is back: Measure the north corner.", in: talk)
        await hearOut(talk)
        await say("Who's working?", to: talk)
        await waitToHear(
            "Builder is waiting for you. Conservationist is paused until 15:01. Engineer is working, using Bash. "
                + "Scout is working, using Agent, with two helpers out.",
            in: talk
        )
        XCTAssertTrue(talk.actions.sent.isEmpty)
        stop(talk)
    }

    // MARK: The usage limit, ticks and the end

    func testRunningIntoTheUsageLimitIsSaidOnceAtAPause() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        happen([.statusChanged(.running, stopReason: nil)], to: "ada", on: talk.server)
        happen([.statusChanged(.idle, stopReason: .usageLimit, resumesAt: SampleCharacters.resumesAt)], to: "ada", on: talk.server)
        let voice = await waitToHear("Ada has run into the usage limit and carries on at 15:01.", in: talk)
        XCTAssertEqual(voice, ownVoice)
        await hearOut(talk)

        // Something else happening doesn't say it again.
        work("grace", saying: ["Grace's done."], on: talk.server)
        await waitToHear("Grace has finished and has something to tell you. Take it?", in: talk)
        await hearOut(talk)
        XCTAssertEqual(talk.said.filter { $0.contains("usage limit") }.count, 1)
        stop(talk)
    }

    func testItTicksWhileTheCharacterWorks() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        happen([.statusChanged(.running, stopReason: nil)], to: "ada", on: talk.server)
        await settle()
        talk.clock.advance(by: VoiceConversation.tickEvery)
        await wait(for: "a tick") { talk.conversation.ticks == 1 }
        talk.clock.advance(by: VoiceConversation.tickEvery)
        await wait(for: "another") { talk.conversation.ticks == 2 }

        happen([.statusChanged(.idle, stopReason: .endTurn)], to: "ada", on: talk.server)
        await settle()
        talk.clock.advance(by: VoiceConversation.tickEvery)
        await settle()
        XCTAssertEqual(talk.conversation.ticks, 2)
        stop(talk)
    }

    func testItEndsAfterTwoQuietMinutes() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        talk.clock.advance(by: .seconds(119))
        await settle()
        XCTAssertEqual(talk.conversation.phase, .listening)
        talk.clock.advance(by: .seconds(2))
        await waitToHear("Talk to you later.", in: talk)
        await hearOut(talk)
        await wait(for: "the end") { talk.conversation.phase == .off }
        XCTAssertFalse(talk.listener.isListening)
        stop(talk)
    }

    func testItDoesntEndWhileTheCharacterWorksButAPausedOneDoesntCount() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        happen([.statusChanged(.running, stopReason: nil)], to: "ada", on: talk.server)
        await settle()
        talk.clock.advance(by: .seconds(150))
        await settle()
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertFalse(talk.said.contains("Talk to you later."))

        // Paused by the usage limit, it isn't working: two minutes on, it ends.
        happen([.statusChanged(.idle, stopReason: .usageLimit, resumesAt: SampleCharacters.resumesAt)], to: "ada", on: talk.server)
        await waitToHear("Ada has run into the usage limit and carries on at 15:01.", in: talk)
        await hearOut(talk)
        talk.clock.advance(by: .seconds(119))
        await settle()
        XCTAssertEqual(talk.conversation.phase, .listening)
        talk.clock.advance(by: .seconds(2))
        await waitToHear("Talk to you later.", in: talk)
        stop(talk)
    }

    func testSpeakingKeepsItGoing() async {
        let talk = makeTalk()
        await talk.conversation.start(with: "ada")
        talk.clock.advance(by: .seconds(100))
        await settle()
        await say("Who's working?", to: talk)
        await hearOut(talk)
        talk.clock.advance(by: .seconds(100))
        await settle()
        XCTAssertEqual(talk.conversation.phase, .listening)
        XCTAssertFalse(talk.said.contains("Talk to you later."))
        stop(talk)
    }

    // MARK: The test clock

    func testTheTestClockOnlyMovesWhenMoved() async throws {
        let clock = TestClock()
        let woke = Flag()
        let sleeper = Task {
            try await clock.sleep(until: .seconds(2))
            woke.isRaised = true
        }
        await settle()
        XCTAssertEqual(clock.sleeping, 1)
        clock.advance(by: .seconds(1))
        await settle()
        XCTAssertFalse(woke.isRaised)
        clock.advance(by: .seconds(1))
        try await sleeper.value
        XCTAssertTrue(woke.isRaised)
        XCTAssertEqual(clock.now, .seconds(2))

        // A time gone by already is no wait at all.
        try await clock.sleep(until: .seconds(1))

        let cancelled = Task { try await clock.sleep(until: .seconds(10)) }
        await settle()
        cancelled.cancel()
        do {
            try await cancelled.value
            XCTFail("it should have been cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(clock.sleeping, 0)
    }
}
