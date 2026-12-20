import ALifeSharedUI
import CoreGraphics
import RealityKit

/// The lights of a character's room in the office, on an entity holding
/// them: the room's light in its character's colour, the glowing parts of
/// its ceiling light and its floor lamp (`RoomGlowComponent`), and its
/// telly's picture, if it has one (`NyanComponent`). They come on while
/// the character is at its desk, and go out again once it has gone.
struct RoomLightsComponent: Component {
    /// The slot of the character whose room it is.
    let slot: Int
    /// How bright the room's light is when it's fully on, in lumens.
    let intensity: Float
    /// How lit the room is, from 0 (dark) to 1 (fully lit), as last shown,
    /// or `nil` before it has been shown.
    var level: Float?

    init(slot: Int, intensity: Float) {
        self.slot = slot
        self.intensity = intensity
    }
}

/// Something in a room that glows while the room is lit, such as a lamp's
/// shade: drawn in `off` while the room is dark and in `on` while it's lit.
struct RoomGlowComponent: Component {
    let off: PlatformColor
    let on: PlatformColor
}

/// Lights each room in the office while its character is at its desk, and
/// puts the lights out once it has gone, fading them in and out (see
/// `RoomLightsComponent`). A room the office has just been built with
/// starts out as it should be, without a fade.
struct RoomLightSystem: System {
    private static let agents = EntityQuery(where: .has(CommuteComponent.self))
    private static let rooms = EntityQuery(where: .has(RoomLightsComponent.self))

    /// How long the lights take to come on, or go out, in seconds.
    private static let fadeDuration: Float = 0.8

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        var working: Set<Int> = []
        for agent in context.entities(matching: Self.agents, updatingSystemWhen: .rendering) {
            if let commute = agent.components[CommuteComponent.self], commute.isAtDesk {
                working.insert(commute.slot)
            }
        }

        let step = Float(context.deltaTime) / Self.fadeDuration
        for room in context.entities(matching: Self.rooms, updatingSystemWhen: .rendering) {
            guard var lights = room.components[RoomLightsComponent.self] else { continue }
            let target: Float = working.contains(lights.slot) ? 1 : 0
            let level: Float
            if let was = lights.level {
                guard was != target else { continue }
                level = was < target ? min(was + step, target) : max(was - step, target)
            } else {
                level = target
            }
            lights.level = level
            room.components[RoomLightsComponent.self] = lights
            show(level, in: room, intensity: lights.intensity)
        }
    }

    /// Shows the lights under `entity` at `level`, eased so that they come
    /// on and go out gently.
    private func show(_ level: Float, in entity: Entity, intensity: Float) {
        let eased = level * level * (3 - 2 * level)
        for child in entity.children {
            if child.components.has(NyanComponent.self) {
                // The telly comes on with the lights.
                child.isEnabled = level > 0.5
                continue
            }
            if var light = child.components[PointLightComponent.self] {
                light.intensity = intensity * eased
                child.components.set(light)
                child.isEnabled = eased > 0
            }
            if let glow = child.components[RoomGlowComponent.self] {
                child.components[ModelComponent.self]?.materials = [UnlitMaterial(color: glow.off.mixed(with: glow.on, by: CGFloat(eased)))]
            }
            show(level, in: child, intensity: intensity)
        }
    }
}
