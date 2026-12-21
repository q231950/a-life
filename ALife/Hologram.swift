import ALifeClient
import ALifeSharedUI
import RealityKit

/// A hologram's model, which shimmers: it floats a little up and down, and,
/// unless it is `calm`, its light breathes gently. Once it is `fading`, it
/// fades away and takes its holder with it. See `HologramSystem`.
struct HologramComponent: Component {
    /// Whether it is a blueprint already put down, which only floats,
    /// rather than one being placed, which breathes too.
    var calm: Bool
    /// How long it has been shimmering, in seconds, starting somewhere
    /// different for each, so they don't all float in step.
    var time: Float = .random(in: 0...10)
    /// How much longer it takes to fade away, in seconds, once it fades.
    var fading: Float?

    /// How long a hologram takes to fade away.
    static let fadeTime: Float = 0.6
    /// How high the model floats over the grass, before it bobs.
    static let floatHeight: Float = 0.05
}

/// Makes every hologram shimmer, and fades away the ones whose building
/// has gone up in their place.
struct HologramSystem: System {
    private static let query = EntityQuery(where: .has(HologramComponent.self))

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let deltaTime = Float(context.deltaTime)
        var gone: [Entity] = []
        for model in context.entities(matching: Self.query, updatingSystemWhen: .rendering) {
            guard var state = model.components[HologramComponent.self] else { continue }
            state.time += deltaTime
            let float = state.calm ? 0.02 * sin(state.time * 1.2) : 0.04 * sin(state.time * 2)
            model.position.y = HologramComponent.floatHeight + float
            // Between 0.25 and 0.4 with the material's 0.4, or steady.
            var opacity: Float = state.calm ? 1 : 0.8 + 0.2 * sin(state.time * 3)
            if let left = state.fading {
                state.fading = left - deltaTime
                opacity *= max(0, left / HologramComponent.fadeTime)
                if left <= 0 { gone.append(model.parent ?? model) }
            }
            model.components.set(OpacityComponent(opacity: opacity))
            model.components[HologramComponent.self] = state
        }
        // Not while going through the query's results.
        for holder in gone {
            holder.removeFromParent()
        }
    }
}

/// The see-through, glowing likeness of a building that isn't built yet,
/// over an outline of the tiles it will stand on: one being placed, which
/// you drag about the lot, or a blueprint put down for the Builder.
@MainActor
enum Hologram {
    /// The name of the hologram's model, under its holder.
    static let modelName = "Hologram"
    /// The name of the outline on the grass, under its holder.
    static let outlineName = "Outline"
    /// The pale cyan of a hologram being placed.
    static let placing = PlatformColor(red: 0.55, green: 0.95, blue: 1, alpha: 1)
    /// The outline of a spot it can go.
    static let fits = PlatformColor(red: 0.35, green: 1, blue: 0.55, alpha: 1)
    /// The outline of a spot it can't.
    static let doesntFit = PlatformColor(red: 1, green: 0.3, blue: 0.3, alpha: 1)
    /// The faint outline of where something pushed aside will go.
    static let aside = PlatformColor(white: 1, alpha: 1)

    /// So the outline is drawn under the hologram, and the see-through
    /// parts sort properly against each other and the grass.
    private static let order = ModelSortGroup()

    /// A hologram of `item`, standing on `width` by `depth` metres with its
    /// front towards +z, centred on the origin, as `Buildings.make` builds
    /// it, but all of it see-through in `tint`, casting no shadow, lighting
    /// nothing and standing still, over an outline in `outline`.
    static func make(_ item: LotItem, width: Float, depth: Float, tint: PlatformColor, outline: PlatformColor, calm: Bool) -> Entity {
        let model = Buildings.make(item, width: width, depth: depth)
        model.name = modelName
        var glass = UnlitMaterial(color: tint)
        glass.blending = .transparent(opacity: .init(floatLiteral: 0.4))
        if item.building == .barn {
            // A barn's is plainer: its farmyard without the horses, the
            // chickens and the goats, and all of it one mesh, rather than
            // hundreds of see-through parts to sort and blend.
            for animal in model.children.filter({ $0.components.has(HorseComponent.self) || $0.components.has(PenAnimalComponent.self) }) {
                animal.removeFromParent()
            }
        }
        model.visit { part in
            // Still, and lighting nothing.
            for type: Component.Type in [
                PointLightComponent.self, SpotLightComponent.self, SpinComponent.self, BlinkComponent.self,
                HorseComponent.self, PenAnimalComponent.self, AnimalComponent.self, WalkComponent.self, NightLightsComponent.self,
            ] {
                part.components.remove(type)
            }
        }
        if item.building == .barn {
            MergedParts.merge(model, as: glass)
        }
        model.visit { part in
            if var shape = part.components[ModelComponent.self] {
                shape.materials = shape.materials.map { _ in glass }
                part.components.set(shape)
                part.components.set(ModelSortGroupComponent(group: order, order: 1))
            }
            part.components.set(DynamicLightShadowComponent(castsShadow: false))
        }
        model.position.y = HologramComponent.floatHeight
        model.components.set(HologramComponent(calm: calm))

        let holder = Entity()
        holder.addChild(makeOutline(width: width, depth: depth, color: outline, faint: false))
        holder.addChild(model)
        return holder
    }

    /// Puts an outline in `color` under the hologram in `holder`, in place
    /// of the one it had.
    static func setOutline(_ color: PlatformColor, on holder: Entity, width: Float, depth: Float) {
        holder.findEntity(named: outlineName)?.removeFromParent()
        holder.addChild(makeOutline(width: width, depth: depth, color: color, faint: false))
    }

    /// Fades away the hologram in `holder`, and then takes it away.
    static func fadeOut(_ holder: Entity) {
        holder.findEntity(named: outlineName)?.removeFromParent()
        guard let model = holder.findEntity(named: modelName), var state = model.components[HologramComponent.self] else {
            holder.removeFromParent()
            return
        }
        state.fading = HologramComponent.fadeTime
        model.components.set(state)
    }

    /// An outline on the grass round `width` by `depth` metres, centred on
    /// the origin, just above the grass so it doesn't flicker: a thin
    /// glowing line all round, the footprint filled in faintly, and a dashed
    /// line along the front, the side towards +z, where the door goes. A
    /// `faint` one, for where something pushed aside goes, is fainter, and
    /// has no door.
    static func makeOutline(width: Float, depth: Float, color: PlatformColor, faint: Bool) -> Entity {
        let outline = Entity()
        outline.name = outlineName
        let height: Float = 0.02
        let thickness: Float = faint ? 0.04 : 0.07
        let (halfWidth, halfDepth) = (width / 2 - thickness / 2, depth / 2 - thickness / 2)

        var line = UnlitMaterial(color: color)
        line.blending = .transparent(opacity: .init(floatLiteral: faint ? 0.45 : 0.9))
        var fill = UnlitMaterial(color: color)
        fill.blending = .transparent(opacity: .init(floatLiteral: faint ? 0.08 : 0.16))

        let floor = ModelEntity(mesh: .generatePlane(width: width, depth: depth), materials: [fill])
        floor.position.y = height - 0.005
        outline.addChild(floor)

        // The back and the two sides; the front is dashed, unless it's faint.
        var bars: [(centre: SIMD3<Float>, size: SIMD2<Float>)] = [
            ([0, height, -halfDepth], [width, thickness]),
            ([-halfWidth, height, 0], [thickness, depth]),
            ([halfWidth, height, 0], [thickness, depth]),
        ]
        if faint {
            bars.append(([0, height, halfDepth], [width, thickness]))
        } else {
            let dash: Float = 0.25
            let dashes = max(1, Int(width / (dash * 2)))
            let step = width / Float(dashes)
            for index in 0..<dashes {
                let x = -width / 2 + step * (Float(index) + 0.5)
                bars.append(([x, height, halfDepth], [min(dash, step), thickness]))
            }
        }
        for bar in bars {
            let part = ModelEntity(mesh: .generateBox(width: bar.size.x, height: 0.01, depth: bar.size.y), materials: [line])
            part.position = bar.centre
            outline.addChild(part)
        }
        outline.visit { part in
            if part.components.has(ModelComponent.self) {
                part.components.set(ModelSortGroupComponent(group: order, order: 0))
            }
            part.components.set(DynamicLightShadowComponent(castsShadow: false))
        }
        return outline
    }
}
