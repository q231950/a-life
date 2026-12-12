import ALifeClient
import Foundation
import RealityKit

/// An agent's way to work and back. While it works, it walks into the
/// office, takes the lift at the back of the lobby, and after a moment out
/// of sight appears at the desk in its own room, by the window, where it
/// stays while it works. Once it's done, it takes the lift down again, and
/// goes to where it spends its time off work (see `HangoutPlan`): in through
/// the door of a restaurant or a cafe to a seat inside, or to a spot in the
/// lobby or in front of the office. `Commute` decides when.
struct CommuteComponent: Component {
    /// Where it goes when it's done with its work.
    enum OffWork: Equatable {
        /// To stand on a tile: in the lobby, or in front of the office.
        case standing(Tile)
        /// Into a restaurant or a cafe: to the tile in front of its door,
        /// and from there to its seat inside, in its parent's space,
        /// turned `facing` radians from the front (see `HangoutPlan.Seat`).
        case inside(door: Tile, seat: SIMD3<Float>, facing: Float)
    }

    /// Working, or waiting for you in the middle of its work. The world
    /// sets this; the system takes the agent where it belongs.
    var isAtWork = false
    /// Where it goes once it's done. The world sets this, too.
    var offWork: OffWork
    /// The slot of its room in the office.
    let slot: Int
    /// The tile where it steps into the lift.
    let lift: Tile
    /// Where it sits in its room, in its parent's space.
    let desk: SIMD3<Float>

    fileprivate var commute = Commute()
    /// The place it is sitting in, while it is inside one.
    fileprivate var visiting: OffWork?
    /// How long until it next looks for a way, if it found none, in seconds.
    fileprivate var retry: Float = 0
    /// How long since it appeared after a ride in the lift, in seconds, or
    /// `nil` once it's at full size.
    fileprivate var appeared: Float?

    init(offWork: OffWork, slot: Int, lift: Tile, desk: SIMD3<Float>) {
        self.offWork = offWork
        self.slot = slot
        self.lift = lift
        self.desk = desk
    }

    /// Whether it is at its desk, in its room, so that the room's lights
    /// are on (see `RoomLightSystem`).
    var isAtDesk: Bool { commute.phase == .atDesk }
}

/// Takes every agent with a `CommuteComponent` to work and back (see there).
/// The walking itself is left to `WalkSystem`.
struct CommuteSystem: System {
    private static let query = EntityQuery(where: .has(CommuteComponent.self))

    /// How long it takes to grow back to full size when it steps out.
    private static let appearDuration: Float = 0.25
    /// Hidden, but still there for the systems: a disabled entity isn't.
    private static let hidden: Float = 0.0001

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let deltaTime = Float(context.deltaTime)
        for agent in context.entities(matching: Self.query, updatingSystemWhen: .rendering) {
            guard var state = agent.components[CommuteComponent.self],
                  let lot = agent.parent?.components[LotComponent.self] else { continue }

            state.retry -= deltaTime
            let isAtLift = state.commute.isHeadingIn && isStanding(agent, on: state.lift, on: lot)
            var isAtDoor = false
            if state.commute.phase == .outside, case .inside(let door, _, _) = state.offWork {
                isAtDoor = isStanding(agent, on: door, on: lot)
            }
            let step = state.commute.advance(
                by: deltaTime,
                isAtWork: state.isAtWork,
                isAtLift: isAtLift,
                isAtDoor: isAtDoor,
                hasSeat: state.visiting == state.offWork
            )
            switch step {
            case .enterLift?, .leaveDesk?:
                agent.scale = SIMD3(repeating: Self.hidden)
                agent.components[WalkComponent.self]?.waypoints = []
                state.appeared = nil
            case .appearAtDesk?:
                agent.position = state.desk
                agent.orientation = simd_quatf(angle: 0, axis: [0, 1, 0]) // facing the window
                state.appeared = 0
            case .appearAtLift?:
                agent.position = lot.position(of: state.lift)
                agent.orientation = simd_quatf(angle: 0, axis: [0, 1, 0]) // facing the door
                state.appeared = 0
                state.retry = 0
            case .goInside?:
                // Pops up in its seat, facing the front, or its table.
                if case .inside(_, let seat, let facing) = state.offWork {
                    agent.components[WalkComponent.self]?.waypoints = []
                    agent.position = seat
                    agent.orientation = simd_quatf(angle: facing, axis: [0, 1, 0])
                    agent.scale = SIMD3(repeating: Self.hidden)
                    state.appeared = 0
                }
                state.visiting = state.offWork
            case .comeOut?:
                // Pops out in front of the door it went in by.
                if case .inside(let door, _, _)? = state.visiting {
                    agent.position = lot.position(of: door)
                    agent.orientation = simd_quatf(angle: 0, axis: [0, 1, 0]) // facing away from the door
                    agent.scale = SIMD3(repeating: Self.hidden)
                    state.appeared = 0
                }
                state.visiting = nil
                state.retry = 0
            case nil:
                break
            }

            switch state.commute.phase {
            case .outside:
                switch state.offWork {
                case .standing(let tile):
                    head(agent, to: tile, &state, on: lot)
                case .inside(let door, _, _):
                    head(agent, to: door, &state, on: lot)
                }
            case .goingIn:
                head(agent, to: state.lift, &state, on: lot)
            case .inside, .goingUp, .atDesk, .goingDown:
                break
            }

            if let appeared = state.appeared {
                // Steps out of the lift, or into its seat, popping back to
                // full size.
                let progress = min((appeared + deltaTime) / Self.appearDuration, 1)
                agent.scale = SIMD3(repeating: max(Self.hidden, progress))
                state.appeared = progress < 1 ? appeared + deltaTime : nil
            }
            agent.components[CommuteComponent.self] = state
        }
    }

    /// Whether `agent` stands still in the middle of `tile`.
    private func isStanding(_ agent: Entity, on tile: Tile, on lot: LotComponent) -> Bool {
        agent.components[WalkComponent.self]?.waypoints.isEmpty == true
            && simd_distance(agent.position, lot.position(of: tile)) < 0.05
    }

    /// Sends `agent` to `goal`, unless it is there or on its way there
    /// already.
    private func head(_ agent: Entity, to goal: Tile, _ state: inout CommuteComponent, on lot: LotComponent) {
        guard let walk = agent.components[WalkComponent.self] else { return }
        if let last = walk.waypoints.last {
            if lot.tile(at: last) == goal { return } // on its way
        } else if isStanding(agent, on: goal, on: lot) {
            return
        }
        // A new way there, though not every frame if there is none.
        guard state.retry <= 0 else { return }
        if let route = lot.route(from: agent.position, to: goal) {
            agent.components[WalkComponent.self]?.waypoints = route
        } else {
            state.retry = 1
        }
    }
}
