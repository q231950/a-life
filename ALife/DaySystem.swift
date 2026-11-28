import ALifeClient
import Foundation
import RealityKit

/// Windows that light up at night, such as the city's: a mesh in two parts,
/// windows that stay dark, and windows that are dark by day and lit at
/// night.
struct NightLightsComponent: Component {
    /// The colour of a window by day, and of a lit one at night.
    var off: SIMD3<Float>
    var on: SIMD3<Float>
    /// How lit the windows are, from 0 to 1, as last shown.
    var level: Float = -1

    init(off: SIMD3<Float>, on: SIMD3<Float>) {
        self.off = off
        self.on = on
    }
}

/// The neon tube over your character's head, which lights the lot round
/// you from 7pm until 6am on the lot's clock (`Sky.isBulbLit`). It sits on
/// a holder that stays enabled, so the day can switch the bulb under it on
/// and off.
struct NightBulbComponent: Component {
    /// Whether it was lit when last shown.
    var isLit: Bool?
}

/// The world painted on the walls (see `Horizon`): a mesh whose parts are
/// painted in these colours by day, and dimmer, warmer or bluer as the
/// light changes.
struct PaintComponent: Component {
    /// The colour of each part, in full daylight.
    var colors: [SIMD3<Float>]
    /// The light it was last painted in.
    var light: SIMD3<Float> = [-1, -1, -1]

    init(colors: [SIMD3<Float>]) {
        self.colors = colors
    }
}

/// Twice a second, brings the day up to date from `DayClock`: the sun
/// crossing the sky from east to west, warm at dawn and dusk, the moon and
/// the stars coming out at night with a dim blue moonlight, the sky's
/// colours, the clouds' light, the light on the world painted on the walls
/// and on the box's edges, the city's windows lighting up, and the bulb over
/// your head coming on from 7pm until 6am. The clouds
/// drift every frame, so they glide rather than step. While the sky eases
/// over to a new usage window, it is brought up to date every frame, so the
/// sun sweeps rather than steps.
struct DaySystem: System {
    private static let skies = EntityQuery(where: .has(SkyComponent.self))
    private static let paintings = EntityQuery(where: .has(PaintComponent.self))
    private static let nightLights = EntityQuery(where: .has(NightLightsComponent.self))
    private static let edges = EntityQuery(where: .has(BoxEdgesComponent.self))
    private static let bulbs = EntityQuery(where: .has(NightBulbComponent.self))
    /// How often the day is brought up to date, in seconds. A day lasts five
    /// hours, so the sun moves only a little in between.
    private static let interval: TimeInterval = 0.5

    /// How bright the sunlight is at noon, and the moonlight at midnight, in lux.
    private static let sunlight: Float = 4000
    private static let moonlight: Float = 350

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        var current: Sky?

        for entity in context.entities(matching: Self.skies, updatingSystemWhen: .rendering) {
            guard var state = entity.components[SkyComponent.self] else { continue }
            let now = Date()
            drift(state.clouds, in: Sky(phase: state.clock.cloudPhase(at: now)))
            if let updated = state.updated, now.timeIntervalSince(updated) < Self.interval, !state.clock.isEasing(at: now) { continue }
            state.updated = now

            let sky = state.clock.sky(at: now)
            show(sky, in: &state)
            entity.components.set(state)
            current = sky
        }

        guard let current else { return }
        let light = SkyBox.paintLight(in: current)
        for entity in context.entities(matching: Self.paintings, updatingSystemWhen: .rendering) {
            guard var paint = entity.components[PaintComponent.self],
                  simd_distance(paint.light, light) > 0.005,
                  let model = entity as? ModelEntity else { continue }
            paint.light = light
            model.model?.materials = paint.colors.map { UnlitMaterial(color: PlatformColor($0 * light)) }
            entity.components.set(paint)
        }

        for entity in context.entities(matching: Self.edges, updatingSystemWhen: .rendering) {
            guard var edges = entity.components[BoxEdgesComponent.self],
                  simd_distance(edges.light, light) > 0.005,
                  let model = entity as? ModelEntity else { continue }
            edges.light = light
            BoxEdges.light(model, in: light)
            entity.components.set(edges)
        }

        let night = 1 - Float(current.daylight)
        for entity in context.entities(matching: Self.nightLights, updatingSystemWhen: .rendering) {
            guard var lights = entity.components[NightLightsComponent.self],
                  abs(lights.level - night) > 0.01,
                  let model = entity as? ModelEntity else { continue }
            lights.level = night
            let lit = SkyBox.mix(lights.off, lights.on, SkyBox.smoothstep(0.2, 0.9, night))
            model.model?.materials = [UnlitMaterial(color: PlatformColor(lights.off)), UnlitMaterial(color: PlatformColor(lit))]
            entity.components.set(lights)
        }

        let isBulbLit = current.isBulbLit
        for entity in context.entities(matching: Self.bulbs, updatingSystemWhen: .rendering) {
            guard var bulb = entity.components[NightBulbComponent.self], bulb.isLit != isBulbLit else { continue }
            bulb.isLit = isBulbLit
            for part in entity.children { part.isEnabled = isBulbLit } // the glass, the glow and the light
            entity.components.set(bulb)
        }
    }

    private func show(_ sky: Sky, in state: inout SkyComponent) {
        let sun = Self.scene(sky.sun), moon = Self.scene(sky.moon)
        let sunElevation = Float(sky.sun.elevation) * 180 / .pi
        let daylight = Float(sky.daylight), moonlight = Float(sky.moonlight)

        // The sky's colours.
        if let gradient = state.gradient, let image = SkyBox.gradientImage(for: sky) {
            try? gradient.replace(withImage: image, options: .init(semantic: .color, mipmapsMode: .none))
        }

        // The sun's disc, and the moon's, painted on the sky.
        state.sun.isEnabled = sunElevation > -5
        SkyBox.paint(state.sun, toward: sun, size: SkyBox.sunSize)
        var sunMaterial = UnlitMaterial(applyPostProcessToneMap: false)
        sunMaterial.color = .init(tint: PlatformColor(SkyBox.sunColor(in: sky)))
        state.sun.model?.materials = [sunMaterial]

        state.moon.isEnabled = sunElevation < 5
        SkyBox.paint(state.moon, toward: moon, size: SkyBox.moonSize)
        var moonMaterial = UnlitMaterial(applyPostProcessToneMap: false)
        moonMaterial.color = .init(tint: PlatformColor(SIMD3(0.92, 0.93, 0.98)))
        moonMaterial.blending = .transparent(opacity: .init(floatLiteral: 1 - 0.75 * daylight))
        state.moon.model?.materials = [moonMaterial]
        if var glow = state.moonGlow.model?.materials.first as? UnlitMaterial, case .transparent(var opacity) = glow.blending {
            opacity.scale = 0.32 * (1 - daylight)
            glow.blending = .transparent(opacity: opacity)
            state.moonGlow.model?.materials = [glow]
        }

        // The stars, turning round the pole with the sun. They are painted
        // again each time they have turned a little further.
        let starlight = Float(sky.starlight)
        state.stars.isEnabled = starlight > 0.01
        let turn = Float(sky.turn)
        if state.stars.isEnabled, state.starTurn.map({ abs($0 - turn) > 0.004 }) ?? true,
           let mesh = SkyBox.makeStars(turn: simd_quatf(angle: turn, axis: Self.scene(Sky.pole))) {
            state.stars.model?.mesh = mesh
            state.starTurn = turn
        }
        if var material = state.stars.model?.materials.first as? UnlitMaterial {
            material.blending = .transparent(opacity: .init(floatLiteral: starlight))
            state.stars.model?.materials = [material]
        }

        // The clouds: white by day, warm at dawn and dusk, dark and faint
        // at night.
        if var clouds = state.clouds.model?.materials.first as? UnlitMaterial, case .transparent(var opacity) = clouds.blending {
            clouds.color.tint = PlatformColor(SkyBox.cloudColor(in: sky))
            opacity.scale = Float(Clouds.opacity(in: sky))
            clouds.blending = .transparent(opacity: opacity)
            state.clouds.model?.materials = [clouds]
        }

        // The light on the lot: the sun's, warm while it is low, until it
        // is well down, then the moon's, dim and blue. It never comes from
        // lower than a little over the horizon, so shadows don't stretch
        // right across the lot.
        let light = state.sunlight
        let isSunlit = sunElevation > -6
        let from = isSunlit ? sun : moon
        let lowest: Float = 12 * .pi / 180
        let flat = simd_normalize(SIMD3(from.x, 0, from.z) + [0.0001, 0, 0])
        let elevation = max(asin(max(-1, min(1, from.y))), lowest)
        let direction = flat * cos(elevation) + [0, sin(elevation), 0]
        light.look(at: .zero, from: direction * 10, relativeTo: light.parent)
        if isSunlit {
            let height = SkyBox.smoothstep(0, 35, sunElevation)
            light.light.intensity = Self.sunlight * (0.4 + 0.6 * height) * daylight
            light.light.color = PlatformColor(SkyBox.mix(SIMD3(1, 0.68, 0.45), SIMD3(1, 0.98, 0.94), SkyBox.smoothstep(2, 25, sunElevation)))
        } else {
            light.light.intensity = Self.moonlight * moonlight * SkyBox.smoothstep(-6, -12, sunElevation)
            light.light.color = PlatformColor(SIMD3(0.62, 0.72, 1))
        }

        // The soft light from all round: full by day, a little at night.
        if var ambience = state.ambience.components[ImageBasedLightComponent.self] {
            ambience.intensityExponent = -2.6 * (1 - daylight) + 0.6 * moonlight * (1 - daylight)
            state.ambience.components.set(ambience)
        }
    }

    /// Slides the clouds round the sky as far as they have drifted.
    private func drift(_ clouds: ModelEntity, in sky: Sky) {
        guard var material = clouds.model?.materials.first as? UnlitMaterial else { return }
        material.textureCoordinateTransform.offset = [-Float(Clouds.drift(in: sky)), 0]
        clouds.model?.materials = [material]
    }

    /// `direction` in the lot's space: x and z as on the lot, y up.
    private static func scene(_ direction: SkyDirection) -> SIMD3<Float> {
        let east = SIMD3<Float>(HorizonPlan.east.x, 0, HorizonPlan.east.z)
        let north = SIMD3<Float>(HorizonPlan.north.x, 0, HorizonPlan.north.z)
        return simd_normalize(east * Float(direction.east) + north * Float(direction.north) + [0, Float(direction.up), 0])
    }
}
