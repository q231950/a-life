import XCTest
@testable import ALifeAPI
@testable import ALifeClient

/// Where the characters go once they're done: into a restaurant or a cafe
/// if the lot has one, or else onto the office's ground floor, and in front
/// of the office if they don't fit.
final class HangoutPlanTests: XCTestCase {
    /// The same random choices every time.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let restaurant = HangoutPlan.Place(id: "buildings/luigis.md", kind: .restaurant, area: LotArea(x: 10, y: 10, width: 3, depth: 2))
    private let cafe = HangoutPlan.Place(id: "buildings/beans.md", kind: .cafe, area: LotArea(x: 40, y: 10, width: 2, depth: 1))

    private func names(_ count: Int) -> [String] {
        (0..<count).map { "agent\($0)" }
    }

    func testARestaurantHasASeatOnEachTileAndOnEachTileOfItsTerrace() {
        let seats = HangoutPlan.seats(in: restaurant)
        let ground = seats.filter { $0.floor == 0 }
        let terrace = seats.filter { $0.floor == HangoutPlan.restaurantStoreyHeight }
        XCTAssertEqual(ground.count, 6)
        XCTAssertEqual(terrace.count, 3) // the front row
        XCTAssertEqual(ground.count + terrace.count, seats.count)
        XCTAssertTrue(terrace.allSatisfy { $0.spot.y == 11 })
        for seat in seats {
            XCTAssertTrue(restaurant.area.contains(x: Int(seat.spot.x), y: Int(seat.spot.y)))
        }
        // A restaurant a tile deep is all terrace upstairs.
        XCTAssertEqual(HangoutPlan.terraceRows(of: LotArea(x: 0, y: 5, width: 2, depth: 1)), 5..<6)
    }

    func testASmallCafeHasATableBesideItsAisleWithAChairEitherSide() {
        let seats = HangoutPlan.seats(in: cafe)
        XCTAssertEqual(seats.count, 2)
        XCTAssertTrue(seats.allSatisfy { $0.floor == 0 })
        // Two wide: the aisle down the left, the table on the right.
        XCTAssertEqual(HangoutPlan.cafeAisleColumns(of: cafe.area), [40])
        XCTAssertTrue(seats.allSatisfy { $0.spot.x > 40.4 && $0.spot.x < 41.5 })
        XCTAssertTrue(HangoutPlan.cafeBar(of: cafe.area).isEmpty) // a tile deep
        XCTAssertEqual(HangoutPlan.cafeAisle(of: cafe.area).map { "\($0.x),\($0.y)" }, ["40,10"])
    }

    func testACafeHasAnAisleFromItsDoorToItsBarAndTablesEitherSide() {
        let area = LotArea(x: 20, y: 20, width: 4, depth: 4)
        XCTAssertEqual(HangoutPlan.cafeAisleColumns(of: area), [21, 22])
        XCTAssertEqual(HangoutPlan.cafeBar(of: area).map { "\($0.x),\($0.y)" }, ["21,20", "22,20"])
        XCTAssertEqual(
            HangoutPlan.cafeAisle(of: area).map { "\($0.x),\($0.y)" },
            ["21,21", "22,21", "21,22", "22,22", "21,23", "22,23"]
        )
        // The door is in the middle of the front, in the wall, and the way
        // in from outside comes to it.
        let door = HangoutPlan.cafeDoor(of: area)
        XCTAssertEqual(door.x, 21.5, accuracy: 0.001)
        XCTAssertEqual(door.y, 23.5 - HangoutPlan.cafeWallInset + HangoutPlan.cafeWallThickness / 2, accuracy: 0.001)
        let entrance = HangoutPlan.entrances(of: area).first
        XCTAssertEqual(entrance?.y, 24)
        XCTAssertTrue(HangoutPlan.cafeAisleColumns(of: area).contains(entrance?.x ?? -1))

        // A table either side of the aisle on every row.
        let tables = HangoutPlan.cafeTables(of: area)
        XCTAssertEqual(tables.count, 8)
        XCTAssertEqual(Set(tables.map(\.y)), [20, 21, 22, 23])
        XCTAssertEqual(tables.filter { $0.x < 21 }.count, 4)
        XCTAssertEqual(tables.filter { $0.x > 22 }.count, 4)
    }

    func testTheCafesChairsFaceEachOtherAcrossTheirTablesClearOfTheAisleAndTheWalls() {
        let area = LotArea(x: 20, y: 20, width: 4, depth: 4)
        let seats = HangoutPlan.seats(in: HangoutPlan.Place(id: "buildings/palm.md", kind: .cafe, area: area))
        let tables = HangoutPlan.cafeTables(of: area)
        XCTAssertEqual(seats.count, 2 * tables.count)
        for (index, table) in tables.enumerated() {
            let left = seats[2 * index], right = seats[2 * index + 1]
            XCTAssertEqual(left.spot.y, table.y)
            XCTAssertEqual(right.spot.y, table.y)
            XCTAssertEqual(left.spot.x, table.x - HangoutPlan.cafeChairOffset, accuracy: 0.001)
            XCTAssertEqual(right.spot.x, table.x + HangoutPlan.cafeChairOffset, accuracy: 0.001)
            XCTAssertEqual(left.facing, .pi / 2, accuracy: 0.001) // facing right, at the table
            XCTAssertEqual(right.facing, -.pi / 2, accuracy: 0.001)
        }
        let inside = (Float(area.x) - 0.5 + HangoutPlan.cafeWallInset)...(Float(area.xs.upperBound) - 0.5 - HangoutPlan.cafeWallInset)
        for seat in seats {
            XCTAssertEqual(seat.floor, 0)
            // A chair is a little under half a tile deep, back and all.
            XCTAssertTrue(inside.contains(seat.spot.x - 0.2) && inside.contains(seat.spot.x + 0.2), "\(seat.spot) is in the wall")
            for column in HangoutPlan.cafeAisleColumns(of: area) {
                XCTAssertGreaterThan(abs(seat.spot.x - Float(column)), 0.45, "\(seat.spot) is in the aisle")
            }
        }
    }

    func testCafesOfOtherSizesAreLaidOutTheSameWay() {
        // Odd: the aisle down the middle column, a table either side.
        let three = LotArea(x: 0, y: 0, width: 3, depth: 3)
        XCTAssertEqual(HangoutPlan.cafeAisleColumns(of: three), [1])
        XCTAssertEqual(HangoutPlan.cafeTables(of: three).count, 6)
        // Wider: two tables either side, on every row.
        let six = LotArea(x: 0, y: 0, width: 6, depth: 2)
        XCTAssertEqual(HangoutPlan.cafeAisleColumns(of: six), [2, 3])
        XCTAssertEqual(HangoutPlan.cafeTables(of: six).count, 8)
        XCTAssertEqual(HangoutPlan.cafeAisle(of: six).count, 2) // in front of the bar
        // A tile wide: all aisle and bar, with no room for a table.
        let narrow = LotArea(x: 0, y: 0, width: 1, depth: 3)
        XCTAssertTrue(HangoutPlan.cafeTables(of: narrow).isEmpty)
        XCTAssertEqual(HangoutPlan.cafeAisle(of: narrow).count + HangoutPlan.cafeBar(of: narrow).count, 3)
    }

    func testThePlacesAreEnteredFromInFrontOfTheirDoor() {
        let entrances = HangoutPlan.entrances(of: restaurant.area)
        XCTAssertEqual(entrances.first?.x, 11)
        XCTAssertEqual(entrances.first?.y, 12)
        for tile in entrances {
            XCTAssertFalse(restaurant.area.contains(x: tile.x, y: tile.y))
            let beside = (restaurant.area.x - 1...restaurant.area.xs.upperBound).contains(tile.x)
                && (restaurant.area.y - 1...restaurant.area.ys.upperBound).contains(tile.y)
            XCTAssertTrue(beside)
        }
        // Not off the edge of the lot.
        let corner = HangoutPlan.entrances(of: LotArea(x: 0, y: LotPlan.depth - 2, width: 2, depth: 2))
        XCTAssertFalse(corner.isEmpty)
        XCTAssertTrue(corner.allSatisfy { LotPlan.bounds.contains(x: $0.x, y: $0.y) })
    }

    func testTheLobbyIsOnTheOfficesGroundFloorOutOfTheWay() {
        let office = LotPlan.office
        XCTAssertEqual(HangoutPlan.lobby.count, 8)
        for tile in HangoutPlan.lobby {
            // Inside its walls, and not in the way to the lift.
            XCTAssertTrue(office.xs.dropFirst().dropLast().contains(tile.x))
            XCTAssertTrue(office.ys.dropFirst().dropLast().contains(tile.y))
            XCTAssertFalse(LotPlan.doorway.contains { $0.x == tile.x })
            XCTAssertFalse((0..<4).contains { OfficePlan.lift(forSlot: $0) == tile })
        }
        XCTAssertEqual(Set(HangoutPlan.lobby.map { "\($0.x),\($0.y)" }).count, 8)
    }

    func testWithNowhereToGoTheyStayInTheLobbyAndTheRestWaitInFront() {
        var generator = SeededGenerator(state: 1)
        let hangouts = HangoutPlan.hangouts(for: names(10), keeping: [:], places: [], using: &generator)
        XCTAssertEqual((0..<8).map { hangouts["agent\($0)"] }, (0..<8).map { .lobby($0) })
        XCTAssertEqual(hangouts["agent8"], .front(0))
        XCTAssertEqual(hangouts["agent9"], .front(1))
    }

    func testTheyGoIntoTheRestaurantOrTheCafeAtRandom() {
        var places: Set<String> = []
        for seed in 0..<40 {
            var generator = SeededGenerator(state: UInt64(seed))
            let hangouts = HangoutPlan.hangouts(for: names(3), keeping: [:], places: [restaurant, cafe], using: &generator)
            XCTAssertEqual(Set(hangouts.values).count, 3) // a seat each
            for case .inside(let place, let seat) in hangouts.values {
                places.insert(place)
                let count = HangoutPlan.seats(in: place == cafe.id ? cafe : restaurant).count
                XCTAssertTrue((0..<count).contains(seat))
            }
            XCTAssertTrue(hangouts.values.allSatisfy { if case .inside = $0 { true } else { false } })
        }
        XCTAssertEqual(places, [restaurant.id, cafe.id])
    }

    func testWhoeverDoesntFitWaitsInFrontOfTheOffice() {
        var generator = SeededGenerator(state: 7)
        // Two seats in the cafe, and nowhere else: never the lobby.
        let hangouts = HangoutPlan.hangouts(for: names(5), keeping: [:], places: [cafe], using: &generator)
        let inside = hangouts.values.filter { if case .inside = $0 { true } else { false } }
        XCTAssertEqual(Set(inside), [.inside(place: cafe.id, seat: 0), .inside(place: cafe.id, seat: 1)])
        XCTAssertEqual(Set(hangouts.values.filter { !inside.contains($0) }), [.front(0), .front(1), .front(2)])
    }

    func testTheyKeepTheirSeatsAndMoveWhenTheirPlaceGoes() {
        var generator = SeededGenerator(state: 3)
        let first = HangoutPlan.hangouts(for: names(4), keeping: [:], places: [restaurant, cafe], using: &generator)
        // Still there: nobody moves, though someone else comes along.
        let again = HangoutPlan.hangouts(for: names(5), keeping: first, places: [restaurant, cafe], using: &generator)
        for name in names(4) {
            XCTAssertEqual(again[name], first[name])
        }
        // The cafe goes: those in it go to the restaurant.
        let without = HangoutPlan.hangouts(for: names(5), keeping: again, places: [restaurant], using: &generator)
        for hangout in without.values {
            guard case .inside(let place, _) = hangout else { return XCTFail("\(hangout) isn't in the restaurant") }
            XCTAssertEqual(place, restaurant.id)
        }
        XCTAssertEqual(Set(without.values).count, 5)
    }

    func testTheyLeaveTheLobbyForAPlaceOnceThereIsOne() {
        var generator = SeededGenerator(state: 5)
        let lobby = HangoutPlan.hangouts(for: names(2), keeping: [:], places: [], using: &generator)
        let out = HangoutPlan.hangouts(for: names(2), keeping: lobby, places: [cafe], using: &generator)
        XCTAssertEqual(Set(out.values), [.inside(place: cafe.id, seat: 0), .inside(place: cafe.id, seat: 1)])
    }

    func testThoseWaitingInFrontGoInOnceASeatIsFree() {
        var generator = SeededGenerator(state: 9)
        let full = HangoutPlan.hangouts(for: names(3), keeping: [:], places: [cafe], using: &generator)
        let waiting = names(3).first { if case .front = full[$0] { true } else { false } }!
        // One of those inside goes back to work.
        let leaving = names(3).first { $0 != waiting }!
        let later = HangoutPlan.hangouts(for: names(3).filter { $0 != leaving }, keeping: full, places: [cafe], using: &generator)
        XCTAssertEqual(later[waiting], full[leaving])
        XCTAssertNil(later[leaving])
    }
}
