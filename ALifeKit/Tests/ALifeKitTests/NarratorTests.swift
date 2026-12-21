import ALifeFakes
import XCTest
@testable import ALifeClient

/// Which of the characters' lines are said out loud, when, and in which
/// voice, with an engine that only writes down what it was asked to say.
@MainActor
final class NarratorTests: XCTestCase {
    /// Says nothing: writes each line down, and finishes it when told to,
    /// or when stopped.
    private typealias Notebook = RecordingSpeechEngine

    private func wait(
        for description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: () -> Bool
    ) async {
        for _ in 0..<200 where !condition() {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "timed out waiting for \(description)", file: file, line: line)
    }

    private func agent(_ id: String, _ text: String) -> Message {
        Message(id: id, kind: .agent, speaker: "Gardener", text: text)
    }

    // MARK: Earshot

    func testYouHearACharacterAFewTilesAway() async {
        XCTAssertTrue(Earshot.contains(listener: (x: 0, z: 0), speaker: (x: 0, z: 0)))
        XCTAssertTrue(Earshot.contains(listener: (x: 0, z: 0), speaker: (x: 2, z: 2))) // about 2.8 tiles
        XCTAssertTrue(Earshot.contains(listener: (x: 10, z: 10), speaker: (x: 10, z: 7)))
        XCTAssertFalse(Earshot.contains(listener: (x: 0, z: 0), speaker: (x: 3, z: 1)))
        XCTAssertFalse(Earshot.contains(listener: (x: -5, z: 4), speaker: (x: 5, z: 4)))
    }

    // MARK: What is said

    func testOnlyWhatTheCharacterSaysIsSpoken() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let messages = [
            Message(id: "1", kind: .user, speaker: "You", text: "How are the roses?"),
            Message(id: "2", kind: .error, speaker: "Gardener", text: "Claude Code stopped."),
            agent("3", "They're **blooming**. See [the bed](garden/roses.md)."),
        ]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: messages)], inEarshot: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), ["They're blooming. See the bed."])
    }

    func testALineSaidOutOfEarshotIsntSaidWhenYouWalkOver() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Far away.")], isWorking: true)], inEarshot: [])
        // Walking over afterwards doesn't say it there and then.
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Far away.")], isWorking: true)], inEarshot: ["gardener"])
        narrator.listen(
            to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Far away."), agent("2", "Close by.")], isWorking: true)],
            inEarshot: ["gardener"]
        )
        await wait(for: "the line") { notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), ["Close by."])
    }

    func testEachLineIsSaidOnceInItsCharactersVoiceOneAtATime() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses.")])
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")])
        narrator.listen(to: [gardener, builder], inEarshot: ["gardener", "builder"])
        narrator.listen(to: [gardener, builder], inEarshot: ["gardener", "builder"]) // nothing new
        await wait(for: "the first line") { notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."]) // the Builder waits its turn

        notebook.finishLine()
        await wait(for: "the second line") { notebook.said.count == 2 && notebook.isSaying }
        notebook.finishLine()
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses.", "Bricks."])
        XCTAssertEqual(notebook.said.map(\.voice), [0, 1])
    }

    func testWalkingAwayCutsTheCharacterOff() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses."), agent("g2", "And tulips.")])
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")])
        narrator.listen(to: [gardener, builder], inEarshot: ["gardener", "builder"])
        await wait(for: "the first line") { notebook.isSaying }

        // Still beside the Builder, but not the Gardener any more.
        narrator.listenerMoved(inEarshot: ["builder"])
        XCTAssertEqual(notebook.stops, 1)
        await wait(for: "the Builder") { notebook.said.count == 2 && notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses.", "Bricks."])

        // Staying near the one talking doesn't stop it.
        narrator.listenerMoved(inEarshot: ["builder"])
        XCTAssertEqual(notebook.stops, 1)
        notebook.finishLine()
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertTrue(narrator.waiting.isEmpty)
    }

    // MARK: Calls

    func testLinesYouMissedTurnIntoACallWhenTheJobEnds() async {
        let narrator = Narrator(engine: Notebook())
        let said = [agent("1", "Planting."), agent("2", "**Done**.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: Array(said.prefix(1)), isWorking: true)], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty) // still on the job
        XCTAssertTrue(narrator.hasSomethingToSay("gardener"))

        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: said, isWorking: false)], inEarshot: [])
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["gardener"])
        XCTAssertEqual(narrator.calls.first?.lines, ["Planting.", "Done."])
        XCTAssertTrue(narrator.isCalling("gardener"))
        XCTAssertTrue(narrator.hasSomethingToSay("gardener"))
    }

    func testLinesYouWalkAwayFromAreKeptForTheCall() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses."), agent("g2", "And tulips.")], isWorking: true)
        narrator.listen(to: [gardener], inEarshot: ["gardener"])
        await wait(for: "the first line") { notebook.isSaying }

        narrator.listenerMoved(inEarshot: [])
        let done = Narrator.Speaker(id: "gardener", messages: gardener.messages, isWorking: false)
        narrator.listen(to: [done], inEarshot: [])
        XCTAssertEqual(narrator.calls.first?.lines, ["Roses.", "And tulips."])
    }

    func testNoCallForLinesYouHeard() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let working = Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses.")], isWorking: true)
        narrator.listen(to: [working], inEarshot: ["gardener"])
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: working.messages)], inEarshot: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertTrue(narrator.hasSomethingToSay("gardener")) // still saying it

        notebook.finishLine()
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
    }

    func testEachCallIsWrittenDownInTheLog() async {
        let log = EventLog(seenStore: InMemoryLogSeenStore())
        let narrator = Narrator(engine: Notebook(), log: log)
        let working = Narrator.Speaker(id: "gardener", name: "Gardener", messages: [agent("1", "Planting.")], isWorking: true)
        narrator.listen(to: [working], inEarshot: [])
        XCTAssertTrue(log.entries.isEmpty) // no call yet

        let done = Narrator.Speaker(id: "gardener", name: "Gardener", messages: [agent("1", "Planting."), agent("2", "**Done**.")])
        narrator.listen(to: [done], inEarshot: [])
        XCTAssertEqual(log.entries.map(\.kind), [.call])
        XCTAssertEqual(log.entries.first?.name, "Gardener")
        XCTAssertEqual(log.entries.first?.text, "Called you: Planting. Done.")
        XCTAssertEqual(log.entries.first?.isWhileAway, false)

        // Hanging up loses nothing from the log.
        narrator.hangUp(on: "gardener")
        XCTAssertEqual(log.entries.count, 1)
    }

    func testTakingACallSaysWhatYouMissedWhereverYouAre() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")])
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses."), agent("g2", "Tulips.")])
        narrator.listen(to: [builder, gardener], inEarshot: [])

        narrator.take(callFrom: "gardener")
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["builder"])
        await wait(for: "the first line") { notebook.isSaying }
        narrator.listenerMoved(inEarshot: []) // far away, and it carries on
        XCTAssertEqual(notebook.stops, 0)
        XCTAssertTrue(narrator.hasSomethingToSay("gardener"))

        notebook.finishLine()
        await wait(for: "the second line") { notebook.said.count == 2 && notebook.isSaying }
        notebook.finishLine()
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses.", "Tulips."])
        XCTAssertEqual(notebook.said.map(\.voice), [1, 1])
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
        XCTAssertTrue(narrator.hasSomethingToSay("builder")) // still ringing
    }

    func testHangingUpLetsTheCallGoUnsaid() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses.")])], inEarshot: [])
        narrator.hangUp(on: "gardener")
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
        await Task.yield()
        XCTAssertTrue(notebook.said.isEmpty)

        // Lines kept while it's still at work go too.
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("2", "Tulips.")], isWorking: true)], inEarshot: [])
        narrator.hangUp(on: "gardener")
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("2", "Tulips.")])], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty)
    }

    func testHangingUpStopsACallYouTook() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses."), agent("2", "Tulips.")])], inEarshot: [])
        narrator.take(callFrom: "gardener")
        await wait(for: "the first line") { notebook.isSaying }
        narrator.hangUp(on: "gardener")
        XCTAssertEqual(notebook.stops, 1)
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."])
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
    }

    func testACallYouTookIsInProgressUntilItsHeardOut() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses."), agent("2", "Tulips.")])], inEarshot: [])
        XCTAssertNil(narrator.callInProgress) // ringing isn't a call yet

        narrator.take(callFrom: "gardener")
        XCTAssertEqual(narrator.callInProgress, "gardener")
        await wait(for: "the first line") { notebook.isSaying }
        XCTAssertEqual(narrator.callInProgress, "gardener")
        notebook.finishLine()
        await wait(for: "the second line") { notebook.said.count == 2 && notebook.isSaying }
        XCTAssertEqual(narrator.callInProgress, "gardener")
        notebook.finishLine()
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertNil(narrator.callInProgress)
    }

    func testEndingACallStopsItAtOnceAndLetsTheCharacterGo() async {
        let store = InMemoryHeardRepliesStore()
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook, heardStore: store)
        let done = [agent("1", "Roses."), agent("2", "Tulips.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: done)], inEarshot: [])
        narrator.take(callFrom: "gardener")
        await wait(for: "the first line") { notebook.isSaying }

        narrator.endCall(with: "gardener")
        XCTAssertEqual(notebook.stops, 1)
        XCTAssertNil(narrator.callInProgress) // gone from the panel straight away
        XCTAssertFalse(narrator.hasSomethingToSay("gardener")) // free to leave its desk
        narrator.endCall(with: "gardener") // twice does no harm
        XCTAssertEqual(notebook.stops, 1)
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."])

        // It isn't a missed call later, nor on the next launch.
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: done)], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty)
        let nextLaunch = Narrator(engine: Notebook(), heardStore: store)
        nextLaunch.listen(to: [Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: done)], inEarshot: [])
        XCTAssertTrue(nextLaunch.calls.isEmpty)
    }

    func testEndingACallKeepsWhatYouMissOfTheNextJob() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let first = [agent("1", "Roses.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: first)], inEarshot: [])
        narrator.take(callFrom: "gardener")
        await wait(for: "the line") { notebook.isSaying }
        let next = first + [agent("2", "Now the tulips.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: next, isWorking: true)], inEarshot: [])

        narrator.endCall(with: "gardener")
        XCTAssertTrue(narrator.hasSomethingToSay("gardener")) // the tulips, kept
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: next)], inEarshot: [])
        XCTAssertEqual(narrator.calls.first?.lines, ["Now the tulips."])
        XCTAssertTrue(narrator.isCalling("gardener"))
    }

    func testEndingACallLeavesTheOthers() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")])
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses.")])
        narrator.listen(to: [builder, gardener], inEarshot: [])
        narrator.take(callFrom: "gardener")
        narrator.take(callFrom: "builder")
        await wait(for: "the first call") { notebook.isSaying }

        narrator.endCall(with: "gardener")
        await wait(for: "the next call") { notebook.said.count == 2 && notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses.", "Bricks."])
        XCTAssertEqual(narrator.callInProgress, "builder")
    }

    func testSeveralCallsQueueOneForEachCharacter() async {
        let narrator = Narrator(engine: Notebook())
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")], isWorking: true)
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses.")])
        narrator.listen(to: [builder, gardener], inEarshot: [])
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["gardener"])

        let builderDone = Narrator.Speaker(id: "builder", messages: builder.messages)
        narrator.listen(to: [builderDone, gardener], inEarshot: [])
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["gardener", "builder"])

        // Another job done before you answered adds to the same call.
        let gardenerAgain = Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses."), agent("g2", "Tulips.")])
        narrator.listen(to: [builderDone, gardenerAgain], inEarshot: [])
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["gardener", "builder"])
        XCTAssertEqual(narrator.calls.first?.lines, ["Roses.", "Tulips."])
    }

    // MARK: Missed calls

    func testAJobFinishedWhileYouWereAwayIsAMissedCallThatDoesntRing() async {
        let notebook = Notebook()
        let log = EventLog(seenStore: InMemoryLogSeenStore())
        let narrator = Narrator(engine: notebook, log: log)
        let away = [agent("1", "Planted the roses."), agent("2", "**Done**.")]
        let gardener = Narrator.Speaker(id: "gardener", name: "Gardener", messages: [], finishedWhileAway: away)
        narrator.listen(to: [gardener], inEarshot: ["gardener"])
        narrator.listen(to: [gardener], inEarshot: ["gardener"]) // one call, not one each time

        XCTAssertEqual(narrator.calls.map(\.speakerID), ["gardener"])
        XCTAssertEqual(narrator.calls.first?.isMissed, true)
        XCTAssertEqual(narrator.calls.first?.lines, ["Planted the roses.", "Done."])
        XCTAssertEqual(narrator.missedCalls.map(\.speakerID), ["gardener"])
        XCTAssertTrue(narrator.incomingCalls.isEmpty)
        XCTAssertTrue(narrator.hasMissedCall("gardener"))
        XCTAssertFalse(narrator.isCalling("gardener")) // it doesn't ring
        await Task.yield()
        XCTAssertTrue(notebook.said.isEmpty)

        XCTAssertEqual(log.entries.map(\.kind), [.missedCall])
        XCTAssertEqual(log.entries.first?.text, "Missed call: Planted the roses. Done.")
        XCTAssertEqual(log.entries.first?.isWhileAway, true)
    }

    func testOneMissedCallForEachCharacterThatFinished() async {
        let narrator = Narrator(engine: Notebook())
        let builder = Narrator.Speaker(id: "builder", messages: [], finishedWhileAway: [agent("b1", "Bricks."), agent("b2", "Mortar.")])
        let gardener = Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [agent("g1", "Roses.")])
        let idle = Narrator.Speaker(id: "engineer", messages: [])
        let allCode = Narrator.Speaker(id: "team-lead", messages: [], finishedWhileAway: [agent("t1", "```\nls\n```")])
        narrator.listen(to: [builder, gardener, idle, allCode], inEarshot: [])
        XCTAssertEqual(narrator.missedCalls.map(\.speakerID), ["builder", "gardener"])
    }

    func testCallingBackSaysWhatItHadToSay() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let builder = Narrator.Speaker(id: "builder", messages: [])
        let gardener = Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [agent("1", "Roses."), agent("2", "Tulips.")])
        narrator.listen(to: [builder, gardener], inEarshot: [])

        narrator.take(callFrom: "gardener")
        XCTAssertTrue(narrator.calls.isEmpty)
        await wait(for: "the first line") { notebook.isSaying }
        notebook.finishLine()
        await wait(for: "the second line") { notebook.said.count == 2 && notebook.isSaying }
        notebook.finishLine()
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses.", "Tulips."])
        XCTAssertEqual(notebook.said.map(\.voice), [1, 1])

        // Heard once is enough.
        narrator.listen(to: [builder, gardener], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty)
    }

    func testOpeningTheConversationClearsTheMissedCallForGood() async {
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: Notebook(), heardStore: store)
        let gardener = Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [agent("1", "Roses.")])
        narrator.listen(to: [gardener], inEarshot: [])
        narrator.clearMissedCall(from: "gardener")
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
        narrator.listen(to: [gardener], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty)

        // Nor on the next launch.
        let nextLaunch = Narrator(engine: Notebook(), heardStore: store)
        nextLaunch.listen(to: [gardener], inEarshot: [])
        XCTAssertTrue(nextLaunch.calls.isEmpty)
    }

    func testClearingAMissedCallLeavesOneRinging() async {
        let narrator = Narrator(engine: Notebook())
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses.")])], inEarshot: [])
        narrator.clearMissedCall(from: "gardener")
        XCTAssertTrue(narrator.isCalling("gardener"))
        XCTAssertEqual(narrator.incomingCalls.map(\.speakerID), ["gardener"])
    }

    func testAJobYouHeardOutIsntAMissedCallNextTime() async {
        let store = InMemoryHeardRepliesStore()
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook, heardStore: store)
        let done = agent("1", "Roses.")
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [done])], inEarshot: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }
        notebook.finishLine()

        let nextLaunch = Narrator(engine: Notebook(), heardStore: store)
        nextLaunch.listen(to: [Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [done])], inEarshot: [])
        XCTAssertTrue(nextLaunch.calls.isEmpty)
    }

    func testACallLeftRingingIsAMissedCallNextTime() async {
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: Notebook(), heardStore: store)
        let done = agent("1", "Roses.")
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [done])], inEarshot: [])
        XCTAssertTrue(narrator.isCalling("gardener")) // and the app closes

        let nextLaunch = Narrator(engine: Notebook(), heardStore: store)
        nextLaunch.listen(to: [Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [done])], inEarshot: [])
        XCTAssertTrue(nextLaunch.hasMissedCall("gardener"))
    }

    // MARK: In sight

    func testWhatACharacterInSightSaysIsReadNotKeptForACall() async {
        let store = InMemoryHeardRepliesStore()
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook, heardStore: store)
        let working = Narrator.Speaker(id: "gardener", messages: [agent("1", "Planting.")], isWorking: true)
        narrator.listen(to: [working], inEarshot: [], inSight: ["gardener"])
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))

        let done = Narrator.Speaker(id: "gardener", messages: [agent("1", "Planting."), agent("2", "Done.")])
        narrator.listen(to: [done], inEarshot: [], inSight: ["gardener"])
        XCTAssertTrue(narrator.calls.isEmpty)
        await Task.yield()
        XCTAssertTrue(notebook.said.isEmpty)
        // Read is as good as heard, on this launch and the next.
        XCTAssertEqual(store.load(), ["gardener": "2"])
    }

    func testInEarshotAndInSightIsSaid() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses.")])
        narrator.listen(to: [gardener], inEarshot: ["gardener"], inSight: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."])
    }

    func testWhatWasKeptForACallIsReadOnceItsConversationOpens() async {
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: Notebook(), heardStore: store)
        let working = Narrator.Speaker(id: "gardener", messages: [agent("1", "Planting.")], isWorking: true)
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")], isWorking: true)
        narrator.listen(to: [working, builder], inEarshot: [])
        XCTAssertTrue(narrator.hasSomethingToSay("gardener"))

        narrator.listenerMoved(inEarshot: [], inSight: ["gardener"])
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
        XCTAssertTrue(narrator.hasSomethingToSay("builder")) // not open, so still kept
        XCTAssertEqual(store.load(), ["gardener": "1"])

        let done = Narrator.Speaker(id: "gardener", messages: working.messages)
        let builderDone = Narrator.Speaker(id: "builder", messages: builder.messages)
        narrator.listen(to: [done, builderDone], inEarshot: [])
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["builder"])
    }

    func testGoingOutOfEarshotWithItsConversationOpenLetsTheLineGoAsRead() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let gardener = Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses."), agent("2", "And tulips.")], isWorking: true)
        narrator.listen(to: [gardener], inEarshot: ["gardener"], inSight: ["gardener"])
        await wait(for: "the first line") { notebook.isSaying }

        // Reading aloud turned off, with the conversation still open.
        narrator.listenerMoved(inEarshot: [], inSight: ["gardener"])
        XCTAssertEqual(notebook.stops, 1)
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))

        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: gardener.messages)], inEarshot: [], inSight: ["gardener"])
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."])
    }

    func testACharacterInSightLeavesNoMissedCall() async {
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: Notebook(), heardStore: store)
        let gardener = Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [agent("1", "Roses.")])
        narrator.listen(to: [gardener], inEarshot: [], inSight: ["gardener"])
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertEqual(store.load(), ["gardener": "1"])
        // Nor once its conversation is closed.
        narrator.listen(to: [gardener], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty)
    }

    func testACallAlreadyRingingStaysWhenItsConversationOpens() async {
        let narrator = Narrator(engine: Notebook())
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "Roses.")])], inEarshot: [])
        XCTAssertTrue(narrator.isCalling("gardener"))
        narrator.listenerMoved(inEarshot: [], inSight: ["gardener"])
        XCTAssertTrue(narrator.isCalling("gardener"))
    }

    // MARK: Declining

    func testDecliningACallEndsItUnheardForGood() async {
        let store = InMemoryHeardRepliesStore()
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook, heardStore: store)
        let builder = Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks.")])
        let done = [agent("g1", "Roses."), agent("g2", "Tulips.")]
        let gardener = Narrator.Speaker(id: "gardener", messages: done)
        narrator.listen(to: [gardener, builder], inEarshot: [])
        XCTAssertEqual(narrator.incomingCalls.map(\.speakerID), ["gardener", "builder"])

        narrator.decline(callFrom: "gardener")
        XCTAssertFalse(narrator.isCalling("gardener"))
        XCTAssertFalse(narrator.hasMissedCall("gardener"))
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
        XCTAssertEqual(narrator.incomingCalls.map(\.speakerID), ["builder"]) // the next one holding
        await Task.yield()
        XCTAssertTrue(notebook.said.isEmpty)

        // It doesn't come round again, nor as a missed call on the next launch.
        narrator.listen(to: [gardener, builder], inEarshot: [])
        XCTAssertEqual(narrator.calls.map(\.speakerID), ["builder"])
        let nextLaunch = Narrator(engine: Notebook(), heardStore: store)
        nextLaunch.listen(to: [Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: done)], inEarshot: [])
        XCTAssertTrue(nextLaunch.calls.isEmpty)
    }

    func testDecliningACallKeepsWhatYouMissOfTheNextJob() async {
        let narrator = Narrator(engine: Notebook())
        let first = [agent("1", "Roses.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: first)], inEarshot: [])
        let next = first + [agent("2", "Now the tulips.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: next, isWorking: true)], inEarshot: [])

        narrator.decline(callFrom: "gardener")
        XCTAssertTrue(narrator.calls.isEmpty)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: next)], inEarshot: [])
        XCTAssertEqual(narrator.calls.first?.lines, ["Now the tulips."])
        XCTAssertTrue(narrator.isCalling("gardener"))
    }

    func testDecliningAMissedCallShowsTheNextOne() async {
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: Notebook(), heardStore: store)
        let builder = Narrator.Speaker(id: "builder", messages: [], finishedWhileAway: [agent("b1", "Bricks.")])
        let gardener = Narrator.Speaker(id: "gardener", messages: [], finishedWhileAway: [agent("g1", "Roses.")])
        narrator.listen(to: [builder, gardener], inEarshot: [])

        narrator.decline(callFrom: "builder")
        XCTAssertEqual(narrator.missedCalls.map(\.speakerID), ["gardener"])
        XCTAssertFalse(narrator.hasMissedCall("builder"))

        let nextLaunch = Narrator(engine: Notebook(), heardStore: store)
        nextLaunch.listen(to: [builder, gardener], inEarshot: [])
        XCTAssertEqual(nextLaunch.missedCalls.map(\.speakerID), ["gardener"])
    }

    func testDecliningWhenNoOneCallsDoesNothing() async {
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: Notebook(), heardStore: store)
        narrator.decline(callFrom: "gardener")
        XCTAssertTrue(narrator.calls.isEmpty)
        XCTAssertTrue(store.load().isEmpty)
    }

    // MARK: How it sounds

    func testMarkdownIsReadAsProse() async {
        let markdown = """
        ## Done

        I built a **café** next to the house:

        - It's 4 by 3 tiles.
        - Its file is `buildings/cafe.md`.

        ```yaml
        kind: cafe
        x: 20
        ```

        | Kind | Where |
        |------|-------|
        | cafe | 20, 30 |

        More on a*life at https://example.com/a-life, or see [the README](README.md)
        """
        XCTAssertEqual(
            SpokenText.from(markdown),
            "Done. I built a café next to the house: It's 4 by 3 tiles. Its file is buildings/cafe.md. Kind, Where. cafe, 20, 30. More on a life at, or see the README"
        )
    }

    func testAMessageThatIsAllCodeSaysNothing() async {
        XCTAssertEqual(SpokenText.from("```swift\nlet x = 1\n```"), "")
    }

    func testAReplyThatIsMostlyCodeSaysThereIsACodeBlock() async {
        XCTAssertEqual(SpokenText.reply("```swift\nlet x = 1\n```"), "There's a code block in the conversation.")
        XCTAssertEqual(
            SpokenText.reply("Here it is:\n\n```swift\nlet x = 1\nlet y = 2\n```"),
            "Here it is: There's a code block in the conversation."
        )
        // As much prose as code isn't mostly code.
        XCTAssertEqual(SpokenText.reply("Done\n```\nls\n```"), "Done")
    }

    func testAReplyWithALittleCodeIsSaidWithoutTheNote() async {
        let markdown = "I ran the tests.\nThey all passed.\n```\nswift test\n```"
        XCTAssertEqual(SpokenText.reply(markdown), SpokenText.from(markdown))
    }

    func testAReplyThatIsAllCodeSaysSoInEarshotButDoesntCall() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "```\nls\n```")])], inEarshot: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }
        XCTAssertEqual(notebook.said.map(\.text), [SpokenText.codeBlockNote])

        let far = Narrator(engine: Notebook())
        far.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "```\nls\n```")], isWorking: true)], inEarshot: [])
        far.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("1", "```\nls\n```")])], inEarshot: [])
        XCTAssertTrue(far.calls.isEmpty)
    }

    // MARK: Requests said out loud

    func testARequestIsAskedWithTheToolAndTheFirstLineOfItsInput() async {
        let bash = Approval(id: "p1", toolName: "Bash", input: "swift test --package-path ALifeKit\necho done")
        XCTAssertEqual(SpokenText.request(bash), "I'd like to run Bash: swift test --package-path ALifeKit. Shall I?")
        let edit = Approval(id: "p2", toolName: "Edit", input: "ALife/World.swift")
        XCTAssertEqual(SpokenText.request(edit), "I'd like to edit World.swift. Shall I?")
        let write = Approval(id: "p3", toolName: "Write", input: "buildings/barn.md")
        XCTAssertEqual(SpokenText.request(write), "I'd like to write barn.md. Shall I?")
        // An address isn't read out, nor is Markdown.
        let fetch = Approval(id: "p4", toolName: "WebFetch", input: "https://example.com/a-life")
        XCTAssertEqual(SpokenText.request(fetch), "I'd like to use WebFetch. Shall I?")
        let marked = Approval(id: "p5", toolName: "Grep", input: "**TODO** in `ALife`")
        XCTAssertEqual(SpokenText.request(marked), "I'd like to use Grep: TODO in ALife. Shall I?")
        let empty = Approval(id: "p6", toolName: "Bash", input: "")
        XCTAssertEqual(SpokenText.request(empty), "I'd like to run Bash. Shall I?")
    }

    func testALongRequestIsCutShort() async {
        let words = (1...40).map { "word\($0)" }
        let long = Approval(id: "p1", toolName: "Bash", input: words.joined(separator: " "))
        let expected = words.prefix(SpokenText.requestWords).joined(separator: " ")
        XCTAssertEqual(SpokenText.request(long), "I'd like to run Bash: \(expected), and so on. Shall I?")
        // Exactly as many as are said is said in full.
        let justSo = Approval(id: "p2", toolName: "Bash", input: words.prefix(SpokenText.requestWords).joined(separator: " "))
        XCTAssertEqual(SpokenText.request(justSo), "I'd like to run Bash: \(expected). Shall I?")
    }

    func testWhatARequestWantsCanLeaveTheInputOut() async {
        let bash = Approval(id: "p1", toolName: "Bash", input: "swift test")
        XCTAssertEqual(SpokenText.wish(bash, withInput: false), "run Bash")
        XCTAssertEqual(SpokenText.wish(bash, withInput: true), "run Bash: swift test")
        // A file is named either way.
        let edit = Approval(id: "p2", toolName: "MultiEdit", input: "ALife/World.swift")
        XCTAssertEqual(SpokenText.wish(edit, withInput: false), "edit World.swift")
    }

    // MARK: Cutting off

    func testCuttingACharacterOffStopsItsLineAndLetsTheRestGoAsHeard() async {
        let notebook = Notebook()
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: notebook, heardStore: store)
        let said = [agent("g1", "Roses."), agent("g2", "And tulips.")]
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: said, isWorking: true)], inEarshot: ["gardener"])
        await wait(for: "the first line") { notebook.isSaying }
        XCTAssertTrue(narrator.isSpeaking)

        narrator.cutOff("gardener")
        XCTAssertEqual(notebook.stops, 1)
        await wait(for: "quiet") { narrator.speaking == nil }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."])
        XCTAssertFalse(narrator.isSpeaking)
        XCTAssertFalse(narrator.hasSomethingToSay("gardener"))
        XCTAssertEqual(store.load()["gardener"], "g2")

        // What was cut off isn't kept for a call once the job is done.
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: said, isWorking: false)], inEarshot: [])
        XCTAssertTrue(narrator.calls.isEmpty)
    }

    func testCuttingOneCharacterOffLeavesAnotherTalking() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses.")])], inEarshot: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }
        narrator.cutOff("builder")
        XCTAssertEqual(notebook.stops, 0)
        XCTAssertTrue(narrator.isSpeaking)
    }

    func testCuttingOffLeavesCalls() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        narrator.listen(to: [Narrator.Speaker(id: "builder", messages: [agent("b1", "Bricks."), agent("b2", "Mortar.")])], inEarshot: [])
        narrator.cutOff("builder")
        XCTAssertTrue(narrator.isCalling("builder"))

        // A call you took carries on too: hanging up or ending it is for that.
        narrator.take(callFrom: "builder")
        await wait(for: "the call") { notebook.isSaying }
        narrator.cutOff("builder")
        XCTAssertEqual(notebook.stops, 0)
        XCTAssertEqual(narrator.callInProgress, "builder")
    }

    // MARK: The voice conversation's own words

    @MainActor
    private final class Flag {
        var isRaised = false
    }

    func testAnnouncementsWaitTheirTurnAndReturnOnceSaid() async {
        let notebook = Notebook()
        let store = InMemoryHeardRepliesStore()
        let narrator = Narrator(engine: notebook, heardStore: store)
        narrator.listen(to: [Narrator.Speaker(id: "gardener", messages: [agent("g1", "Roses.")])], inEarshot: ["gardener"])
        await wait(for: "the line") { notebook.isSaying }

        let done = Flag()
        let announcing = Task {
            await narrator.announce("Here's the Gardener.", voice: 7)
            done.isRaised = true
        }
        await wait(for: "it to wait its turn") { narrator.waiting.count == 1 }
        XCTAssertEqual(notebook.said.map(\.text), ["Roses."])

        notebook.finishLine()
        await wait(for: "the announcement") { notebook.said.count == 2 && notebook.isSaying }
        XCTAssertEqual(notebook.said.last?.text, "Here's the Gardener.")
        XCTAssertEqual(notebook.said.last?.voice, 7)
        XCTAssertFalse(done.isRaised)

        notebook.finishLine()
        await announcing.value
        XCTAssertTrue(done.isRaised)
        await wait(for: "quiet") { !narrator.isSpeaking }
        // It is nobody's reply, so it isn't remembered as one.
        XCTAssertEqual(store.load(), ["gardener": "g1"])
    }

    func testEarshotAndCuttingOffLeaveAnnouncementsButStoppingThemEndsThem() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let first = Task { await narrator.announce("One.", voice: 0) }
        await wait(for: "the first") { notebook.isSaying }
        let second = Task { await narrator.announce("Two.", voice: 0) }
        await wait(for: "the second to wait") { narrator.waiting.count == 1 }

        narrator.listenerMoved(inEarshot: [])
        narrator.cutOff("")
        XCTAssertEqual(notebook.stops, 0)
        XCTAssertEqual(narrator.waiting.count, 1)
        XCTAssertTrue(narrator.calls.isEmpty)

        narrator.stopAnnouncements()
        XCTAssertEqual(notebook.stops, 1)
        await first.value
        await second.value
        await wait(for: "quiet") { !narrator.isSpeaking }
        XCTAssertEqual(notebook.said.map(\.text), ["One."])
    }

    func testHushingEndsAnnouncementsToo() async {
        let notebook = Notebook()
        let narrator = Narrator(engine: notebook)
        let first = Task { await narrator.announce("One.", voice: 0) }
        await wait(for: "the first") { notebook.isSaying }
        let second = Task { await narrator.announce("Two.", voice: 0) }
        await wait(for: "the second to wait") { narrator.waiting.count == 1 }
        narrator.hush()
        await first.value
        await second.value
        XCTAssertEqual(notebook.said.map(\.text), ["One."])
    }
}
