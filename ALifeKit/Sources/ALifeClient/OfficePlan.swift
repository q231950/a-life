import ALifeAPI
import Foundation

/// The office the characters work in, on its tiles in the middle of
/// the lot: a lobby on the ground floor, with the door at the front and a
/// lift at the back, and above it a storey for every two characters, each
/// with a room of its own on the left or the right. A character takes the
/// lift up to its room while it works, and sits at its desk by the front
/// window, where you can see it through the glass, with its helpers' sheep
/// round it. You can take the lift up and walk about the rooms too (see
/// `Visit`).
///
/// Spots in the office are in tiles, as on a plan of the lot: x across and y
/// down, so that the middle of tile (31, 27) is at x 31, y 27, and the
/// office's front edge is at y 31.5. Heights are in metres.
public enum OfficePlan {
    /// A spot on the plan, in tiles; it needn't be the middle of one.
    public struct Spot: Equatable, Sendable {
        public var x: Float
        public var y: Float

        public init(x: Float, y: Float) {
            self.x = x
            self.y = y
        }
    }

    /// One character's room.
    public struct Room: Equatable, Sendable {
        /// The slot of the character it belongs to.
        public let slot: Int
        /// Which storey it is on: 1 for the first floor, over the lobby.
        public let storey: Int
        /// 0 for the room on the left, 1 for the one on the right.
        public let side: Int
        /// The tiles under it.
        public let area: LotArea
        /// The height of its floor above the grass.
        public let floor: Float

        /// Its walls' inner faces on the plan: from `minX` to `maxX` across,
        /// and from `minY` at the back to `maxY` at the front window.
        public var minX: Float { Float(area.x) - 0.5 }
        public var maxX: Float { Float(area.xs.upperBound) - 0.5 }
        public var minY: Float { Float(area.y) - 0.5 }
        public var maxY: Float { Float(area.ys.upperBound) - 0.5 }

        /// Where its character sits, facing the front window.
        public var desk: Spot {
            Spot(x: (minX + maxX) / 2, y: maxY - OfficePlan.deskSetBack)
        }

        /// Whether `spot` is inside it, at least `margin` from its walls.
        public func contains(_ spot: Spot, margin: Float = 0) -> Bool {
            spot.x >= minX + margin && spot.x <= maxX - margin && spot.y >= minY + margin && spot.y <= maxY - margin
        }
    }

    /// The whiteboard in a character's room, where it writes up the last
    /// thing it said.
    public struct Whiteboard: Equatable, Sendable {
        /// How it is put up.
        public enum Style: Equatable, Sendable {
            /// On legs of its own, in the back corner by the partition.
            case standing
            /// Hung on the back wall, over the sheep's heads.
            case onTheWall
        }

        public let style: Style
        /// The middle of the board on the plan.
        public let spot: Spot
        /// How wide its board is, in metres.
        public let width: Float
        /// How far it is turned about the vertical, in radians: 0 faces the
        /// front window, more turns it towards larger x, and less towards
        /// smaller.
        public let turn: Float

        /// Whether it stands in the way of a sheep at `spot`: a standing
        /// one, with the corner behind it, while one on the wall is over
        /// the sheep's heads.
        public func isInTheWay(of spot: Spot) -> Bool {
            guard style == .standing else { return false }
            return abs(spot.x - self.spot.x) < width / 2 + OfficePlan.sheepMargin
                && spot.y < self.spot.y + OfficePlan.whiteboardStandDepth / 2 + OfficePlan.sheepMargin
        }
    }

    /// The couch in a character's room, where there is one: against the
    /// back wall in the corner by the partition, facing the front window,
    /// with a little round table at its end.
    public struct Couch: Equatable, Sendable {
        /// The middle of it on the plan.
        public let spot: Spot
        /// How wide it is, along the back wall, in tiles.
        public let width: Float
        /// Which way along the back wall its table stands from it: 1
        /// towards larger x, and -1 towards smaller.
        public let tableSide: Float

        /// How deep it is, from the back wall forward, in tiles.
        public static let depth: Float = 0.5
        /// How wide its table is, and how far the table's middle is from
        /// the couch's end, in tiles.
        public static let tableWidth: Float = 0.3
        static let tableGap: Float = 0.22

        /// The middle of its table on the plan.
        public var table: Spot {
            Spot(x: spot.x + tableSide * (width / 2 + Couch.tableGap), y: spot.y - Couch.depth / 2 + Couch.tableWidth / 2 + 0.03)
        }

        /// Whether it, or its table, stands in the way of a sheep, or you,
        /// at `spot`.
        public func isInTheWay(of spot: Spot) -> Bool {
            let offset = spot.x - self.spot.x
            let reach = offset * tableSide > 0 ? width / 2 + Couch.tableGap + Couch.tableWidth / 2 : width / 2
            return abs(offset) < reach + OfficePlan.sheepMargin
                && spot.y < self.spot.y + Couch.depth / 2 + OfficePlan.sheepMargin
        }
    }

    /// The tiles the office stands on.
    public static let footprint = LotPlan.office
    /// How tall each storey is, from floor to floor: room for a character,
    /// its name and the "!" over its head while it waits for you.
    public static let storeyHeight: Float = 1.75
    /// Rooms side by side on each storey.
    public static let roomsPerStorey = 2
    /// How far back from the front window a character sits.
    static let deskSetBack: Float = 0.9
    /// How close to a room's walls a helper's sheep stands, and to its
    /// character.
    static let sheepMargin: Float = 0.3
    static let sheepRoom: Float = 0.55
    /// How far a sheep strolls from where it is in one go, and how close it
    /// comes to the desk and the character at it, in tiles.
    static let sheepStroll: Float = 2
    static let deskReach: Float = 0.5
    /// How deep a standing whiteboard's feet are, front to back, in tiles.
    public static let whiteboardStandDepth: Float = 0.4
    /// About how many letters fit on a whiteboard.
    public static let whiteboardLetters = 240

    /// The storeys for `rooms` rooms: the lobby, and as many floors of rooms
    /// over it as they need, one at least.
    public static func storeys(forRooms rooms: Int) -> Int {
        1 + max(1, (rooms + roomsPerStorey - 1) / roomsPerStorey)
    }

    /// How tall the office is with `rooms` rooms, up to its roof.
    public static func height(forRooms rooms: Int) -> Float {
        Float(storeys(forRooms: rooms)) * storeyHeight
    }

    /// How many rooms an office built for `rooms` rooms has in all,
    /// counting the ones nobody has yet on its top storey.
    public static func roomSlots(forRooms rooms: Int) -> Int {
        (storeys(forRooms: rooms) - 1) * roomsPerStorey
    }

    /// The room for the character in `slot`: the first two on the first
    /// floor, left then right, the next two on the floor above, and so on.
    public static func room(forSlot slot: Int) -> Room {
        let slot = max(slot, 0)
        let storey = 1 + slot / roomsPerStorey
        let side = slot % roomsPerStorey
        let width = footprint.width / roomsPerStorey
        let area = LotArea(x: footprint.x + side * width, y: footprint.y, width: width, depth: footprint.depth)
        return Room(slot: slot, storey: storey, side: side, area: area, floor: Float(storey) * storeyHeight)
    }

    /// The rooms of an office with a room for each slot in `tints`, from
    /// slot 0 up to the highest, each with its character's tint (the colour
    /// of its shirt), or `nil` for a room nobody has at the moment.
    public static func rooms<Tint>(tintedBy tints: [Int: Tint]) -> [(room: Room, tint: Tint?)] {
        let count = (tints.keys.max() ?? -1) + 1
        return (0..<count).map { (room: room(forSlot: $0), tint: tints[$0]) }
    }

    /// The tile at the back of the lobby where the character in `slot`
    /// steps into the lift, and steps out again.
    public static func lift(forSlot slot: Int) -> (x: Int, y: Int) {
        let middle = footprint.x + footprint.width / 2
        return (x: middle - 1 + max(slot, 0) % 2, y: footprint.y + 1)
    }

    /// The whiteboard in `room`: standing in the back corner by the
    /// partition in every other room, and on the back wall in the rest,
    /// so that the rooms on a storey, and the rooms over each other, have
    /// one of each.
    public static func whiteboard(in room: Room) -> Whiteboard {
        if (room.storey + room.side) % 2 == 1 {
            // In the corner away from the plant, turned a little towards the room.
            let inward: Float = room.side == 0 ? 1 : -1
            return Whiteboard(
                style: .standing,
                spot: Spot(x: (room.side == 0 ? room.maxX : room.minX) - inward * 0.8, y: room.minY + 0.6),
                width: 0.9,
                turn: -inward * 0.35
            )
        }
        return Whiteboard(style: .onTheWall, spot: Spot(x: (room.minX + room.maxX) / 2, y: room.minY), width: 1.1, turn: 0)
    }

    /// The couch in `room`, if it has one: in the rooms whose whiteboard is
    /// on the wall, in the back corner by the partition that a standing
    /// whiteboard takes in the others, with its table towards the middle
    /// of the room. It keeps clear of where you step out of the lift.
    public static func couch(in room: Room) -> Couch? {
        guard whiteboard(in: room).style == .onTheWall else { return nil }
        let intoRoom: Float = room.side == 0 ? -1 : 1 // from the partition
        let partition = room.side == 0 ? room.maxX : room.minX
        let width: Float = 0.95
        return Couch(
            spot: Spot(x: partition + intoRoom * (0.06 + width / 2), y: room.minY + 0.07 + Couch.depth / 2),
            width: width,
            tableSide: intoRoom
        )
    }

    /// What goes on a whiteboard of what its character last said: on one
    /// line, without Markdown's marks, and cut short with "…" past
    /// `letters`.
    public static func whiteboardText(_ said: String, letters: Int = whiteboardLetters) -> String {
        var text = said
        for mark in ["**", "__", "`"] {
            text = text.replacingOccurrences(of: mark, with: "")
        }
        // A heading's hashes, and a list's dashes, at the start of a line.
        let lines = text.split(whereSeparator: \.isNewline).map { line in
            line.drop(while: { $0 == " " }).drop(while: { $0 == "#" || $0 == "-" || $0 == "*" })
        }
        text = lines.flatMap { $0.split(whereSeparator: \.isWhitespace) }.joined(separator: " ")
        guard text.count > letters, letters > 1 else { return text }
        var cut = String(text.prefix(letters - 1))
        // At the end of a word, if there is one not too far back.
        if let space = cut.lastIndex(of: " "), cut.distance(from: space, to: cut.endIndex) < 20 {
            cut = String(cut[..<space])
        }
        while let last = cut.last, last.isWhitespace || [",", ";", ":", "."].contains(last) {
            cut.removeLast()
        }
        return cut + "…"
    }

    /// Where the `place`th of a character's helpers' sheep stands in its
    /// room: round the desk, nearest first, inside the walls and out of the
    /// character's way. Past the last free spot, they start again.
    public static func sheepSpot(in room: Room, place: Int) -> Spot {
        let spots = sheepSpots(in: room)
        guard !spots.isEmpty else { return room.desk }
        return spots[max(place, 0) % spots.count]
    }

    /// The spots for sheep in `room`, on a grid round the desk, nearest first.
    static func sheepSpots(in room: Room) -> [Spot] {
        let desk = room.desk
        func spot(_ step: (column: Int, row: Int)) -> Spot {
            Spot(x: desk.x + Float(step.column) * sheepRoom, y: desk.y + Float(step.row) * sheepRoom)
        }
        // Beside the character and behind it, but not on it, nor at the
        // desk between it and the window, nor by a standing whiteboard or
        // on the couch.
        let board = whiteboard(in: room)
        let sofa = couch(in: room)
        let steps = (-12...0).flatMap { row in (-8...8).map { (column: $0, row: row) } }.filter {
            ($0.row < 0 || $0.column != 0) && room.contains(spot($0), margin: sheepMargin)
                && !board.isInTheWay(of: spot($0)) && sofa?.isInTheWay(of: spot($0)) != true
        }
        // Nearest first; of two as near, the one further forward, then the left.
        return steps.sorted {
            let a = $0.column * $0.column + $0.row * $0.row, b = $1.column * $1.column + $1.row * $1.row
            if a != b { return a < b }
            if $0.row != $1.row { return $0.row > $1.row }
            return $0.column < $1.column
        }.map(spot)
    }

    /// Whether a sheep, or you, can stand on `spot` in `room`: inside its
    /// walls, and not at the desk, nor on the character at it, nor by a
    /// standing whiteboard, nor on the couch or its table.
    public static func isFree(_ spot: Spot, in room: Room) -> Bool {
        let desk = room.desk
        let atDesk = abs(spot.x - desk.x) < deskReach && spot.y > desk.y - deskReach
        return room.contains(spot, margin: sheepMargin) && !atDesk && !whiteboard(in: room).isInTheWay(of: spot)
            && couch(in: room)?.isInTheWay(of: spot) != true
    }

    /// Whether a sheep, or you, can walk straight from `start` to `end` in
    /// `room` without leaving it or going through the desk.
    public static func canWalk(from start: Spot, to end: Spot, in room: Room) -> Bool {
        let steps = 12
        return (0...steps).allSatisfy { step in
            let t = Float(step) / Float(steps)
            return isFree(Spot(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), in: room)
        }
    }

    // MARK: Your visits

    /// Where you step out of the lift into `room`, and step into it again:
    /// at the back of the room, over the tile in the lobby where the lift
    /// for it is.
    public static func liftSpot(in room: Room) -> Spot {
        let foot = lift(forSlot: room.slot)
        return Spot(x: Float(foot.x), y: Float(foot.y))
    }

    /// The spot in `room` nearest `spot` that you can stand on: `spot`
    /// itself if it is free, or else the nearest one round it that is, so
    /// that a tap on the desk takes you beside it rather than onto its
    /// character.
    public static func freeSpot(near spot: Spot, in room: Room) -> Spot {
        guard !isFree(spot, in: room) else { return spot }
        return walkSpots(in: room).min { gap($0, spot) < gap($1, spot) } ?? liftSpot(in: room)
    }

    /// Your way across `room` from `start` to `end`, round the desk and a
    /// standing whiteboard: the spots to walk to in turn, the last of them
    /// `end`. Straight there if nothing is in the way, or else by way of the
    /// spot that makes the way shortest.
    public static func way(from start: Spot, to end: Spot, in room: Room) -> [Spot] {
        if canWalk(from: start, to: end, in: room) { return [end] }
        let detours = walkSpots(in: room).filter { canWalk(from: start, to: $0, in: room) && canWalk(from: $0, to: end, in: room) }
        guard let detour = detours.min(by: { gap(start, $0) + gap($0, end) < gap(start, $1) + gap($1, end) }) else { return [end] }
        return [detour, end]
    }

    /// The free spots in `room`, on a grid a quarter of a tile apart.
    static func walkSpots(in room: Room) -> [Spot] {
        let step: Float = 0.25
        let columns = Int(((room.maxX - room.minX - 2 * sheepMargin) / step).rounded(.down))
        let rows = Int(((room.maxY - room.minY - 2 * sheepMargin) / step).rounded(.down))
        let spots = (0...rows).flatMap { row in
            (0...columns).map { column in
                Spot(x: room.minX + sheepMargin + Float(column) * step, y: room.minY + sheepMargin + Float(row) * step)
            }
        }
        return spots.filter { isFree($0, in: room) }
    }

    /// How far apart two spots are, in tiles.
    private static func gap(_ a: Spot, _ b: Spot) -> Float {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Somewhere for a sheep at `spot` to stroll to next, a little way off
    /// and straight on, or `nil` if it finds nowhere.
    public static func strollSpot<Generator: RandomNumberGenerator>(
        from spot: Spot, in room: Room, using generator: inout Generator
    ) -> Spot? {
        for _ in 0..<12 {
            let angle = Float.random(in: 0..<(2 * .pi), using: &generator)
            let distance = Float.random(in: 0.5...sheepStroll, using: &generator)
            let target = Spot(x: spot.x + cos(angle) * distance, y: spot.y + sin(angle) * distance)
            if canWalk(from: spot, to: target, in: room) {
                return target
            }
        }
        return nil
    }
}
