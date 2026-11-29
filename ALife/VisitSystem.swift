import ALifeClient
import Foundation
import RealityKit

/// Marks a tile of a room's floor in the office, as `TileComponent` marks
/// one of the lot's, so a tap on it can be turned into a visit.
struct RoomTileComponent: Component {
    /// The room it is in.
    let room: OfficePlan.Room
    /// The middle of the tile, on the plan.
    let spot: OfficePlan.Spot
}

/// Your way about the lot and up to the characters' rooms (see `Visit`):
/// where you are, and the legs of your way still to go. `World` plans the
/// way when you tap somewhere; `VisitSystem` takes you along it.
struct VisitComponent: Component {
    /// Where you are, or, while you ride the lift, where it is taking you.
    var place = Visit.Place.lot
    /// The legs of your way you haven't set out on yet. The walk you are
    /// on is in your `WalkComponent`.
    var legs: [Visit.Leg] = []

    /// The ride you are on, if you are in the lift, and how long you've
    /// been in it, in seconds.
    fileprivate var ride: (from: Visit.Place, to: Visit.Place, elapsed: Float)?
    /// How long since you stepped out of the lift, in seconds, or `nil`
    /// once you're at full size.
    fileprivate var appeared: Float?

    /// Whether you are in the lift, out of sight.
    var isRiding: Bool { ride != nil }

    /// Takes you down out of `room`, which the office doesn't have any
    /// more, by the lift: straight away, or instead of where the lift was
    /// taking you if you are in it.
    mutating func leave(_ room: OfficePlan.Room) {
        if let ride {
            self.ride = (from: .room(room), to: .lot, elapsed: ride.elapsed)
            place = .lot
            legs = []
        } else {
            legs = [.ride(from: .room(room), to: .lot)]
        }
    }
}

/// Takes you along your way (see `VisitComponent`): sets out on each leg
/// once you've finished the one before, leaving the walking to
/// `WalkSystem`, and while you ride the lift keeps you out of sight, then
/// lets you out by it, popping back to full size.
struct VisitSystem: System {
    private static let query = EntityQuery(where: .has(VisitComponent.self))

    /// How long it takes to grow back to full size when you step out.
    private static let appearDuration: Float = 0.25
    /// Hidden, but still there for the systems: a disabled entity isn't.
    private static let hidden: Float = 0.0001

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let deltaTime = Float(context.deltaTime)
        for you in context.entities(matching: Self.query, updatingSystemWhen: .rendering) {
            guard var visit = you.components[VisitComponent.self],
                  let lot = you.parent?.components[LotComponent.self] else { continue }

            if var ride = visit.ride {
                ride.elapsed += deltaTime
                if ride.elapsed >= Visit.rideDuration {
                    stepOut(you, from: ride.from, to: ride.to, on: lot)
                    visit.ride = nil
                    visit.appeared = 0
                } else {
                    visit.ride = ride
                }
            } else if you.components[WalkComponent.self]?.waypoints.isEmpty == true, !visit.legs.isEmpty {
                let leg = visit.legs.removeFirst()
                start(leg, for: you, &visit, on: lot)
            }

            if let appeared = visit.appeared {
                let progress = min((appeared + deltaTime) / Self.appearDuration, 1)
                you.scale = SIMD3(repeating: max(Self.hidden, progress))
                visit.appeared = progress < 1 ? appeared + deltaTime : nil
            }
            you.components[VisitComponent.self] = visit
        }
    }

    /// Starts you on `leg`.
    private func start(_ leg: Visit.Leg, for you: Entity, _ visit: inout VisitComponent, on lot: LotComponent) {
        switch leg {
        case .walkOnLot(let x, let y):
            guard let route = lot.route(from: you.position, to: Tile(x: x, z: y)) else {
                visit.legs = [] // something has been built in the way since
                return
            }
            you.components[WalkComponent.self]?.waypoints = route
        case .walkInRoom(let room, let spot):
            let way = OfficePlan.way(from: lot.spot(at: you.position), to: spot, in: room)
            you.components[WalkComponent.self]?.waypoints = way.map { lot.position(of: $0, height: room.floor) }
        case .ride(let from, let to):
            you.components[WalkComponent.self]?.waypoints = []
            you.scale = SIMD3(repeating: Self.hidden)
            visit.appeared = nil
            visit.ride = (from: from, to: to, elapsed: 0)
            visit.place = to
        }
    }

    /// Lets you out of the lift at the end of a ride from `from` to `to`.
    private func stepOut(_ you: Entity, from: Visit.Place, to: Visit.Place, on lot: LotComponent) {
        switch (from, to) {
        case (_, .room(let room)):
            you.position = lot.position(of: OfficePlan.liftSpot(in: room), height: room.floor)
        case (.room(let room), .lot):
            let lift = OfficePlan.lift(forSlot: room.slot)
            you.position = lot.position(of: Tile(x: lift.x, z: lift.y))
        case (.lot, .lot):
            break
        }
        you.orientation = simd_quatf(angle: 0, axis: [0, 1, 0]) // facing the front
    }
}

extension LotComponent {
    /// The spot on a plan of the lot that `position` is over, which needn't
    /// be the middle of a tile.
    func spot(at position: SIMD3<Float>) -> OfficePlan.Spot {
        OfficePlan.Spot(
            x: position.x / tileSize + Float(grid.width - 1) / 2,
            y: position.z / tileSize + Float(grid.depth - 1) / 2
        )
    }
}
