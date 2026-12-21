import ALifeClient
import ALifeSharedUI
import CoreGraphics
import RealityKit

/// The office the characters work in, on its tiles in the middle of
/// the lot (see `OfficePlan`): a modern block of glass with neon along its
/// edges, a lobby on the ground floor with the door at the front and a lift
/// at the back, and a storey for every two characters over it. Each
/// character has a room of its own in the colour of its shirt, with a desk
/// by the front window where you can see it through the glass while it
/// works, a whiteboard, a floor lamp, and a couch or a telly on the wall.
/// The room's lights come on while its character is at its desk (see
/// `RoomLightSystem`). The lobby's walls, which you and the characters
/// walk round and in at the door, are on the lot's floor plan; the rooms'
/// floors take taps of their own, so you can take the lift up and walk about
/// them (see `VisitSystem`). The rest is only what you see.
@MainActor
enum OfficeBuilding {
    /// The office with a room for each slot in `shirts`, up to the highest,
    /// each lit in the shirt of the character in that slot, or left dark if
    /// nobody has it at the moment. Its parts stand in `lot`'s space.
    static func make(rooms shirts: [Int: PlatformColor], on lot: LotComponent) -> Entity {
        let office = Entity()
        office.name = "Office"

        let rooms = OfficePlan.rooms(tintedBy: shirts)
        let storeys = OfficePlan.storeys(forRooms: rooms.count)
        let storeyHeight = OfficePlan.storeyHeight
        let top = Float(storeys) * storeyHeight

        let area = OfficePlan.footprint
        let corner = lot.position(x: Float(area.x) - 0.5, y: Float(area.y) - 0.5)
        let far = lot.position(x: Float(area.xs.upperBound) - 0.5, y: Float(area.ys.upperBound) - 0.5)
        let shell = Shell(left: corner.x, right: far.x, back: corner.z, front: far.z)

        addLobby(to: office, shell: shell, on: lot)
        for storey in 1..<storeys {
            let floor = Float(storey) * storeyHeight
            addSlab(to: office, shell: shell, at: floor)
            addGlass(to: office, shell: shell, from: floor, to: floor + storeyHeight - slabDepth, door: nil)
            // A frosted wall between the two rooms.
            let partition = ModelEntity(
                mesh: .generateBox(width: 0.05, height: storeyHeight - slabDepth, depth: shell.depth - 0.08),
                materials: [Buildings.material(PlatformColor(white: 0.92, alpha: 1), roughness: 0.4)]
            )
            partition.position = [shell.centreX, floor + (storeyHeight - slabDepth) / 2, shell.centreZ]
            office.addChild(partition)
        }
        for (room, shirt) in rooms {
            addRoom(room, shirt: shirt, to: office, on: lot)
        }
        // Rooms nobody has yet, to fill the top storey.
        for slot in rooms.count..<((storeys - 1) * OfficePlan.roomsPerStorey) {
            addRoom(OfficePlan.room(forSlot: slot), shirt: nil, to: office, on: lot)
        }
        addFrame(to: office, shell: shell, height: top)
        addRoof(to: office, shell: shell, on: top)
        addRoofGarden(to: office, shell: shell, on: top)
        return office
    }

    // MARK: Parts

    /// The office's outside edges, in the lot's space.
    private struct Shell {
        let left: Float, right: Float, back: Float, front: Float
        var width: Float { right - left }
        var depth: Float { front - back }
        var centreX: Float { (left + right) / 2 }
        var centreZ: Float { (back + front) / 2 }
    }

    /// How thick the floors between storeys are.
    private static let slabDepth: Float = 0.1
    private static let cyan = PlatformColor(red: 0.2, green: 0.95, blue: 1, alpha: 1)
    private static let magenta = PlatformColor(red: 1, green: 0.2, blue: 0.75, alpha: 1)
    private static let steel = PlatformColor(red: 0.13, green: 0.14, blue: 0.17, alpha: 1)

    /// The ground floor: a polished floor, glass all round with the doorway
    /// open at the front, a lift at the back, a reception desk and planters.
    private static func addLobby(to office: Entity, shell: Shell, on lot: LotComponent) {
        let floor = ModelEntity(
            mesh: .generateBox(width: shell.width, height: 0.01, depth: shell.depth),
            materials: [SimpleMaterial(color: PlatformColor(white: 0.2, alpha: 1), roughness: 0.15, isMetallic: false)]
        )
        floor.position = [shell.centreX, 0.005, shell.centreZ]
        office.addChild(floor)

        let doorway = LotPlan.doorway.map { lot.position(of: Tile(x: $0.x, z: $0.y)).x }
        let door = (left: (doorway.min() ?? 0) - 0.5, right: (doorway.max() ?? 0) + 0.5)
        let ceiling = OfficePlan.storeyHeight - slabDepth
        addGlass(to: office, shell: shell, from: 0, to: ceiling, door: door)

        // The doorway, framed in neon, under a canopy.
        let pink = UnlitMaterial(color: magenta)
        for x in [door.left, door.right] {
            office.addChild(bar(from: [x, 0, shell.front], to: [x, ceiling - 0.15, shell.front], thickness: 0.05, pink))
        }
        let canopy = ModelEntity(mesh: .generateBox(width: door.right - door.left + 0.6, height: 0.05, depth: 0.6), materials: [Buildings.material(steel, roughness: 0.3)])
        canopy.position = [(door.left + door.right) / 2, ceiling - 0.1, shell.front + 0.3]
        office.addChild(canopy)
        office.addChild(bar(from: [door.left - 0.3, ceiling - 0.13, shell.front + 0.6], to: [door.right + 0.3, ceiling - 0.13, shell.front + 0.6], thickness: 0.035, pink))

        // The lift, at the back where the characters step in.
        let lifts = [OfficePlan.lift(forSlot: 0), OfficePlan.lift(forSlot: 1)].map { lot.position(of: Tile(x: $0.x, z: $0.y)).x }
        let liftX = lifts.reduce(0, +) / Float(lifts.count)
        let liftWidth: Float = 1.3, liftHeight: Float = 1.05
        let metal = SimpleMaterial(color: PlatformColor(white: 0.75, alpha: 1), roughness: 0.2, isMetallic: true)
        for side: Float in [-1, 1] {
            let leaf = ModelEntity(mesh: .generateBox(width: liftWidth / 2 - 0.01, height: liftHeight, depth: 0.04), materials: [metal])
            leaf.position = [liftX + side * liftWidth / 4, liftHeight / 2, shell.back + 0.08]
            office.addChild(leaf)
        }
        let blue = UnlitMaterial(color: cyan)
        let z = shell.back + 0.1
        office.addChild(bar(from: [liftX - liftWidth / 2 - 0.04, 0, z], to: [liftX - liftWidth / 2 - 0.04, liftHeight + 0.04, z], thickness: 0.04, blue))
        office.addChild(bar(from: [liftX + liftWidth / 2 + 0.04, 0, z], to: [liftX + liftWidth / 2 + 0.04, liftHeight + 0.04, z], thickness: 0.04, blue))
        office.addChild(bar(from: [liftX - liftWidth / 2 - 0.04, liftHeight + 0.04, z], to: [liftX + liftWidth / 2 + 0.04, liftHeight + 0.04, z], thickness: 0.04, blue))

        // A reception desk on the left, and a planter in each front corner,
        // all on the tiles along the walls that nobody walks on.
        let counter = ModelEntity(mesh: .generateBox(width: 0.45, height: 0.5, depth: 1.6, cornerRadius: 0.05), materials: [Buildings.material(PlatformColor(white: 0.95, alpha: 1), roughness: 0.3)])
        counter.position = [shell.left + 0.5, 0.25, shell.centreZ - 0.2]
        office.addChild(counter)
        office.addChild(bar(from: [shell.left + 0.74, 0.4, shell.centreZ - 0.95], to: [shell.left + 0.74, 0.4, shell.centreZ + 0.55], thickness: 0.03, pink))
        let leaves = SimpleMaterial(color: PlatformColor(red: 0.2, green: 0.5, blue: 0.25, alpha: 1), roughness: 1, isMetallic: false)
        for x in [shell.left + 0.5, shell.right - 0.5] {
            let pot = ModelEntity(mesh: .generateCylinder(height: 0.3, radius: 0.2), materials: [Buildings.material(steel, roughness: 0.4)])
            pot.position = [x, 0.15, shell.front - 0.5]
            office.addChild(pot)
            let plant = ModelEntity(mesh: .generateSphere(radius: 0.27), materials: [leaves])
            plant.position = [x, 0.5, shell.front - 0.5]
            office.addChild(plant)
        }
    }

    /// A storey's floor, on which the rooms over it stand.
    private static func addSlab(to office: Entity, shell: Shell, at height: Float) {
        let slab = ModelEntity(
            mesh: .generateBox(width: shell.width + 0.08, height: slabDepth, depth: shell.depth + 0.08),
            materials: [Buildings.material(PlatformColor(white: 0.28, alpha: 1), roughness: 0.4)]
        )
        slab.position = [shell.centreX, height - slabDepth / 2, shell.centreZ]
        office.addChild(slab)
    }

    /// A storey's glass walls, from `bottom` to `top`, with a gap in the
    /// front between `door`'s sides if it has one.
    private static func addGlass(to office: Entity, shell: Shell, from bottom: Float, to top: Float, door: (left: Float, right: Float)?) {
        let height = top - bottom
        let y = bottom + height / 2
        let thickness: Float = 0.03
        var panes: [(width: Float, depth: Float, at: SIMD2<Float>)] = [
            (shell.width, thickness, [shell.centreX, shell.back]),
            (thickness, shell.depth, [shell.left, shell.centreZ]),
            (thickness, shell.depth, [shell.right, shell.centreZ]),
        ]
        if let door {
            panes.append((door.left - shell.left, thickness, [(shell.left + door.left) / 2, shell.front]))
            panes.append((shell.right - door.right, thickness, [(door.right + shell.right) / 2, shell.front]))
        } else {
            panes.append((shell.width, thickness, [shell.centreX, shell.front]))
        }
        for pane in panes {
            let glass = ModelEntity(mesh: .generateBox(width: pane.width, height: height, depth: pane.depth), materials: [glassMaterial])
            glass.position = [pane.at.x, y, pane.at.y]
            // It lets the sun through to the rooms.
            glass.components.set(DynamicLightShadowComponent(castsShadow: false))
            office.addChild(glass)
        }
    }

    /// Glass you can see through, a little blue and shiny.
    private static let glassMaterial: PhysicallyBasedMaterial = {
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: PlatformColor(red: 0.6, green: 0.82, blue: 0.95, alpha: 1))
        glass.roughness = 0.05
        glass.metallic = 0.5
        glass.blending = .transparent(opacity: 0.2)
        return glass
    }()

    /// A character's room: a carpet and a wall at the back in its shirt's
    /// colour, a desk by the window with a glowing screen, a whiteboard
    /// (see `Whiteboard`), a strip of neon along the window and the slab's
    /// edge, a plant, a floor lamp, a couch or a telly (see
    /// `OfficePlan.couch`), and lights that come on while its character is
    /// at its desk. A room nobody has is grey, with its lights off. Each
    /// tile of its floor takes a tap, so you can walk there.
    private static func addRoom(_ room: OfficePlan.Room, shirt: PlatformColor?, to office: Entity, on lot: LotComponent) {
        let corner = lot.position(x: room.minX, y: room.minY)
        let far = lot.position(x: room.maxX, y: room.maxY)
        let left = corner.x, right = far.x, back = corner.z, front = far.z
        let width = right - left, depth = front - back
        let middle = (left + right) / 2
        let floor = room.floor
        let ceiling = floor + OfficePlan.storeyHeight - slabDepth
        let tint = shirt ?? PlatformColor(white: 0.55, alpha: 1)

        let carpet = ModelEntity(
            mesh: .generateBox(width: width - 0.1, height: 0.01, depth: depth - 0.1),
            materials: [Buildings.material(tint.mixed(with: PlatformColor(white: 0.12, alpha: 1), by: 0.55), roughness: 0.9)]
        )
        carpet.position = [middle, floor + 0.005, (back + front) / 2]
        office.addChild(carpet)

        // Something for a tap to land on over each tile, as the lot's tiles
        // have, with nothing to draw. A tap anywhere else in the office goes
        // through the glass to whatever is behind it.
        let shape = ShapeResource.generateBox(width: lot.tileSize, height: 0.02, depth: lot.tileSize)
        for tile in room.area.tiles {
            let spot = OfficePlan.Spot(x: Float(tile.x), y: Float(tile.y))
            let target = Entity()
            target.position = lot.position(of: spot, height: floor) // its top on the carpet
            target.components.set(RoomTileComponent(room: room, spot: spot))
            // Both are needed for an entity to receive targeted gestures.
            target.components.set(CollisionComponent(shapes: [shape]))
            target.components.set(InputTargetComponent())
            office.addChild(target)
        }

        let wall = ModelEntity(
            mesh: .generateBox(width: width - 0.12, height: ceiling - floor, depth: 0.04),
            materials: [Buildings.material(shirt == nil ? PlatformColor(white: 0.8, alpha: 1) : tint, roughness: 0.5)]
        )
        wall.position = [middle, (floor + ceiling) / 2, back + 0.05]
        office.addChild(wall)

        // Neon: along the back wall, along the top of the window, and round
        // the outside of the slab under the room. Dim in a room nobody has.
        let neon = UnlitMaterial(color: shirt.map { $0.mixed(with: .white, by: 0.15) } ?? PlatformColor(white: 0.35, alpha: 1))
        office.addChild(bar(from: [left + 0.25, ceiling - 0.2, back + 0.09], to: [right - 0.25, ceiling - 0.2, back + 0.09], thickness: 0.05, neon))
        office.addChild(bar(from: [left + 0.15, ceiling - 0.06, front - 0.08], to: [right - 0.15, ceiling - 0.06, front - 0.08], thickness: 0.04, neon))
        let outer = room.side == 0 ? left - 0.07 : right + 0.07
        let edge = floor - slabDepth / 2
        office.addChild(bar(from: [left - 0.07, edge, front + 0.07], to: [right + 0.07, edge, front + 0.07], thickness: 0.045, neon))
        office.addChild(bar(from: [left - 0.07, edge, back - 0.07], to: [right + 0.07, edge, back - 0.07], thickness: 0.045, neon))
        office.addChild(bar(from: [outer, edge, back - 0.07], to: [outer, edge, front + 0.07], thickness: 0.045, neon))

        // The desk in front of where its character sits, facing the window,
        // with a screen off to one side so you can see the character's face.
        let desk = lot.position(x: room.desk.x, y: room.desk.y) + [0, floor, 0]
        let white = Buildings.material(PlatformColor(white: 0.96, alpha: 1), roughness: 0.3)
        let top = ModelEntity(mesh: .generateBox(width: 1.0, height: 0.04, depth: 0.4, cornerRadius: 0.01), materials: [white])
        top.position = desk + [0, 0.45, 0.42]
        office.addChild(top)
        for side: Float in [-1, 1] {
            let leg = ModelEntity(mesh: .generateBox(width: 0.04, height: 0.43, depth: 0.36), materials: [white])
            leg.position = desk + [side * 0.46, 0.215, 0.42]
            office.addChild(leg)
        }
        // The screen is a see-through one, which glows on both sides, so
        // what it shows while its character works (see `World`) can be read
        // through the window too.
        let monitor = Entity()
        monitor.name = Whiteboard.screenName(slot: room.slot)
        monitor.position = desk + [0.3, 0.62, 0.5]
        monitor.orientation = simd_quatf(angle: 0.4, axis: [0, 1, 0]) // turned towards its character
        let casing = ModelEntity(mesh: .generateBox(width: 0.36, height: 0.24, depth: 0.025), materials: [Buildings.material(steel, roughness: 0.3)])
        monitor.addChild(casing)
        let glow = UnlitMaterial(color: shirt.map { $0.mixed(with: .white, by: 0.5) } ?? PlatformColor(white: 0.1, alpha: 1))
        for facesCharacter in [true, false] {
            let side: Float = facesCharacter ? -1 : 1
            let screen = ModelEntity(mesh: .generateBox(width: 0.32, height: 0.2, depth: 0.005), materials: [glow])
            screen.position = [0, 0, side * 0.015]
            monitor.addChild(screen)
            let writing = Entity()
            writing.position = [0, 0, side * 0.018]
            // Text faces +z, so the side facing the character is turned round.
            if facesCharacter { writing.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0]) }
            writing.components.set(WritingComponent(
                width: 0.29, height: 0.17, fontSize: 0.03, fontName: nil,
                ink: PlatformColor(white: 0.08, alpha: 1), isCentred: true
            ))
            monitor.addChild(writing)
        }
        office.addChild(monitor)

        // A whiteboard, standing or on the wall, for what its character
        // last said.
        office.addChild(Whiteboard.make(OfficePlan.whiteboard(in: room), in: room, shirt: shirt, on: lot))

        // A plant in the back corner, away from the partition.
        let plantX = room.side == 0 ? left + 0.35 : right - 0.35
        let pot = ModelEntity(mesh: .generateCylinder(height: 0.22, radius: 0.13), materials: [white])
        pot.position = [plantX, floor + 0.11, back + 0.4]
        office.addChild(pot)
        let plant = ModelEntity(mesh: .generateSphere(radius: 0.19), materials: [SimpleMaterial(color: PlatformColor(red: 0.2, green: 0.55, blue: 0.3, alpha: 1), roughness: 1, isMetallic: false)])
        plant.position = [plantX, floor + 0.38, back + 0.4]
        office.addChild(plant)

        // Its lights, which come on while its character is at its desk (see
        // `RoomLightSystem`): a light in its character's colour, a panel in
        // the ceiling, a floor lamp in the front corner by the outside wall,
        // and in the rooms without a couch a telly on the back wall. In a
        // room nobody has, they stay off.
        let lights = Entity()
        lights.name = "Room lights \(room.slot)"
        office.addChild(lights)
        if let shirt {
            lights.components.set(RoomLightsComponent(slot: room.slot, intensity: 5000))
            let light = PointLight()
            light.light.color = shirt
            light.light.intensity = 0
            light.light.attenuationRadius = 2.6
            light.position = [middle, ceiling - 0.25, (back + front) / 2 + 0.6]
            light.isEnabled = false // until its character comes in
            lights.addChild(light)
        }
        let panel = glowing(
            ModelEntity(mesh: .generateBox(width: 0.9, height: 0.02, depth: 1.4, cornerRadius: 0.005), materials: []),
            off: PlatformColor(white: 0.45, alpha: 1),
            on: PlatformColor(red: 1, green: 0.97, blue: 0.88, alpha: 1)
        )
        panel.position = [middle, ceiling - 0.011, (back + front) / 2]
        lights.addChild(panel)

        let outside: Float = room.side == 0 ? left : right
        let intoRoom: Float = room.side == 0 ? 1 : -1 // from the outside wall
        let lamp = floorLamp()
        lamp.position = [outside + intoRoom * 0.2, floor, front - 0.2]
        lights.addChild(lamp)

        if let couch = OfficePlan.couch(in: room) {
            office.addChild(makeCouch(couch, tint: tint, floor: floor, on: lot))
        } else {
            // Clear of the plant in the corner, and of the whiteboard
            // standing in the other.
            let telly = Television.make()
            telly.position = [outside + intoRoom * 1.2, floor + 1.0, back + 0.0875]
            lights.addChild(telly)
        }
    }

    /// `entity`, drawn in `off` while its room is dark and glowing in `on`
    /// while it's lit (see `RoomGlowComponent`).
    private static func glowing(_ entity: ModelEntity, off: PlatformColor, on: PlatformColor) -> ModelEntity {
        entity.model?.materials = [UnlitMaterial(color: off)]
        entity.components.set(RoomGlowComponent(off: off, on: on))
        return entity
    }

    /// A standing lamp, on the floor: a round foot, a thin pole and a
    /// drum shade that glows while its room is lit.
    private static func floorLamp() -> Entity {
        let lamp = Entity()
        lamp.name = "Floor lamp"
        let metal = Buildings.material(steel, roughness: 0.3)
        let foot = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 0.09), materials: [metal])
        foot.position = [0, 0.01, 0]
        lamp.addChild(foot)
        let pole = ModelEntity(mesh: .generateCylinder(height: 1.0, radius: 0.01), materials: [metal])
        pole.position = [0, 0.52, 0]
        lamp.addChild(pole)
        let shade = glowing(
            ModelEntity(mesh: .generateCylinder(height: 0.16, radius: 0.12), materials: []),
            off: PlatformColor(red: 0.62, green: 0.57, blue: 0.48, alpha: 1),
            on: PlatformColor(red: 1, green: 0.88, blue: 0.6, alpha: 1)
        )
        shade.position = [0, 1.1, 0]
        lamp.addChild(shade)
        return lamp
    }

    /// The couch `plan` puts in a room, against the back wall facing the
    /// window: a dark frame with cushions in the room's colour, and a
    /// little round table at its end with a mug on it.
    private static func makeCouch(_ plan: OfficePlan.Couch, tint: PlatformColor, floor: Float, on lot: LotComponent) -> Entity {
        let couch = Entity()
        couch.name = "Couch"
        couch.position = lot.position(x: plan.spot.x, y: plan.spot.y) + [0, floor, 0]
        let width = plan.width, depth = OfficePlan.Couch.depth
        let frame = Buildings.material(PlatformColor(white: 0.22, alpha: 1), roughness: 0.9)
        let cushion = Buildings.material(tint.mixed(with: .white, by: 0.35), roughness: 0.95)
        let metal = Buildings.material(steel, roughness: 0.3)

        for x in [-width / 2 + 0.05, width / 2 - 0.05] {
            for z in [-depth / 2 + 0.05, depth / 2 - 0.05] {
                let foot = ModelEntity(mesh: .generateBox(size: 0.04), materials: [metal])
                foot.position = [x, 0.02, z]
                couch.addChild(foot)
            }
        }
        let base = ModelEntity(mesh: .generateBox(width: width, height: 0.16, depth: depth, cornerRadius: 0.02), materials: [frame])
        base.position = [0, 0.12, 0]
        couch.addChild(base)
        let backrest = ModelEntity(mesh: .generateBox(width: width, height: 0.3, depth: 0.12, cornerRadius: 0.03), materials: [frame])
        backrest.position = [0, 0.35, -depth / 2 + 0.06]
        couch.addChild(backrest)
        for side: Float in [-1, 1] {
            let arm = ModelEntity(mesh: .generateBox(width: 0.1, height: 0.16, depth: depth, cornerRadius: 0.03), materials: [frame])
            arm.position = [side * (width / 2 - 0.05), 0.28, 0]
            couch.addChild(arm)
            let seat = ModelEntity(mesh: .generateBox(width: (width - 0.2) / 2 - 0.01, height: 0.07, depth: depth - 0.14, cornerRadius: 0.025), materials: [cushion])
            seat.position = [side * (width - 0.2) / 4, 0.235, 0.05]
            couch.addChild(seat)
            let pillow = ModelEntity(mesh: .generateBox(width: (width - 0.2) / 2 - 0.04, height: 0.2, depth: 0.07, cornerRadius: 0.03), materials: [cushion])
            pillow.position = [side * (width - 0.2) / 4, 0.36, -depth / 2 + 0.15]
            couch.addChild(pillow)
        }

        // Its table, in its own place on the plan.
        let table = Entity()
        table.position = lot.position(x: plan.table.x, y: plan.table.y) + [0, floor, 0] - couch.position
        let white = Buildings.material(PlatformColor(white: 0.96, alpha: 1), roughness: 0.3)
        let foot = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 0.1), materials: [metal])
        foot.position = [0, 0.01, 0]
        table.addChild(foot)
        let stem = ModelEntity(mesh: .generateCylinder(height: 0.33, radius: 0.02), materials: [metal])
        stem.position = [0, 0.185, 0]
        table.addChild(stem)
        let top = ModelEntity(mesh: .generateCylinder(height: 0.025, radius: OfficePlan.Couch.tableWidth / 2), materials: [white])
        top.position = [0, 0.36, 0]
        table.addChild(top)
        let mug = ModelEntity(mesh: .generateCylinder(height: 0.06, radius: 0.03), materials: [Buildings.material(tint, roughness: 0.4)])
        mug.position = [0.03, 0.4025, 0.02]
        table.addChild(mug)
        couch.addChild(table)
        return couch
    }

    /// Dark steel columns at the corners, with neon running up the front
    /// two, and thin mullions between the panes all the way up.
    private static func addFrame(to office: Entity, shell: Shell, height: Float) {
        let steelMaterial = Buildings.material(steel, roughness: 0.3)
        for x in [shell.left, shell.right] {
            for z in [shell.back, shell.front] {
                let column = ModelEntity(mesh: .generateBox(width: 0.1, height: height, depth: 0.1), materials: [steelMaterial])
                column.position = [x, height / 2, z]
                office.addChild(column)
            }
            let side: Float = x < shell.centreX ? -1 : 1
            office.addChild(bar(from: [x + side * 0.06, 0.1, shell.front + 0.06], to: [x + side * 0.06, height, shell.front + 0.06], thickness: 0.04, UnlitMaterial(color: cyan)))
        }
        let mullion = MeshResource.generateBox(width: 0.03, height: height, depth: 0.03)
        let ground = OfficePlan.storeyHeight
        for step in 1..<Int(shell.width.rounded()) where step != Int(shell.width.rounded()) / 2 {
            let x = shell.left + Float(step)
            for z in [shell.back, shell.front] {
                let bar = ModelEntity(mesh: mullion, materials: [steelMaterial])
                // At the front, from the first floor up, clear of the door.
                let bottom: Float = z == shell.front && abs(x - shell.centreX) < 1.6 ? ground : 0
                bar.scale = [1, (height - bottom) / height, 1]
                bar.position = [x, (bottom + height) / 2, z]
                office.addChild(bar)
            }
        }
        for step in 1..<Int(shell.depth.rounded()) {
            for x in [shell.left, shell.right] {
                let bar = ModelEntity(mesh: mullion, materials: [steelMaterial])
                bar.position = [x, height / 2, shell.back + Float(step)]
                office.addChild(bar)
            }
        }
        // The partition's edge, up the middle of the front and back, from
        // the first floor.
        for z in [shell.back, shell.front] {
            let bar = ModelEntity(mesh: .generateBox(width: 0.06, height: height - ground, depth: 0.06), materials: [steelMaterial])
            bar.position = [shell.centreX, (ground + height) / 2, z]
            office.addChild(bar)
        }
    }

    /// A flat roof with a neon rim, a little plant room, and a sign.
    private static func addRoof(to office: Entity, shell: Shell, on height: Float) {
        let roof = ModelEntity(
            mesh: .generateBox(width: shell.width + 0.2, height: 0.14, depth: shell.depth + 0.2),
            materials: [Buildings.material(PlatformColor(white: 0.22, alpha: 1), roughness: 0.5)]
        )
        roof.position = [shell.centreX, height + 0.07 - slabDepth, shell.centreZ]
        office.addChild(roof)

        let rim = UnlitMaterial(color: cyan)
        let y = height + 0.04
        let l = shell.left - 0.1, r = shell.right + 0.1, b = shell.back - 0.1, f = shell.front + 0.1
        office.addChild(bar(from: [l, y, f], to: [r, y, f], thickness: 0.05, rim))
        office.addChild(bar(from: [l, y, b], to: [r, y, b], thickness: 0.05, rim))
        office.addChild(bar(from: [l, y, b], to: [l, y, f], thickness: 0.05, rim))
        office.addChild(bar(from: [r, y, b], to: [r, y, f], thickness: 0.05, rim))

        let plantRoom = ModelEntity(mesh: .generateBox(width: 1.6, height: 0.5, depth: 1.2, cornerRadius: 0.04), materials: [Buildings.material(PlatformColor(white: 0.7, alpha: 1), roughness: 0.6)])
        plantRoom.position = [shell.centreX + 1.4, height + 0.25, shell.back + 1.2]
        office.addChild(plantRoom)

        let mesh = MeshResource.generateText(
            "a*life",
            extrusionDepth: 0.04,
            font: .boldSystemFont(ofSize: 0.55),
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
        let sign = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: magenta)])
        sign.position = [shell.centreX - mesh.bounds.center.x, height + 0.05, shell.front - 0.3]
        office.addChild(sign)
    }

    /// A garden on the roof, on the part of it the plant room and the sign
    /// leave free: a palm in a tub in the back left corner, a bench against
    /// the back with a shrub beside it, and planters of shrubs and flowers
    /// along the sides. It all stands on the roof's surface, outside the
    /// rooms, so it is clear of the sheep strolling about in them.
    private static func addRoofGarden(to office: Entity, shell: Shell, on height: Float) {
        let ground = height + 0.04 // the roof's surface
        let wood = Buildings.material(PlatformColor(red: 0.55, green: 0.38, blue: 0.22, alpha: 1), roughness: 0.8)
        let tub = Buildings.material(PlatformColor(red: 0.72, green: 0.4, blue: 0.28, alpha: 1), roughness: 0.7)
        let soil = Buildings.material(PlatformColor(red: 0.3, green: 0.2, blue: 0.14, alpha: 1), roughness: 1)
        let green = Buildings.material(PlatformColor(red: 0.2, green: 0.5, blue: 0.25, alpha: 1), roughness: 0.9)
        let fronds = Buildings.material(PlatformColor(red: 0.25, green: 0.62, blue: 0.25, alpha: 1), roughness: 0.9)
        let bark = Buildings.material(PlatformColor(red: 0.6, green: 0.45, blue: 0.3, alpha: 1), roughness: 0.9)

        // The palm, as the Conservationist's: a trunk leaning a little, in
        // three pieces, and six fronds, here in a round tub.
        let palm = Entity()
        palm.name = "RoofPalm"
        palm.position = [shell.left + 0.7, ground, shell.back + 0.7]
        let pot = ModelEntity(mesh: .generateCylinder(height: 0.3, radius: 0.32), materials: [tub])
        pot.position = [0, 0.15, 0]
        palm.addChild(pot)
        let earth = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 0.28), materials: [soil])
        earth.position = [0, 0.3, 0]
        palm.addChild(earth)
        for piece in 0..<3 {
            let trunk = ModelEntity(mesh: .generateCylinder(height: 0.55, radius: 0.08 - Float(piece) * 0.01), materials: [bark])
            trunk.position = [Float(piece) * 0.05, 0.58 + Float(piece) * 0.52, 0]
            palm.addChild(trunk)
        }
        for index in 0..<6 {
            let angle = Float(index) * .pi / 3
            let frond = ModelEntity(mesh: .generateBox(width: 0.7, height: 0.03, depth: 0.16, cornerRadius: 0.015), materials: [fronds])
            frond.orientation = simd_quatf(angle: angle, axis: [0, 1, 0]) * simd_quatf(angle: -0.35, axis: [0, 0, 1])
            frond.position = [0.1 + cos(angle) * 0.3, 1.85, -sin(angle) * 0.3]
            palm.addChild(frond)
        }
        let coconuts = ModelEntity(mesh: .generateSphere(radius: 0.08), materials: [bark])
        coconuts.position = [0.12, 1.8, 0]
        palm.addChild(coconuts)
        office.addChild(palm)

        // A bench against the back, facing the front, with a shrub by it.
        let bench = Entity()
        bench.name = "RoofBench"
        bench.position = [shell.centreX - 1.0, ground, shell.back + 0.5]
        let seat = ModelEntity(mesh: .generateBox(width: 0.9, height: 0.05, depth: 0.28, cornerRadius: 0.01), materials: [wood])
        seat.position = [0, 0.26, 0]
        bench.addChild(seat)
        let backrest = ModelEntity(mesh: .generateBox(width: 0.9, height: 0.22, depth: 0.04, cornerRadius: 0.01), materials: [wood])
        backrest.position = [0, 0.45, -0.12]
        bench.addChild(backrest)
        for side: Float in [-1, 1] {
            let leg = ModelEntity(mesh: .generateBox(width: 0.05, height: 0.24, depth: 0.24), materials: [Buildings.material(steel, roughness: 0.4)])
            leg.position = [side * 0.38, 0.12, 0]
            bench.addChild(leg)
        }
        office.addChild(bench)
        let shrub = ModelEntity(mesh: .generateSphere(radius: 0.22), materials: [green])
        shrub.position = [shell.centreX - 1.0 + 0.7, ground + 0.2, shell.back + 0.5]
        office.addChild(shrub)

        // Planters along the left and right edges, with shrubs and flowers.
        // The left one is in front of the palm, the right one in front of
        // the plant room, and neither reaches the sign at the front.
        let blooms: [PlatformColor] = [
            PlatformColor(red: 0.95, green: 0.35, blue: 0.45, alpha: 1),
            PlatformColor(red: 1, green: 0.8, blue: 0.2, alpha: 1),
            PlatformColor(red: 0.7, green: 0.45, blue: 0.9, alpha: 1),
            PlatformColor(red: 1, green: 0.55, blue: 0.2, alpha: 1),
        ]
        let planters: [(x: Float, z: Float, shrubs: Bool)] = [
            (shell.left + 0.35, shell.centreZ + 0.1, true),
            (shell.right - 0.35, shell.centreZ + 0.5, false),
        ]
        for (index, planter) in planters.enumerated() {
            let box = ModelEntity(mesh: .generateBox(width: 0.4, height: 0.25, depth: 1.4, cornerRadius: 0.03), materials: [Buildings.material(steel, roughness: 0.4)])
            box.position = [planter.x, ground + 0.125, planter.z]
            office.addChild(box)
            let bed = ModelEntity(mesh: .generateBox(width: 0.34, height: 0.02, depth: 1.34), materials: [soil])
            bed.position = [planter.x, ground + 0.255, planter.z]
            office.addChild(bed)
            for step in 0..<4 {
                let z = planter.z - 0.5 + Float(step) / 3
                if planter.shrubs && step % 2 == 0 {
                    let bush = ModelEntity(mesh: .generateSphere(radius: 0.17), materials: [green])
                    bush.position = [planter.x, ground + 0.4, z]
                    office.addChild(bush)
                } else {
                    let stem = ModelEntity(mesh: .generateBox(width: 0.03, height: 0.2, depth: 0.03), materials: [green])
                    stem.position = [planter.x, ground + 0.36, z]
                    office.addChild(stem)
                    let bloom = ModelEntity(mesh: .generateSphere(radius: 0.08), materials: [Buildings.material(blooms[(index * 2 + step) % blooms.count], roughness: 0.5)])
                    bloom.position = [planter.x, ground + 0.5, z]
                    office.addChild(bloom)
                }
            }
        }
    }

    /// A straight bar from `start` to `end`, which only differ along one
    /// axis, `thickness` across.
    private static func bar(from start: SIMD3<Float>, to end: SIMD3<Float>, thickness: Float, _ material: some Material) -> ModelEntity {
        let size = simd_abs(end - start) + SIMD3(repeating: thickness)
        let bar = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z), materials: [material])
        bar.position = (start + end) / 2
        return bar
    }
}

extension LotComponent {
    /// The spot `x` across and `y` down a plan of the lot, in tiles, which
    /// needn't be the middle of one, on the floor.
    func position(x: Float, y: Float) -> SIMD3<Float> {
        [
            (x - Float(grid.width - 1) / 2) * tileSize,
            0,
            (y - Float(grid.depth - 1) / 2) * tileSize,
        ]
    }

    /// Where `spot` in the office is, on a floor `height` up.
    func position(of spot: OfficePlan.Spot, height: Float) -> SIMD3<Float> {
        position(x: spot.x, y: spot.y) + [0, height, 0]
    }
}

extension PlatformColor {
    /// This colour, `amount` of the way (0 to 1) to `other`.
    func mixed(with other: PlatformColor, by amount: CGFloat) -> PlatformColor {
        func parts(_ color: PlatformColor) -> (CGFloat, CGFloat, CGFloat) {
            #if os(macOS)
            let color = color.usingColorSpace(.sRGB) ?? color
            #endif
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return (red, green, blue)
        }
        let a = parts(self), b = parts(other)
        return PlatformColor(
            red: a.0 + (b.0 - a.0) * amount,
            green: a.1 + (b.1 - a.1) * amount,
            blue: a.2 + (b.2 - a.2) * amount,
            alpha: 1
        )
    }
}
