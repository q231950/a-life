import XCTest
@testable import ALifeClient

/// A task in at most eight words, whatever it was said in.
final class TaskSummaryTests: XCTestCase {
    private func wordCount(_ text: String) -> Int {
        text.split(separator: " ").count
    }

    func testCapNeverGivesMoreThanEightWords() {
        let tasks = [
            "Build a cafe next to the office with a terrace and a bar and some lanterns and a small garden out the back",
            "supercalifragilisticexpialidocious",
            "Edit buildings/cafe.md and garden/roses.md please",
            "Fix 3 bugs in 12 files by 5 pm on Friday, then 2 more after that",
            "Line one is here\nline two is here\nline three is here\nand four",
            "**Build** a _cafe_ with `lanterns` and [a terrace](https://example.com/terrace) out the back",
            "“Build a cafe next to the office and then a pond behind it”",
        ]
        for task in tasks {
            let capped = TaskSummary.cap(task)
            XCTAssertFalse(capped.isEmpty, task)
            XCTAssertLessThanOrEqual(wordCount(capped), TaskSummary.maxWords, task)
            XCTAssertFalse(capped.contains("\n"), task)
        }
    }

    func testCapCutsAtTheEighthWordAndDropsADanglingWord() {
        XCTAssertEqual(TaskSummary.cap("one two three four five six seven eight nine ten"), "One two three four five six seven eight")
        // The eighth word is "the": cut there, and drop it.
        XCTAssertEqual(TaskSummary.cap("Build a cafe next to office and the pond behind"), "Build a cafe next to office")
        XCTAssertEqual(TaskSummary.cap("Paint the walls of the old shed and then the roof tomorrow"), "Paint the walls of the old shed")
        // Only when it had to cut.
        XCTAssertEqual(TaskSummary.cap("Walk to the"), "Walk to the")
    }

    func testCapLeavesEightWordsOrFewerAsTheyAreBarTheFullStopAndTheCapital() {
        XCTAssertEqual(TaskSummary.cap("build a cafe by the office."), "Build a cafe by the office")
        XCTAssertEqual(TaskSummary.cap("Fix the sheep popping too early"), "Fix the sheep popping too early")
        XCTAssertEqual(TaskSummary.cap("Is it done?"), "Is it done?")
        XCTAssertEqual(TaskSummary.cap("Plant roses..."), "Plant roses")
        XCTAssertEqual(TaskSummary.cap("one two three four five six seven eight"), "One two three four five six seven eight")
    }

    func testCapCountsAPathAsOneWord() {
        XCTAssertEqual(TaskSummary.cap("buildings/cafe.md"), "Buildings/cafe.md")
        XCTAssertEqual(TaskSummary.cap("Rewrite buildings/cafe.md in the Builder's style today now please"), "Rewrite buildings/cafe.md in the Builder's style today now")
    }

    func testCapTakesOffMarkdownAndQuotes() {
        XCTAssertEqual(TaskSummary.cap("**Build** a cafe"), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("## Build a cafe"), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("- Build a cafe"), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("1. Build a cafe"), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("`Build` a [cafe](https://example.com)"), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("\"Build a cafe\""), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("“Build a cafe”"), "Build a cafe")
        XCTAssertEqual(TaskSummary.cap("Build a cafe\nby the office"), "Build a cafe by the office")
        XCTAssertEqual(TaskSummary.cap("Don’t break a*life"), "Don’t break a*life")
    }

    func testCapOfNothingIsNothing() {
        XCTAssertEqual(TaskSummary.cap(""), "")
        XCTAssertEqual(TaskSummary.cap("  \n "), "")
        XCTAssertEqual(TaskSummary.cap("— … **"), "")
    }

    func testFallbackDropsHowItWasAskedForAndTheName() {
        XCTAssertEqual(TaskSummary.fallback(from: "Please build a cafe", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "Could you build a cafe by the office?", agentName: "Builder"), "Build a cafe by the office")
        XCTAssertEqual(TaskSummary.fallback(from: "can you please build a cafe", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "I'd like you to build a cafe", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "I’d like you to build a cafe", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "Builder, build a cafe", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "Hey the Builder, please build a cafe", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "Engineer, fix the bug", agentName: "a*life Engineer"), "Fix the bug")
        XCTAssertEqual(TaskSummary.fallback(from: "Build a cafe please", agentName: "Builder"), "Build a cafe")
        // Only where it leads: a word that starts with one stays.
        XCTAssertEqual(TaskSummary.fallback(from: "Okayama station needs a cafe", agentName: "Builder"), "Okayama station needs a cafe")
    }

    func testFallbackTakesTheFirstSentence() {
        XCTAssertEqual(TaskSummary.fallback(from: "Build a cafe. Then add a pond. Then a bridge.", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "Build a cafe\nand then a pond", agentName: "Builder"), "Build a cafe")
        XCTAssertEqual(TaskSummary.fallback(from: "\n\nBuild a cafe", agentName: "Builder"), "Build a cafe")
        // A full stop inside a word isn't the end of a sentence.
        XCTAssertEqual(TaskSummary.fallback(from: "Edit buildings/cafe.md now", agentName: "Builder"), "Edit buildings/cafe.md now")
        XCTAssertLessThanOrEqual(wordCount(TaskSummary.fallback(from: String(repeating: "word ", count: 40))), TaskSummary.maxWords)
    }

    func testMakeTakesAModelsSummaryWhenThereIsOne() {
        XCTAssertEqual(TaskSummary.make(task: "Please could you build me a cafe next to the office", agentName: "Builder", suggested: "build a cafe next to the office."), "Build a cafe next to the office")
    }

    func testMakeCapsAModelsSummaryThatIsTooLong() {
        let made = TaskSummary.make(task: "x", agentName: "Builder", suggested: "Build a cafe next to the office and then a pond behind it")
        XCTAssertLessThanOrEqual(wordCount(made), TaskSummary.maxWords)
        // The eighth word is "and": cut there, and drop it.
        XCTAssertEqual(made, "Build a cafe next to the office")
    }

    func testMakeFallsBackForNoneOrAnEmptyOne() {
        for suggested in [nil, "", "  ", "** …"] as [String?] {
            XCTAssertEqual(TaskSummary.make(task: "Please build a cafe", agentName: "Builder", suggested: suggested), "Build a cafe")
        }
    }

    func testMakeIsNeverEmpty() {
        for task in ["please", "Please.", "", "  ", "Builder", "…"] {
            let made = TaskSummary.make(task: task, agentName: "Builder", suggested: nil)
            XCTAssertFalse(made.isEmpty, task)
            XCTAssertTrue((1...TaskSummary.maxWords).contains(wordCount(made)), task)
        }
    }
}
