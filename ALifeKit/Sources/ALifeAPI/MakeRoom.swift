import Foundation

/// Where everything on the lot goes if an area is kept for a new building:
/// the area, and where each thing that was in the way is pushed aside to.
public struct LotArrangement: Equatable, Sendable {
    /// The tiles kept for the new building.
    public let area: LotArea
    /// The new area of each thing pushed aside, by its id.
    public let moves: [String: LotArea]

    public init(area: LotArea, moves: [String: LotArea] = [:]) {
        self.area = area
        self.moves = moves
    }
}

/// Pushes aside what is in the way of a new building, as the icons on an
/// iPhone's home screen make way for the one you drag. The front ends use it
/// to show what will move while you drag a blueprint, and the server to
/// check it and carry it out, so both always agree.
///
/// Only the things under the new building move, each to the nearest spot
/// where it fits; their neighbours stay put. Nothing is pushed onto the
/// office, the lawn or the path round them (`LotPlan.reserved`), onto a
/// blueprint, or off the lot, and blueprints are never pushed themselves.
public enum MakeRoom {
    /// Where everything goes if `area` is kept for a new building on `lot`:
    /// the things on it, each moved to the nearest spot where it fits, or
    /// `nil` if `area` can't be had or something can't be moved anywhere.
    ///
    /// It is always worked out from the lot as it is, so as the new building
    /// moves on, whatever it no longer covers isn't moved any more.
    public static func arrangement(for area: LotArea, on lot: Lot) -> LotArrangement? {
        let sides = 1...LotPlan.largestSide
        guard sides.contains(area.width), sides.contains(area.depth), fits(area),
              !area.overlaps(LotPlan.reserved),
              !lot.blueprints.contains(where: { $0.area.overlaps(area) }) else { return nil }

        // The biggest first, as they are the hardest to find room for, then
        // by id, so it always comes out the same.
        let inTheWay = lot.items.filter { $0.area.overlaps(area) }.sorted {
            let (first, second) = ($0.width * $0.depth, $1.width * $1.depth)
            return first != second ? first > second : $0.id < $1.id
        }
        guard !inTheWay.isEmpty else { return LotArrangement(area: area) }

        let moving = Set(inTheWay.map(\.id))
        var taken = [area, LotPlan.reserved] + lot.blueprints.map(\.area)
        taken += lot.items.filter { !moving.contains($0.id) }.map(\.area)

        var moves: [String: LotArea] = [:]
        for item in inTheWay {
            guard let spot = nearestSpot(for: item.area, awayFrom: area, avoiding: taken) else { return nil }
            moves[item.id] = spot
            taken.append(spot)
        }
        return LotArrangement(area: area, moves: moves)
    }

    /// The free spot for something of `from`'s size closest to where it is,
    /// clear of everything in `taken`. Between spots as close as each other,
    /// the one that pushes it away from the middle of `pusher` wins, then
    /// the one nearer the top of the lot, then the one nearer the left.
    static func nearestSpot(for from: LotArea, awayFrom pusher: LotArea, avoiding taken: [LotArea]) -> LotArea? {
        // Twice the way from the pusher's middle to its own, in whole tiles.
        let away = (
            x: (2 * from.x + from.width) - (2 * pusher.x + pusher.width),
            y: (2 * from.y + from.depth) - (2 * pusher.y + pusher.depth)
        )
        var best: (spot: LotArea, distance: Int, push: Int)?
        let farthest = max(LotPlan.width, LotPlan.depth)
        // Ring by ring outwards: a spot `ring` tiles away along x or y is at
        // least `ring` away, so once the best so far is nearer than the next
        // ring, it is the nearest.
        for ring in 1...farthest {
            if let best, best.distance < ring * ring { break }
            for dy in -ring...ring {
                // Only the ring's edge: its top and bottom rows in full, and
                // the two ends of each row in between.
                let dxs = abs(dy) == ring ? Array(-ring...ring) : [-ring, ring]
                for dx in dxs {
                    let spot = LotArea(x: from.x + dx, y: from.y + dy, width: from.width, depth: from.depth)
                    guard fits(spot), !taken.contains(where: { $0.overlaps(spot) }) else { continue }
                    let distance = dx * dx + dy * dy
                    let push = dx * away.x + dy * away.y
                    if let current = best, !isBetter(spot, distance: distance, push: push, than: current) { continue }
                    best = (spot, distance, push)
                }
            }
        }
        return best?.spot
    }

    /// Whether `spot` is a better place to push something to than `current`:
    /// nearer, or as near and pushed further away, or else higher up the
    /// lot, or further to the left.
    private static func isBetter(_ spot: LotArea, distance: Int, push: Int, than current: (spot: LotArea, distance: Int, push: Int)) -> Bool {
        if distance != current.distance { return distance < current.distance }
        if push != current.push { return push > current.push }
        if spot.y != current.spot.y { return spot.y < current.spot.y }
        return spot.x < current.spot.x
    }

    /// Whether `area` is on the lot.
    private static func fits(_ area: LotArea) -> Bool {
        area.x >= 0 && area.y >= 0 && area.x + area.width <= LotPlan.width && area.y + area.depth <= LotPlan.depth
    }
}
