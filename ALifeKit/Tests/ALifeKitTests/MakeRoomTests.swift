import XCTest
@testable import ALifeAPI

/// Pushing aside what is in the way of a new building, as icons make way on
/// the home screen.
final class MakeRoomTests: XCTestCase {
    private func bed(_ id: String, _ area: LotArea) -> LotItem {
        LotItem(id: "garden/\(id).md", category: .plant, kind: "rose", name: id, area: area)
    }

    private func building(_ id: String, _ area: LotArea) -> LotItem {
        LotItem(id: "buildings/\(id).md", category: .building, kind: "shed", name: id, area: area)
    }

    func testAFreeSpotMovesNothing() {
        let area = LotArea(x: 5, y: 5, width: 3, depth: 3)
        let lot = Lot(items: [bed("roses", LotArea(x: 8, y: 5, width: 3))]) // right next to it
        XCTAssertEqual(MakeRoom.arrangement(for: area, on: lot), LotArrangement(area: area))
    }

    func testABedInTheWayIsPushedToTheNearestSpotAwayFromTheMiddle() {
        // x 10 to 14, y 10 to 13, with a rose a little right of its middle.
        let area = LotArea(x: 10, y: 10, width: 5, depth: 4)
        let lot = Lot(items: [bed("rose", LotArea(x: 13, y: 11))])
        // Two tiles right or two up are as near as each other; right pushes
        // it further from the middle.
        XCTAssertEqual(MakeRoom.arrangement(for: area, on: lot)?.moves, ["garden/rose.md": LotArea(x: 15, y: 11)])
    }

    func testSeveralThingsInTheWayEachFindASpotOfTheirOwn() throws {
        let area = LotArea(x: 10, y: 10, width: 5, depth: 4)
        let items = [
            bed("a", LotArea(x: 13, y: 11)),
            bed("b", LotArea(x: 13, y: 12)),
            bed("c", LotArea(x: 10, y: 10, width: 2)),
            building("shed", LotArea(x: 11, y: 12, width: 2, depth: 2)),
            // Where the first of them would otherwise go.
            bed("d", LotArea(x: 15, y: 11)),
        ]
        let arrangement = try XCTUnwrap(MakeRoom.arrangement(for: area, on: Lot(items: items)))
        XCTAssertEqual(Set(arrangement.moves.keys), ["garden/a.md", "garden/b.md", "garden/c.md", "buildings/shed.md"])

        let moved = Array(arrangement.moves.values)
        let stays = items.filter { arrangement.moves[$0.id] == nil }.map(\.area)
        for (index, spot) in moved.enumerated() {
            XCTAssertFalse(spot.overlaps(area), "\(spot)")
            XCTAssertFalse(spot.overlaps(LotPlan.reserved), "\(spot)")
            XCTAssertFalse(stays.contains { $0.overlaps(spot) }, "\(spot)")
            XCTAssertFalse(moved[(index + 1)...].contains { $0.overlaps(spot) }, "\(spot)")
        }
        // Each keeps its size.
        for item in items {
            if let spot = arrangement.moves[item.id] {
                XCTAssertEqual(spot.width, item.width)
                XCTAssertEqual(spot.depth, item.depth)
            }
        }
    }

    func testNothingIsPushedOffTheLotOntoTheOfficeOrOntoABlueprint() throws {
        // In the top left corner: it can only go right or down.
        let corner = try XCTUnwrap(MakeRoom.arrangement(for: LotArea(x: 0, y: 0, width: 3, depth: 3), on: Lot(items: [bed("corner", LotArea(x: 0, y: 0, width: 2, depth: 2))])))
        XCTAssertEqual(corner.moves["garden/corner.md"], LotArea(x: 3, y: 0, width: 2, depth: 2))

        // Just left of the path round the office: not pushed right onto it.
        let reserved = LotPlan.reserved
        let byTheOffice = LotArea(x: reserved.x - 4, y: reserved.y + 2, width: 4, depth: 4)
        let hedge = bed("hedge", LotArea(x: reserved.x - 1, y: reserved.y + 3, width: 1, depth: 2))
        let pushed = try XCTUnwrap(MakeRoom.arrangement(for: byTheOffice, on: Lot(items: [hedge]))?.moves["garden/hedge.md"])
        XCTAssertFalse(pushed.overlaps(reserved))
        XCTAssertFalse(pushed.overlaps(byTheOffice))

        // Where it would go is kept for a blueprint, so it goes elsewhere.
        let area = LotArea(x: 10, y: 10, width: 5, depth: 4)
        let blueprint = Blueprint(id: "B", kind: "shed", name: "Shed", file: "buildings/shed.md", area: LotArea(x: 15, y: 10, width: 2, depth: 4))
        let elsewhere = try XCTUnwrap(MakeRoom.arrangement(for: area, on: Lot(items: [bed("rose", LotArea(x: 13, y: 11))], blueprints: [blueprint]))?.moves["garden/rose.md"])
        XCTAssertFalse(elsewhere.overlaps(blueprint.area))
        XCTAssertFalse(elsewhere.overlaps(area))
    }

    func testItCantGoOnTheOfficeOffTheLotOrOnABlueprint() {
        let lot = Lot(blueprints: [Blueprint(id: "B", kind: "cafe", name: "Cafe", file: "buildings/cafe.md", area: LotArea(x: 2, y: 2, width: 4, depth: 4))])
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 30, y: 28, width: 3, depth: 3), on: lot)) // the office
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 33, y: 36, width: 3, depth: 3), on: lot)) // the path round it
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 62, y: 10, width: 3, depth: 3), on: lot)) // off the edge
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: -1, y: 10, width: 3, depth: 3), on: lot))
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 4, y: 4, width: 3, depth: 3), on: lot)) // the blueprint
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 10, y: 10, width: 17, depth: 3), on: lot)) // too big
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 10, y: 10, width: 0, depth: 3), on: lot))
        XCTAssertNotNil(MakeRoom.arrangement(for: LotArea(x: 6, y: 2, width: 3, depth: 3), on: lot)) // right next to it
    }

    func testOnAFullLotThereIsNowhereToPushAnythingTo() {
        // Sixteen blocks of 16 by 16 tiles cover the whole lot.
        var items: [LotItem] = []
        for row in 0..<4 {
            for column in 0..<4 {
                items.append(building("block-\(row)-\(column)", LotArea(x: column * 16, y: row * 16, width: 16, depth: 16)))
            }
        }
        XCTAssertNil(MakeRoom.arrangement(for: LotArea(x: 2, y: 2, width: 2, depth: 2), on: Lot(items: items)))
    }

    func testTheSameLotAlwaysComesOutTheSame() {
        let area = LotArea(x: 10, y: 10, width: 5, depth: 4)
        let items = [
            bed("a", LotArea(x: 13, y: 11)),
            bed("b", LotArea(x: 13, y: 12)),
            building("shed", LotArea(x: 11, y: 12, width: 2, depth: 2)),
        ]
        let first = MakeRoom.arrangement(for: area, on: Lot(items: items))
        XCTAssertNotNil(first)
        XCTAssertEqual(MakeRoom.arrangement(for: area, on: Lot(items: items)), first)
        XCTAssertEqual(MakeRoom.arrangement(for: area, on: Lot(items: items.reversed())), first)
    }

    func testMovingOnLetsThingsGoHome() throws {
        let rose = bed("rose", LotArea(x: 13, y: 11))
        let lot = Lot(items: [rose])
        let over = try XCTUnwrap(MakeRoom.arrangement(for: LotArea(x: 10, y: 10, width: 5, depth: 4), on: lot))
        XCTAssertNotNil(over.moves[rose.id])
        // A few tiles on, the rose isn't in the way any more, so it stays home.
        let past = try XCTUnwrap(MakeRoom.arrangement(for: LotArea(x: 16, y: 10, width: 5, depth: 4), on: lot))
        XCTAssertNil(past.moves[rose.id])
    }
}
