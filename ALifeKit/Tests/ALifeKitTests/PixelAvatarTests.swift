import XCTest
@testable import ALifeClient

/// The pixel-art avatars: eight robots and eight monsters, each a well-formed
/// square grid of ink and blank, with a name of its own.
final class PixelAvatarTests: XCTestCase {
    func testThereAreEightRobotsAndEightMonsters() {
        XCTAssertEqual(PixelAvatar.robots.count, 8)
        XCTAssertEqual(PixelAvatar.monsters.count, 8)
        XCTAssertTrue(PixelAvatar.robots.allSatisfy { $0.kind == .robot })
        XCTAssertTrue(PixelAvatar.monsters.allSatisfy { $0.kind == .monster })
        XCTAssertEqual(PixelAvatar.all.map(\.name), (PixelAvatar.robots + PixelAvatar.monsters).map(\.name))
        XCTAssertEqual(PixelAvatar.all(.robot).map(\.name), PixelAvatar.robots.map(\.name))
        XCTAssertEqual(PixelAvatar.all(.monster).map(\.name), PixelAvatar.monsters.map(\.name))
    }

    func testEveryGridIsSquareWithEveryRowTheSameWidth() {
        for avatar in PixelAvatar.all {
            XCTAssertEqual(avatar.height, PixelAvatar.side, "\(avatar.name) has \(avatar.height) rows")
            for (y, row) in avatar.rows.enumerated() {
                XCTAssertEqual(row.count, PixelAvatar.side, "\(avatar.name)'s row \(y) is \(row.count) wide")
            }
            XCTAssertEqual(avatar.width, PixelAvatar.side, avatar.name)
        }
    }

    func testEveryGridIsOnlyInkAndBlank() {
        let allowed: Set<Character> = [PixelAvatar.ink, PixelAvatar.blank]
        for avatar in PixelAvatar.all {
            for (y, row) in avatar.rows.enumerated() {
                XCTAssertTrue(Set(row).isSubset(of: allowed), "\(avatar.name)'s row \(y) is \(row)")
            }
        }
    }

    func testEveryAvatarHasSomeInkButIsNotAllInk() {
        let area = PixelAvatar.side * PixelAvatar.side
        for avatar in PixelAvatar.all {
            XCTAssertGreaterThan(avatar.pixels.count, 0, avatar.name)
            XCTAssertLessThan(avatar.pixels.count, area, avatar.name)
        }
    }

    func testNamesAreUniqueWhateverTheirCase() {
        let names = PixelAvatar.all.map { $0.name.lowercased() }
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertTrue(PixelAvatar.all.allSatisfy { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    func testNoTwoAvatarsLookTheSame() {
        let grids = PixelAvatar.all.map(\.rows)
        XCTAssertEqual(Set(grids).count, grids.count)
    }

    func testPixelsAreTheInkedOnesFromTheTopLeft() {
        let avatar = PixelAvatar(name: "Dot", kind: .robot, rows: ["#..", "..#", "..."])
        XCTAssertEqual(avatar.pixels, [
            PixelAvatar.Pixel(x: 0, y: 0),
            PixelAvatar.Pixel(x: 2, y: 1),
        ])
    }

    func testAnAvatarIsFoundByItsNameWhateverItsCase() {
        XCTAssertEqual(PixelAvatar.named("bolt")?.name, "Bolt")
        XCTAssertEqual(PixelAvatar.named("FANG")?.kind, .monster)
        XCTAssertNil(PixelAvatar.named("Nobody"))
    }
}
