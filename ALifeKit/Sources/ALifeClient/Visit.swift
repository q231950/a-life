/// Your way about the lot and up to the characters' rooms in the office, as
/// a front end plans it. On the lot, the lobby included, you walk on its
/// floor plan. To get into a room you walk in at the door to the lift at the
/// back of the lobby, ride up out of sight, step out at the back of the room
/// and walk round its desk to where you're going; and out again the same
/// way round. It doesn't walk you anywhere; it says which legs your way has.
public enum Visit {
    /// Somewhere you can be.
    public enum Place: Equatable, Sendable {
        /// On the lot, the office's lobby included.
        case lot
        /// In a character's room, upstairs in the office.
        case room(OfficePlan.Room)
    }

    /// A part of your way.
    public enum Leg: Equatable, Sendable {
        /// A walk on the lot's floor plan to the tile `x` across and `y` down.
        case walkOnLot(x: Int, y: Int)
        /// A walk across a room to a spot in it, round what stands there
        /// (see `OfficePlan.way`).
        case walkInRoom(OfficePlan.Room, to: OfficePlan.Spot)
        /// A ride in the lift, out of sight, stepping out by the lift: at
        /// the back of the room you go to (`OfficePlan.liftSpot`), or in the
        /// lobby on the lift's tile for the room you come from.
        case ride(from: Place, to: Place)
    }

    /// How long a ride in the lift takes, in seconds: as long as a
    /// character's.
    public static let rideDuration = Commute.rideDuration

    /// The legs of your way from `place` to the tile `x` across and `y`
    /// down on the lot.
    public static func legs(from place: Place, toTileX x: Int, y: Int) -> [Leg] {
        switch place {
        case .lot:
            return [.walkOnLot(x: x, y: y)]
        case .room(let room):
            return [
                .walkInRoom(room, to: OfficePlan.liftSpot(in: room)),
                .ride(from: place, to: .lot),
                .walkOnLot(x: x, y: y),
            ]
        }
    }

    /// The legs of your way from `place` to `spot` in `room`, or the free
    /// spot nearest it if something stands there (see
    /// `OfficePlan.freeSpot`).
    public static func legs(from place: Place, to spot: OfficePlan.Spot, in room: OfficePlan.Room) -> [Leg] {
        let goal = OfficePlan.freeSpot(near: spot, in: room)
        switch place {
        case .lot:
            let lift = OfficePlan.lift(forSlot: room.slot)
            return [
                .walkOnLot(x: lift.x, y: lift.y),
                .ride(from: place, to: .room(room)),
                .walkInRoom(room, to: goal),
            ]
        case .room(let here) where here == room:
            return [.walkInRoom(room, to: goal)]
        case .room(let here):
            return [
                .walkInRoom(here, to: OfficePlan.liftSpot(in: here)),
                .ride(from: place, to: .room(room)),
                .walkInRoom(room, to: goal),
            ]
        }
    }
}
