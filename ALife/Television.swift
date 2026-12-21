import ALifeSharedUI
import RealityKit

/// The picture on a telly in the office: a little pixel cat with a body
/// like a pink-iced toaster pastry, flying across a starry night with a
/// rainbow streaming out behind it. It is drawn out of flat squares, one
/// for each block of pixels (see `Television`), and `NyanSystem` moves them
/// a step at a time, as an old video game does: the stars stream past, the
/// rainbow waves and the cat bobs up and down. It is only on while its room
/// is lit (see `RoomLightSystem`).
struct NyanComponent: Component {
    /// How big one of its pixels is, in metres.
    let pixel: Float
    /// How long it has been on, in seconds.
    var clock: Float = 0
    /// The step it showed last, or -1 before it has shown one.
    var frame = -1

    init(pixel: Float) {
        self.pixel = pixel
    }

    static let catName = "Nyan cat"
    /// How far up from the middle of the picture the cat flies, in pixels.
    static let catY: Float = 0
    /// How many pieces its rainbow is in.
    static let rainbowSegments = 5
    static func rainbowName(_ index: Int) -> String { "Rainbow \(index)" }
    static func starName(_ index: Int) -> String { "Star \(index)" }
    /// Where the stars start out, in pixels from the middle of the picture.
    static let stars: [(x: Float, y: Float)] = [
        (-15, 8), (-4, 10), (9, 7), (16, -9), (2, -10), (-12, -8), (13, 2), (-17, 1),
    ]
    /// How far from the middle a star comes before it goes round again,
    /// in pixels: far enough that it doesn't stick out of the picture.
    static let starEdge: Float = 18.5
}

/// Moves each telly's picture on a step at a time (see `NyanComponent`).
struct NyanSystem: System {
    private static let query = EntityQuery(where: .has(NyanComponent.self))

    /// How long each step is shown for, in seconds.
    private static let frameDuration: Float = 0.125

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let deltaTime = Float(context.deltaTime)
        for picture in context.entities(matching: Self.query, updatingSystemWhen: .rendering) {
            guard var state = picture.components[NyanComponent.self] else { continue }
            state.clock += deltaTime
            // Round again after 74 steps, when the stars are back where they
            // started (two pixels a step across 37) and the rainbow and the
            // cat too, so the clock stays small.
            let turn = 74 * Self.frameDuration
            if state.clock >= turn { state.clock -= turn }
            let frame = Int(state.clock / Self.frameDuration)
            if frame != state.frame {
                state.frame = frame
                show(frame, on: picture, pixel: state.pixel)
            }
            picture.components[NyanComponent.self] = state
        }
    }

    /// Shows the `frame`th step of the picture.
    private func show(_ frame: Int, on picture: Entity, pixel: Float) {
        let bob: Float = frame % 2 == 0 ? 0 : 1
        picture.findEntity(named: NyanComponent.catName)?.position.y = (NyanComponent.catY + bob) * pixel
        for index in 0..<NyanComponent.rainbowSegments {
            // Every other piece of the rainbow up a pixel, and the rest
            // down, in turn.
            let up: Float = (index + frame) % 2 == 0 ? 0 : 1
            picture.findEntity(named: NyanComponent.rainbowName(index))?.position.y = up * pixel
        }
        let edge = NyanComponent.starEdge
        for (index, star) in NyanComponent.stars.enumerated() {
            // Streaming past from right to left, two pixels a step, and
            // round again from the right once off the left edge.
            var x = (star.x - 2 * Float(frame) + edge).truncatingRemainder(dividingBy: 2 * edge)
            if x < 0 { x += 2 * edge }
            picture.findEntity(named: NyanComponent.starName(index))?.position.x = (x - edge) * pixel
        }
    }
}

/// A telly hung on the wall of a room in the office, showing a flying cat
/// (see `NyanComponent`) while the room is lit, and dark otherwise. The
/// picture is made here, in code, rather than from an image.
@MainActor
enum Television {
    /// How many pixels across and up its picture is.
    private static let columns: Float = 40
    private static let rows: Float = 24
    /// How wide its picture is, in metres.
    private static let pictureWidth: Float = 0.7
    /// How wide each piece of the rainbow is, in pixels.
    private static let segmentWidth: Float = 4

    /// A telly, its back against a wall, facing +z, with the middle of its
    /// screen at its origin.
    static func make() -> Entity {
        let pixel = pictureWidth / columns
        let width = pictureWidth, height = rows * pixel
        let telly = Entity()
        telly.name = "Television"

        let casing = ModelEntity(
            mesh: .generateBox(width: width + 0.06, height: height + 0.06, depth: 0.035, cornerRadius: 0.008),
            materials: [Buildings.material(PlatformColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1), roughness: 0.35)]
        )
        telly.addChild(casing)
        // The screen while it's off: dark, shiny glass.
        let glass = ModelEntity(
            mesh: .generatePlane(width: width, height: height),
            materials: [SimpleMaterial(color: PlatformColor(white: 0.03, alpha: 1), roughness: 0.1, isMetallic: false)]
        )
        glass.position = [0, 0, 0.0185]
        telly.addChild(glass)

        let picture = makePicture(pixel: pixel)
        picture.position = [0, 0, 0.0205]
        picture.isEnabled = false // until its room is lit
        telly.addChild(picture)
        return telly
    }

    /// The picture, in layers a little apart from back to front: the sky,
    /// the stars, the rainbow and the cat.
    private static func makePicture(pixel: Float) -> Entity {
        let picture = Entity()
        picture.name = "Nyan picture"
        picture.components.set(NyanComponent(pixel: pixel))
        let square = MeshResource.generatePlane(width: 1, height: 1)

        // A block of pixels, `width` by `height` from (`x`, `y`) at its
        // bottom left, in pixels from the middle of its parent, `layer`s
        // in front of the sky.
        func block(_ x: Float, _ y: Float, _ width: Float, _ height: Float, _ color: PlatformColor, layer: Float) -> ModelEntity {
            let block = ModelEntity(mesh: square, materials: [UnlitMaterial(color: color)])
            block.scale = [width * pixel, height * pixel, 1]
            block.position = [(x + width / 2) * pixel, (y + height / 2) * pixel, layer * 0.0015]
            return block
        }

        // The night sky, deep blue.
        picture.addChild(block(-columns / 2, -rows / 2, columns, rows, PlatformColor(red: 0.06, green: 0.24, blue: 0.45, alpha: 1), layer: 0))

        // Stars, each a little cross of pixels.
        let white = PlatformColor(white: 1, alpha: 1)
        for (index, spot) in NyanComponent.stars.enumerated() {
            let star = Entity()
            star.name = NyanComponent.starName(index)
            star.position = [spot.x * pixel, spot.y * pixel, 0]
            star.addChild(block(-1.5, -0.5, 3, 1, white, layer: 1))
            star.addChild(block(-0.5, -1.5, 1, 3, white, layer: 1))
            picture.addChild(star)
        }

        // The rainbow, from the left edge to the cat, in pieces that wave.
        let bands: [PlatformColor] = [
            PlatformColor(red: 1, green: 0.05, blue: 0.05, alpha: 1),
            PlatformColor(red: 1, green: 0.6, blue: 0.05, alpha: 1),
            PlatformColor(red: 1, green: 0.95, blue: 0.1, alpha: 1),
            PlatformColor(red: 0.25, green: 0.95, blue: 0.1, alpha: 1),
            PlatformColor(red: 0.1, green: 0.6, blue: 1, alpha: 1),
            PlatformColor(red: 0.45, green: 0.25, blue: 1, alpha: 1),
        ]
        for index in 0..<NyanComponent.rainbowSegments {
            let segment = Entity()
            segment.name = NyanComponent.rainbowName(index)
            let left = -columns / 2 + Float(index) * segmentWidth
            for (band, color) in bands.enumerated() {
                // From red at the top down to violet, round the cat's middle.
                segment.addChild(block(left, NyanComponent.catY + 2 - Float(band), segmentWidth, 1, color, layer: 2))
            }
            picture.addChild(segment)
        }

        // The cat, its pastry just over the rainbow's end.
        let cat = Entity()
        cat.name = NyanComponent.catName
        cat.position = [5 * pixel, NyanComponent.catY * pixel, 0]
        let crust = PlatformColor(red: 1, green: 0.8, blue: 0.6, alpha: 1)
        let icing = PlatformColor(red: 1, green: 0.6, blue: 1, alpha: 1)
        let sprinkle = PlatformColor(red: 1, green: 0.2, blue: 0.6, alpha: 1)
        let fur = PlatformColor(white: 0.6, alpha: 1)
        let black = PlatformColor(white: 0.05, alpha: 1)
        let cheek = PlatformColor(red: 1, green: 0.6, blue: 0.6, alpha: 1)
        // Its tail and legs, behind the pastry.
        cat.addChild(block(-9, 0, 3, 2, fur, layer: 3))
        for x: Float in [-5, -2, 1, 4] {
            cat.addChild(block(x, -6, 2, 2, fur, layer: 3))
        }
        // The pastry: crust, icing and sprinkles.
        cat.addChild(block(-6, -4, 12, 8, crust, layer: 4))
        cat.addChild(block(-5, -3, 10, 6, icing, layer: 5))
        let sprinkles: [(x: Float, y: Float)] = [(-4, 1), (-1, 2), (1, 0), (-3, -2), (0, -2), (-2, 0)]
        for spot in sprinkles {
            cat.addChild(block(spot.x, spot.y, 1, 1, sprinkle, layer: 6))
        }
        // Its head, poking out of the front, with ears, eyes, cheeks and a
        // mouth.
        cat.addChild(block(3, -3, 7, 5, fur, layer: 6))
        cat.addChild(block(3, 2, 2, 2, fur, layer: 6))
        cat.addChild(block(8, 2, 2, 2, fur, layer: 6))
        cat.addChild(block(5, 0, 1, 1, black, layer: 7))
        cat.addChild(block(8, 0, 1, 1, black, layer: 7))
        cat.addChild(block(4, -2, 1, 1, cheek, layer: 7))
        cat.addChild(block(9, -2, 1, 1, cheek, layer: 7))
        cat.addChild(block(6, -2, 2, 1, black, layer: 7))
        picture.addChild(cat)
        return picture
    }
}
