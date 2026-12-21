import ALifeClient
import ALifeSharedUI
import Foundation
import RealityKit

/// Windows that light up at night, such as the city's: a mesh in two parts,
/// windows that stay dark, and windows that are dark by day and lit at
/// night.
struct NightLightsComponent: Component {
    /// The colour of a window by day, and of a lit one at night.
    var off: SIMD3<Float>
    var on: SIMD3<Float>
    /// For glass you can see through, such as the cafe's, how much it hides
    /// of what is behind it, from 0 (nothing) to 1 (all of it): by day, and
    /// lit at night. `nil` for windows you can't see through.
    var opacity: (off: Float, on: Float)?
    /// How lit the windows are, from 0 to 1, as last shown.
    var level: Float = -1

    init(off: SIMD3<Float>, on: SIMD3<Float>, opacity: (off: Float, on: Float)? = nil) {
        self.off = off
        self.on = on
        self.opacity = opacity
    }

    /// The materials of the windows `lit` this much, from 0 to 1: the dark
    /// ones, then the lit ones.
    func materials(lit: Float) -> [UnlitMaterial] {
        var dark = UnlitMaterial(color: PlatformColor(off))
        var shining = UnlitMaterial(color: PlatformColor(SkyBox.mix(off, on, lit)))
        if let opacity {
            dark.blending = .transparent(opacity: .init(floatLiteral: opacity.off))
            shining.blending = .transparent(opacity: .init(floatLiteral: opacity.off + (opacity.on - opacity.off) * lit))
        }
        return [dark, shining]
    }

    /// What tells these windows from others that light up differently, so
    /// windows that look the same can share their materials.
    struct Look: Hashable {
        var off: SIMD3<Float>
        var on: SIMD3<Float>
        var opacity: SIMD2<Float>?
    }

    /// How these windows light up.
    var look: Look {
        Look(off: off, on: on, opacity: opacity.map { SIMD2($0.off, $0.on) })
    }
}

/// The neon tube over your character's head, which lights the lot round
/// you from 7pm until 6am on the lot's clock (`Sky.isBulbLit`). It sits on
/// a holder that stays enabled, so the day can switch the bulb under it on
/// and off. While it's lit, it stutters now and then, as an old tube does
/// (see `BulbFlickerSystem`).
struct NightBulbComponent: Component {
    /// Whether it was lit when last shown.
    var isLit: Bool?
    /// How brightly it was last shown, from 0 (out) to 1 (fully lit).
    var level: Float = 1
    /// How long it burns steadily before it next stutters, in seconds.
    var untilStutter = Float.random(in: NightBulbComponent.steadyFor)
    /// What is left of the stutter it is in, if any.
    var stutter: [Step] = []

    /// A moment of a stutter: how brightly it burns, and for how long.
    struct Step {
        var level: Float
        var duration: Float
    }

    /// The cold, harsh bluish white of the glass and its halos.
    static let neon = SIMD3<Float>(0.88, 0.95, 1)
    /// How bright the light in it is when it's fully lit, in lumens.
    static let intensity: Float = 16000
    /// Its halos, from the inside out: how far each reaches from the middle
    /// of the tube, and how much it shows when the tube is fully lit.
    static let halos: [(radius: Float, opacity: Float)] = [(0.065, 0.45), (0.12, 0.18)]
    /// How long it burns steadily between stutters, in seconds.
    static let steadyFor: ClosedRange<Float> = 4...14

    /// The names of its glass, its halos and its light, under the holder.
    static let glassName = "Glass"
    static let glowName = "Glow"
    static let lightName = "Light"

    /// How brightly it burns once `deltaTime` more seconds have gone by:
    /// fully, until it's time to stutter, then through the stutter's dips.
    mutating func advance(by deltaTime: Float) -> Float {
        guard !stutter.isEmpty else {
            untilStutter -= deltaTime
            guard untilStutter <= 0 else { return 1 }
            untilStutter = .random(in: Self.steadyFor)
            stutter = Self.makeStutter()
            return stutter[0].level
        }
        stutter[0].duration -= deltaTime
        if stutter[0].duration <= 0 {
            stutter.removeFirst()
        }
        return stutter.first?.level ?? 1
    }

    /// A few quick, uneven dips, with the tube catching again in between,
    /// and now and then a longer drop as it all but goes out.
    static func makeStutter() -> [Step] {
        var steps: [Step] = []
        for dip in 0..<Int.random(in: 1...4) {
            if dip > 0 {
                steps.append(Step(level: .random(in: 0.6...1), duration: .random(in: 0.04...0.18)))
            }
            steps.append(Step(level: .random(in: 0...0.35), duration: .random(in: 0.03...0.12)))
        }
        if Int.random(in: 0..<4) == 0 {
            steps.append(Step(level: .random(in: 0.7...1), duration: .random(in: 0.05...0.15)))
            steps.append(Step(level: 0.05, duration: .random(in: 0.25...0.5)))
        }
        return steps
    }
}

/// Makes the lit bulb over your head stutter now and then, every frame:
/// the glass dims, its halos fade and its light drops for a few uneven
/// moments, then it burns steadily again for several seconds. `DaySystem`
/// switches it on and off; this only changes how brightly it burns.
struct BulbFlickerSystem: System {
    private static let bulbs = EntityQuery(where: .has(NightBulbComponent.self))

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let deltaTime = Float(context.deltaTime)
        for entity in context.entities(matching: Self.bulbs, updatingSystemWhen: .rendering) {
            guard var bulb = entity.components[NightBulbComponent.self], bulb.isLit == true else { continue }
            let level = bulb.advance(by: deltaTime)
            if level != bulb.level {
                bulb.level = level
                show(entity, at: level)
            }
            entity.components.set(bulb)
        }
    }

    /// Shows the bulb burning at `level`, from 0 (out) to 1 (fully lit).
    private func show(_ bulb: Entity, at level: Float) {
        let tint = PlatformColor(NightBulbComponent.neon * (0.25 + 0.75 * level))
        bulb.findEntity(named: NightBulbComponent.glassName)?.visit { part in
            guard let model = part as? ModelEntity, var glass = model.model?.materials.first as? UnlitMaterial else { return }
            glass.color.tint = tint
            model.model?.materials = [glass]
        }

        if let glow = bulb.findEntity(named: NightBulbComponent.glowName) {
            for (layer, halo) in zip(glow.children, NightBulbComponent.halos) {
                guard let model = layer as? ModelEntity,
                      var material = model.model?.materials.first as? UnlitMaterial,
                      case .transparent(var opacity) = material.blending else { continue }
                opacity.scale = halo.opacity * level
                material.blending = .transparent(opacity: opacity)
                model.model?.materials = [material]
            }
        }

        if let light = bulb.findEntity(named: NightBulbComponent.lightName) as? PointLight {
            light.light.intensity = NightBulbComponent.intensity * level
        }
    }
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
/// crossing the sky from east to west with its light, warm at dawn and
/// dusk, the moon coming out at night with a dim blue moonlight, both on
/// top of a soft light from all round that dims and turns blue at night but
/// never goes dark, the sky's colours, the clouds' light, the light on the
/// world painted on the walls and on the box's edges, the city's windows
/// lighting up, and the stars and the bulb over your head coming out from
/// 7pm until 6am. Every frame, the clouds drift, the stars twinkle and, now
/// and then, a shooting star streaks down the night sky, so they glide,
/// shimmer and streak rather than step. While the sky eases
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

    /// How bright the sunlight is at noon, and the moonlight at midnight, in
    /// lux, on top of the soft light from all round.
    private static let sunlight: Float = 2800
    private static let moonlight: Float = 500
    /// How much the soft light from all round dims at night, as an exponent
    /// of 2, and how much of that the moon gives back once it's up.
    private static let nightDimming: Float = -1
    private static let moonBrightening: Float = 0.25

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        var current: Sky?

        for entity in context.entities(matching: Self.skies, updatingSystemWhen: .rendering) {
            guard var state = entity.components[SkyComponent.self] else { continue }
            let now = Date()
            drift(state.clouds, in: Sky(phase: state.clock.cloudPhase(at: now)))
            let starlight = state.clock.sky(at: now).starlight
            shine(state.stars, starlight: Float(starlight), at: now)
            var generator = SystemRandomNumberGenerator()
            let shootingStar = state.shootingStars.update(at: now, starlight: starlight, using: &generator)
            fly(state.shootingStar, shootingStar, starlight: Float(starlight), at: now)
            entity.components.set(state)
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
        let lit = SkyBox.smoothstep(0.2, 0.9, night)
        // Made once for each kind of window, and shared by all of that kind.
        var materials: [NightLightsComponent.Look: [UnlitMaterial]] = [:]
        for entity in context.entities(matching: Self.nightLights, updatingSystemWhen: .rendering) {
            guard var lights = entity.components[NightLightsComponent.self],
                  abs(lights.level - night) > 0.01,
                  let model = entity as? ModelEntity else { continue }
            lights.level = night
            let look = lights.look
            let shared = materials[look] ?? lights.materials(lit: lit)
            materials[look] = shared
            model.model?.materials = shared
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

        // The sun and the moon, each a ball hanging just inside the sky,
        // with its halo painted on the sky behind it.
        let sunColor = SkyBox.sunColor(in: sky)
        state.sun.isEnabled = sunElevation > -5
        state.sunHalo.isEnabled = state.sun.isEnabled
        SkyBox.place(state.sun, toward: sun, size: SkyBox.sunSize)
        SkyBox.paint(state.sunHalo, toward: sun, size: SkyBox.sunSize)
        if var face = state.sun.model?.materials.first as? UnlitMaterial {
            face.color.tint = PlatformColor(sunColor)
            state.sun.model?.materials = [face]
        }
        if var halo = state.sunHalo.model?.materials.first as? UnlitMaterial, case .transparent(var opacity) = halo.blending {
            halo.color.tint = PlatformColor(sunColor)
            opacity.scale = 0.45 + 0.2 * Float(sky.glow)
            halo.blending = .transparent(opacity: opacity)
            state.sunHalo.model?.materials = [halo]
        }

        state.moon.isEnabled = sunElevation < 5
        state.moonGlow.isEnabled = state.moon.isEnabled
        SkyBox.place(state.moon, toward: moon, size: SkyBox.moonSize)
        SkyBox.paint(state.moonGlow, toward: moon, size: SkyBox.moonSize)
        if var face = state.moon.model?.materials.first as? UnlitMaterial {
            // Faint against the sky while it's light, as if see-through.
            let behind = SkyBox.color(at: asin(max(-1, min(1, moon.y))), in: sky)
            face.color.tint = PlatformColor(SkyBox.mix(behind, SIMD3(0.92, 0.93, 0.98), 1 - 0.75 * daylight))
            state.moon.model?.materials = [face]
        }
        if var glow = state.moonGlow.model?.materials.first as? UnlitMaterial, case .transparent(var opacity) = glow.blending {
            opacity.scale = 0.32 * (1 - daylight)
            glow.blending = .transparent(opacity: opacity)
            state.moonGlow.model?.materials = [glow]
        }

        // The stars, turning round the pole with the sun, while they are out
        // (see `shine`). They are painted again each time they have turned a
        // little further.
        let turn = Float(sky.turn)
        if state.stars.isEnabled, state.starTurn.map({ abs($0 - turn) > 0.004 }) ?? true,
           let mesh = SkyBox.makeStars(turn: simd_quatf(angle: turn, axis: Self.scene(Sky.pole))) {
            state.stars.model?.mesh = mesh
            state.starTurn = turn
        }

        // The clouds: white by day, warm at dawn and dusk, dark and faint
        // at night.
        if var clouds = state.clouds.model?.materials.first as? UnlitMaterial, case .transparent(var opacity) = clouds.blending {
            clouds.color.tint = PlatformColor(SkyBox.cloudColor(in: sky))
            opacity.scale = Float(Clouds.opacity(in: sky))
            clouds.blending = .transparent(opacity: opacity)
            state.clouds.model?.materials = [clouds]
        }

        // The sun's light, warm while it is low, which goes out once the sun
        // is well down, and the moon's, dim and blue, which comes up with
        // the moon at night. Each comes from its own body, on top of the
        // soft light from all round.
        aim(state.sunlight, from: sun)
        let height = SkyBox.smoothstep(0, 35, sunElevation)
        state.sunlight.light.intensity = Self.sunlight * (0.4 + 0.6 * height) * daylight
        state.sunlight.light.color = PlatformColor(SkyBox.mix(SIMD3(1, 0.68, 0.45), SIMD3(1, 0.98, 0.94), SkyBox.smoothstep(2, 25, sunElevation)))

        aim(state.moonlight, from: moon)
        state.moonlight.light.intensity = Self.moonlight * moonlight * (1 - daylight)

        // The soft light from all round, the main light at every hour: pale
        // and full by day, a cooler blue and somewhat dimmer at night, a
        // little brighter while the moon is up.
        if var ambience = state.ambience.components[ImageBasedLightComponent.self] {
            let night = 1 - daylight
            if let day = state.dayAmbience, let dark = state.nightAmbience {
                ambience.source = .blend(day, dark, night)
            }
            ambience.intensityExponent = (Self.nightDimming + Self.moonBrightening * moonlight) * night
            state.ambience.components.set(ambience)
        }
    }

    /// Points `light` at the lot from `direction`, but never from lower than
    /// a little over the horizon, so shadows don't stretch right across the
    /// lot.
    private func aim(_ light: DirectionalLight, from direction: SIMD3<Float>) {
        let lowest: Float = 12 * .pi / 180
        let flat = simd_normalize(SIMD3(direction.x, 0, direction.z) + [0.0001, 0, 0])
        let elevation = max(asin(max(-1, min(1, direction.y))), lowest)
        let from = flat * cos(elevation) + [0, sin(elevation), 0]
        light.look(at: .zero, from: from * 10, relativeTo: light.parent)
    }

    /// Shows the stars as clearly as `starlight` says, from 7pm until 6am on
    /// the lot's clock, each group of them twinkling in its own time.
    private func shine(_ stars: ModelEntity, starlight: Float, at date: Date) {
        stars.isEnabled = starlight > 0.01
        guard stars.isEnabled, var materials = stars.model?.materials else { return }
        let seconds = date.timeIntervalSinceReferenceDate
        for (group, material) in materials.enumerated() {
            guard var star = material as? UnlitMaterial else { continue }
            let level = starlight * Float(Sky.twinkle(group: group, at: seconds))
            star.blending = .transparent(opacity: .init(floatLiteral: level))
            materials[group] = star
        }
        stars.model?.materials = materials
    }

    /// Shows the shooting star in the sky, if there is one, as far along its
    /// streak as it is at `date`: flaring up and fading away, and only as
    /// bright as the stars are out.
    private func fly(_ streak: ModelEntity, _ star: ShootingStar?, starlight: Float, at date: Date) {
        guard let star, let progress = star.progress(at: date) else {
            streak.isEnabled = false
            return
        }
        let brightness = starlight * Float(ShootingStar.brightness(at: progress))
        streak.isEnabled = brightness > 0.01
        guard streak.isEnabled else { return }
        SkyBox.streak(streak, from: Self.scene(star.tailDirection(at: progress)), to: Self.scene(star.direction(at: progress)))
        if var material = streak.model?.materials.first as? UnlitMaterial, case .transparent(var opacity) = material.blending {
            opacity.scale = brightness
            material.blending = .transparent(opacity: opacity)
            streak.model?.materials = [material]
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
