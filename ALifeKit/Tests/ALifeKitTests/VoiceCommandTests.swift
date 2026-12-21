import ALifeFakes
@testable import ALifeVoice
import XCTest
@testable import ALifeClient

/// What something said out loud means, and what the voice conversation
/// says when you ask after the characters.
@MainActor
final class VoiceCommandTests: XCTestCase {
    private let names = ["Builder", "Engineer", "Grace"]

    private func reading(_ text: String) -> VoiceCommand {
        VoiceCommand.reading(text, names: names)
    }

    // MARK: Commands

    func testACommandIsOnlyACommandWhenItIsAllYouSaid() async {
        XCTAssertEqual(reading("Stop"), .stopSpeaking)
        XCTAssertEqual(reading("Stop."), .stopSpeaking)
        XCTAssertEqual(reading("Quiet!"), .stopSpeaking)
        XCTAssertEqual(reading("stop the tests from failing"), .message("stop the tests from failing"))
        XCTAssertEqual(reading("Stop the tests failing."), .message("Stop the tests failing."))
        XCTAssertEqual(reading("Who's waiting for the build to finish?"), .message("Who's waiting for the build to finish?"))
        XCTAssertEqual(reading("Say that again to the Builder"), .message("Say that again to the Builder"))
    }

    func testAMessageIsSentAsItWasSaid() async {
        XCTAssertEqual(reading("  Plant some roses by the pond. "), .message("Plant some roses by the pond."))
    }

    func testCaseApostrophesAndLittleWordsAroundACommandDontMatter() async {
        XCTAssertEqual(reading("Who's waiting?"), .whoIsWaiting)
        XCTAssertEqual(reading("who is waiting"), .whoIsWaiting)
        XCTAssertEqual(reading("Who\u{2019}s waiting?"), .whoIsWaiting)
        XCTAssertEqual(reading("OK, who's working, please?"), .whoIsWorking)
        XCTAssertEqual(reading("Um, what are you doing now?"), .whatAreYouDoing)
        XCTAssertEqual(reading("How's it going?"), .whatAreYouDoing)
    }

    func testEachCommand() async {
        XCTAssertEqual(reading("Stop working."), .stopWorking(name: nil))
        XCTAssertEqual(reading("Say that again."), .sayAgain)
        XCTAssertEqual(reading("Read it all."), .readItAll)
        XCTAssertEqual(reading("What are your helpers doing?"), .whatAreYourHelpersDoing)
        XCTAssertEqual(reading("How are your helpers?"), .whatAreYourHelpersDoing)
        XCTAssertEqual(reading("What's the helper doing?"), .whatAreYourHelpersDoing)
        XCTAssertEqual(reading("What did I miss?"), .whatDidIMiss)
        XCTAssertEqual(reading("Approve everything."), .approveEverything)
        XCTAssertEqual(reading("Ask me first."), .askMeFirst)
        XCTAssertEqual(reading("Hang up."), .hangUp)
        XCTAssertEqual(reading("Try again."), .tryAgain)
        XCTAssertEqual(reading("Goodbye."), .goodbye)
        XCTAssertEqual(reading("That's all."), .goodbye)
        XCTAssertEqual(reading("Stop listening."), .goodbye)
    }

    func testStoppingACharacterNeedsItsName() async {
        XCTAssertEqual(reading("Stop the Builder."), .stopWorking(name: "the builder"))
        XCTAssertEqual(reading("stop grace"), .stopWorking(name: "grace"))
        XCTAssertEqual(reading("Stop the Builder agent"), .stopWorking(name: "the builder agent"))
        XCTAssertEqual(reading("Stop the roses."), .message("Stop the roses."))
    }

    func testTalkingToSomeoneNeedsTheirName() async {
        XCTAssertEqual(reading("Talk to the Engineer."), .talkTo(name: "the engineer"))
        XCTAssertEqual(reading("Switch to Grace"), .talkTo(name: "grace"))
        XCTAssertEqual(reading("talk to the build"), .talkTo(name: "the build"))
        XCTAssertEqual(reading("Talk to me about the roses."), .message("Talk to me about the roses."))
    }

    // MARK: Yes or no

    func testYesAndNoFromAClosedSetOnly() async {
        for yes in ["Yes.", "yes please", "Allow", "Go ahead!", "Do it.", "yeah"] {
            XCTAssertEqual(VoiceCommand.answer(yes), .yes, yes)
        }
        for no in ["No.", "Deny", "Don't.", "no thanks", "Don’t do it"] {
            XCTAssertEqual(VoiceCommand.answer(no), .no, no)
        }
        for neither in ["maybe", "yes and no", "the second one", "allow it to run the tests", ""] {
            XCTAssertNil(VoiceCommand.answer(neither), neither)
        }
    }

    // MARK: Taking it back, and sending it at once

    func testCancelAndScratchThatTakeItBack() async {
        for back in ["Cancel.", "Scratch that.", "No, wait.", "never mind"] {
            XCTAssertTrue(VoiceCommand.takesBack(back), back)
        }
        XCTAssertFalse(VoiceCommand.takesBack("Cancel the build."))
        XCTAssertFalse(VoiceCommand.takesBack("Plant some roses."))
    }

    /// What `ending(_:)` makes of `text`: what is left, and whether it sends
    /// at once.
    private func ending(_ text: String) -> String {
        let (left, sendsNow) = VoiceCommand.ending(text)
        return "\(left) / \(sendsNow ? "now" : "after a pause")"
    }

    func testOverOrSendItAtTheEndSendsAtOnceAndIsLeftOff() async {
        XCTAssertEqual(ending("Plant some roses, over."), "Plant some roses / now")
        XCTAssertEqual(ending("Plant some roses. Send it!"), "Plant some roses / now")
        XCTAssertEqual(ending("plant some roses over"), "plant some roses / now")
        XCTAssertEqual(ending("Send it."), " / now")
        XCTAssertEqual(ending(" Plant some roses. "), "Plant some roses. / after a pause")
        // Only at the end, and only as words of their own.
        XCTAssertEqual(ending("Take it over there."), "Take it over there. / after a pause")
        XCTAssertEqual(ending("I have a hangover"), "I have a hangover / after a pause")
    }

    // MARK: Who's waiting

    /// A character asking to use `tool` with `input`, and as many more
    /// requests after it as `more` says.
    private func asking(_ id: String, _ name: String, _ tool: String, _ input: String, more: Int = 0) -> SessionState {
        var events: [SessionEvent] = [
            .conversationStarted(conversationID: "\(id)-1"),
            .statusChanged(.running, stopReason: nil),
            .approvalRequested(Approval(id: "\(id)-p0", toolName: tool, input: input)),
        ]
        for index in 0..<more {
            events.append(.approvalRequested(Approval(id: "\(id)-p\(index + 1)", toolName: "Bash", input: "ls")))
        }
        events.append(.statusChanged(.idle, stopReason: .requiresAction))
        return SampleCharacters.state(id: id, name: name, events)
    }

    private func idle(_ id: String, _ name: String) -> SessionState {
        SampleCharacters.state(id: id, name: name, [
            .conversationStarted(conversationID: "\(id)-1"),
            .statusChanged(.idle, stopReason: .endTurn),
        ])
    }

    func testWhoIsWaitingReadsTheListInItsOrder() async {
        let server = FakeServer.connection(with: [
            asking("engineer", "Engineer", "Edit", "ALife/World.swift"),
            idle("ada", "Ada"),
            asking("builder", "Builder", "Bash", "swift test", more: 2),
        ])
        XCTAssertEqual(server.cast.waiting, ["builder", "engineer"])
        XCTAssertEqual(
            VoiceReplies.whoIsWaiting(in: server),
            "Builder wants to run Bash, and two more things. Engineer wants to edit World.swift. Talk to which?"
        )
    }

    func testWhoIsWaitingWithOneOrNobody() async {
        let one = FakeServer.connection()
        XCTAssertEqual(VoiceReplies.whoIsWaiting(in: one), "Builder wants to write barn.md. Talk to it?")
        // The paused Conservationist needs nothing from you, so isn't in it.
        XCTAssertFalse(VoiceReplies.whoIsWaiting(in: one).contains("Conservationist"))

        let nobody = FakeServer.connection(with: [idle("ada", "Ada")])
        XCTAssertEqual(VoiceReplies.whoIsWaiting(in: nobody), "Nobody's waiting for you.")
    }

    // MARK: Who's working

    func testWhoIsWorkingReadsTheWorkingSectionWithPausedCharactersAsSuch() async {
        let server = FakeServer.connection()
        XCTAssertEqual(server.cast.working, ["builder", "conservationist", "engineer", "scout"])
        XCTAssertEqual(
            VoiceReplies.whoIsWorking(in: server, time: { _ in "15:01" }),
            "Builder is waiting for you. Conservationist is paused until 15:01. Engineer is working, using Bash. "
                + "Scout is working, using Agent, with two helpers out."
        )
    }

    func testAPausedCharacterWithoutATimeIsPausedForTheUsageLimit() async {
        let ada = SampleCharacters.state(id: "ada", name: "Ada", [
            .conversationStarted(conversationID: "ada-1"),
            .statusChanged(.running, stopReason: nil),
            .statusChanged(.idle, stopReason: .usageLimit),
        ])
        let server = FakeServer.connection(with: [ada])
        XCTAssertEqual(VoiceReplies.whoIsWorking(in: server), "Ada is paused for the usage limit.")
        XCTAssertEqual(VoiceReplies.whatIsItDoing(server.session("ada")!), "Paused for the usage limit.")
    }

    func testNobodyIsWorking() async {
        let server = FakeServer.connection(with: [idle("ada", "Ada")])
        XCTAssertEqual(VoiceReplies.whoIsWorking(in: server), "Nobody's working.")
    }

    // MARK: What are you doing

    func testWhatACharacterIsDoingIsAnsweredFromItsState() async throws {
        let server = FakeServer.connection()
        let time: (Date) -> String = { _ in "15:01" }
        func doing(_ id: String) throws -> String {
            VoiceReplies.whatIsItDoing(try XCTUnwrap(server.session(id)), time: time)
        }
        XCTAssertEqual(try doing("engineer"), "Working: running Bash.")
        XCTAssertEqual(try doing("builder"), "Waiting for you: I'd like to write barn.md. Shall I?")
        XCTAssertEqual(try doing("conservationist"), "Paused for the usage limit until 15:01.")
        XCTAssertEqual(try doing("gardener"), "Idle.")
        XCTAssertEqual(try doing("scout"), "Working: running Agent, with two helpers out.")
    }

    // MARK: What are your helpers doing

    func testHelpersOutAndBack() async throws {
        let server = FakeServer.connection()
        let scout = try XCTUnwrap(server.session("scout"))
        XCTAssertEqual(
            VoiceReplies.helpers(scout.helpers, at: Date()),
            "Two helpers out: Search the flower beds and Check the hedges. One is back: Measure the north corner."
        )
    }

    func testNoHelpers() async throws {
        let server = FakeServer.connection()
        XCTAssertEqual(VoiceReplies.helpers(try XCTUnwrap(server.session("gardener")).helpers, at: Date()), "No helpers out.")
    }

    func testHelpersWithHowLongTheyHaveBeenOut() async throws {
        let server = FakeServer.connection(with: [SampleCharacters.state(id: "ada", name: "Ada", [
            .conversationStarted(conversationID: "ada-1"),
            .statusChanged(.running, stopReason: nil),
        ])])
        let ada = try XCTUnwrap(server.session("ada"))
        let sentOff = Date(timeIntervalSince1970: 1_800_000_000)
        func send(_ id: String, _ task: String, at time: Date) {
            FakeServer.happen([
                .toolUsed(ToolUse(id: id, toolName: "Agent", input: task)),
                .subagentStarted(Subagent(id: id, task: task)),
            ], to: ada, at: time)
        }
        send("h1", "Search the flower beds", at: sentOff)
        XCTAssertEqual(VoiceReplies.helpers(ada.helpers, at: sentOff.addingTimeInterval(20)), "One helper out: Search the flower beds, just sent.")
        XCTAssertEqual(VoiceReplies.helpers(ada.helpers, at: sentOff.addingTimeInterval(4 * 60)), "One helper out: Search the flower beds, for 4 minutes.")

        send("h2", "Check the hedges", at: sentOff.addingTimeInterval(2 * 60))
        XCTAssertEqual(
            VoiceReplies.helpers(ada.helpers, at: sentOff.addingTimeInterval(4 * 60)),
            "Two helpers out: Search the flower beds, for 4 minutes, and Check the hedges, for 2 minutes."
        )

        // Both back.
        FakeServer.happen([.subagentFinished(subagentID: "h1"), .subagentFinished(subagentID: "h2")], to: ada, at: sentOff.addingTimeInterval(5 * 60))
        XCTAssertEqual(
            VoiceReplies.helpers(ada.helpers, at: sentOff.addingTimeInterval(6 * 60)),
            "No helpers out. Two are back: Search the flower beds and Check the hedges."
        )
    }

    func testALongTaskIsCutShort() async {
        XCTAssertEqual(
            VoiceReplies.brief("Search **every** flower bed on the lot for the missing silver trowel, then report back\nThen more"),
            "Search every flower bed on the lot for the missing silver trowel and so on"
        )
    }

    func testListsSaidOutLoud() async {
        XCTAssertEqual(VoiceReplies.list([]), "")
        XCTAssertEqual(VoiceReplies.list(["Ada"]), "Ada")
        XCTAssertEqual(VoiceReplies.list(["Ada", "Grace"]), "Ada and Grace")
        XCTAssertEqual(VoiceReplies.list(["Ada", "Grace", "Zoë"]), "Ada, Grace and Zoë")
        XCTAssertEqual(VoiceReplies.list(["Engineer", "Engineer II"], joinedBy: "or"), "Engineer or Engineer II")
        XCTAssertEqual(VoiceReplies.list(["Roses, for 4 minutes", "Hedges"]), "Roses, for 4 minutes, and Hedges")
    }
}
