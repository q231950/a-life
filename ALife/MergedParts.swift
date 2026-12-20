import ALifeSharedUI
import CoreGraphics
import RealityKit

/// Puts the parts of a model that never move against each other into one
/// mesh, with a part for each look, so the lot draws them in a handful of
/// goes rather than one for every fence post, tooth and eye: the plain
/// parts of an animal's body, of each of its legs and of its neck, a bed's
/// tufts of grass, a farmyard's fences, barn and hen house, and the cafe's
/// stonework and the panes of glass along each of its sides.
///
/// Everything keeps the look it had. What moves, or has more to it than a
/// mesh, keeps its own place: anything with a name (an animal's "Gait",
/// "Neck" or "Jaw", a label), a light, and anything with a component of the
/// sim's own, such as a horse or a pane that lights up at night. Glass that
/// lights up at night is merged too, with the panes that light up the same,
/// and keeps its `NightLightsComponent`. Tiny parts, such as eyes, teeth
/// and claws, whose shadows nobody would see, go into a part of their own
/// that casts none.
@MainActor
enum MergedParts {
    /// Merges the plain parts under `root`, and under everything under it
    /// that keeps its own place, into one entity of each. If `material` is
    /// given, as for a hologram, every part takes it, whatever it looked
    /// like before, and they all go into one mesh.
    static func merge(_ root: Entity, as material: (any Material)? = nil) {
        var joints: [Entity] = [root]
        var next = 0
        while next < joints.count {
            let joint = joints[next]
            next += 1
            var folded: [Entity] = []
            for child in joint.children {
                if canFold(child, as: material) {
                    folded.append(child)
                } else {
                    joints.append(child)
                }
            }
            fold(folded, into: joint, as: material)
        }
    }

    /// The parts smaller than this across, in metres, in the space of what
    /// they hang from, cast no shadow.
    private static let tiny: Float = 0.05

    /// What a part may not have, to be merged with others.
    private static let keeps: [any Component.Type] = [
        CollisionComponent.self, InputTargetComponent.self, BillboardComponent.self, OpacityComponent.self,
        ModelSortGroupComponent.self, PointLightComponent.self, SpotLightComponent.self, DirectionalLightComponent.self,
        ImageBasedLightComponent.self, ImageBasedLightReceiverComponent.self, ChannelAudioComponent.self,
        HorseComponent.self, AnimalComponent.self, PenAnimalComponent.self, WalkComponent.self, HologramComponent.self,
        SpinComponent.self, BlinkComponent.self, PaintComponent.self, BoxEdgesComponent.self, NightBulbComponent.self,
        RoomLightsComponent.self, RoomGlowComponent.self, NyanComponent.self, WritingComponent.self, RingComponent.self,
        BurstComponent.self, SheepComponent.self, CommuteComponent.self, VisitComponent.self, TileComponent.self,
        LotComponent.self, CameraRigComponent.self, SkyComponent.self, RoomTileComponent.self,
    ]

    /// Whether `entity`, and everything under it, is plain enough to be
    /// merged into what it hangs from.
    private static func canFold(_ entity: Entity, as material: (any Material)?) -> Bool {
        guard entity.name.isEmpty, entity.isEnabled,
              type(of: entity) == Entity.self || type(of: entity) == ModelEntity.self,
              !keeps.contains(where: { entity.components.has($0) }) else { return false }
        if material == nil, let model = entity.components[ModelComponent.self],
           !entity.components.has(NightLightsComponent.self),
           !model.materials.allSatisfy({ look(of: $0) != nil }) {
            return false
        }
        return entity.children.allSatisfy { canFold($0, as: material) }
    }

    // MARK: Folding

    /// Which merged entity a part goes into: one for parts that cast a
    /// shadow and one for those that don't, and one for each kind of glass
    /// that lights up at night.
    private struct Holder: Hashable {
        var lights: NightLightsComponent.Look?
        var castsShadow: Bool
    }

    /// The parts going into one merged entity, a mesh part for each look,
    /// in the order they were first met.
    private struct Bin {
        var lights: NightLightsComponent?
        var looks: [[Float]] = []
        var materials: [[Float]: any Material] = [:]
        var shapes: [[Float]: Shape] = [:]
    }

    /// Triangles, in the space of what they are merged into.
    private struct Shape {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        mutating func add(_ other: Shape) {
            let first = UInt32(positions.count)
            positions += other.positions
            normals += other.normals
            uvs += other.uvs
            indices += other.indices.map { $0 + first }
        }
    }

    /// Merges `parts`, which hang from `joint`, into new entities under it,
    /// and takes them away, unless there are too few to be worth it.
    private static func fold(_ parts: [Entity], into joint: Entity, as material: (any Material)?) {
        var models: [(entity: Entity, matrix: simd_float4x4)] = []
        for part in parts {
            gather(part, part.transform.matrix, into: &models)
        }
        guard models.count >= 2 else { return }

        var bins: [Holder: Bin] = [:]
        var order: [Holder] = []
        for (entity, matrix) in models {
            guard let model = entity.components[ModelComponent.self] else { continue }
            let pieces = shapes(of: model.mesh, matrix)
            guard !pieces.isEmpty else { continue }
            let shadowless = entity.components[DynamicLightShadowComponent.self]?.castsShadow == false
            let lights = material == nil ? entity.components[NightLightsComponent.self] : nil

            let holder: Holder
            if material != nil {
                holder = Holder(lights: nil, castsShadow: !shadowless)
            } else if let lights {
                holder = Holder(lights: lights.look, castsShadow: !shadowless)
            } else {
                holder = Holder(lights: nil, castsShadow: !shadowless && !isTiny(pieces))
            }
            if bins[holder] == nil {
                bins[holder] = Bin(lights: lights)
                order.append(holder)
            }

            for (index, shape) in pieces {
                let key: [Float]
                let look: any Material
                if let material {
                    key = []
                    look = material
                } else if lights != nil {
                    key = [Float(index)] // dark windows, then lit ones
                    look = model.materials.isEmpty ? UnlitMaterial() : model.materials[min(index, model.materials.count - 1)]
                } else {
                    guard !model.materials.isEmpty else { continue }
                    look = model.materials[min(index, model.materials.count - 1)]
                    key = Self.look(of: look) ?? []
                }
                if bins[holder]?.shapes[key] == nil {
                    bins[holder]?.looks.append(key)
                    bins[holder]?.materials[key] = look
                    bins[holder]?.shapes[key] = Shape()
                }
                bins[holder]?.shapes[key]?.add(shape)
            }
        }

        // Every mesh is made before anything is taken away, so if one can't
        // be made, it all stays as it was.
        var merged: [ModelEntity] = []
        for holder in order {
            guard let bin = bins[holder], !bin.looks.isEmpty else { continue }
            var descriptors: [MeshDescriptor] = []
            var materials: [any Material] = []
            for key in bin.looks {
                guard let shape = bin.shapes[key], !shape.indices.isEmpty, let look = bin.materials[key] else { continue }
                var descriptor = MeshDescriptor(name: "Merged")
                descriptor.positions = MeshBuffers.Positions(shape.positions)
                descriptor.normals = MeshBuffers.Normals(shape.normals)
                descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(shape.uvs)
                descriptor.primitives = .triangles(shape.indices)
                // The glass that lights up keeps its two materials, dark then
                // lit, which `DaySystem` sets as the light changes.
                let index = bin.lights != nil ? UInt32(key.first ?? 0) : UInt32(materials.count)
                descriptor.materials = .allFaces(index)
                descriptors.append(descriptor)
                materials.append(look)
            }
            guard !descriptors.isEmpty, let mesh = try? MeshResource.generate(from: descriptors) else { return }
            let entity: ModelEntity
            if let lights = bin.lights {
                entity = ModelEntity(mesh: mesh, materials: lights.materials(lit: 0))
                entity.components.set(lights)
            } else {
                entity = ModelEntity(mesh: mesh, materials: materials)
            }
            if !holder.castsShadow {
                entity.components.set(DynamicLightShadowComponent(castsShadow: false))
            }
            merged.append(entity)
        }

        for part in parts {
            part.removeFromParent()
        }
        for entity in merged {
            joint.addChild(entity)
        }
    }

    /// Every entity with a mesh under `entity`, itself included, and where
    /// it is in the space of what `entity` hangs from.
    private static func gather(_ entity: Entity, _ matrix: simd_float4x4, into models: inout [(entity: Entity, matrix: simd_float4x4)]) {
        if entity.components.has(ModelComponent.self) {
            models.append((entity, matrix))
        }
        for child in entity.children {
            gather(child, matrix * child.transform.matrix, into: &models)
        }
    }

    /// The triangles of `mesh` moved by `matrix`, with the index of the
    /// material each part of it is drawn in.
    private static func shapes(of mesh: MeshResource, _ matrix: simd_float4x4) -> [(index: Int, shape: Shape)] {
        var shapes: [(index: Int, shape: Shape)] = []
        let contents = mesh.contents
        for instance in contents.instances {
            guard let model = contents.models[instance.model] else { continue }
            let transform = matrix * instance.transform
            let linear = simd_float3x3(
                SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
                SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
            )
            let determinant = linear.determinant
            guard abs(determinant) > 1e-12 else { continue }
            let normalMatrix = linear.inverse.transpose
            // Turned inside out by a mirror, the triangles go round the other way.
            let mirrored = determinant < 0

            for part in model.parts {
                guard let indices = part.triangleIndices?.elements else { continue }
                let positions = part.positions.elements
                let normals = part.normals?.elements
                let uvs = part.textureCoordinates?.elements
                var shape = Shape()
                shape.positions = positions.map { (point: SIMD3<Float>) -> SIMD3<Float> in
                    let moved = transform * SIMD4<Float>(point, 1)
                    return SIMD3<Float>(moved.x, moved.y, moved.z)
                }
                shape.normals = positions.indices.map { (index: Int) -> SIMD3<Float> in
                    guard let normals, index < normals.count else { return SIMD3<Float>(0, 1, 0) }
                    let turned = normalMatrix * normals[index]
                    let length = simd_length(turned)
                    return length > 0 ? turned / length : SIMD3<Float>(0, 1, 0)
                }
                shape.uvs = positions.indices.map { (index: Int) -> SIMD2<Float> in
                    guard let uvs, index < uvs.count else { return .zero }
                    return uvs[index]
                }
                if mirrored {
                    var flipped: [UInt32] = []
                    flipped.reserveCapacity(indices.count)
                    var start = 0
                    while start + 2 < indices.count {
                        flipped += [indices[start], indices[start + 2], indices[start + 1]]
                        start += 3
                    }
                    shape.indices = flipped
                } else {
                    shape.indices = indices
                }
                shapes.append((part.materialIndex, shape))
            }
        }
        return shapes
    }

    /// Whether a part made of `pieces` is too small for its shadow to show.
    private static func isTiny(_ pieces: [(index: Int, shape: Shape)]) -> Bool {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for piece in pieces {
            for point in piece.shape.positions {
                low = simd_min(low, point)
                high = simd_max(high, point)
            }
        }
        guard low.x <= high.x else { return false }
        return (high - low).max() < tiny
    }

    // MARK: Looks

    /// What tells `material` apart from materials that look different, or
    /// `nil` if it can't be told and so isn't merged with anything: plain
    /// colours, with no texture, that you can't see through.
    private static func look(of material: any Material) -> [Float]? {
        if let simple = material as? SimpleMaterial {
            guard simple.color.texture == nil,
                  case .float(let roughness) = simple.roughness,
                  case .float(let metallic) = simple.metallic,
                  let tint = components(of: simple.color.tint), tint.w >= 1 else { return nil }
            return [0, tint.x, tint.y, tint.z, roughness, metallic]
        }
        if let unlit = material as? UnlitMaterial {
            guard unlit.color.texture == nil, case .opaque = unlit.blending,
                  let tint = components(of: unlit.color.tint), tint.w >= 1 else { return nil }
            return [1, tint.x, tint.y, tint.z]
        }
        return nil
    }

    /// `color`'s red, green, blue and alpha, in extended sRGB.
    private static func components(of color: PlatformColor) -> SIMD4<Float>? {
        guard let space = CGColorSpace(name: CGColorSpace.extendedSRGB),
              let converted = color.cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count >= 4 else { return nil }
        return SIMD4(Float(parts[0]), Float(parts[1]), Float(parts[2]), Float(parts[3]))
    }
}
