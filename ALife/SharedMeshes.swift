import RealityKit

/// The plain shapes the animals and the farmyard are built from, each made
/// once for its size and then shared by every part that size: every
/// tyrannosaurus's teeth, every horse's legs, every post of every fence.
/// Making a rounded box or a sphere takes a while, and a bed of animals
/// has dozens of each, so a bed (or a barn) goes up quicker, and the lot
/// holds one copy of each shape rather than one for every part.
///
/// The meshes are never changed once made, so sharing them changes nothing
/// about how anything looks.
@MainActor
extension MeshResource {
    private static var sharedBoxes: [SIMD4<Float>: MeshResource] = [:]
    private static var sharedSpheres: [Float: MeshResource] = [:]
    private static var sharedCones: [SIMD2<Float>: MeshResource] = [:]
    private static var sharedCylinders: [SIMD2<Float>: MeshResource] = [:]

    /// `generateBox(width:height:depth:cornerRadius:)`, made once for each size.
    static func sharedBox(width: Float, height: Float, depth: Float, cornerRadius: Float = 0) -> MeshResource {
        let key = SIMD4<Float>(width, height, depth, cornerRadius)
        if let mesh = sharedBoxes[key] { return mesh }
        let mesh = MeshResource.generateBox(width: width, height: height, depth: depth, cornerRadius: cornerRadius)
        sharedBoxes[key] = mesh
        return mesh
    }

    /// `generateSphere(radius:)`, made once for each size.
    static func sharedSphere(radius: Float) -> MeshResource {
        if let mesh = sharedSpheres[radius] { return mesh }
        let mesh = MeshResource.generateSphere(radius: radius)
        sharedSpheres[radius] = mesh
        return mesh
    }

    /// `generateCone(height:radius:)`, made once for each size.
    static func sharedCone(height: Float, radius: Float) -> MeshResource {
        let key = SIMD2<Float>(height, radius)
        if let mesh = sharedCones[key] { return mesh }
        let mesh = MeshResource.generateCone(height: height, radius: radius)
        sharedCones[key] = mesh
        return mesh
    }

    /// `generateCylinder(height:radius:)`, made once for each size.
    static func sharedCylinder(height: Float, radius: Float) -> MeshResource {
        let key = SIMD2<Float>(height, radius)
        if let mesh = sharedCylinders[key] { return mesh }
        let mesh = MeshResource.generateCylinder(height: height, radius: radius)
        sharedCylinders[key] = mesh
        return mesh
    }
}
