import ALifeClient
import Foundation
import Metal
import RealityKit

/// The outside of the lot's box: its four walls and its top, plain, like the
/// outside of a diorama, which only shows once you zoom out far enough for
/// the camera to leave the box (see `CameraReach`). Only the sides standing
/// between the camera and the inside of the box show
/// (`HorizonPlan.sidesInTheWay(of:)`), each with a round hole cut in it in
/// the middle of what the camera sees, small as it comes out and wider the
/// further out it goes (`CameraReach.cutaway(outside:)`), so you look in at
/// the lot through it. The sides across the box from the camera stay whole,
/// with the world painted on their insides. The hole is cut by a surface
/// shader, `boxShellSurface` in BoxShell.metal; where that can't be made,
/// the box has no outside, and the sides in the way don't show at all.
@MainActor
enum BoxShell {
    /// How far out from the box's own sides its outside is, in metres, so
    /// the two never meet.
    nonisolated static let gap: Float = 0.02
    /// How far under the grass the walls' outsides go, so nothing of the
    /// lot's edge shows under them.
    nonisolated static let sink: Float = 0.3
    /// The colour of the box's outside, a warm, pale card.
    nonisolated static let color = SIMD3<Float>(0.82, 0.79, 0.74)
    /// What a side is cut with when nothing is cut out of it (see
    /// BoxShell.metal).
    nonisolated static let whole = SIMD4<Float>(0, 0, 0, 2)

    /// The box's outside, hidden until the camera leaves the box.
    static func make() -> Entity {
        let shell = Entity()
        shell.name = "Box shell"
        guard let material = makeMaterial() else { return shell }
        var faces: [BoxShellComponent.Face] = []
        // The walls and the sky; never the lot, which the camera stays over.
        for side in HorizonPlan.sides where side.y < 0.5 {
            guard let mesh = makeSide(facing: side) else { continue }
            let face = ModelEntity(mesh: mesh, materials: [material])
            face.name = side.y < -0.5 ? "Box shell top" : "Box shell wall"
            face.components.set(DynamicLightShadowComponent(castsShadow: false))
            face.isEnabled = false
            shell.addChild(face)
            faces.append(.init(side: side, entity: face))
        }
        shell.components.set(BoxShellComponent(faces: faces))
        return shell
    }

    /// Shows the sides of `shell` in the way of a camera at `eye`, in the
    /// lot's space, looking `forward`, in the scene's, each with the hole
    /// in it, and hides the rest.
    static func cut(_ shell: Entity, eye: SIMD3<Float>, forward: SIMD3<Float>) {
        guard var state = shell.components[BoxShellComponent.self] else { return }
        let inTheWay = HorizonPlan.sidesInTheWay(of: eye)
        let cut = CameraReach.cutaway(outside: HorizonPlan.outside(eye)).map { angle in
            SIMD4<Float>(simd_normalize(forward), cos(angle * .pi / 180))
        } ?? whole

        var changed = false
        for index in state.faces.indices {
            let face = state.faces[index]
            let shows = inTheWay.contains { simd_distance($0, face.side) < 0.01 }
            if face.entity.isEnabled != shows {
                face.entity.isEnabled = shows
            }
            guard shows, simd_distance(face.cut, cut) > 1e-5,
                  var material = face.entity.model?.materials.first as? CustomMaterial else { continue }
            material.custom.value = cut
            face.entity.model?.materials = [material]
            state.faces[index].cut = cut
            changed = true
        }
        if changed {
            shell.components.set(state)
        }
    }

    /// The material the box's outside is drawn in, with the hole cut by
    /// `boxShellSurface`, or `nil` where that shader can't be had.
    private static func makeMaterial() -> CustomMaterial? {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        let shader = CustomMaterial.SurfaceShader(named: "boxShellSurface", in: library)
        guard var material = try? CustomMaterial(surfaceShader: shader, lightingModel: .lit) else { return nil }
        material.baseColor = .init(tint: PlatformColor(color))
        material.custom.value = whole
        return material
    }

    /// The outside of the side facing `side`, into the box: a single face,
    /// facing out of it, just outside the side, and as big as it, from a
    /// little under the grass.
    private static func makeSide(facing side: SIMD3<Float>) -> MeshResource? {
        let half = HorizonPlan.halfWidth + gap
        let low = SIMD3<Float>(-half, -sink, -half), high = SIMD3<Float>(half, HorizonPlan.wallHeight + gap, half)
        // The way across the side, and the two ways along it.
        let across = abs(side.x) > 0.5 ? 0 : abs(side.y) > 0.5 ? 1 : 2
        let first = (across + 1) % 3, second = (across + 2) % 3

        var corners: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = []
        for (u, v) in [(Float(0), Float(0)), (1, 0), (1, 1), (0, 1)] {
            var corner = SIMD3<Float>.zero
            corner[across] = side[across] > 0 ? low[across] : high[across]
            corner[first] = u > 0 ? high[first] : low[first]
            corner[second] = v > 0 ? high[second] : low[second]
            corners.append(corner)
            coordinates.append([u, v])
        }
        let outward = -side
        // Wound to face out of the box.
        let cross = simd_cross(corners[1] - corners[0], corners[2] - corners[0])
        let indices: [UInt32] = simd_dot(cross, outward) > 0 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2]

        var descriptor = MeshDescriptor(name: "Box shell")
        descriptor.positions = MeshBuffers.Positions(corners)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: outward, count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

/// The box's outside (see `BoxShell`), for `CameraRigSystem` to show and cut
/// as the camera moves.
struct BoxShellComponent: Component {
    /// One side of the box's outside.
    struct Face {
        /// Which way the side it is the outside of faces, into the box, as
        /// `HorizonPlan.sides` has it.
        var side: SIMD3<Float>
        let entity: ModelEntity
        /// What it was last cut with (see BoxShell.metal).
        var cut: SIMD4<Float> = BoxShell.whole
    }

    var faces: [Face]
}
