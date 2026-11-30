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

    func testACafeHasASeatOnEachTile() {
        let seats = HangoutPlan.seats(in: cafe)
        XCTAssertEqual(seats.count, 2)
        XCTAssertTrue(seats.allSatisfy { $0.floor == 0 })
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
