import XCTest
@testable import ALifeClient

/// How big the app's words are: stepping up and down through the sizes,
/// and never past the smallest or the biggest.
final class TextScaleTests: XCTestCase {
    func testTheLevelsGoUpFromSmallestToBiggestThroughTheUsualSize() {
        XCTAssertEqual(TextScale.levels, TextScale.levels.sorted())
        XCTAssertEqual(Set(TextScale.levels).count, TextScale.levels.count)
        XCTAssertTrue(TextScale.levels.contains(TextScale.normal))
        XCTAssertEqual(TextScale.range, 0.8...2)
    }

    func testBiggerStepsUpThroughEveryLevelAndStopsAtTheBiggest() {
        var scale = TextScale.normal
        var seen: [Double] = []
        for _ in 0..<20 {
            scale = TextScale.bigger(than: scale)
            seen.append(scale)
        }
        XCTAssertEqual(Array(seen.prefix(5)), [1.1, 1.25, 1.5, 1.75, 2])
        XCTAssertEqual(scale, 2)
        XCTAssertFalse(TextScale.canGrow(scale))
    }

    func testSmallerStepsDownThroughEveryLevelAndStopsAtTheSmallest() {
        var scale = TextScale.normal
        var seen: [Double] = []
        for _ in 0..<20 {
            scale = TextScale.smaller(than: scale)
            seen.append(scale)
        }
        XCTAssertEqual(Array(seen.prefix(2)), [0.9, 0.8])
        XCTAssertEqual(scale, 0.8)
        XCTAssertFalse(TextScale.canShrink(scale))
    }

    func testUpAndDownAgainComesBackToWhereItStarted() {
        for level in TextScale.levels.dropFirst().dropLast() {
            XCTAssertEqual(TextScale.smaller(than: TextScale.bigger(than: level)), level)
            XCTAssertEqual(TextScale.bigger(than: TextScale.smaller(than: level)), level)
        }
    }

    func testASizeBetweenLevelsStepsToTheNextLevelEitherWay() {
        XCTAssertEqual(TextScale.bigger(than: 1.3), 1.5)
        XCTAssertEqual(TextScale.smaller(than: 1.3), 1.25)
        // A hair off a level counts as the level.
        XCTAssertEqual(TextScale.bigger(than: 1.1000000001), 1.25)
        XCTAssertEqual(TextScale.smaller(than: 1.0999999999), 1)
    }

    func testOddStoredSizesAreKeptInRange() {
        XCTAssertEqual(TextScale.clamped(10), 2)
        XCTAssertEqual(TextScale.clamped(0), 0.8)
        XCTAssertEqual(TextScale.clamped(-3), 0.8)
        XCTAssertEqual(TextScale.clamped(.nan), 1)
        XCTAssertEqual(TextScale.clamped(.infinity), 1)
        XCTAssertEqual(TextScale.clamped(1.3), 1.3)
        XCTAssertEqual(TextScale.bigger(than: 10), 2)
        XCTAssertEqual(TextScale.smaller(than: 10), 1.75)
        XCTAssertEqual(TextScale.smaller(than: 0), 0.8)
        XCTAssertEqual(TextScale.bigger(than: 0), 0.9)
    }

    func testTheUsualSizeIsNormalAndCanGoEitherWay() {
        XCTAssertTrue(TextScale.isNormal(1))
        XCTAssertTrue(TextScale.isNormal(.nan))
        XCTAssertFalse(TextScale.isNormal(1.1))
        XCTAssertTrue(TextScale.canGrow(1))
        XCTAssertTrue(TextScale.canShrink(1))
    }
}
