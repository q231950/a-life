import ALifeClient
import ALifeSharedUI
import CoreGraphics
import CoreText
import RealityKit

/// Somewhere in the office that can be written on: a whiteboard, or the
/// screen on a desk. `Whiteboard.write(_:on:)` writes on each of these
/// among an entity's children.
struct WritingComponent: Component {
    /// How much room there is to write in, in metres, round the entity's
    /// middle.
    let width: Float
    let height: Float
    /// How big the letters are, before they are made smaller to fit.
    let fontSize: Float
    /// A font by name, such as a handwriting one, or `nil` for the system's.
    let fontName: String?
    /// The colour of the writing.
    let ink: PlatformColor
    /// Whether the writing is in the middle, as on a screen, or starts at
    /// the top left, as on a whiteboard.
    let isCentred: Bool
}

/// The whiteboards in the characters' rooms, as `OfficePlan.whiteboard`
/// puts them: on legs of their own in the back corner by the partition in
/// every other room, and hung on the back wall in the rest. Each character
/// writes up on its board the last thing it said, and its screen shows the
/// tokens it has gone through and how full its context is while it works.
/// `OfficeBuilding` puts them up; `World` writes on them.
@MainActor
enum Whiteboard {
    /// The name of the whiteboard in the room of the character in `slot`.
    static func boardName(slot: Int) -> String { "Whiteboard \(slot)" }
    /// The name of the screen on the desk in the room of the character in
    /// `slot`.
    static func screenName(slot: Int) -> String { "Screen \(slot)" }

    /// How tall a board is, and how high its bottom edge is off the floor:
    /// on the wall, over the sheep's heads; standing, a little lower.
    private static let boardHeight: Float = 0.62
    private static let wallHeight: Float = 0.62
    private static let standHeight: Float = 0.5
    /// A handwriting font, as if written with a marker.
    private static let marker = "Noteworthy-Bold"

    /// The whiteboard `plan` has in `room`, in `lot`'s space, empty, with a
    /// marker in `shirt`'s colour on its tray.
    static func make(_ plan: OfficePlan.Whiteboard, in room: OfficePlan.Room, shirt: PlatformColor?, on lot: LotComponent) -> Entity {
        let board = Entity()
        board.name = boardName(slot: room.slot)
        board.position = lot.position(of: plan.spot, height: room.floor)
        board.orientation = simd_quatf(angle: plan.turn, axis: [0, 1, 0])

        let width = plan.width
        let bottom: Float
        let front: Float
        switch plan.style {
        case .onTheWall:
            // Clear of the back wall and its neon.
            bottom = wallHeight
            front = 0.12
        case .standing:
            bottom = standHeight
            front = 0.02
            addStand(to: board, width: width, top: bottom + boardHeight + 0.04)
        }
        let middle = bottom + boardHeight / 2

        let frame = ModelEntity(
            mesh: .generateBox(width: width + 0.05, height: boardHeight + 0.05, depth: 0.03, cornerRadius: 0.01),
            materials: [SimpleMaterial(color: PlatformColor(white: 0.72, alpha: 1), roughness: 0.25, isMetallic: true)]
        )
        frame.position = [0, middle, front - 0.005]
        board.addChild(frame)
        let surface = ModelEntity(
            mesh: .generateBox(width: width, height: boardHeight, depth: 0.03),
            materials: [SimpleMaterial(color: PlatformColor(white: 0.98, alpha: 1), roughness: 0.15, isMetallic: false)]
        )
        surface.position = [0, middle, front]
        board.addChild(surface)

        // A tray along the bottom, with a marker in the character's colour.
        let tray = ModelEntity(mesh: .generateBox(width: width * 0.6, height: 0.02, depth: 0.06), materials: [Buildings.material(PlatformColor(white: 0.72, alpha: 1), roughness: 0.3)])
        tray.position = [0, bottom - 0.02, front + 0.04]
        board.addChild(tray)
        if let shirt {
            let pen = ModelEntity(mesh: .generateCylinder(height: 0.12, radius: 0.012), materials: [Buildings.material(shirt, roughness: 0.4)])
            pen.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            pen.position = [width * 0.15, bottom - 0.002, front + 0.04]
            board.addChild(pen)
        }

        let writing = Entity()
        writing.position = [0, middle, front + 0.017]
        writing.components.set(WritingComponent(
            width: width - 0.08, height: boardHeight - 0.08, fontSize: 0.045, fontName: marker,
            ink: PlatformColor(red: 0.1, green: 0.16, blue: 0.45, alpha: 1), isCentred: false
        ))
        board.addChild(writing)
        return board
    }

    /// Two legs on feet, a little apart from the board's sides, up to `top`.
    private static func addStand(to board: Entity, width: Float, top: Float) {
        let metal = SimpleMaterial(color: PlatformColor(white: 0.6, alpha: 1), roughness: 0.3, isMetallic: true)
        for side: Float in [-1, 1] {
            let x = side * (width / 2 + 0.04)
            let leg = ModelEntity(mesh: .generateBox(width: 0.03, height: top, depth: 0.03), materials: [metal])
            leg.position = [x, top / 2, 0]
            board.addChild(leg)
            let foot = ModelEntity(mesh: .generateBox(width: 0.05, height: 0.03, depth: OfficePlan.whiteboardStandDepth, cornerRadius: 0.01), materials: [metal])
            foot.position = [x, 0.015, 0]
            board.addChild(foot)
        }
        let bar = ModelEntity(mesh: .generateBox(width: width + 0.08, height: 0.025, depth: 0.025), materials: [metal])
        bar.position = [0, 0.2, 0]
        board.addChild(bar)
    }

    /// Writes `text` on each writing surface among `thing`'s children, in
    /// place of what was there, or wipes them clean if it is `nil` or empty.
    /// The writing is made smaller if it wouldn't fit otherwise.
    static func write(_ text: String?, on thing: Entity) {
        for surface in thing.children {
            guard let writing = surface.components[WritingComponent.self] else { continue }
            for words in Array(surface.children) {
                words.removeFromParent()
            }
            guard let text, !text.isEmpty else { continue }

            let size = CGFloat(writing.fontSize)
            let font = writing.fontName.flatMap { MeshResource.Font(name: $0, size: size) } ?? .systemFont(ofSize: size)
            let mesh = MeshResource.generateText(
                text,
                extrusionDepth: 0.001,
                font: font,
                containerFrame: CGRect(x: 0, y: 0, width: CGFloat(writing.width), height: CGFloat(writing.height)),
                alignment: writing.isCentred ? .center : .left,
                lineBreakMode: .byWordWrapping
            )
            let words = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: writing.ink)])
            let bounds = mesh.bounds
            let scale = min(1, writing.width / max(bounds.extents.x, 0.001), writing.height / max(bounds.extents.y, 0.001))
            words.scale = SIMD3(repeating: scale)
            if writing.isCentred {
                words.position = [-bounds.center.x * scale, -bounds.center.y * scale, 0]
            } else {
                // From the top left of the room to write in.
                words.position = [-writing.width / 2 - bounds.min.x * scale, writing.height / 2 - bounds.max.y * scale, 0]
            }
            surface.addChild(words)
        }
    }
}
