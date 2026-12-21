import XCTest
@testable import ALifeAPI
@testable import ALifeClient

/// The office the characters work in: a room each, as many storeys as they
/// need, and their helpers' sheep with them in their rooms.
final class OfficePlanTests: XCTestCase {
    func testThereIsAStoreyOfRoomsForEveryTwoCharactersOverTheLobby() {
        XCTAssertEqual(OfficePlan.storeys(forRooms: 0), 2) // a floor of rooms at least
        XCTAssertEqual(OfficePlan.storeys(forRooms: 1), 2)
        XCTAssertEqual(OfficePlan.storeys(forRooms: 2), 2)
        XCTAssertEqual(OfficePlan.storeys(forRooms: 3), 3)
        XCTAssertEqual(OfficePlan.storeys(forRooms: 6), 4)
        XCTAssertEqual(OfficePlan.storeys(forRooms: 7), 5)
        XCTAssertEqual(OfficePlan.height(forRooms: 6), 4 * OfficePlan.storeyHeight)
    }

    func testEachCharacterHasARoomOfItsOwn() {
        let rooms = (0..<9).map(OfficePlan.room(forSlot:))
        XCTAssertEqual(Set(rooms.map { "\($0.storey) \($0.side)" }).count, rooms.count)
        for (slot, room) in rooms.enumerated() {
            XCTAssertEqual(room.slot, slot)
            XCTAssertEqual(room.storey, 1 + slot / 2)
            XCTAssertEqual(room.side, slot % 2)
            XCTAssertEqual(room.floor, Float(room.storey) * OfficePlan.storeyHeight)
            XCTAssertLessThan(room.storey, OfficePlan.storeys(forRooms: slot + 1))
            // On the office's tiles, and the two on a storey side by side.
            XCTAssertTrue(room.area.tiles.allSatisfy { LotPlan.office.contains(x: $0.x, y: $0.y) })
            XCTAssertEqual(room.area.depth, LotPlan.office.depth)
        }
        XCTAssertFalse(rooms[0].area.overlaps(rooms[1].area))
        XCTAssertEqual(rooms[0].area.xs.upperBound, rooms[1].area.x)
        XCTAssertEqual(rooms[0].area, rooms[2].area) // one storey up
    }

    func testACharacterSitsByItsRoomsFrontWindow() {
        let room = OfficePlan.room(forSlot: 3)
        let desk = room.desk
        XCTAssertTrue(room.contains(desk, margin: 0.5))
        XCTAssertEqual(desk.x, (room.minX + room.maxX) / 2)
        XCTAssertEqual(room.maxY, Float(LotPlan.office.ys.upperBound) - 0.5) // the front of the office
        XCTAssertLessThan(room.maxY - desk.y, 1)
    }

    func testEachRoomTakesItsCharactersColour() {
        let shirts = [0: "#D03030", 1: "#E08020", 3: "#8040C0"]
        let rooms = OfficePlan.rooms(tintedBy: shirts)
        XCTAssertEqual(rooms.map(\.room.slot), [0, 1, 2, 3])
        XCTAssertEqual(rooms.map(\.tint), ["#D03030", "#E08020", nil, "#8040C0"])
        XCTAssertEqual(rooms[3].room, OfficePlan.room(forSlot: 3))
        XCTAssertTrue(OfficePlan.rooms(tintedBy: [Int: String]()).isEmpty)
    }

    func testTheLiftIsAtTheBackOfTheLobby() {
        for slot in 0..<4 {
            let lift = OfficePlan.lift(forSlot: slot)
            XCTAssertEqual(lift.y, LotPlan.office.y + 1) // just inside the back wall
            XCTAssertTrue(LotPlan.office.contains(x: lift.x, y: lift.y))
            XCTAssertTrue(LotPlan.doorway.contains { $0.x == lift.x }) // straight in from the door
        }
        XCTAssertNotEqual(OfficePlan.lift(forSlot: 0).x, OfficePlan.lift(forSlot: 1).x)
    }

    func testTheOfficeHasRoomsToFillItsTopStorey() {
        XCTAssertEqual(OfficePlan.roomSlots(forRooms: 0), 2)
        XCTAssertEqual(OfficePlan.roomSlots(forRooms: 2), 2)
        XCTAssertEqual(OfficePlan.roomSlots(forRooms: 3), 4)
        XCTAssertEqual(OfficePlan.roomSlots(forRooms: 5), 6)
    }

    func testYouStepOutOfTheLiftInsideTheRoomOverTheLift() {
        for slot in 0..<8 {
            let room = OfficePlan.room(forSlot: slot)
            let spot = OfficePlan.liftSpot(in: room)
            let lift = OfficePlan.lift(forSlot: slot)
            XCTAssertEqual(spot, OfficePlan.Spot(x: Float(lift.x), y: Float(lift.y)))
            XCTAssertTrue(OfficePlan.isFree(spot, in: room), "\(slot)")
        }
    }

    func testYouWalkStraightAcrossARoomWhenNothingIsInTheWay() {
        let room = OfficePlan.room(forSlot: 0)
        let end = OfficePlan.Spot(x: 30, y: 28)
        XCTAssertEqual(OfficePlan.way(from: OfficePlan.liftSpot(in: room), to: end, in: room), [end])
        XCTAssertEqual(OfficePlan.freeSpot(near: end, in: room), end)
    }

    func testYouWalkRoundTheDeskAndAStandingWhiteboard() {
        let room = OfficePlan.room(forSlot: 0)
        XCTAssertEqual(OfficePlan.whiteboard(in: room).style, .standing)
        let ways = [
            // From one side of the desk to the other, along the window.
            (OfficePlan.Spot(x: 29, y: 31), OfficePlan.Spot(x: 31, y: 31)),
            // From the lift past the whiteboard into the back corner.
            (OfficePlan.liftSpot(in: room), OfficePlan.Spot(x: 29, y: 26)),
        ]
        for (start, end) in ways {
            XCTAssertTrue(OfficePlan.isFree(start, in: room))
            XCTAssertTrue(OfficePlan.isFree(end, in: room))
            XCTAssertFalse(OfficePlan.canWalk(from: start, to: end, in: room)) // not straight
            let way = OfficePlan.way(from: start, to: end, in: room)
            XCTAssertEqual(way.last, end)
            XCTAssertGreaterThan(way.count, 1)
            for (from, to) in zip([start] + way, way) {
                XCTAssertTrue(OfficePlan.canWalk(from: from, to: to, in: room), "\(from) to \(to)")
            }
        }
    }

    func testHelpersSheepStayInTheirCharactersRoomRoundItsDesk() {
        let room = OfficePlan.room(forSlot: 1)
        let desk = room.desk
        let spots = (0..<8).map { OfficePlan.sheepSpot(in: room, place: $0) }
        XCTAssertEqual(spots.count, Set(spots.map { "\($0.x) \($0.y)" }).count) // none share a spot
        for spot in spots {
            XCTAssertTrue(room.contains(spot, margin: 0.25), "\(spot)")
            XCTAssertLessThanOrEqual(spot.y, desk.y) // not at the desk, in front
            XCTAssertGreaterThan(hypot(spot.x - desk.x, spot.y - desk.y), 0.5) // not on the character
        }
        // The first two right beside it, either side.
        XCTAssertEqual(spots[0].y, desk.y)
        XCTAssertEqual(spots[1].y, desk.y)
        XCTAssertEqual(spots[0].x + spots[1].x, 2 * desk.x, accuracy: 0.001)
        // Nearest first.
        let distances = spots.map { hypot($0.x - desk.x, $0.y - desk.y) }
        XCTAssertTrue(zip(distances, distances.dropFirst()).allSatisfy { $0 <= $1 + 0.001 }, "\(distances)")
        // So many that they run out of room start again.
        let all = OfficePlan.sheepSpots(in: room)
        XCTAssertEqual(OfficePlan.sheepSpot(in: room, place: all.count), spots[0])
    }

    func testSheepStrollAroundTheirRoomWithoutLeavingItOrCrossingTheDesk() {
        let room = OfficePlan.room(forSlot: 0)
        var generator = SystemRandomNumberGenerator()
        for place in 0..<8 {
            var spot = OfficePlan.sheepSpot(in: room, place: place)
            XCTAssertTrue(OfficePlan.isFree(spot, in: room))
            for _ in 0..<200 {
                guard let next = OfficePlan.strollSpot(from: spot, in: room, using: &generator) else { continue }
                XCTAssertTrue(OfficePlan.isFree(next, in: room), "\(next)")
                XCTAssertTrue(OfficePlan.canWalk(from: spot, to: next, in: room))
                spot = next
            }
        }
    }

    func testEachRoomHasAWhiteboardStandingOrOnTheWallInTurn() {
        let boards = (0..<4).map { OfficePlan.whiteboard(in: OfficePlan.room(forSlot: $0)) }
        XCTAssertEqual(boards.map(\.style), [.standing, .onTheWall, .onTheWall, .standing])
        for slot in 0..<8 {
            let room = OfficePlan.room(forSlot: slot)
            let board = OfficePlan.whiteboard(in: room)
            XCTAssertEqual(board, OfficePlan.whiteboard(in: room)) // the same each time
            XCTAssertTrue(room.contains(board.spot), "\(board)")
            // At the back, well away from the desk.
            XCTAssertLessThan(board.spot.y, room.desk.y - 2)
            XCTAssertTrue(board.spot.x - board.width / 2 >= room.minX && board.spot.x + board.width / 2 <= room.maxX, "\(board)")
            if board.style == .onTheWall {
                XCTAssertEqual(board.spot.y, room.minY)
                XCTAssertFalse(board.isInTheWay(of: OfficePlan.Spot(x: board.spot.x, y: board.spot.y + 0.4)))
            } else {
                // In the corner by the partition, which is on the right of
                // the room on the left, and the other way round.
                XCTAssertEqual(board.spot.x > (room.minX + room.maxX) / 2, room.side == 0)
                XCTAssertTrue(board.isInTheWay(of: board.spot))
            }
        }
    }

    func testSheepKeepClearOfAStandingWhiteboard() {
        let room = OfficePlan.room(forSlot: 0)
        let board = OfficePlan.whiteboard(in: room)
        XCTAssertEqual(board.style, .standing)
        XCTAssertFalse(OfficePlan.isFree(board.spot, in: room))
        XCTAssertTrue(OfficePlan.sheepSpots(in: room).allSatisfy { !board.isInTheWay(of: $0) })
        var generator = SystemRandomNumberGenerator()
        var spot = OfficePlan.sheepSpot(in: room, place: 0)
        for _ in 0..<500 {
            guard let next = OfficePlan.strollSpot(from: spot, in: room, using: &generator) else { continue }
            XCTAssertFalse(board.isInTheWay(of: next), "\(next)")
            spot = next
        }
    }

    func testRoomsWithTheirWhiteboardOnTheWallHaveACouchInTheCornerByThePartition() {
        XCTAssertEqual((0..<4).map { OfficePlan.couch(in: OfficePlan.room(forSlot: $0)) != nil }, [false, true, true, false])
        for slot in 0..<8 {
            let room = OfficePlan.room(forSlot: slot)
            guard let couch = OfficePlan.couch(in: room) else {
                XCTAssertEqual(OfficePlan.whiteboard(in: room).style, .standing)
                continue
            }
            XCTAssertEqual(couch, OfficePlan.couch(in: room)) // the same each time
            let middle = (room.minX + room.maxX) / 2
            // At the back, by the partition, with its table towards the
            // middle of the room.
            XCTAssertLessThan(couch.spot.y, room.desk.y - 2)
            XCTAssertEqual(couch.spot.x > middle, room.side == 0)
            XCTAssertLessThan(abs(couch.table.x - middle), abs(couch.spot.x - middle))
            XCTAssertTrue(room.contains(couch.spot) && room.contains(couch.table), "\(couch)")
            // Nobody stands on it, and it leaves the lift free.
            XCTAssertFalse(OfficePlan.isFree(couch.spot, in: room))
            XCTAssertFalse(OfficePlan.isFree(couch.table, in: room))
            XCTAssertTrue(OfficePlan.isFree(OfficePlan.liftSpot(in: room), in: room), "\(slot)")
            XCTAssertTrue(OfficePlan.sheepSpots(in: room).allSatisfy { !couch.isInTheWay(of: $0) })
        }
    }

    func testSheepKeepClearOfTheCouch() {
        let room = OfficePlan.room(forSlot: 1)
        guard let couch = OfficePlan.couch(in: room) else { return XCTFail("No couch in \(room)") }
        var generator = SystemRandomNumberGenerator()
        var spot = OfficePlan.sheepSpot(in: room, place: 0)
        for _ in 0..<500 {
            guard let next = OfficePlan.strollSpot(from: spot, in: room, using: &generator) else { continue }
            XCTAssertFalse(couch.isInTheWay(of: next), "\(next)")
            spot = next
        }
    }

    func testTheWhiteboardSaysWhatWasLastSaidOnOneLineAndCutShort() {
        XCTAssertEqual(OfficePlan.whiteboardText("## Done\n\n- Built the **shed**\n- Planted `roses`"), "Done Built the shed Planted roses")
        XCTAssertEqual(OfficePlan.whiteboardText("Fixed #12."), "Fixed #12.")
        let long = Array(repeating: "words", count: 100).joined(separator: " ")
        let cut = OfficePlan.whiteboardText(long, letters: 40)
        XCTAssertLessThanOrEqual(cut.count, 40)
        XCTAssertTrue(cut.hasSuffix("words…"), cut)
        XCTAssertEqual(OfficePlan.whiteboardText("Short.", letters: 40), "Short.")
    }

    func testSheepCannotStandAtTheDeskOrOutsideTheRoom() {
        let room = OfficePlan.room(forSlot: 1)
        XCTAssertFalse(OfficePlan.isFree(room.desk, in: room))
        XCTAssertFalse(OfficePlan.isFree(OfficePlan.Spot(x: room.minX - 0.1, y: room.desk.y - 1), in: room))
        let left = OfficePlan.Spot(x: room.desk.x - 1, y: room.desk.y)
        let right = OfficePlan.Spot(x: room.desk.x + 1, y: room.desk.y)
        XCTAssertFalse(OfficePlan.canWalk(from: left, to: right, in: room)) // not through the character
    }
}
