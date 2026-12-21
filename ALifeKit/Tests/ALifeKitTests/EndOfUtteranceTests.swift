import ALifeVoice
import XCTest

/// When what you said is over: the pause after settled words, longer after
/// words that leave a sentence open, and held open by words still being
/// guessed at.
final class EndOfUtteranceTests: XCTestCase {
    private let heardAt = Duration.seconds(5)

    private func deadline(_ settled: String, guess: String = "", pause: EndOfUtterance.Pause = .normal) -> Duration? {
        EndOfUtterance.deadline(settled: settled, guess: guess, lastHeardAt: heardAt, pause: pause)
    }

    private func isOver(_ settled: String, guess: String = "", after quiet: Duration) -> Bool {
        EndOfUtterance.isOver(settled: settled, guess: guess, lastHeardAt: heardAt, pause: .normal, at: heardAt + quiet)
    }

    func testNothingSaidIsNeverOver() {
        XCTAssertNil(deadline(""))
        XCTAssertNil(deadline("  "))
        XCTAssertFalse(isOver("", after: .seconds(60)))
    }

    func testItIsOverAMomentAfterTheLastSettledWord() {
        XCTAssertEqual(deadline("Plant some roses by the pond."), heardAt + .milliseconds(1200))
        XCTAssertFalse(isOver("Plant some roses by the pond.", after: .milliseconds(1100)))
        XCTAssertTrue(isOver("Plant some roses by the pond.", after: .milliseconds(1200)))
        // Without the recogniser's full stop too.
        XCTAssertEqual(deadline("Plant some roses"), heardAt + .milliseconds(1200))
    }

    func testItWaitsLongerAfterWordsThatLeaveTheSentenceOpen() {
        for open in ["Plant some roses and", "Plant some roses but", "Plant some roses, so", "Plant some roses then", "Plant some roses,"] {
            XCTAssertEqual(deadline(open), heardAt + .seconds(2), open)
            XCTAssertFalse(isOver(open, after: .milliseconds(1500)), open)
            XCTAssertTrue(isOver(open, after: .seconds(2)), open)
        }
        // A full stop after it closes the sentence: "I think so."
        XCTAssertEqual(deadline("I think so."), heardAt + .milliseconds(1200))
        // Only the last word counts, and only as a word of its own.
        XCTAssertEqual(deadline("And plant some roses"), heardAt + .milliseconds(1200))
        XCTAssertEqual(deadline("Plant a band"), heardAt + .milliseconds(1200))
    }

    func testWordsStillBeingGuessedAtHoldItOpen() {
        XCTAssertEqual(deadline("Plant some roses.", guess: "and tu"), heardAt + .milliseconds(3200))
        XCTAssertFalse(isOver("Plant some roses.", guess: "and tu", after: .milliseconds(1200)))
        XCTAssertFalse(isOver("Plant some roses.", guess: "and tu", after: .seconds(2)))
        // But not for ever: they're taken as they are.
        XCTAssertTrue(isOver("Plant some roses.", guess: "and tu", after: .milliseconds(3200)))
        // A guess with nothing settled yet holds it open as long.
        XCTAssertEqual(deadline("", guess: "Plant"), heardAt + .milliseconds(3200))
    }

    func testEachPauseSetting() {
        XCTAssertEqual(deadline("Roses.", pause: .short), heardAt + .milliseconds(800))
        XCTAssertEqual(deadline("Roses.", pause: .normal), heardAt + .milliseconds(1200))
        XCTAssertEqual(deadline("Roses.", pause: .long), heardAt + .milliseconds(1800))
        XCTAssertEqual(deadline("Roses and", pause: .short), heardAt + .milliseconds(1400))
        XCTAssertEqual(deadline("Roses and", pause: .long), heardAt + .seconds(3))
        for pause in EndOfUtterance.Pause.allCases {
            XCTAssertLessThan(pause.afterWords, pause.afterUnfinished, pause.title)
            XCTAssertLessThan(pause.afterUnfinished, pause.afterGuesses, pause.title)
        }
        XCTAssertEqual(EndOfUtterance.Pause.allCases.map(\.title), ["Short", "Normal", "Long"])
    }
}
