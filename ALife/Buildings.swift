import ALifeClient
import ALifeSharedUI
import CoreGraphics
import RealityKit

/// The Builder's buildings, drawn by their kind: a house has a pitched red
/// roof and a chimney, a restaurant is of glass with a terrace and a bar
/// under lanterns upstairs, a cafe is a grand old hall of cream stone with
/// tall round-topped windows of warm glass you can see through, a glass
/// dome, and tables, a bar and a palm inside, a hospital is modern, of
/// glass and white concrete, with a glass-roofed courtyard, a round wing
/// reaching into a park with a koi pond, and a drive for ambulances (see
/// `Hospital`), a shop sells barista
/// coffee machines that shine behind its big windows, an office bands of
/// windows, a church a spire, a tower is a wind turbine, a barn comes with
/// its farmyard and horses (see `Barn`), and so on. A kind it doesn't know is
/// a plain building. Each has its name over it.
@MainActor
enum Buildings {
    /// A building standing on `width` by `depth` metres, its front (with the
    /// door) towards +z, centred on the origin, on the floor.
    static func make(_ item: LotItem, width: Float, depth: Float) -> Entity {
        let style = Style(kind: item.kind)
        let building = Entity()
        building.name = item.id
        if style.isWindTurbine {
            addWindTurbine(to: building, width: width, depth: depth, label: item.name)
            return building
        }
        if style.isBarn {
            Barn.addFarmyard(to: building, item: item, width: width, depth: depth)
            return building
        }
        if style.isRestaurant {
            addRestaurant(to: building, item: item, width: width, depth: depth)
            return building
        }
        if let shopfront = style.shopfront {
            addShop(to: building, item: item, style: style, shopfront: shopfront, width: width, depth: depth)
            return building
        }
        if style.isGrandCafe {
            addCafe(to: building, item: item, style: style, width: width, depth: depth)
            return building
        }
        if style.isModernHospital {
            Hospital.add(to: building, item: item, width: width, depth: depth)
            return building
        }

        // A little room between neighbours.
        let w = max(width - 0.2, 0.6)
        let d = max(depth - 0.2, 0.6)
        let h = style.height

        let walls = ModelEntity(mesh: .generateBox(width: w, height: h, depth: d, cornerRadius: 0.03), materials: [material(style.walls)])
        walls.position = [0, h / 2, 0]
        building.addChild(walls)

        if style.hasWindowBands {
            // Strips of glass all the way round, one per floor.
            let glass = material(PlatformColor(red: 0.55, green: 0.75, blue: 0.9, alpha: 1), roughness: 0.2)
            var y: Float = 0.55
            while y < h - 0.2 {
                let band = ModelEntity(mesh: .generateBox(width: w + 0.02, height: 0.16, depth: d + 0.02), materials: [glass])
                band.position = [0, y, 0]
                building.addChild(band)
                y += 0.5
            }
        } else {
            // A window either side of the door.
            let glass = material(PlatformColor(red: 0.6, green: 0.8, blue: 0.95, alpha: 1), roughness: 0.2)
            for side: Float in [-1, 1] where w >= 1.4 {
                let window = ModelEntity(mesh: .generateBox(width: min(0.45, w / 5), height: 0.3, depth: 0.03), materials: [glass])
                window.position = [side * w * 0.3, min(0.55, h * 0.55), d / 2 + 0.01]
                building.addChild(window)
            }
        }

        let door = ModelEntity(
            mesh: .generateBox(width: 0.32, height: min(0.55, h * 0.6), depth: 0.04),
            materials: [material(style.door)]
        )
        door.position = [0, min(0.55, h * 0.6) / 2, d / 2 + 0.01]
        building.addChild(door)

        var top = h
        switch style.roof {
        case .flat(let color):
            let roof = ModelEntity(mesh: .generateBox(width: w + 0.1, height: 0.08, depth: d + 0.1), materials: [material(color)])
            roof.position = [0, h + 0.04, 0]
            building.addChild(roof)
            top += 0.08
        case .pitched(let color):
            top += addPitchedRoof(to: building, color: color, width: w, depth: d, on: h)
        }

        if style.hasChimney {
            let chimney = ModelEntity(mesh: .generateBox(width: 0.18, height: 0.5, depth: 0.18), materials: [material(PlatformColor(red: 0.55, green: 0.3, blue: 0.25, alpha: 1))])
            chimney.position = [w * 0.28, h + 0.35, -d * 0.15]
            building.addChild(chimney)
        }
        if style.hasSpire {
            top = max(top, addSpire(to: building, width: w, depth: d, on: h))
        }
        if style.hasRedCross {
            let red = material(PlatformColor(red: 0.85, green: 0.12, blue: 0.15, alpha: 1))
            for (cw, ch) in [(Float(0.4), Float(0.12)), (Float(0.12), Float(0.4))] {
                let bar = ModelEntity(mesh: .generateBox(width: cw, height: ch, depth: 0.03), materials: [red])
                bar.position = [0, h - 0.35, d / 2 + 0.015]
                building.addChild(bar)
            }
        }

        addLabel(item.name, to: building, at: top + 0.45)
        return building
    }

    // MARK: Kinds

    /// `item` as somewhere the characters can go into after work, if it is
    /// a restaurant or a cafe.
    static func hangout(for item: LotItem) -> HangoutPlan.Place? {
        switch item.building {
        case .restaurant:
            return HangoutPlan.Place(id: item.id, kind: .restaurant, area: item.area)
        case .cafe:
            return HangoutPlan.Place(id: item.id, kind: .cafe, area: item.area)
        default:
            return nil
        }
    }

    enum Roof {
        case flat(PlatformColor)
        /// A gable roof, its ridge along x.
        case pitched(PlatformColor)
    }

    /// How a kind of building looks, on the lot and in its picture in the
    /// Builder's conversation (`KindPicture`).
    struct Style {
        var walls: PlatformColor
        var roof: Roof
        var height: Float
        var door = PlatformColor(red: 0.42, green: 0.27, blue: 0.17, alpha: 1)
        var hasWindowBands = false
        var hasChimney = false
        var hasSpire = false
        var hasRedCross = false
        /// Not a building at all but a wind turbine, drawn by `addWindTurbine`.
        var isWindTurbine = false
        /// A barn with its farmyard and horses, drawn by `Barn`.
        var isBarn = false
        /// A restaurant of glass with a terrace upstairs, drawn by `addRestaurant`.
        var isRestaurant = false
        /// A shop selling barista coffee machines, with big windows and a
        /// band in this colour over its shopfront, drawn by `addShop`.
        var shopfront: PlatformColor?
        /// A grand old cafe of cream stone with tall round-topped windows
        /// and a glass dome, drawn by `addCafe`.
        var isGrandCafe = false
        /// A modern hospital with a courtyard, a park and a drive for
        /// ambulances, drawn by `Hospital`.
        var isModernHospital = false

        init(walls: PlatformColor, roof: Roof, height: Float) {
            self.walls = walls
            self.roof = roof
            self.height = height
        }

        /// The style of the first kind whose words are in `kind`, or a plain building.
        init(kind: String) {
            self.init(LotItem.Building(kind: kind))
        }

        /// How `building` looks, or a plain building for `nil`.
        init(_ building: LotItem.Building?) {
            func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PlatformColor { PlatformColor(red: r, green: g, blue: b, alpha: 1) }
            switch building {
            case .restaurant:
                self.init(walls: rgb(0.96, 0.95, 0.92), roof: .flat(rgb(0.96, 0.95, 0.92)), height: HangoutPlan.restaurantStoreyHeight)
                isRestaurant = true
            case .cafe:
                self.init(walls: rgb(0.9, 0.85, 0.74), roof: .flat(rgb(0.96, 0.93, 0.85)), height: 2.4)
                door = rgb(0.34, 0.16, 0.1)
                isGrandCafe = true
            case .shed:
                self.init(walls: rgb(0.6, 0.45, 0.3), roof: .pitched(rgb(0.38, 0.28, 0.2)), height: 0.8)
            case .shop:
                self.init(walls: rgb(0.88, 0.88, 0.9), roof: .flat(rgb(0.35, 0.38, 0.45)), height: 1.4)
                shopfront = rgb(0.2, 0.45, 0.82)
            case .tower:
                self.init(walls: rgb(0.95, 0.95, 0.96), roof: .flat(rgb(0.95, 0.95, 0.96)), height: 5)
                isWindTurbine = true
            case .flats:
                self.init(walls: rgb(0.68, 0.7, 0.74), roof: .flat(rgb(0.3, 0.32, 0.36)), height: 5)
                hasWindowBands = true
            case .office:
                self.init(walls: rgb(0.5, 0.6, 0.72), roof: .flat(rgb(0.3, 0.33, 0.38)), height: 2.6)
                hasWindowBands = true
            case .hospital:
                self.init(walls: rgb(0.97, 0.97, 0.97), roof: .flat(rgb(0.6, 0.62, 0.65)), height: 1.9)
                hasRedCross = true
                isModernHospital = true
            case .church:
                self.init(walls: rgb(0.95, 0.94, 0.9), roof: .pitched(rgb(0.4, 0.42, 0.48)), height: 1.5)
                hasSpire = true
            case .school:
                self.init(walls: rgb(0.72, 0.36, 0.28), roof: .pitched(rgb(0.33, 0.36, 0.42)), height: 1.4)
                door = rgb(0.2, 0.3, 0.55)
            case .barn:
                self.init(walls: rgb(0.7, 0.18, 0.15), roof: .pitched(rgb(0.3, 0.3, 0.33)), height: 1.5)
                isBarn = true
            case .mill:
                self.init(walls: rgb(0.7, 0.18, 0.15), roof: .pitched(rgb(0.3, 0.3, 0.33)), height: 1.5)
                door = rgb(0.95, 0.93, 0.88)
            case .house:
                self.init(walls: rgb(0.96, 0.9, 0.78), roof: .pitched(rgb(0.72, 0.3, 0.24)), height: 1.0)
                hasChimney = true
            case nil:
                self.init(walls: rgb(0.85, 0.8, 0.7), roof: .flat(rgb(0.5, 0.5, 0.52)), height: 1.2)
            }
        }
    }

    // MARK: Parts

    /// A gable roof over walls `height` tall, its ridge along x. Returns how
    /// far it rises above the walls.
    private static func addPitchedRoof(to building: Entity, color: PlatformColor, width: Float, depth: Float, on height: Float) -> Float {
        // A box turned 45° about x is a diamond seen from the side: its top
        // half is the roof, and its bottom half is hidden in the walls.
        // Squashing it makes the roof less steep.
        let span = depth + 0.2
        let side = span / Float(2).squareRoot()
        let ridge = ModelEntity(mesh: .generateBox(width: width + 0.2, height: side, depth: side), materials: [material(color)])
        ridge.orientation = simd_quatf(angle: .pi / 4, axis: [1, 0, 0])
        let squash = min(1, 1.6 / span) // no taller than 0.8
        let roof = Entity()
        roof.scale = [1, squash, 1]
        roof.position = [0, height, 0]
        roof.addChild(ridge)
        building.addChild(roof)
        return span / 2 * squash
    }

    /// A grand old cafe of cream stone on `width` by `depth` metres, one tall
    /// hall like a hotel's palm court, on a plinth: all round, tall windows
    /// with round tops, framed in mahogany with a brass bar across, under
    /// stone sills and between pale pilasters with capitals; in the middle
    /// of the front an open arched doorway with its mahogany doors folded
    /// back inside, a fanlight, a round window over it and a brass lamp
    /// either side; a cornice round the top; and on the roof a laylight of
    /// warm glass round a dome of pale green glass on a drum ringed with
    /// round windows, leaded and topped with brass. The windows, the
    /// fanlight and the laylight are warm gold glass you can see through,
    /// lit brighter at night (`NightLightsComponent`); the round windows
    /// glow gold at night.
    ///
    /// Inside, as `HangoutPlan` lays it out, a patterned runner leads from
    /// the door down the aisle to a round bar at the back with a palm
    /// growing out of it; either side of the aisle stand round tables in
    /// white cloths with a little lamp on each, and a cognac leather chair
    /// either side, where the characters sit after work; a chandelier of
    /// golden globes hangs in the middle, brass sconces glow on the side
    /// walls, and the walls are panelled in mahogany below the windows, on
    /// a dark polished floor.
    private static func addCafe(to building: Entity, item: LotItem, style: Style, width: Float, depth: Float) {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PlatformColor { PlatformColor(red: r, green: g, blue: b, alpha: 1) }
        let area = item.area
        let tile = width / Float(max(area.width, 1))
        /// Where `spot` on the plan is in the building, on the floor.
        func local(_ spot: OfficePlan.Spot) -> SIMD3<Float> {
            [
                (spot.x - Float(area.x) - Float(area.width - 1) / 2) * tile,
                0,
                (spot.y - Float(area.y) - Float(area.depth - 1) / 2) * tile,
            ]
        }

        let w = max(width - 0.2, 0.6)
        let d = max(depth - 0.2, 0.6)
        let h = style.height
        let t = HangoutPlan.cafeWallThickness * tile // the walls
        let inside = SIMD2<Float>(w / 2 - t, d / 2 - t) // from the middle to the inside of the walls
        let plinth: Float = 0.14
        let architrave = h - 0.34 // the moulding along the top of the pilasters
        let roofColor: PlatformColor
        switch style.roof {
        case .flat(let color), .pitched(let color):
            roofColor = color
        }

        let walls = material(style.walls, roughness: 0.85)
        let pale = material(roofColor, roughness: 0.7)
        let base = material(rgb(0.74, 0.7, 0.62), roughness: 0.9)
        let mahogany = material(style.door, roughness: 0.45)
        let brass = SimpleMaterial(color: rgb(0.85, 0.66, 0.32), roughness: .float(0.3), isMetallic: true)
        let lead = material(rgb(0.3, 0.34, 0.32), roughness: 0.4)
        let warm = UnlitMaterial(color: rgb(1, 0.85, 0.55))

        /// A box `size` across, its middle at `position` in `parent`, or else in the building.
        func box(_ size: SIMD3<Float>, at position: SIMD3<Float>, _ material: some Material, in parent: Entity? = nil) {
            let part = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z), materials: [material])
            part.position = position
            (parent ?? building).addChild(part)
        }
        /// Four bars round the hall, `outer` across and deep overall,
        /// `band` wide and `height` tall, their middle `y` up.
        func border(_ outer: SIMD2<Float>, band: Float, height: Float, at y: Float, _ material: some Material) {
            for z in [outer.y / 2 - band / 2, -outer.y / 2 + band / 2] {
                box([outer.x, height, band], at: [0, y, z], material)
            }
            for x in [outer.x / 2 - band / 2, -outer.x / 2 + band / 2] {
                box([band, height, outer.y - 2 * band], at: [x, y, 0], material)
            }
        }
        /// A part, `mesh`, at `position` in `parent`, or else in the building.
        func flat(_ mesh: MeshResource, at position: SIMD3<Float>, _ material: some Material, in parent: Entity? = nil) {
            let part = ModelEntity(mesh: mesh, materials: [material])
            part.position = position
            (parent ?? building).addChild(part)
        }
        /// Glass made by `flatShape`: warm gold glass you can see through,
        /// lit brighter at night and letting the sun in, or, if not
        /// `seeThrough`, dark by day and lit gold at night.
        @discardableResult
        func glass(_ mesh: MeshResource, at position: SIMD3<Float>, in parent: Entity, seeThrough: Bool = true) -> ModelEntity {
            let lights = seeThrough
                ? NightLightsComponent(off: cafeClearGlassByDay, on: cafeGlassAtNight, opacity: cafeClearGlassOpacity)
                : NightLightsComponent(off: cafeGlassByDay, on: cafeGlassAtNight)
            let pane = ModelEntity(mesh: mesh, materials: lights.materials(lit: 0))
            pane.position = position
            pane.components.set(lights)
            if seeThrough {
                pane.components.set(DynamicLightShadowComponent(castsShadow: false))
            }
            parent.addChild(pane)
            return pane
        }
        /// A brass ring round a round window `radius` across, facing the front of `parent`.
        func ring(radius: Float, at position: SIMD3<Float>, in parent: Entity) {
            let part = ModelEntity(mesh: .generateCylinder(height: 0.025, radius: radius), materials: [brass])
            part.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) // facing the front
            part.position = position
            parent.addChild(part)
        }
        /// An odd number of bays along `span`, so the door has the middle one.
        func bays(along span: Float) -> Int {
            let count = max(1, Int(span / 0.7))
            return count.isMultiple(of: 2) ? count - 1 : count
        }

        // The doorway: wide and tall enough to walk through.
        let doorWidth = min(0.5, w / Float(bays(along: w)) * 0.66)
        let doorSpringing: Float = 1.05
        let surround = doorWidth + 0.12

        // A dark polished floor, and the plinth round the foot of the walls
        // outside, open at the door.
        box([inside.x * 2, 0.02, inside.y * 2], at: [0, 0.01, 0], lacquer(rgb(0.22, 0.12, 0.07)))
        let foot = 0.04 + t // from just proud of the walls to their inside
        box([w + 0.08, plinth, foot], at: [0, plinth / 2, -(d + 0.08) / 2 + foot / 2], base)
        for x in [(w + 0.08) / 2 - foot / 2, -(w + 0.08) / 2 + foot / 2] {
            box([foot, plinth, d + 0.08 - 2 * foot], at: [x, plinth / 2, 0], base)
        }
        let frontPiece = (w + 0.08) / 2 - surround / 2
        for side: Float in [-1, 1] where frontPiece > 0 {
            box([frontPiece, plinth, foot], at: [side * (surround / 2 + frontPiece / 2), plinth / 2, (d + 0.08) / 2 - foot / 2], base)
        }

        // A moulding over the pilasters, a cornice of two steps round the
        // top, reaching in over the hall, and a low attic over it round the
        // laylight.
        border([w + 0.1, d + 0.1], band: 0.05 + t, height: 0.05, at: architrave + 0.025, pale)
        border([w + 0.16, d + 0.16], band: 0.08 + t, height: 0.05, at: h - 0.105, pale)
        border([w + 0.24, d + 0.24], band: 0.37, height: 0.1, at: h - 0.03, pale)
        let attic: Float = 0.16
        border([w - 0.3, d - 0.3], band: 0.1, height: attic, at: h + 0.02 + attic / 2, walls)
        let roof = h + 0.02 + attic

        // The laylight: warm glass over the hall, inside the attic, so you
        // can see in from above.
        let laylight = glass(
            flatShape([[-(w - 0.5) / 2, -(d - 0.5) / 2], [(w - 0.5) / 2, -(d - 0.5) / 2], [(w - 0.5) / 2, (d - 0.5) / 2], [-(w - 0.5) / 2, (d - 0.5) / 2]]),
            at: [0, h + 0.021, 0], in: building
        )
        laylight.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0]) // facing up

        // Each side in turn, its front facing out: the front, the right, the
        // back and the left.
        let sides: [(name: String, angle: Float, at: SIMD3<Float>, span: Float, isFront: Bool, hasSconces: Bool)] = [
            ("Front", 0, [0, 0, d / 2], w, true, false),
            ("Right", .pi / 2, [w / 2, 0, 0], d, false, true),
            ("Back", .pi, [0, 0, -d / 2], w, false, false),
            ("Left", -.pi / 2, [-w / 2, 0, 0], d, false, true),
        ]
        let sill: Float = 0.34
        let archTop = architrave - 0.12
        let dado: Float = 0.32 // the mahogany panelling inside, under the windows
        let sconce = MeshResource.generateSphere(radius: 0.04)
        for side in sides {
            let face = Entity()
            // Named, so its glass is merged with the rest of this side's
            // and not with the far side's (see the end).
            face.name = side.name
            face.orientation = simd_quatf(angle: side.angle, axis: [0, 1, 0])
            face.position = side.at
            building.addChild(face)

            let bayCount = bays(along: side.span)
            let bay = side.span / Float(bayCount)

            // A pilaster between the bays and at the corners, with its capital.
            let shaft = architrave - plinth - 0.07
            for index in 0...bayCount {
                let x = -side.span / 2 + bay * Float(index)
                box([0.12, shaft, 0.04], at: [x, plinth + shaft / 2, 0.02], pale, in: face)
                box([0.18, 0.07, 0.07], at: [x, architrave - 0.035, 0.035], pale, in: face)
            }

            // A tall window with a round top in each bay, the same on every
            // side, through the wall.
            let windowWidth = min(bay * 0.56, 0.46)
            let springing = archTop - windowWidth / 2 - sill // where the round top starts
            let frame = ringShape(
                outer: archOutline(width: windowWidth + 0.08, springing: springing + 0.04).map { $0 - SIMD2<Float>(0, 0.04) },
                inner: archOutline(width: windowWidth, springing: springing)
            )
            let pane = flatShape(archOutline(width: windowWidth, springing: springing))
            var holes: [(x: Float, width: Float, bottom: Float, springing: Float)] = []
            for index in 0..<bayCount {
                let x = -side.span / 2 + bay * (Float(index) + 0.5)
                if side.isFront && index == bayCount / 2 { // the door
                    holes.append((x, doorWidth, 0, doorSpringing))
                    continue
                }
                holes.append((x, windowWidth, sill, springing))
                flat(frame, at: [x, sill, 0.006], mahogany, in: face)
                glass(pane, at: [x, sill, 0.012], in: face)
                face.addChild(line(from: [x - windowWidth / 2, sill + springing, 0.016], to: [x + windowWidth / 2, sill + springing, 0.016], thickness: 0.02, brass))
                box([windowWidth + 0.14, 0.04, 0.06], at: [x, sill - 0.06, 0.03], pale, in: face)
            }
            flat(wall(span: side.span, height: h, thickness: t, holes: holes), at: .zero, walls, in: face)

            // Mahogany panelling inside, either side of the door at the front.
            let panelling = side.span / 2 - t
            if side.isFront {
                let piece = panelling - doorWidth - 0.02
                for x: Float in [-1, 1] where piece > 0 {
                    box([piece, dado, 0.02], at: [x * (doorWidth + 0.02 + piece / 2), dado / 2, -t - 0.01], mahogany, in: face)
                }
            } else {
                box([panelling * 2, dado, 0.02], at: [0, dado / 2, -t - 0.01], mahogany, in: face)
            }

            // Brass sconces on the side walls inside, between the windows.
            if side.hasSconces {
                for index in 1..<max(bayCount, 1) {
                    let x = -side.span / 2 + bay * Float(index)
                    face.addChild(line(from: [x, 1.15, -t], to: [x, 1.25, -t - 0.07], thickness: 0.015, brass))
                    flat(sconce, at: [x, 1.28, -t - 0.08], warm, in: face)
                }
            }
            guard side.isFront else { continue }

            // The doorway: a round-topped arch in a stone surround, framed
            // in mahogany, with a fanlight and a brass bar across, and its
            // doors folded back against the wall inside.
            flat(ringShape(outer: archOutline(width: surround, springing: doorSpringing + 0.06), inner: archOutline(width: doorWidth + 0.05, springing: doorSpringing)), at: [0, 0, 0.045], pale, in: face)
            flat(ringShape(outer: archOutline(width: doorWidth + 0.05, springing: doorSpringing), inner: archOutline(width: doorWidth, springing: doorSpringing)), at: [0, 0, 0.05], mahogany, in: face)
            glass(flatShape(archOutline(width: doorWidth, springing: 0)), at: [0, doorSpringing, 0.012], in: face)
            face.addChild(line(from: [-doorWidth / 2, doorSpringing, 0.03], to: [doorWidth / 2, doorSpringing, 0.03], thickness: 0.025, brass))
            let leaf = MeshResource.generateBox(width: doorWidth / 2, height: doorSpringing, depth: 0.03)
            for x: Float in [-1, 1] {
                flat(leaf, at: [x * doorWidth * 0.75, doorSpringing / 2, -t - 0.015], mahogany, in: face)
            }

            // A round window over the door, leaded in a cross.
            let surroundTop = doorSpringing + 0.06 + surround / 2
            let oculus = min(0.17, (architrave - surroundTop) / 2 - 0.06)
            if oculus > 0.05 {
                let middle = SIMD3<Float>(0, (surroundTop + architrave) / 2, 0)
                ring(radius: oculus + 0.04, at: middle + [0, 0, 0.0125], in: face)
                glass(flatShape(circleOutline(radius: oculus)), at: middle + [0, 0, 0.03], in: face, seeThrough: false)
                face.addChild(line(from: middle + [-oculus, 0, 0.034], to: middle + [oculus, 0, 0.034], thickness: 0.012, brass))
                face.addChild(line(from: middle + [0, -oculus, 0.034], to: middle + [0, oculus, 0.034], thickness: 0.012, brass))
            }

            // A brass lamp on the pilaster either side of the door, and their
            // warm light on the front.
            let lamp = MeshResource.generateSphere(radius: 0.045)
            for x in [-bay / 2, bay / 2] {
                face.addChild(line(from: [x, 0.95, 0.04], to: [x, 1.02, 0.13], thickness: 0.02, brass))
                flat(lamp, at: [x, 1.06, 0.13], warm, in: face)
            }
            let glow = PointLight()
            glow.light.color = rgb(1, 0.8, 0.55)
            glow.light.intensity = 1500
            glow.light.attenuationRadius = 2.5
            glow.position = [0, 1.1, 0.5]
            face.addChild(glow)
        }

        // A patterned runner down the aisle, from the door to the bar: deep
        // red, bordered in gold, with a gold diamond on each row.
        let columns = HangoutPlan.cafeAisleColumns(of: area)
        let aisle = HangoutPlan.cafeAisle(of: area)
        let aisleX = columns.map { local(OfficePlan.Spot(x: Float($0), y: Float(area.y))).x }.reduce(0, +) / Float(max(columns.count, 1))
        let gold = material(rgb(0.85, 0.66, 0.3), roughness: 0.6)
        if let first = columns.first, let last = columns.last, let firstRow = aisle.map(\.y).min() {
            let left = local(OfficePlan.Spot(x: Float(first), y: 0)).x - 0.42 * tile
            let right = local(OfficePlan.Spot(x: Float(last), y: 0)).x + 0.42 * tile
            let rear = max(local(OfficePlan.Spot(x: 0, y: Float(firstRow) - 0.5)).z, -inside.y)
            let runner = SIMD2<Float>(right - left, inside.y - rear)
            let middle = SIMD3<Float>((left + right) / 2, 0, (rear + inside.y) / 2)
            box([runner.x, 0.01, runner.y], at: middle + [0, 0.025, 0], gold)
            box([runner.x - 0.08, 0.01, runner.y - 0.08], at: middle + [0, 0.03, 0], material(rgb(0.55, 0.1, 0.1), roughness: 0.95))
            let diamond = MeshResource.generateBox(width: 0.22, height: 0.012, depth: 0.22)
            for row in Set(aisle.map(\.y)) {
                let medallion = ModelEntity(mesh: diamond, materials: [gold])
                medallion.orientation = simd_quatf(angle: .pi / 4, axis: [0, 1, 0])
                medallion.position = [aisleX, 0.032, local(OfficePlan.Spot(x: 0, y: Float(row))).z]
                building.addChild(medallion)
            }
        }

        // The tables, in white cloths down to the floor, with a little lamp
        // on each, and a cognac leather chair either side, facing it.
        let cloth = MeshResource.generateCylinder(height: 0.4, radius: 0.15 * tile)
        let tableLamp = MeshResource.generateSphere(radius: 0.03)
        let linen = material(PlatformColor(white: 0.97, alpha: 1), roughness: 0.6)
        for table in HangoutPlan.cafeTables(of: area) {
            let at = local(table)
            flat(cloth, at: at + [0, 0.2, 0], linen)
            flat(tableLamp, at: at + [0, 0.43, 0], warm)
        }
        let cushion = MeshResource.generateBox(width: 0.38, height: 0.22, depth: 0.26, cornerRadius: 0.05)
        let chairBack = MeshResource.generateBox(width: 0.4, height: 0.5, depth: 0.07, cornerRadius: 0.03)
        let leather = material(rgb(0.62, 0.32, 0.14), roughness: 0.4)
        for seat in HangoutPlan.seats(in: HangoutPlan.Place(id: item.id, kind: .cafe, area: area)) {
            let at = local(seat.spot)
            let facing = simd_quatf(angle: seat.facing, axis: [0, 1, 0])
            for (mesh, offset) in [(cushion, SIMD3<Float>(0, 0.11, 0)), (chairBack, SIMD3<Float>(0, 0.25, -0.165))] {
                let part = ModelEntity(mesh: mesh, materials: [leather])
                part.orientation = facing
                part.position = at + facing.act(offset)
                building.addChild(part)
            }
        }

        // The round bar at the back of the aisle: mahogany under a marble
        // top, with a brass rail round its foot, and a palm growing out of
        // the middle of it.
        let barTiles = HangoutPlan.cafeBar(of: area)
        if let back = barTiles.first {
            let barRadius = 0.4 * tile
            let centre = SIMD3<Float>(aisleX, 0, local(OfficePlan.Spot(x: 0, y: Float(back.y))).z + 0.14 * tile)
            let counter: Float = 0.5
            flat(.generateCylinder(height: counter, radius: barRadius), at: centre + [0, counter / 2, 0], mahogany)
            flat(.generateCylinder(height: 0.03, radius: barRadius + 0.04), at: centre + [0, counter + 0.015, 0], material(rgb(0.95, 0.93, 0.88), roughness: 0.2))
            flat(.generateCylinder(height: 0.03, radius: barRadius + 0.02), at: centre + [0, 0.08, 0], brass)
            let palmTop = centre + [0.05, 1.5, 0]
            building.addChild(line(from: centre + [0, counter + 0.03, 0], to: palmTop, thickness: 0.07, material(rgb(0.6, 0.45, 0.3), roughness: 0.9)))
            let frond = MeshResource.generateBox(width: 0.5, height: 0.03, depth: 0.14, cornerRadius: 0.015)
            let fronds = material(rgb(0.25, 0.62, 0.25), roughness: 0.9)
            for index in 0..<6 {
                let angle = Float(index) * .pi / 3 // none straight back into the wall
                let part = ModelEntity(mesh: frond, materials: [fronds])
                part.orientation = simd_quatf(angle: angle, axis: [0, 1, 0]) * simd_quatf(angle: -0.35, axis: [0, 0, 1])
                part.position = palmTop + [cos(angle) * 0.22, 0.04, -sin(angle) * 0.22]
                building.addChild(part)
            }
        }

        // A chandelier of golden globes in the middle of the hall: a brass
        // rod down from the ceiling, a ring of globes round a bigger one,
        // and the warm light they give.
        let hang = SIMD3<Float>(aisleX, h - 0.6, 0)
        building.addChild(line(from: [aisleX, h, 0], to: hang, thickness: 0.015, brass))
        flat(.generateCylinder(height: 0.025, radius: 0.26), at: hang, brass)
        flat(.generateSphere(radius: 0.08), at: hang - [0, 0.07, 0], warm)
        let globe = MeshResource.generateSphere(radius: 0.05)
        for index in 0..<6 {
            let angle = Float(index) / 6 * 2 * .pi
            flat(globe, at: hang + [0.26 * cos(angle), 0.06, 0.26 * sin(angle)], warm)
        }
        let light = PointLight()
        light.light.color = rgb(1, 0.8, 0.55)
        light.light.intensity = 2500
        light.light.attenuationRadius = max(w, d)
        light.position = hang - [0, 0.15, 0]
        building.addChild(light)

        // The dome: a stone drum ringed with round windows, under a brass
        // band, and pale green glass leaded in ribs and rings, with a brass
        // finial on top. The drum stands on the laylight.
        let radius = min(w, d) * 0.24
        let drum: Float = 0.26
        let drumBottom = h + 0.02
        let drumPart = ModelEntity(mesh: .generateCylinder(height: roof + drum - drumBottom, radius: radius), materials: [pale])
        drumPart.position = [0, (drumBottom + roof + drum) / 2, 0]
        building.addChild(drumPart)
        let porthole: Float = min(0.06, radius * 0.2)
        let portholeGlass = flatShape(circleOutline(radius: porthole))
        for index in 0..<8 {
            let holder = Entity()
            let angle = Float(index) / 8 * 2 * .pi + .pi / 8 // none straight over the door
            holder.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
            holder.position = [radius * sin(angle), roof + drum / 2, radius * cos(angle)]
            building.addChild(holder)
            ring(radius: porthole + 0.02, at: .zero, in: holder)
            glass(portholeGlass, at: [0, 0, 0.014], in: holder, seeThrough: false)
        }
        let springs = roof + drum
        let band = ModelEntity(mesh: .generateCylinder(height: 0.07, radius: radius + 0.03), materials: [brass])
        band.position = [0, springs, 0]
        building.addChild(band)

        let rise: Float = 0.75 // how much flatter than a half sphere it is
        let dome = ModelEntity(mesh: .generateSphere(radius: radius - 0.01), materials: [lacquer(rgb(0.7, 0.86, 0.74))])
        dome.scale = [1, rise, 1]
        dome.position = [0, springs, 0]
        building.addChild(dome)
        // Ribs: a sphere squashed flat is an outline standing just proud of the dome.
        let ribMesh = MeshResource.generateSphere(radius: radius + 0.004)
        for index in 0..<4 {
            let rib = ModelEntity(mesh: ribMesh, materials: [lead])
            rib.scale = [0.02 / (2 * (radius + 0.004)), rise, 1]
            rib.orientation = simd_quatf(angle: Float(index) * .pi / 4, axis: [0, 1, 0])
            rib.position = [0, springs, 0]
            building.addChild(rib)
        }
        for up: Float in [0.35, 0.7] {
            let hoop = ModelEntity(mesh: .generateCylinder(height: 0.012, radius: (radius - 0.01) * (1 - up * up).squareRoot() + 0.006), materials: [lead])
            hoop.position = [0, springs + (radius - 0.01) * rise * up, 0]
            building.addChild(hoop)
        }
        let crown = springs + (radius - 0.01) * rise
        let stem = ModelEntity(mesh: .generateCylinder(height: 0.1, radius: 0.04), materials: [brass])
        stem.position = [0, crown + 0.03, 0]
        building.addChild(stem)
        let finial = ModelEntity(mesh: .generateSphere(radius: 0.045), materials: [brass])
        finial.position = [0, crown + 0.12, 0]
        building.addChild(finial)

        // The stonework, the brass and the furniture into a mesh, and the
        // glass on each side into one of its own, so that the panes on the
        // near side still show over those on the far side.
        MergedParts.merge(building)
        addLabel(item.name, to: building, at: crown + 0.17 + 0.45)
    }

    /// The colour of the cafe's round windows by day, and of all its glass
    /// lit at night.
    private static let cafeGlassByDay = SIMD3<Float>(0.36, 0.3, 0.22)
    private static let cafeGlassAtNight = SIMD3<Float>(1, 0.8, 0.45)
    /// The colour of the cafe's glass you can see through by day: a warm,
    /// welcoming gold. How much of the hall it hides by day, and lit at
    /// night.
    private static let cafeClearGlassByDay = SIMD3<Float>(1, 0.78, 0.36)
    private static let cafeClearGlassOpacity: (off: Float, on: Float) = (0.28, 0.5)

    /// A window `width` across with a round top, from the bottom of its
    /// upright sides, `springing` tall, round to its top. It goes round
    /// anticlockwise as seen from the front.
    private static func archOutline(width: Float, springing: Float, segments: Int = 12) -> [SIMD2<Float>] {
        let radius = width / 2
        var outline: [SIMD2<Float>] = [[-radius, 0], [radius, 0]]
        for step in 0...segments {
            let angle = Float(step) / Float(segments) * .pi
            outline.append([radius * cos(angle), springing + radius * sin(angle)])
        }
        return outline
    }

    /// A round window `radius` across, round its middle, anticlockwise as
    /// seen from the front.
    private static func circleOutline(radius: Float, segments: Int = 20) -> [SIMD2<Float>] {
        (0..<segments).map { step -> SIMD2<Float> in
            let angle = Float(step) / Float(segments) * 2 * .pi
            return SIMD2<Float>(radius * cos(angle), radius * sin(angle))
        }
    }

    /// A flat shape facing the front (+z), filled in from `outline`, which
    /// goes round it anticlockwise and bulges outwards all the way round.
    /// It is in the material at `materialIndex`: the second, which
    /// `NightLightsComponent` lights at night, unless it says otherwise.
    static func flatShape(_ outline: [SIMD2<Float>], materialIndex: UInt32 = 1) -> MeshResource {
        var middle = SIMD2<Float>.zero
        for point in outline { middle += point }
        middle /= Float(max(outline.count, 1))
        let positions = ([middle] + outline).map { SIMD3<Float>($0.x, $0.y, 0) }
        var indices: [UInt32] = []
        for index in 0..<outline.count {
            indices += [0, UInt32(index + 1), UInt32((index + 1) % outline.count + 1)]
        }
        var descriptor = MeshDescriptor(name: "flatShape")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals([SIMD3<Float>](repeating: [0, 0, 1], count: positions.count))
        descriptor.primitives = .triangles(indices)
        descriptor.materials = .allFaces(materialIndex)
        if let mesh = try? MeshResource.generate(from: [descriptor]) {
            return mesh
        }
        // A plain square the size of it, should the shape not do.
        let size = outline.map { max(abs($0.x), abs($0.y)) }.max() ?? 0.1
        return .generatePlane(width: size, height: size)
    }

    /// A flat band facing the front (+z), between `outer` and `inner`, two
    /// outlines going round anticlockwise with a point of one for each
    /// point of the other, such as a window's frame round its glass.
    private static func ringShape(outer: [SIMD2<Float>], inner: [SIMD2<Float>]) -> MeshResource {
        let count = min(outer.count, inner.count)
        let positions = (Array(outer.prefix(count)) + Array(inner.prefix(count))).map { SIMD3<Float>($0.x, $0.y, 0) }
        var indices: [UInt32] = []
        for index in 0..<count {
            let next = (index + 1) % count
            let out = UInt32(index), outNext = UInt32(next)
            let into = UInt32(count + index), intoNext = UInt32(count + next)
            indices += [out, outNext, intoNext, out, intoNext, into]
        }
        var descriptor = MeshDescriptor(name: "ringShape")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals([SIMD3<Float>](repeating: [0, 0, 1], count: positions.count))
        descriptor.primitives = .triangles(indices)
        descriptor.materials = .allFaces(0)
        if let mesh = try? MeshResource.generate(from: [descriptor]) {
            return mesh
        }
        // A thin bar, should the band not do.
        return .generateBox(width: 0.01, height: 0.01, depth: 0.01)
    }

    /// A wall `span` across and `height` tall, facing the front (+z), going
    /// back `thickness` from its face, with a hole through it for each
    /// window or door in `holes`: `width` across from `bottom` up, its sides
    /// upright for `springing`, then round to its top. The holes go from
    /// left to right, under the top of the wall, without overlapping. The
    /// ends and the top of the wall are left open, for the walls beside it
    /// and the cornice over it to cover.
    private static func wall(
        span: Float, height: Float, thickness: Float, holes: [(x: Float, width: Float, bottom: Float, springing: Float)], segments: Int = 12
    ) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        /// Four corners going round anticlockwise, seen from the side `normal` points to.
        func quad(_ corners: [SIMD3<Float>], normal: SIMD3<Float>) {
            let first = UInt32(positions.count)
            positions += corners
            normals += [SIMD3<Float>](repeating: normal, count: 4)
            indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        /// Both faces of the wall from `left` to `right`, between a bottom
        /// edge and a top edge, each given by its heights at the left and
        /// the right.
        func piece(_ left: Float, _ right: Float, bottom: (Float, Float), top: (Float, Float)) {
            guard right - left > 0.0001 else { return }
            quad([[left, bottom.0, 0], [right, bottom.1, 0], [right, top.1, 0], [left, top.0, 0]], normal: [0, 0, 1])
            quad([[left, bottom.0, -thickness], [left, top.0, -thickness], [right, top.1, -thickness], [right, bottom.1, -thickness]], normal: [0, 0, -1])
        }

        var cursor = -span / 2
        for hole in holes {
            let radius = hole.width / 2
            let left = hole.x - radius, right = hole.x + radius
            let springs = hole.bottom + hole.springing
            piece(cursor, left, bottom: (0, 0), top: (height, height))
            if hole.bottom > 0 {
                piece(left, right, bottom: (0, 0), top: (hole.bottom, hole.bottom))
            }
            // Over it, down to its round top, from left to right.
            let arch = (0...segments).map { step -> SIMD2<Float> in
                let angle = Float.pi * (1 - Float(step) / Float(segments))
                return SIMD2<Float>(hole.x + radius * cos(angle), springs + radius * sin(angle))
            }
            for (a, b) in zip(arch, arch.dropFirst()) {
                piece(a.x, b.x, bottom: (a.y, b.y), top: (height, height))
            }
            // Its sides all the way round, through the wall, facing into it.
            let round: [SIMD2<Float>] = [SIMD2<Float>(left, hole.bottom), SIMD2<Float>(right, hole.bottom)] + arch.reversed()
            for (a, b) in zip(round, Array(round.dropFirst()) + [round[0]]) {
                guard a.y > 0 || b.y > 0, simd_distance(a, b) > 0.0001 else { continue } // not along the ground
                let near = SIMD3<Float>(a.x, a.y, 0), far = SIMD3<Float>(b.x, b.y, 0)
                let back = SIMD3<Float>(0, 0, -thickness)
                let normal = simd_normalize(simd_cross(far - near, far + back - near))
                quad([near, far, far + back, near + back], normal: normal)
            }
            cursor = right
        }
        piece(cursor, span / 2, bottom: (0, 0), top: (height, height))

        var descriptor = MeshDescriptor(name: "wall")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        descriptor.materials = .allFaces(0)
        if let mesh = try? MeshResource.generate(from: [descriptor]) {
            return mesh
        }
        // A plain wall, should the holes not do.
        return .generateBox(width: span, height: height, depth: thickness)
    }

    /// A restaurant of glass and white concrete, on `width` by `depth`
    /// metres: a dining room with a table at each seat and lamps over them on
    /// the ground floor, glazed all round; over it a slab reaching out at
    /// the front, with a glass room at the back under a roof tilting up
    /// towards the front, and a terrace in front of it with a glass
    /// balustrade and a bar, under strings of coloured lanterns; and a
    /// coral fin up its left side. The seats are `HangoutPlan`'s, where the
    /// characters sit after work.
    private static func addRestaurant(to building: Entity, item: LotItem, width: Float, depth: Float) {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PlatformColor { PlatformColor(red: r, green: g, blue: b, alpha: 1) }
        let area = item.area
        let tile = width / Float(max(area.width, 1))
        /// Where `spot` on the plan is in the building, on a floor `height` up.
        func local(_ spot: OfficePlan.Spot, height: Float = 0) -> SIMD3<Float> {
            [
                (spot.x - Float(area.x) - Float(area.width - 1) / 2) * tile,
                height,
                (spot.y - Float(area.y) - Float(area.depth - 1) / 2) * tile,
            ]
        }

        let w = max(width - 0.2, 0.6)
        let d = max(depth - 0.2, 0.6)
        let left = -w / 2, right = w / 2, back = -d / 2, front = d / 2
        let storey = HangoutPlan.restaurantStoreyHeight
        let slab: Float = 0.1
        let ceiling = storey - slab
        let overhang: Float = 0.2 // the slab and the terrace reach out this far at the front
        let roomHeight: Float = 1.2
        // Where the room upstairs ends and the terrace starts.
        let split = min(max(local(OfficePlan.Spot(x: 0, y: Float(HangoutPlan.terraceRows(of: area).lowerBound) - 0.5)).z, back), front)
        let hasRoom = split - back > 0.1

        let concrete = material(rgb(0.96, 0.95, 0.92), roughness: 0.6)
        let steel = material(rgb(0.12, 0.12, 0.14), roughness: 0.3)
        let wood = material(rgb(0.58, 0.4, 0.26), roughness: 0.7)
        let coral = material(rgb(0.93, 0.38, 0.3), roughness: 0.5)
        let warm = UnlitMaterial(color: rgb(1, 0.82, 0.5))

        // The dining room: a wooden floor, glass all round, a door in the
        // middle of the front, and steel at the corners.
        let floor = ModelEntity(mesh: .generateBox(width: w, height: 0.02, depth: d), materials: [wood])
        floor.position = [0, 0.01, 0]
        building.addChild(floor)
        addGlassWalls(to: building, left: left, right: right, back: back, front: front, from: 0, to: ceiling)
        for x in [left, right] {
            for z in [back, front] {
                building.addChild(line(from: [x, 0, z], to: [x, ceiling, z], thickness: 0.05, steel))
            }
        }
        var mullion = left + tile
        while mullion < right - 0.1 {
            if abs(mullion) > 0.3 { // clear of the door
                building.addChild(line(from: [mullion, 0, front], to: [mullion, ceiling, front], thickness: 0.025, steel))
            }
            mullion += tile
        }
        let doorHeight = min(0.8, ceiling - 0.1)
        for side: Float in [-1, 1] {
            building.addChild(line(from: [side * 0.2, 0, front + 0.01], to: [side * 0.2, doorHeight, front + 0.01], thickness: 0.035, steel))
        }
        building.addChild(line(from: [-0.2, doorHeight, front + 0.01], to: [0.2, doorHeight, front + 0.01], thickness: 0.035, steel))

        // A table in front of each seat downstairs, with a lamp over it.
        let seats = HangoutPlan.seats(in: HangoutPlan.Place(id: item.id, kind: .restaurant, area: area))
        let tableTop = MeshResource.generateCylinder(height: 0.025, radius: 0.11)
        let stem = MeshResource.generateCylinder(height: 0.38, radius: 0.015)
        let lamp = MeshResource.generateSphere(radius: 0.05)
        let white = material(PlatformColor(white: 0.97, alpha: 1), roughness: 0.3)
        for seat in seats where seat.floor == 0 {
            let table = local(seat.spot) + [0, 0, 0.26 * tile]
            let board = ModelEntity(mesh: tableTop, materials: [white])
            board.position = table + [0, 0.4, 0]
            building.addChild(board)
            let leg = ModelEntity(mesh: stem, materials: [steel])
            leg.position = table + [0, 0.19, 0]
            building.addChild(leg)
            let shade = ModelEntity(mesh: lamp, materials: [warm])
            shade.position = table + [0, ceiling - 0.12, 0]
            building.addChild(shade)
            building.addChild(line(from: table + [0, ceiling - 0.1, 0], to: table + [0, ceiling, 0], thickness: 0.008, steel))
        }
        let glow = PointLight()
        glow.light.color = rgb(1, 0.8, 0.55)
        glow.light.intensity = 3000
        glow.light.attenuationRadius = max(w, d)
        glow.position = [0, ceiling - 0.2, 0]
        building.addChild(glow)

        // The slab between the storeys, reaching out over the front, with a
        // warm strip of light along its underside.
        let floorSlab = ModelEntity(mesh: .generateBox(width: w + 0.2, height: slab, depth: d + 0.1 + overhang), materials: [concrete])
        floorSlab.position = [0, storey - slab / 2, (overhang - 0.1) / 2]
        building.addChild(floorSlab)
        building.addChild(line(from: [left, ceiling - 0.02, front + overhang - 0.06], to: [right, ceiling - 0.02, front + overhang - 0.06], thickness: 0.03, warm))
        let terraceFront = front + overhang - 0.04

        // The room upstairs, of glass, under a white roof that tilts up
        // towards the front and reaches out over the bar.
        var top = storey
        if hasRoom {
            addGlassWalls(to: building, left: left, right: right, back: back, front: split, from: storey, to: storey + roomHeight)
            let roofDepth = split - back + 0.5
            let roofBack = back - 0.05
            let tilt: Float = 0.22
            let eaves = storey + roomHeight + 0.04
            /// How high the underside of the roof is at `z`.
            func roofHeight(at z: Float) -> Float { eaves + sin(tilt) * (z - roofBack) - 0.04 }
            // Slender columns up to the roof, which floats over the glass
            // at the front.
            for columnX in [left, right] {
                for z in [back, split] {
                    building.addChild(line(from: [columnX, storey, z], to: [columnX, roofHeight(at: z), z], thickness: 0.04, steel))
                }
            }
            let roof = ModelEntity(mesh: .generateBox(width: w + 0.2, height: 0.07, depth: roofDepth), materials: [concrete])
            roof.orientation = simd_quatf(angle: -tilt, axis: [1, 0, 0]) // higher at the front
            roof.position = [0, eaves + sin(tilt) * roofDepth / 2, roofBack + roofDepth / 2]
            building.addChild(roof)
            top = eaves + sin(tilt) * roofDepth
        }

        // The terrace: a wooden deck, a glass balustrade with a steel rail,
        // and the bar across the back.
        let deck = ModelEntity(mesh: .generateBox(width: w, height: 0.02, depth: terraceFront - split), materials: [wood])
        deck.position = [0, storey + 0.01, (split + terraceFront) / 2]
        building.addChild(deck)
        let railHeight: Float = 0.38
        addGlassWalls(to: building, left: left, right: right, back: nil, front: terraceFront, from: storey, to: storey + railHeight, sidesFrom: split)
        let rail = storey + railHeight
        building.addChild(line(from: [left, rail, terraceFront], to: [right, rail, terraceFront], thickness: 0.03, steel))
        for x in [left, right] {
            building.addChild(line(from: [x, rail, split], to: [x, rail, terraceFront], thickness: 0.03, steel))
        }

        let barWidth = max(min(w * 0.7, w - 0.3), 0.4)
        let barDepth: Float = 0.22
        let barHeight: Float = 0.46
        let counter = ModelEntity(mesh: .generateBox(width: barWidth, height: barHeight, depth: barDepth, cornerRadius: 0.02), materials: [steel])
        counter.position = [0, storey + barHeight / 2, split + barDepth / 2 + 0.02]
        building.addChild(counter)
        let counterTop = ModelEntity(mesh: .generateBox(width: barWidth + 0.06, height: 0.03, depth: barDepth + 0.06), materials: [white])
        counterTop.position = [0, storey + barHeight + 0.015, split + barDepth / 2 + 0.02]
        building.addChild(counterTop)
        building.addChild(line(from: [-barWidth / 2, storey + barHeight - 0.08, split + barDepth + 0.03], to: [barWidth / 2, storey + barHeight - 0.08, split + barDepth + 0.03], thickness: 0.02, warm))
        let bottle = MeshResource.generateCylinder(height: 0.13, radius: 0.022)
        let bottleColours = [rgb(0.2, 0.6, 0.35), rgb(0.55, 0.25, 0.15), rgb(0.85, 0.75, 0.3), rgb(0.3, 0.45, 0.75)]
        let bottles = max(2, Int(barWidth / 0.18))
        for index in 0..<bottles {
            let x = -barWidth / 2 + 0.08 + Float(index) * (barWidth - 0.16) / Float(max(bottles - 1, 1))
            guard abs(x) > 0.12 || bottles < 4 else { continue } // room to lean on in the middle
            let glass = ModelEntity(mesh: bottle, materials: [material(bottleColours[index % bottleColours.count], roughness: 0.15)])
            glass.position = [x, storey + barHeight + 0.03 + 0.065, split + 0.08]
            building.addChild(glass)
        }

        // Strings of lanterns over the terrace, from a post at each corner:
        // along the front and the back, and crossing over the terrace.
        let postHeight: Float = 1.3 // the lanterns hang clear of the characters on the terrace
        let corners: [SIMD3<Float>] = [
            [left + 0.04, storey, split + 0.04], [right - 0.04, storey, split + 0.04],
            [left + 0.04, storey, terraceFront - 0.03], [right - 0.04, storey, terraceFront - 0.03],
        ]
        for corner in corners {
            building.addChild(line(from: corner, to: corner + [0, postHeight, 0], thickness: 0.03, steel))
        }
        let tops = corners.map { $0 + [0, postHeight - 0.02, 0] }
        var lantern = 0
        for (start, end) in [(tops[2], tops[3]), (tops[0], tops[1]), (tops[0], tops[3]), (tops[1], tops[2])] {
            addLanterns(to: building, from: start, to: end, first: &lantern)
        }
        top = max(top, storey + postHeight)

        // A coral fin up the left side, standing proud of the roof.
        let finHeight = top + 0.45
        let finDepth = max(d * 0.55, 0.4)
        let fin = ModelEntity(mesh: .generateBox(width: 0.07, height: finHeight, depth: finDepth, cornerRadius: 0.02), materials: [coral])
        fin.position = [left - 0.06, finHeight / 2, back + finDepth / 2]
        building.addChild(fin)

        addLabel(item.name, to: building, at: finHeight + 0.4)
    }

    /// A shop selling barista coffee machines, on `width` by `depth` metres:
    /// a shopfront of big windows either side of a glass door, under a band
    /// in the `shopfront` colour with ESPRESSO on it, and a big window down
    /// each side. Inside, polished espresso machines stand on a long counter
    /// at the back, with grinders on a shelf over them, and one on a plinth
    /// in each front window. Downlights in the ceiling, a spotlight on the
    /// counter and a warm light by the windows make them shine through the
    /// glass, by day and by night.
    private static func addShop(to building: Entity, item: LotItem, style: Style, shopfront: PlatformColor, width: Float, depth: Float) {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PlatformColor { PlatformColor(red: r, green: g, blue: b, alpha: 1) }
        /// A box `size` across, its middle at `position`.
        func box(_ size: SIMD3<Float>, at position: SIMD3<Float>, _ material: some Material, cornerRadius: Float = 0) {
            let part = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: cornerRadius), materials: [material])
            part.position = position
            building.addChild(part)
        }
        /// A pane of glass `size` across, its middle at `position`, which
        /// lets the sun in so the machines can be seen.
        func pane(_ size: SIMD3<Float>, at position: SIMD3<Float>) {
            let glass = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z), materials: [glassMaterial])
            glass.position = position
            glass.components.set(DynamicLightShadowComponent(castsShadow: false))
            building.addChild(glass)
        }

        let w = max(width - 0.2, 0.6)
        let d = max(depth - 0.2, 0.6)
        let h = style.height
        let left = -w / 2, right = w / 2, back = -d / 2, front = d / 2
        let wall: Float = 0.05
        let sill: Float = 0.1
        let fascia: Float = 0.24 // the band over the shopfront, with the sign on it
        let lintel: Float = 0.14 // over the windows down the sides
        let doorWidth = min(0.42, w * 0.3)

        let walls = material(style.walls)
        let steel = material(rgb(0.16, 0.16, 0.18), roughness: 0.3)
        let stone = material(rgb(0.93, 0.92, 0.9), roughness: 0.2)
        let band = material(shopfront, roughness: 0.4)
        let warm = UnlitMaterial(color: rgb(1, 0.9, 0.7))

        // A polished stone floor, which picks up the light.
        box([w, 0.02, d], at: [0, 0.01, 0], stone)

        // A solid back wall, with the counter and the shelf against it.
        box([w, h, wall], at: [0, h / 2, back + wall / 2], walls)

        // Down each side, a window from the sill nearly to the roof.
        let sideDepth = d - wall
        let sideMiddle = back + wall + sideDepth / 2
        for x in [left + wall / 2, right - wall / 2] {
            box([wall, sill, sideDepth], at: [x, sill / 2, sideMiddle], walls)
            box([wall, lintel, sideDepth], at: [x, h - lintel / 2, sideMiddle], walls)
            pane([0.03, h - sill - lintel, sideDepth], at: [x, sill + (h - sill - lintel) / 2, sideMiddle])
        }

        // The shopfront: a window either side of a glass door, and the band
        // over them.
        let glassTop = h - fascia
        let windowWidth = w / 2 - doorWidth / 2
        for side: Float in [-1, 1] {
            let x = side * (doorWidth / 2 + windowWidth / 2)
            box([windowWidth, sill, wall], at: [x, sill / 2, front - wall / 2], walls)
            pane([windowWidth, glassTop - sill, 0.03], at: [x, sill + (glassTop - sill) / 2, front - wall / 2])
            building.addChild(line(from: [side * doorWidth / 2, 0, front], to: [side * doorWidth / 2, glassTop, front], thickness: 0.035, steel))
        }
        pane([doorWidth, glassTop, 0.03], at: [0, glassTop / 2, front - wall / 2])
        building.addChild(line(from: [doorWidth * 0.3, glassTop * 0.35, front - 0.005], to: [doorWidth * 0.3, glassTop * 0.6, front - 0.005], thickness: 0.015, steel))
        box([w + 0.02, fascia, wall + 0.02], at: [0, h - fascia / 2, front - wall / 2], band)
        let signMesh = MeshResource.generateText(
            "ESPRESSO",
            extrusionDepth: 0.005,
            font: .boldSystemFont(ofSize: 0.13),
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
        let fit = min(1, w * 0.7 / max(signMesh.bounds.extents.x, 0.01)) // narrow shops get a smaller sign
        let sign = ModelEntity(mesh: signMesh, materials: [UnlitMaterial(color: .white)])
        sign.scale = SIMD3(repeating: fit)
        sign.position = [-signMesh.bounds.center.x * fit, h - fascia / 2 - signMesh.bounds.center.y * fit, front + 0.012]
        building.addChild(sign)

        // Steel at the corners, and a flat roof.
        for x in [left, right] {
            for z in [back, front] {
                building.addChild(line(from: [x, 0, z], to: [x, h, z], thickness: 0.06, steel))
            }
        }
        let roofColor: PlatformColor
        switch style.roof {
        case .flat(let color), .pitched(let color):
            roofColor = color
        }
        box([w + 0.1, 0.08, d + 0.1], at: [0, h + 0.04, 0], material(roofColor))

        // The counter along the back, white stone on dark steel, with up to
        // four machines along it.
        let counterWidth = max(w - 0.4, 0.4)
        let counterDepth: Float = 0.3
        let counterHeight: Float = 0.42
        let counterZ = back + wall + counterDepth / 2 + 0.02
        box([counterWidth, counterHeight, counterDepth], at: [0, counterHeight / 2, counterZ], steel, cornerRadius: 0.02)
        box([counterWidth + 0.04, 0.03, counterDepth + 0.04], at: [0, counterHeight + 0.015, counterZ], stone)
        let counterTop = counterHeight + 0.03
        let machines = max(1, min(4, Int(counterWidth / 0.5)))
        for index in 0..<machines {
            let x = -counterWidth / 2 + counterWidth * (Float(index) + 0.5) / Float(machines)
            let machine = espressoMachine(body: machineColours[index % machineColours.count])
            machine.position = [x, counterTop, counterZ - 0.03]
            building.addChild(machine)
        }

        // A shelf over the counter with a grinder over each machine, and a
        // warm strip of light under it, shining down on them.
        let shelfHeight = min(counterTop + 0.42, h - fascia - 0.1)
        box([counterWidth, 0.025, 0.16], at: [0, shelfHeight, back + wall + 0.08], walls)
        building.addChild(line(from: [-counterWidth / 2 + 0.05, shelfHeight - 0.02, back + wall + 0.14], to: [counterWidth / 2 - 0.05, shelfHeight - 0.02, back + wall + 0.14], thickness: 0.015, warm))
        for index in 0..<machines {
            let x = -counterWidth / 2 + counterWidth * (Float(index) + 0.5) / Float(machines)
            let grinder = coffeeGrinder()
            grinder.position = [x, shelfHeight + 0.0125, back + wall + 0.08]
            building.addChild(grinder)
        }

        // A machine on a plinth in each front window, if there's room
        // between the counter and the glass.
        var windowMachines: [SIMD3<Float>] = []
        if windowWidth >= 0.4 && front - (counterZ + counterDepth / 2) > 0.8 {
            for (index, side) in [Float(-1), 1].enumerated() {
                let plinthHeight: Float = 0.32
                let at = SIMD3<Float>(side * (doorWidth / 2 + windowWidth / 2), 0, front - wall - 0.25)
                box([0.38, plinthHeight, 0.3], at: at + [0, plinthHeight / 2, 0], walls, cornerRadius: 0.02)
                box([0.4, 0.02, 0.32], at: at + [0, plinthHeight + 0.01, 0], stone)
                let machine = espressoMachine(body: machineColours[(machines + index) % machineColours.count])
                machine.position = at + [0, plinthHeight + 0.02, -0.03]
                building.addChild(machine)
                windowMachines.append(machine.position)
            }
        }

        // Downlights in the ceiling over every machine, glowing discs you
        // can see through the glass.
        let downlight = MeshResource.generateCylinder(height: 0.015, radius: 0.045)
        let ceiling = h - 0.01
        var lit: [SIMD3<Float>] = []
        for index in 0..<machines {
            lit.append(SIMD3<Float>(-counterWidth / 2 + counterWidth * (Float(index) + 0.5) / Float(machines), ceiling, counterZ))
        }
        for machine in windowMachines {
            lit.append(SIMD3<Float>(machine.x, ceiling, machine.z))
        }
        for spot in lit {
            let disc = ModelEntity(mesh: downlight, materials: [warm])
            disc.position = spot
            building.addChild(disc)
        }

        // A spotlight aimed at the counter, so the chrome and the paint
        // catch it, and a warm light by the front windows.
        let spotlight = SpotLight()
        spotlight.light.color = rgb(1, 0.92, 0.8)
        spotlight.light.intensity = 8000
        spotlight.light.innerAngleInDegrees = 60
        spotlight.light.outerAngleInDegrees = 100
        spotlight.light.attenuationRadius = max(w, 2.5)
        let spotFrom = SIMD3<Float>(0, h - 0.08, counterZ + 0.5)
        let spotTo = SIMD3<Float>(0, counterTop + 0.12, counterZ)
        spotlight.position = spotFrom
        spotlight.orientation = simd_quatf(from: [0, 0, -1], to: simd_normalize(spotTo - spotFrom)) // a spotlight shines down its -z
        building.addChild(spotlight)

        let glow = PointLight()
        glow.light.color = rgb(1, 0.85, 0.65)
        glow.light.intensity = 3000
        glow.light.attenuationRadius = max(w, d)
        glow.position = [0, h - 0.25, front - 0.5]
        building.addChild(glow)

        addLabel(item.name, to: building, at: h + 0.08 + 0.45)
    }

    /// The colours the espresso machines are painted in, one after the other.
    private static let machineColours: [PlatformColor] = [
        PlatformColor(red: 0.78, green: 0.1, blue: 0.12, alpha: 1),
        PlatformColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1),
        PlatformColor(red: 0.93, green: 0.89, blue: 0.8, alpha: 1),
        PlatformColor(red: 0.45, green: 0.75, blue: 0.7, alpha: 1),
        PlatformColor(red: 0.2, green: 0.32, blue: 0.55, alpha: 1),
    ]

    /// Chrome, which mirrors whatever light falls on it.
    private static let chrome = SimpleMaterial(color: PlatformColor(white: 0.9, alpha: 1), roughness: .float(0.05), isMetallic: true)

    /// Glossy paint in `color`, under a clear coat that shines.
    private static func lacquer(_ color: PlatformColor) -> PhysicallyBasedMaterial {
        var paint = PhysicallyBasedMaterial()
        paint.baseColor = .init(tint: color)
        paint.roughness = 0.15
        paint.metallic = 0.3
        paint.clearcoat = 1.0
        paint.clearcoatRoughness = 0.05
        return paint
    }

    /// A barista's espresso machine, painted `body` and trimmed in chrome,
    /// standing on the floor and facing the front: two group heads with
    /// their portafilters and a cup under each, a drip tray, a steam wand,
    /// a pressure gauge, a little green light that says it's on, and cups
    /// warming on top.
    private static func espressoMachine(body: PlatformColor) -> Entity {
        let machine = Entity()
        let paint = lacquer(body)
        let black = material(PlatformColor(white: 0.08, alpha: 1), roughness: 0.35)
        let porcelain = material(PlatformColor(white: 0.97, alpha: 1), roughness: 0.25)
        func add(_ mesh: MeshResource, _ material: some Material, at position: SIMD3<Float>) {
            let part = ModelEntity(mesh: mesh, materials: [material])
            part.position = position
            machine.addChild(part)
        }
        let width: Float = 0.3, height: Float = 0.2, depth: Float = 0.2
        let foot: Float = 0.03 // the chrome base it stands on
        let face = depth / 2

        // The chrome base, reaching forward under the drip tray, the body
        // on it and a chrome tray on top.
        add(.generateBox(width: width + 0.02, height: foot, depth: depth + 0.1, cornerRadius: 0.008), chrome, at: [0, foot / 2, 0.04])
        add(.generateBox(width: width, height: height, depth: depth, cornerRadius: 0.02), paint, at: [0, foot + height / 2, 0])
        add(.generateBox(width: width, height: 0.012, depth: depth, cornerRadius: 0.004), chrome, at: [0, foot + height + 0.006, 0])
        add(.generateBox(width: width - 0.04, height: 0.012, depth: 0.08), chrome, at: [0, foot + 0.006, face + 0.045])

        // Two group heads, each with its portafilter and a cup under it.
        let cup = MeshResource.generateCylinder(height: 0.032, radius: 0.018)
        for x: Float in [-0.07, 0.07] {
            add(.generateCylinder(height: 0.035, radius: 0.026), chrome, at: [x, foot + 0.1, face + 0.026])
            machine.addChild(line(from: [x, foot + 0.085, face + 0.03], to: [x, foot + 0.075, face + 0.13], thickness: 0.016, black))
            add(cup, porcelain, at: [x, foot + 0.012 + 0.016, face + 0.04])
        }

        // A steam wand down the right-hand side.
        machine.addChild(line(from: [width / 2 - 0.025, foot + 0.15, face + 0.01], to: [width / 2 - 0.005, foot + 0.04, face + 0.07], thickness: 0.008, chrome))

        // A pressure gauge in a chrome bezel, and a green light.
        let gauge = Entity()
        gauge.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) // facing the front
        gauge.position = [0, foot + height - 0.05, face + 0.004]
        let bezel = ModelEntity(mesh: .generateCylinder(height: 0.008, radius: 0.028), materials: [chrome])
        gauge.addChild(bezel)
        let dial = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.022), materials: [UnlitMaterial(color: PlatformColor(white: 0.97, alpha: 1))])
        dial.position = [0, 0.004, 0] // just proud of the bezel
        gauge.addChild(dial)
        machine.addChild(gauge)
        add(.generateSphere(radius: 0.008), UnlitMaterial(color: PlatformColor(red: 0.3, green: 1, blue: 0.4, alpha: 1)), at: [-width / 2 + 0.035, foot + height - 0.035, face + 0.002])

        // Cups warming on top.
        for x: Float in [-0.08, 0, 0.08] {
            add(cup, porcelain, at: [x, foot + height + 0.012 + 0.016, -0.02])
        }
        return machine
    }

    /// A coffee grinder standing on its base: a chrome body with a hopper
    /// of beans on top.
    private static func coffeeGrinder() -> Entity {
        let grinder = Entity()
        let body = ModelEntity(mesh: .generateCylinder(height: 0.11, radius: 0.04), materials: [chrome])
        body.position = [0, 0.055, 0]
        grinder.addChild(body)
        let beans = ModelEntity(mesh: .generateCylinder(height: 0.08, radius: 0.05), materials: [material(PlatformColor(red: 0.3, green: 0.17, blue: 0.08, alpha: 1), roughness: 0.4)])
        beans.position = [0, 0.11 + 0.04, 0]
        grinder.addChild(beans)
        let lid = ModelEntity(mesh: .generateCylinder(height: 0.012, radius: 0.053), materials: [chrome])
        lid.position = [0, 0.11 + 0.08 + 0.006, 0]
        grinder.addChild(lid)
        return grinder
    }

    /// The colours of the lanterns, one after the other.
    private static let lanternColours: [PlatformColor] = [
        PlatformColor(red: 1, green: 0.25, blue: 0.3, alpha: 1),
        PlatformColor(red: 1, green: 0.6, blue: 0.15, alpha: 1),
        PlatformColor(red: 1, green: 0.9, blue: 0.25, alpha: 1),
        PlatformColor(red: 0.35, green: 0.9, blue: 0.4, alpha: 1),
        PlatformColor(red: 0.25, green: 0.75, blue: 1, alpha: 1),
        PlatformColor(red: 0.85, green: 0.4, blue: 1, alpha: 1),
    ]

    /// A string from `start` to `end`, sagging a little in the middle, with
    /// a lantern hanging from it every so often, each in the next colour
    /// after `first`.
    private static func addLanterns(to building: Entity, from start: SIMD3<Float>, to end: SIMD3<Float>, first: inout Int) {
        let length = simd_distance(start, end)
        guard length > 0.1 else { return }
        let sag = min(0.08, length * 0.04)
        func point(_ t: Float) -> SIMD3<Float> {
            start + (end - start) * t - [0, sag * 4 * t * (1 - t), 0]
        }
        let wire = UnlitMaterial(color: PlatformColor(white: 0.15, alpha: 1))
        let pieces = 8
        for piece in 0..<pieces {
            building.addChild(line(from: point(Float(piece) / Float(pieces)), to: point(Float(piece + 1) / Float(pieces)), thickness: 0.008, wire))
        }
        let count = max(2, Int(length / 0.26))
        let globe = MeshResource.generateSphere(radius: 0.045)
        for index in 0..<count {
            let at = point((Float(index) + 0.5) / Float(count))
            let lantern = ModelEntity(mesh: globe, materials: [UnlitMaterial(color: lanternColours[first % lanternColours.count])])
            lantern.scale = [1, 1.25, 1] // a little taller than wide
            lantern.position = at - [0, 0.06, 0]
            building.addChild(lantern)
            first += 1
        }
    }

    /// Glass all round from `bottom` to `top`: at the `back`, if it has one,
    /// at the `front`, and down the `left` and `right` sides, from
    /// `sidesFrom` if given, or else from the back.
    private static func addGlassWalls(
        to building: Entity, left: Float, right: Float, back: Float?, front: Float, from bottom: Float, to top: Float, sidesFrom: Float? = nil
    ) {
        let height = top - bottom
        let y = bottom + height / 2
        let thickness: Float = 0.03
        let sideBack = sidesFrom ?? back ?? front
        var panes: [(width: Float, depth: Float, at: SIMD2<Float>)] = [
            (right - left, thickness, [0, front]),
            (thickness, front - sideBack, [left, (sideBack + front) / 2]),
            (thickness, front - sideBack, [right, (sideBack + front) / 2]),
        ]
        if let back {
            panes.append((right - left, thickness, [0, back]))
        }
        for pane in panes where pane.width > 0.01 && pane.depth > 0.01 {
            let glass = ModelEntity(mesh: .generateBox(width: pane.width, height: height, depth: pane.depth), materials: [glassMaterial])
            glass.position = [pane.at.x, y, pane.at.y]
            // It lets the sun through, and you see who's inside.
            glass.components.set(DynamicLightShadowComponent(castsShadow: false))
            building.addChild(glass)
        }
    }

    /// Glass you can see through, a little blue and shiny, as the office's.
    static let glassMaterial: PhysicallyBasedMaterial = {
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: PlatformColor(red: 0.6, green: 0.82, blue: 0.95, alpha: 1))
        glass.roughness = 0.05
        glass.metallic = 0.5
        glass.blending = .transparent(opacity: 0.2)
        return glass
    }()

    /// A straight bar from `start` to `end`, in any direction, `thickness`
    /// across.
    static func line(from start: SIMD3<Float>, to end: SIMD3<Float>, thickness: Float, _ material: some Material) -> ModelEntity {
        let length = simd_distance(start, end)
        let bar = ModelEntity(mesh: .generateBox(width: thickness, height: thickness, depth: max(length, thickness)), materials: [material])
        bar.position = (start + end) / 2
        if length > 0.0001 {
            bar.orientation = simd_quatf(from: [0, 0, 1], to: (end - start) / length)
        }
        return bar
    }

    /// A square tower with a spire on top, at the front. Returns its height.
    private static func addSpire(to building: Entity, width: Float, depth: Float, on height: Float) -> Float {
        let walls = material(PlatformColor(red: 0.95, green: 0.94, blue: 0.9, alpha: 1))
        let size = min(0.7, width / 3)
        let towerHeight = height + 0.9
        let tower = ModelEntity(mesh: .generateBox(width: size, height: towerHeight, depth: size), materials: [walls])
        tower.position = [0, towerHeight / 2, depth / 2 - size / 2]
        building.addChild(tower)

        let mesh = MeshResource.generateCone(height: 1.2, radius: size * 0.6)
        let spire = ModelEntity(mesh: mesh, materials: [material(PlatformColor(red: 0.35, green: 0.37, blue: 0.43, alpha: 1))])
        spire.position = [0, towerHeight - mesh.bounds.min.y, depth / 2 - size / 2]
        building.addChild(spire)
        return towerHeight + 1.2
    }

    /// A wind turbine standing in the middle of `width` by `depth` metres: a
    /// slender white tower on a concrete pad, with a nacelle on top, a rotor
    /// of three blades facing the front that turns all the time, and a red
    /// light on top that blinks. `TurbineSystem` does the turning and blinking.
    private static func addWindTurbine(to building: Entity, width: Float, depth: Float, label: String) {
        let white = material(PlatformColor(red: 0.95, green: 0.95, blue: 0.96, alpha: 1), roughness: 0.45)
        let w = max(width - 0.2, 0.6)
        let d = max(depth - 0.2, 0.6)

        let pad = ModelEntity(mesh: .generateBox(width: w, height: 0.06, depth: d, cornerRadius: 0.02), materials: [material(PlatformColor(white: 0.72, alpha: 1))])
        pad.position = [0, 0.03, 0]
        building.addChild(pad)

        // The tower, narrowing towards the top.
        let height: Float = 5
        let foot = min(0.24, min(w, d) / 4)
        if let mesh = taperedTube(height: height, bottomRadius: foot, topRadius: foot * 0.5) {
            building.addChild(ModelEntity(mesh: mesh, materials: [white]))
        } else {
            let tower = ModelEntity(mesh: .generateCylinder(height: height, radius: foot * 0.75), materials: [white])
            tower.position = [0, height / 2, 0]
            building.addChild(tower)
        }

        let door = ModelEntity(mesh: .generateBox(width: 0.14, height: 0.3, depth: 0.03), materials: [material(PlatformColor(white: 0.55, alpha: 1))])
        door.position = [0, 0.21, foot * 0.95]
        building.addChild(door)

        // The nacelle, the housing on top, sticking out further at the back.
        let head = Entity()
        head.position = [0, height, 0]
        building.addChild(head)
        let nacelle = ModelEntity(mesh: .generateBox(width: 0.3, height: 0.28, depth: 0.8, cornerRadius: 0.07), materials: [white])
        nacelle.position = [0, 0.12, -0.12]
        head.addChild(nacelle)

        // The rotor: a rounded hub and three blades, a third of a turn apart,
        // starting at a random angle so neighbouring turbines aren't in step.
        let bladeLength: Float = 1.9
        let rotor = Entity()
        rotor.position = [0, 0.12, 0.32]
        rotor.orientation = simd_quatf(angle: .random(in: 0..<(2 * .pi)), axis: [0, 0, 1])
        rotor.components.set(SpinComponent(axis: [0, 0, 1], speed: 1.4))
        head.addChild(rotor)
        let hub = ModelEntity(mesh: .generateSphere(radius: 0.12), materials: [white])
        hub.scale = [1, 1, 1.4]
        rotor.addChild(hub)
        for index in 0..<3 {
            let arm = Entity()
            arm.orientation = simd_quatf(angle: Float(index) * 2 * .pi / 3, axis: [0, 0, 1])
            let blade = ModelEntity(mesh: .generateBox(width: 0.14, height: bladeLength, depth: 0.035, cornerRadius: 0.015), materials: [white])
            blade.position = [0, bladeLength / 2 + 0.06, 0]
            blade.orientation = simd_quatf(angle: 0.3, axis: [0, 1, 0]) // pitched into the wind
            arm.addChild(blade)
            rotor.addChild(arm)
        }

        // A small red light on top of the nacelle, unlit so it shines.
        let beacon = Entity()
        beacon.position = [0, 0.12 + 0.14 + 0.04, -0.4]
        beacon.components.set(BlinkComponent(period: 1, onFraction: 0.5))
        let light = ModelEntity(mesh: .generateSphere(radius: 0.055), materials: [UnlitMaterial(color: PlatformColor(red: 1, green: 0.05, blue: 0.05, alpha: 1))])
        beacon.addChild(light)
        head.addChild(beacon)

        addLabel(label, to: building, at: height + 0.12 + bladeLength + 0.5)
    }

    /// The side of a tube that narrows from `bottomRadius` on the floor to
    /// `topRadius` at `height`, with no ends: the floor and the nacelle hide them.
    private static func taperedTube(height: Float, bottomRadius: Float, topRadius: Float, segments: Int = 24) -> MeshResource? {
        let slope = (bottomRadius - topRadius) / height
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        for index in 0..<segments {
            let angle = Float(index) / Float(segments) * 2 * .pi
            let outward = SIMD3<Float>(sin(angle), 0, cos(angle))
            let normal = simd_normalize(outward + [0, slope, 0])
            positions += [outward * bottomRadius, outward * topRadius + [0, height, 0]]
            normals += [normal, normal]
        }
        var indices: [UInt32] = []
        for index in 0..<segments {
            let bottom = UInt32(index * 2), top = bottom + 1
            let nextBottom = UInt32((index + 1) % segments * 2), nextTop = nextBottom + 1
            indices += [bottom, nextBottom, top, top, nextBottom, nextTop]
        }
        var descriptor = MeshDescriptor(name: "taperedTube")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// Its name, floating over it and facing the camera.
    static func addLabel(_ name: String, to building: Entity, at height: Float) {
        let mesh = MeshResource.generateText(
            String(name.prefix(30)),
            extrusionDepth: 0.01,
            font: .boldSystemFont(ofSize: 0.32),
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
        let text = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .white)])
        text.position = [-mesh.bounds.center.x, 0, 0] // text meshes start at their left edge

        let label = Entity()
        label.name = "Label"
        label.position = [0, height, 0]
        label.scale = SIMD3(repeating: World.labelScale) // the text size you picked
        label.components.set(BillboardComponent())
        label.addChild(text)
        building.addChild(label)
    }

    static func material(_ color: PlatformColor, roughness: Float = 0.75) -> SimpleMaterial {
        SimpleMaterial(color: color, roughness: .float(roughness), isMetallic: false)
    }
}
