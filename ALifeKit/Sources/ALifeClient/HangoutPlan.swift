import ALifeAPI
import Foundation

/// Where the characters go once they're done with their work. If the lot has
/// a restaurant or a cafe, each picks one of them at random and takes a seat
/// inside: in a restaurant, on its ground floor or up on its terrace by the
/// bar. With neither on the lot, they stay on the office's ground floor, in
/// the lobby. Whoever doesn't fit waits in front of the office, on the lawn.
///
/// Spots are in tiles, as on a plan of the lot (see `OfficePlan`), and
/// heights in metres.
public enum HangoutPlan {
    /// A restaurant or a cafe on the lot, to go into after work.
    public struct Place: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Two storeys: a dining room on the ground floor, and a terrace
            /// with a bar at the front of the floor above.
            case restaurant
            /// A single storey.
            case cafe
        }

        /// The file on the lot it comes from, as its `LotItem`'s id.
        public let id: String
        public let kind: Kind
        /// The tiles it stands on.
        public let area: LotArea

        public init(id: String, kind: Kind, area: LotArea) {
            self.id = id
            self.kind = kind
            self.area = area
        }
    }

    /// Where a character sits in a place: a spot on the plan, and the height
    /// of the floor under it.
    public struct Seat: Equatable, Sendable {
        public let spot: OfficePlan.Spot
        public let floor: Float
    }

    /// Where one character spends its time off work.
    public enum Hangout: Equatable, Hashable, Sendable {
        /// The `seat`th of `seats(in:)` in the place whose id is `place`.
        case inside(place: String, seat: Int)
        /// The `index`th of the `lobby` tiles, on the office's ground floor.
        case lobby(Int)
        /// The `index`th of the `front` tiles, on the lawn in front of the
        /// office. Past the last, they start again.
        case front(Int)
    }

    /// How high a restaurant's terrace is above the grass: room under it
    /// for a character, its name and the "!" over its head.
    public static let restaurantStoreyHeight: Float = 1.3

    /// The tiles on the office's ground floor where characters wait when the
    /// lot has nowhere to go out to: along its left and right walls, front
    /// first, clear of the way from the door to the lift.
    public static let lobby: [(x: Int, y: Int)] = {
        let office = LotPlan.office
        let rows = (office.y + 1)..<(office.ys.upperBound - 1)
        return rows.reversed().flatMap { y in [(x: office.x + 1, y: y), (x: office.xs.upperBound - 2, y: y)] }
    }()

    /// The tiles in front of the office where characters wait who don't fit
    /// anywhere else: the lawn.
    public static let front: [(x: Int, y: Int)] = LotPlan.lawn.tiles

    /// The rows of a restaurant's terrace, at the front of the floor above
    /// its dining room: the front half, or all of it if it is only a tile
    /// deep. The room behind it, with the bar against it, has the rest.
    public static func terraceRows(of area: LotArea) -> Range<Int> {
        (area.y + area.depth / 2)..<area.ys.upperBound
    }

    /// The seats in `place`: one in the middle of each of its tiles, and in a
    /// restaurant one on each tile of its terrace too, on the floor above.
    /// Characters sit facing the front.
    public static func seats(in place: Place) -> [Seat] {
        func seat(_ tile: (x: Int, y: Int), floor: Float) -> Seat {
            Seat(spot: OfficePlan.Spot(x: Float(tile.x), y: Float(tile.y)), floor: floor)
        }
        let ground = place.area.tiles.map { seat($0, floor: 0) }
        switch place.kind {
        case .cafe:
            return ground
        case .restaurant:
            let terraceRows = terraceRows(of: place.area)
            let terrace = place.area.tiles.filter { terraceRows.contains($0.y) }
            return ground + terrace.map { seat($0, floor: restaurantStoreyHeight) }
        }
    }

    /// The tiles round `area` to step in and out by, best first: in front of
    /// its door, in the middle of its front, then along its front, its sides
    /// and its back. Only those on the lot; whether one is free to stand on
    /// is up to the front end.
    public static func entrances(of area: LotArea) -> [(x: Int, y: Int)] {
        let door = area.x + (area.width - 1) / 2
        let byDoor = { (a: Int, b: Int) in abs(a - door) < abs(b - door) || (abs(a - door) == abs(b - door) && a < b) }
        let front = area.xs.sorted(by: byDoor).map { (x: $0, y: area.ys.upperBound) }
        let sides = area.ys.reversed().flatMap { y in [(x: area.x - 1, y: y), (x: area.xs.upperBound, y: y)] }
        let back = area.xs.sorted(by: byDoor).map { (x: $0, y: area.y - 1) }
        return (front + sides + back).filter { LotPlan.bounds.contains(x: $0.x, y: $0.y) }
    }

    /// Where each of the `characters` off work goes, by their ids, in the
    /// order they get to choose. One that has a seat in `current` that is
    /// still there keeps it; the others pick one of `places` with a seat
    /// free at random, and a free seat in it at random. With no `places`,
    /// they go to the lobby. Whoever doesn't fit goes in front of the
    /// office, keeping its spot there if it had one.
    public static func hangouts<Generator: RandomNumberGenerator>(
        for characters: [String],
        keeping current: [String: Hangout],
        places: [Place],
        using generator: inout Generator
    ) -> [String: Hangout] {
        let seatCounts = Dictionary(places.map { ($0.id, Self.seats(in: $0).count) }, uniquingKeysWith: { first, _ in first })
        var result: [String: Hangout] = [:]
        var taken: Set<Hangout> = []

        // Those already sitting somewhere that's still there stay put.
        for id in characters {
            guard let hangout = current[id], !taken.contains(hangout) else { continue }
            switch hangout {
            case .inside(let place, let seat):
                guard seat >= 0, seat < seatCounts[place, default: 0] else { continue }
            case .lobby(let index):
                guard places.isEmpty, lobby.indices.contains(index) else { continue }
            case .front:
                continue // they'd rather be inside, if there's room now
            }
            result[id] = hangout
            taken.insert(hangout)
        }

        for id in characters where result[id] == nil {
            let hangout: Hangout
            let free = places.compactMap { place -> (id: String, seats: [Int])? in
                let free = (0..<seatCounts[place.id, default: 0]).filter { !taken.contains(.inside(place: place.id, seat: $0)) }
                return free.isEmpty ? nil : (place.id, free)
            }
            if let place = free.randomElement(using: &generator), let seat = place.seats.randomElement(using: &generator) {
                hangout = .inside(place: place.id, seat: seat)
            } else if places.isEmpty, let index = lobby.indices.first(where: { !taken.contains(.lobby($0)) }) {
                hangout = .lobby(index)
            } else if case .front(let index)? = current[id], index >= 0, !taken.contains(.front(index)) {
                hangout = .front(index)
            } else {
                let index = (0...taken.count).first { !taken.contains(.front($0)) } ?? 0
                hangout = .front(index)
            }
            result[id] = hangout
            taken.insert(hangout)
        }
        return result
    }

    /// The tile in front of the office for the `index`th spot there.
    public static func frontTile(_ index: Int) -> (x: Int, y: Int) {
        front[max(index, 0) % front.count]
    }
}
