import XCTest
@testable import ALifeClient

/// What Siri and the cards say about how a task is getting on.
final class ErrandWordsTests: XCTestCase {
    private func say(_ progress: ErrandProgress) -> String {
        progress.sentence(agent: "Builder", task: "Build a cafe", time: { _ in "10:42" })
    }

    func testEachStateInWords() {
        XCTAssertEqual(say(.sent), "“Build a cafe” has been sent to Builder, who hasn't started yet.")
        XCTAssertEqual(say(.waitingForYou(tool: "Write")), "Builder is waiting for you to answer a request to use Write for “Build a cafe”.")
        XCTAssertEqual(say(.stopped), "Builder was stopped before finishing “Build a cafe”.")
        XCTAssertEqual(say(.finished(reply: "Built.")), "Builder has finished “Build a cafe”.")
        XCTAssertEqual(say(.startedOver), "Builder's conversation was started over after “Build a cafe” was sent, so there is nothing to follow.")
    }

    func testWorkingSaysWhatItIsDoingItsHelpersAndSteps() {
        XCTAssertEqual(say(.working(activity: nil, helpers: 0, steps: 0)), "Builder is still on “Build a cafe”.")
        XCTAssertEqual(
            say(.working(activity: "Edit", helpers: 2, steps: 5)),
            "Builder is still on “Build a cafe”, using Edit, with 2 helpers out, 5 steps so far."
        )
        XCTAssertEqual(
            say(.working(activity: nil, helpers: 1, steps: 1)),
            "Builder is still on “Build a cafe”, with 1 helper out, 1 step so far."
        )
    }

    func testPausedSaysWhenItCarriesOn() {
        XCTAssertEqual(
            say(.paused(until: Date(timeIntervalSince1970: 0))),
            "Builder ran into the usage limit on “Build a cafe”, and carries on by itself at 10:42."
        )
        XCTAssertEqual(say(.paused(until: nil)), "Builder ran into the usage limit on “Build a cafe”.")
    }

    func testFailedSaysWhy() {
        XCTAssertEqual(say(.failed(reason: nil)), "Builder ran into a problem with “Build a cafe”.")
        XCTAssertEqual(
            say(.failed(reason: "Claude Code stopped. Try again later.")),
            "Builder ran into a problem with “Build a cafe”: Claude Code stopped."
        )
    }

    func testTheFirstSentencesOfAReply() {
        XCTAssertEqual(ErrandProgress.firstSentences(of: "The cafe is built. It has a terrace. And a bar."), "The cafe is built. It has a terrace.")
        XCTAssertEqual(ErrandProgress.firstSentences(of: "The cafe is built. It has a terrace.", upTo: 1), "The cafe is built.")
        XCTAssertEqual(ErrandProgress.firstSentences(of: "Done"), "Done")
        XCTAssertEqual(ErrandProgress.firstSentences(of: ""), "")
        // One line, plain.
        XCTAssertEqual(ErrandProgress.firstSentences(of: "**Built** the `cafe`.\nIt has a [terrace](https://example.com)!"), "Built the cafe. It has a terrace!")
        XCTAssertEqual(ErrandProgress.firstSentences(of: "- Built the cafe.\n- Added a bar."), "Built the cafe. Added a bar.")
        // A full stop in a name isn't the end.
        XCTAssertEqual(ErrandProgress.firstSentences(of: "Wrote buildings/cafe.md. Then rested.", upTo: 1), "Wrote buildings/cafe.md.")
    }

    func testALongReplyIsCutAtAWord() {
        let long = String(repeating: "word ", count: 200) + "end."
        let cut = ErrandProgress.firstSentences(of: long, limit: 40)
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertLessThanOrEqual(cut.count, 41)
        XCTAssertFalse(cut.dropLast().hasSuffix(" "))
    }

    func testWhatToSayOfAFailureToTalkToTheServer() {
        XCTAssertEqual(ErrandFailure(URLError(.timedOut), agentName: "Builder"), .unreachable)
        XCTAssertEqual(ErrandFailure(ALifeClientError.server(status: 401, reason: "x"), agentName: "Builder"), .needsToken)
        XCTAssertEqual(ErrandFailure(ALifeClientError.server(status: 404, reason: "x"), agentName: "Builder"), .notOnTheLot("Builder"))
        XCTAssertEqual(ErrandFailure(ALifeClientError.server(status: 409, reason: "x"), agentName: "Builder"), .waitingForYou("Builder"))
        XCTAssertEqual(ErrandFailure(ALifeClientError.server(status: 413, reason: "x"), agentName: "Builder", filename: "a.mov"), .tooBig("a.mov"))
        XCTAssertEqual(ErrandFailure(ALifeClientError.server(status: 500, reason: "Boom"), agentName: "Builder"), .server("Boom"))
        XCTAssertEqual(ErrandFailure(ErrandFailure.noServer, agentName: "Builder"), .noServer)
    }
}
