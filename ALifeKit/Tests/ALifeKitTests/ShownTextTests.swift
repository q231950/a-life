import Foundation
import XCTest
@testable import ALifeClient

/// How the panel shows a conversation's Markdown.
final class ShownTextTests: XCTestCase {
    func testPlainTextIsShownAsItIs() {
        let text = "mv ./shed ./lot/north-corner"
        XCTAssertEqual(String(ShownText.from(text).characters), text)
    }

    func testLineBreaksAndIndentsAreKept() {
        let text = "First line\n  second line\n\nthird line"
        XCTAssertEqual(String(ShownText.from(text).characters), text)
    }

    func testNothingIsShownForNothing() {
        XCTAssertEqual(String(ShownText.from("").characters), "")
    }

    #if canImport(Darwin)
    func testBoldLosesItsMarksAndIsShownBold() {
        let shown = ShownText.from("Built **the barn**")
        XCTAssertEqual(String(shown.characters), "Built the barn")
        XCTAssertTrue(shown.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    }

    func testCodeIsShownAsCode() {
        let shown = ShownText.from("Wrote `garden/roses.md`")
        XCTAssertEqual(String(shown.characters), "Wrote garden/roses.md")
        XCTAssertTrue(shown.runs.contains { $0.inlinePresentationIntent == .code })
    }

    func testLinksCanBeFollowed() {
        let shown = ShownText.from("See [the docs](https://example.com/docs)")
        XCTAssertEqual(String(shown.characters), "See the docs")
        XCTAssertTrue(shown.runs.contains { $0.link == URL(string: "https://example.com/docs") })
    }

    func testHeadingsAndListsAreLeftAsWritten() {
        let text = "# Plan\n- build a barn\n- plant roses"
        XCTAssertEqual(String(ShownText.from(text).characters), text)
    }
    #endif
}
