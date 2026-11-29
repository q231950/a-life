import XCTest
@testable import ALifeAPI
@testable import ALifeClient

/// Your way about the lot and up to the characters' rooms: in at the door,
/// up the lift, and round the desk, and out again the same way round.
final class VisitTests: XCTestCase {
    func testOnTheLotYouWalkStraightThere() {
        XCTAssertEqual(Visit.legs(from: .lot, toTileX: 10, y: 12), [.walkOnLot(x: 10, y: 12)])
    }

    func testYouGoUpToARoomByTheLiftAtTheBackOfTheLobby() {
        let room = OfficePlan.room(forSlot: 2)
        let spot = OfficePlan.Spot(x: 30, y: 28)
        XCTAssertTrue(OfficePlan.isFree(spot, in: room))
        let lift = OfficePlan.lift(forSlot: 2)
        XCTAssertEqual(Visit.legs(from: .lot, to: spot, in: room), [
            .walkOnLot(x: lift.x, y: lift.y),
            .ride(from: .lot, to: .room(room)),
            .walkInRoom(room, to: spot),
        ])
        // Which is inside the office, straight in from the door.
        XCTAssertTrue(LotPlan.office.contains(x: lift.x, y: lift.y))
        XCTAssertTrue(LotPlan.doorway.contains { $0.x == lift.x })
    }

    func testYouComeBackDownByTheLiftTheSameWayRound() {
        let room = OfficePlan.room(forSlot: 1)
        XCTAssertEqual(Visit.legs(from: .room(room), toTileX: 5, y: 40), [
            .walkInRoom(room, to: OfficePlan.liftSpot(in: room)),
            .ride(from: .room(room), to: .lot),
            .walkOnLot(x: 5, y: 40),
        ])
    }

    func testInTheSameRoomYouJustWalkAcrossIt() {
        let room = OfficePlan.room(forSlot: 0)
        let spot = OfficePlan.Spot(x: 29, y: 29)
        XCTAssertEqual(Visit.legs(from: .room(room), to: spot, in: room), [.walkInRoom(room, to: spot)])
    }

    func testFromOneRoomToAnotherYouTakeTheLift() {
        let here = OfficePlan.room(forSlot: 0)
        let there = OfficePlan.room(forSlot: 3)
        let spot = OfficePlan.Spot(x: 33, y: 28)
        XCTAssertEqual(Visit.legs(from: .room(here), to: spot, in: there), [
            .walkInRoom(here, to: OfficePlan.liftSpot(in: here)),
            .ride(from: .room(here), to: .room(there)),
            .walkInRoom(there, to: spot),
        ])
    }

    func testATapOnTheDeskTakesYouBesideIt() {
        let room = OfficePlan.room(forSlot: 0)
        let desk = OfficePlan.Spot(x: room.desk.x, y: room.desk.y + 0.4)
        XCTAssertFalse(OfficePlan.isFree(desk, in: room))
        guard case .walkInRoom(let shown, let spot)? = Visit.legs(from: .room(room), to: desk, in: room).last else {
            return XCTFail("No walk in the room")
        }
        XCTAssertEqual(shown, room)
        XCTAssertTrue(OfficePlan.isFree(spot, in: room), "\(spot)")
        XCTAssertLessThan(hypot(spot.x - desk.x, spot.y - desk.y), 1)
    }
}
