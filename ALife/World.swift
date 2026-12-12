import ALifeClient
import RealityKit
#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

/// Builds the lot (floor tiles, the office in the middle, some bushes, your
/// character) with the land, the sea and the sky round it, turns taps on
/// tiles into walks, on the lot or up the lift into the rooms in the office,
/// shows one character per session on the server, with a room of its own in
/// the office and a little sheep for each helper it has sent off, the last
/// thing it said on its whiteboard and how it is getting on on its screen,
/// and shows what the characters have built and planted.
@MainActor
final class World {
    let root = Entity()
    let camera = CameraRig()

    /// The floor plan. Once the lot is built, it is put on `root` too, for
    /// the systems that walk things around on it.
    private var lot = LotComponent(grid: TileGrid(width: LotPlan.width, depth: LotPlan.depth), tileSize: 1)
    /// The floor plan with only the office and the bushes on it, before
    /// anything is built or planted.
    private var scenery = TileGrid(width: LotPlan.width, depth: LotPlan.depth)
    /// The buildings and beds on the lot, by the file each comes from.
    private var placed: [String: (item: LotItem, entity: Entity)] = [:]
    private let character: Entity
    private let marker: ModelEntity
    private var agentCharacters: [String: AgentCharacter] = [:]
    /// The sheep of the helpers the agents sent off, by helper id. A sheep
    /// that has flown off is gone from the lot, and is dropped from here at
    /// the next `show(_:selectedID:)`.
    private var sheep: [String: Entity] = [:]
    /// The office, and the shirts of the characters whose rooms it has, by
    /// slot, to build it again when they change.
    private var office = Entity()
    /// The sky, whose clock follows the usage window.
    private var sky: Entity?
    private var officeShirts: [Int: PlatformColor]?
    /// What is written in each room, by slot, so it is only written again
    /// when it changes. Forgotten when the office is built again.
    private var written: [Int: Writing] = [:]

    init() {
        character = Self.makeCharacter(shirt: PlatformColor(red: 0.25, green: 0.45, blue: 0.85, alpha: 1))
        marker = ModelEntity(
            mesh: .generateBox(width: 0.35, height: 0.02, depth: 0.35, cornerRadius: 0.05),
            materials: [SimpleMaterial(color: PlatformColor(red: 1, green: 0.85, blue: 0.2, alpha: 1), isMetallic: false)]
        )

        placeOffice()
        placeBushes()
        placeFloor()
        scenery = lot.grid
        root.components.set(lot)
        showOffice()

        // On the path beside the lawn.
        let start = Tile(x: LotPlan.lawn.x - 1, z: LotPlan.lawn.y + 1)
        character.position = lot.position(of: start)
        character.components.set(WalkComponent())
        character.components.set(VisitComponent())
        Self.setLabel("You", on: character)
        character.addChild(Self.makeNightBulb())
        root.addChild(character)

        marker.orientation = simd_quatf(angle: .pi / 4, axis: [0, 1, 0])
        marker.isEnabled = false
        root.addChild(marker)

        let sun = Self.makeSun()
        root.addChild(sun)
        let moon = Self.makeMoon()
        root.addChild(moon)
        root.addChild(Horizon.make())
        let sky = SkyBox.make(sunlight: sun, moonlight: moon, root: root)
        self.sky = sky
        root.addChild(sky)
        root.addChild(BoxEdges.make())
        root.addChild(camera.root)
        // You start out by the lawn, in front of the office.
        camera.follow(character, headHeight: Self.headHeight)
    }

    // MARK: The day

    /// Has the sky follow `clock` from now on: easing over to it from where
    /// it is if `eases`, or straight away if not.
    func setDayClock(_ clock: DayClock, eases: Bool = true) {
        guard let sky, var state = sky.components[SkyComponent.self] else { return }
        state.clock.change(to: clock, at: Date(), eases: eases)
        state.updated = nil // now, rather than in a moment
        sky.components.set(state)
    }

    // MARK: Walking

    /// Called with whatever entity the tap gesture hit: a tile of the lot,
    /// or of a room's floor in the office, which you walk to by the lift
    /// (see `Visit`). Nothing happens if there is no way there.
    func walk(to tappedEntity: Entity) {
        guard var visit = character.components[VisitComponent.self] else { return }
        let legs: [Visit.Leg]
        let goal: SIMD3<Float>
        if let tile = tappedEntity.components[TileComponent.self]?.tile {
            legs = Visit.legs(from: visit.place, toTileX: tile.x, y: tile.z)
            goal = lot.position(of: tile)
        } else if let floor = tappedEntity.components[RoomTileComponent.self] {
            legs = Visit.legs(from: visit.place, to: floor.spot, in: floor.room)
            guard case .walkInRoom(_, let spot)? = legs.last else { return }
            goal = lot.position(of: spot, height: floor.room.floor)
        } else {
            return
        }
        guard hasWay(along: legs) else { return }

        visit.legs = legs
        character.components.set(visit)
        if !visit.isRiding {
            // `VisitSystem` sets out on the new way from where you are.
            character.components[WalkComponent.self]?.waypoints = []
        }
        marker.position = goal + [0, 0.02, 0]
        marker.isEnabled = true
    }

    /// Whether each walk on the lot along `legs` has a way there, setting
    /// out from where you are, or after a ride down from the lift's tile.
    private func hasWay(along legs: [Visit.Leg]) -> Bool {
        var start = lot.tile(at: character.position)
        for leg in legs {
            switch leg {
            case .walkOnLot(let x, let y):
                let goal = Tile(x: x, z: y)
                guard lot.grid.path(from: start, to: goal) != nil else { return false }
                start = goal
            case .ride(let from, let to):
                if to == .lot, case .room(let room) = from {
                    let lift = OfficePlan.lift(forSlot: room.slot)
                    start = Tile(x: lift.x, z: lift.y)
                }
            case .walkInRoom:
                break
            }
        }
        return true
    }

    /// Takes you down from a room the office doesn't have any more, now
    /// that fewer characters are on the lot, and off a way up to one.
    private func leaveRoomsThatAreGone() {
        guard var visit = character.components[VisitComponent.self] else { return }
        let slots = OfficePlan.roomSlots(forRooms: (officeShirts?.keys.max() ?? -1) + 1)
        if case .room(let room) = visit.place, room.slot >= slots {
            visit.leave(room)
            if !visit.isRiding {
                character.components[WalkComponent.self]?.waypoints = []
            }
        } else if visit.legs.contains(where: { leg in
            guard case .ride(_, .room(let room)) = leg else { return false }
            return room.slot >= slots
        }) {
            visit.legs = []
        }
        character.components.set(visit)
    }

    // MARK: Agents

    /// What the lot shows of one session's character.
    struct Resident: Equatable {
        let id: String
        let name: String
        /// Its shirt's colour as `#RRGGBB`, if the server gives it one.
        let color: String?
        /// Working, waiting for you in the middle of its work, or with
        /// something still to tell you: a call, missed or ringing, or lines
        /// yet to be said.
        let isAtWork: Bool
        /// A tool call is waiting for your yes or no.
        let isWaitingForYou: Bool
        /// It finished a job while you were out of earshot, and is calling
        /// you about it.
        let isCalling: Bool
        /// The ids of the helpers (subagents) it has out working right now.
        let subagents: [String]
        /// The last thing it said, as it goes on the whiteboard in its room,
        /// or `nil` if it hasn't said anything yet.
        var lastSaid: String? = nil
        /// What the screen on its desk shows while it works, a line each:
        /// the tokens it has gone through and how full its context is.
        /// `nil` while it isn't working, or nothing is known.
        var screen: [String]? = nil
    }

    /// What is written in a room: on its whiteboard, and on its screen.
    private struct Writing: Equatable {
        var board: String?
        var screen: [String]?
    }

    private struct AgentCharacter {
        let entity: Entity
        /// Which room in the office and which spot on the lawn belong to
        /// this agent.
        let slot: Int
        /// Its shirt's colour, which its room and its sheep have, too.
        let shirt: PlatformColor
        var name: String
        /// Whether it is at work, rather than off to where it spends its
        /// time off.
        var isAtWork = false
        var isWaitingForYou = false
        var isCalling = false
    }

    /// The lawn in front of the door: where agents wait.
    private static let lawn = LotPlan.lawn.tiles.map { Tile(x: $0.x, z: $0.y) }
    /// Where each agent off work goes, by session: a seat in a restaurant
    /// or a cafe, a spot in the lobby, or one in front of the office.
    private var hangouts: [String: HangoutPlan.Hangout] = [:]

    /// Makes the scene match the sessions: one character each, in its room
    /// in the office while it works (or waits for you mid-task, or has
    /// something left to tell you) and otherwise in a restaurant or a cafe,
    /// in the lobby or in front of the office (see `HangoutPlan`), with a
    /// ring under the one you are talking to, a phone ringing over the ones
    /// calling you, and a sheep in its room for each helper it has out.
    func show(_ residents: [Resident], selectedID: String?) {
        let current = Set(residents.map(\.id))
        for (id, gone) in agentCharacters where !current.contains(id) {
            gone.entity.removeFromParent()
            agentCharacters[id] = nil
        }

        for resident in residents {
            var shown = agentCharacters[resident.id] ?? addCharacter(for: resident)
            if shown.name != resident.name {
                shown.name = resident.name
                Self.setLabel(resident.name, on: shown.entity)
            }
            if shown.isWaitingForYou != resident.isWaitingForYou {
                shown.isWaitingForYou = resident.isWaitingForYou
                Self.setWaitingMarker(resident.isWaitingForYou, on: shown.entity)
            }
            // The "!" goes first: a phone can wait, a request can't.
            let isRinging = resident.isCalling && !resident.isWaitingForYou
            if shown.isCalling != isRinging {
                shown.isCalling = isRinging
                Self.setCallingMarker(isRinging, on: shown.entity)
            }
            shown.entity.findEntity(named: "Selection")?.isEnabled = resident.id == selectedID

            // `CommuteSystem` takes it to work and back.
            shown.entity.components[CommuteComponent.self]?.isAtWork = resident.isAtWork
            shown.isAtWork = resident.isAtWork
            agentCharacters[resident.id] = shown
        }
        showOffice()
        leaveRoomsThatAreGone()
        showWriting(for: residents)
        showHangouts()
        showSheep(for: residents)
    }

    /// Tells each agent off work where to go: into a restaurant or a cafe
    /// on the lot, picked at random, or else into the lobby, and in front of
    /// the office if it doesn't fit. Those at work drop their seat, and pick
    /// again once they're done.
    private func showHangouts() {
        let places = placed.values.compactMap { Buildings.hangout(for: $0.item) }.sorted { $0.id < $1.id }
        let offWork = agentCharacters.filter { !$0.value.isAtWork }.sorted { $0.value.slot < $1.value.slot }.map(\.key)
        var generator = SystemRandomNumberGenerator()
        hangouts = HangoutPlan.hangouts(for: offWork, keeping: hangouts, places: places, using: &generator)

        for (id, hangout) in hangouts {
            guard let agent = agentCharacters[id] else { continue }
            let destination: CommuteComponent.OffWork
            switch hangout {
            case .inside(let placeID, let index):
                guard let place = places.first(where: { $0.id == placeID }),
                      let door = HangoutPlan.entrances(of: place.area).map({ Tile(x: $0.x, z: $0.y) }).first(where: { lot.grid.isWalkable($0) }) else {
                    destination = .standing(Self.lawn[agent.slot % Self.lawn.count])
                    break
                }
                let seat = HangoutPlan.seats(in: place)[index]
                destination = .inside(door: door, seat: lot.position(of: seat.spot, height: seat.floor), facing: seat.facing)
            case .lobby(let index):
                let tile = HangoutPlan.lobby[index]
                destination = .standing(Tile(x: tile.x, z: tile.y))
            case .front(let index):
                let tile = HangoutPlan.frontTile(index)
                destination = .standing(Tile(x: tile.x, z: tile.y))
            }
            agent.entity.components[CommuteComponent.self]?.offWork = destination
        }
    }

    /// Builds the office again if the characters with rooms in it, or their
    /// shirts, have changed.
    private func showOffice() {
        let shirts = Dictionary(agentCharacters.values.map { ($0.slot, $0.shirt) }, uniquingKeysWith: { first, _ in first })
        guard shirts != officeShirts else { return }
        officeShirts = shirts
        office.removeFromParent()
        office = OfficeBuilding.make(rooms: shirts, on: lot)
        root.addChild(office)
        written = [:] // the new office's boards are clean
    }

    /// Writes up on each character's whiteboard the last thing it said, and
    /// on its screen how it is getting on while it works, where they have
    /// changed.
    private func showWriting(for residents: [Resident]) {
        for resident in residents {
            guard let slot = agentCharacters[resident.id]?.slot else { continue }
            let writing = Writing(board: resident.lastSaid, screen: resident.screen)
            let was = written[slot]
            guard writing != was else { continue }
            if writing.board != was?.board, let board = office.findEntity(named: Whiteboard.boardName(slot: slot)) {
                Whiteboard.write(writing.board, on: board)
            }
            if writing.screen != was?.screen, let screen = office.findEntity(named: Whiteboard.screenName(slot: slot)) {
                Whiteboard.write(writing.screen?.joined(separator: "\n"), on: screen)
            }
            written[slot] = writing
        }
    }

    /// Puts a sheep in its agent's room for each helper that has just been
    /// sent off, and pops each sheep whose helper has reported back.
    /// `SheepSystem` takes it from there.
    private func showSheep(for residents: [Resident]) {
        sheep = sheep.filter { $0.value.parent != nil } // the ones that flew off

        var out: Set<String> = []
        for resident in residents {
            guard let agent = agentCharacters[resident.id] else { continue }
            for id in resident.subagents {
                out.insert(id)
                if sheep[id] == nil {
                    sheep[id] = addSheep(beside: agent)
                }
            }
        }
        // Includes the helpers of an agent that has left the lot.
        for (id, entity) in sheep where !out.contains(id) {
            entity.components[SheepComponent.self]?.hasReportedBack = true
        }
    }

    /// A sheep popping up in `agent`'s room, on the nearest spot round its
    /// desk that none of the agent's other sheep stands on.
    private func addSheep(beside agent: AgentCharacter) -> Entity {
        let taken = Set(sheep.values.compactMap { $0.components[SheepComponent.self] }.filter { $0.agent === agent.entity }.map(\.place))
        let place = (0...taken.count).first { !taken.contains($0) } ?? 0
        let room = OfficePlan.room(forSlot: agent.slot)

        let entity = Self.makeSheep(scarf: agent.shirt)
        let spot = OfficePlan.sheepSpot(in: room, place: place)
        entity.position = lot.position(of: spot, height: room.floor)
        entity.scale = SIMD3(repeating: 0.01) // it pops up from nothing
        entity.components.set(SheepComponent(agent: agent.entity, spot: entity.position, place: place, room: room, start: spot, tileSize: lot.tileSize, scarf: agent.shirt))
        root.addChild(entity)
        return entity
    }

    /// Each character's shirt colour, by session, so the panel can show
    /// them in the same colours as the lot.
    var shirts: [String: PlatformColor] {
        agentCharacters.mapValues(\.shirt)
    }

    /// The sessions whose characters stand close enough to yours to be
    /// heard.
    func residentsInEarshot() -> Set<String> {
        let you = character.position
        return Set(agentCharacters.compactMap { id, agent in
            let position = agent.entity.position
            return Earshot.contains(listener: (x: you.x, z: you.z), speaker: (x: position.x, z: position.z)) ? id : nil
        })
    }

    /// The session whose character `entity` is, or is part of.
    func residentID(of entity: Entity) -> String? {
        var current: Entity? = entity
        while let candidate = current {
            if let id = agentCharacters.first(where: { $0.value.entity === candidate })?.key {
                return id
            }
            current = candidate.parent
        }
        return nil
    }

    private func addCharacter(for resident: Resident) -> AgentCharacter {
        let taken = Set(agentCharacters.values.map(\.slot))
        let slot = (0...taken.count).first { !taken.contains($0) } ?? 0
        let home = Self.lawn[slot % Self.lawn.count]

        let shirt = PlatformColor.shirt(hex: resident.color, slot: slot)
        let entity = Self.makeCharacter(shirt: shirt)
        entity.name = resident.id
        entity.position = lot.position(of: home)
        entity.components.set(WalkComponent())
        let room = OfficePlan.room(forSlot: slot)
        let lift = OfficePlan.lift(forSlot: slot)
        entity.components.set(CommuteComponent(
            offWork: .standing(home), // until `showHangouts()` says where
            slot: slot,
            lift: Tile(x: lift.x, z: lift.y),
            desk: lot.position(of: room.desk, height: room.floor)
        ))
        // Both are needed for a tap to land on the character itself.
        let shape = ShapeResource.generateBox(width: 0.5, height: 1.1, depth: 0.5).offsetBy(translation: [0, 0.55, 0])
        entity.components.set(CollisionComponent(shapes: [shape]))
        entity.components.set(InputTargetComponent())
        Self.setLabel(resident.name, on: entity)

        // Shown under the character you are talking to.
        let ring = ModelEntity(
            mesh: .generatePlane(width: 0.7, depth: 0.7, cornerRadius: 0.35),
            materials: [UnlitMaterial(color: .white)]
        )
        ring.name = "Selection"
        ring.position = [0, 0.015, 0]
        ring.isEnabled = false
        entity.addChild(ring)

        root.addChild(entity)
        return AgentCharacter(entity: entity, slot: slot, shirt: shirt, name: resident.name)
    }

    /// A "!" over the character's head while it waits for your answer.
    private static func setWaitingMarker(_ isShown: Bool, on character: Entity) {
        character.findEntity(named: "Waiting")?.removeFromParent()
        guard isShown else { return }

        let mesh = MeshResource.generateText(
            "!",
            extrusionDepth: 0.01,
            font: .boldSystemFont(ofSize: 0.3),
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
        let text = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: PlatformColor(red: 1, green: 0.6, blue: 0.1, alpha: 1))])
        text.position = [-mesh.bounds.center.x, 0, 0]

        let marker = Entity()
        marker.name = "Waiting"
        marker.position = [0, 1.3, 0]
        marker.components.set(BillboardComponent())
        marker.addChild(text)
        character.addChild(marker)
    }

    /// A phone ringing over the character's head while it calls you.
    private static func setCallingMarker(_ isShown: Bool, on character: Entity) {
        character.findEntity(named: "Calling")?.removeFromParent()
        guard isShown else { return }

        let marker = Entity()
        marker.name = "Calling"
        marker.position = [0, 1.3, 0]
        marker.components.set(BillboardComponent())
        marker.addChild(Phone.makeRingingHandset())
        character.addChild(marker)
    }

    /// How big the names over the characters and the buildings are, as a
    /// share of their usual size: the text size you picked on a Mac
    /// (`TextScale`). The a*life sign on top of the office keeps its size,
    /// as part of the building.
    private(set) static var labelScale: Float = 1

    /// Makes the names over the characters and the buildings `scale` times
    /// their usual size, those there now and those to come.
    func setTextScale(_ scale: Double) {
        Self.labelScale = Float(TextScale.clamped(scale))
        Self.scaleLabels(in: root)
    }

    /// Gives every name under `entity` the size in `labelScale`.
    private static func scaleLabels(in entity: Entity) {
        for child in entity.children {
            if child.name == "Label" {
                child.scale = SIMD3(repeating: labelScale)
            } else {
                scaleLabels(in: child)
            }
        }
    }

    /// A name floating above the character's head, always facing the camera.
    private static func setLabel(_ name: String, on character: Entity) {
        character.findEntity(named: "Label")?.removeFromParent()

        let mesh = MeshResource.generateText(
            String(name.prefix(20)),
            extrusionDepth: 0.004,
            font: .systemFont(ofSize: 0.13),
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
        let text = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .white)])
        text.position = [-mesh.bounds.center.x, 0, 0] // text meshes start at their left edge

        let label = Entity()
        label.name = "Label"
        label.position = [0, 1.1, 0]
        label.scale = SIMD3(repeating: labelScale)
        label.components.set(BillboardComponent())
        label.addChild(text)
        character.addChild(label)
    }

    /// A long, thin neon tube lying on its side over your character's head,
    /// above its label, glowing the cold, harsh bluish white of a fluorescent
    /// tube in a bright halo, with a light in it that lights the lot round you
    /// as you walk. `DaySystem` switches it on from 7pm until 6am on the lot's
    /// clock; it starts off, so it doesn't flash on by day. Now and then it
    /// stutters, as an old tube does (see `BulbFlickerSystem`).
    private static func makeNightBulb() -> Entity {
        let neon = NightBulbComponent.neon
        var glassMaterial = UnlitMaterial(applyPostProcessToneMap: false)
        glassMaterial.color = .init(tint: PlatformColor(neon))
        let capMaterial = SimpleMaterial(color: PlatformColor(white: 0.75, alpha: 1), roughness: 0.3, isMetallic: true)

        // Lying along x: a thin round tube with rounded ends, and a metal cap
        // at each end.
        let lying = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        let halfLength: Float = 0.32
        let radius: Float = 0.024
        let tube = ModelEntity(mesh: .generateCylinder(height: halfLength * 2, radius: radius), materials: [glassMaterial])
        tube.orientation = lying

        let lit = Entity()
        lit.name = NightBulbComponent.glassName
        lit.addChild(tube)
        for side: Float in [-1, 1] {
            let end = ModelEntity(mesh: .generateSphere(radius: radius), materials: [glassMaterial])
            end.position = [side * halfLength, 0, 0]
            lit.addChild(end)
            let cap = ModelEntity(mesh: .generateCylinder(height: 0.03, radius: radius * 1.25), materials: [capMaterial])
            cap.orientation = lying
            cap.position = [side * (halfLength + 0.01), 0, 0]
            lit.addChild(cap)
        }

        // Soft halos round the tube, a bright one close in and a fainter one
        // further out, each a little longer than the one inside it.
        let glow = Entity()
        glow.name = NightBulbComponent.glowName
        for halo in NightBulbComponent.halos {
            var haloMaterial = UnlitMaterial(applyPostProcessToneMap: false)
            haloMaterial.color = .init(tint: PlatformColor(neon))
            haloMaterial.blending = .transparent(opacity: .init(floatLiteral: halo.opacity))
            let mesh = MeshResource.generateCylinder(height: (halfLength + halo.radius / 2) * 2, radius: halo.radius)
            let layer = ModelEntity(mesh: mesh, materials: [haloMaterial])
            layer.orientation = lying
            glow.addChild(layer)
        }

        let light = PointLight()
        light.name = NightBulbComponent.lightName
        light.light.color = PlatformColor(SIMD3<Float>(0.8, 0.9, 1))
        light.light.intensity = NightBulbComponent.intensity
        light.light.attenuationRadius = 6

        let bulb = Entity()
        bulb.name = "Bulb"
        bulb.position = [0, 1.45, 0]
        for part: Entity in [lit, glow, light] {
            part.isEnabled = false
            bulb.addChild(part)
        }
        bulb.visit { $0.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        bulb.components.set(NightBulbComponent())
        return bulb
    }

    // MARK: What's built and planted

    /// Makes the lot match what the characters have built and planted, and
    /// the blueprints put down for the Builder. If `popsUp`, as for
    /// something just built rather than there all along, new things pop up
    /// and the camera glides over to look at the newest for a few seconds,
    /// before it comes back to you. Something that has only moved, as when
    /// it was pushed aside for a blueprint, glides over to where it now
    /// stands, and a blueprint whose building has gone up fades away.
    func show(_ things: Lot, popsUp: Bool) {
        let current = Dictionary(things.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, shown) in placed where current[id] != shown.item {
            pushedAside[id] = nil
            if let item = current[id], Self.hasOnlyMoved(shown.item, to: item) {
                // Glides over, then a fresh one, built where it now stands,
                // takes over, with its animals' and horses' ways about it.
                let fresh = makeEntity(for: item)
                fresh.isEnabled = false
                root.addChild(fresh)
                placed[id] = (item, fresh)
                glide(shown.entity, to: item.area, duration: 0.4)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    shown.entity.removeFromParent()
                    fresh.isEnabled = true
                }
                continue
            }
            shown.entity.removeFromParent()
            placed[id] = nil
        }

        var newest: Entity?
        for item in things.items where placed[item.id] == nil && item.category != .unknown {
            let entity = makeEntity(for: item)
            root.addChild(entity)
            placed[item.id] = (item, entity)
            if popsUp {
                let shown = entity.transform
                entity.scale = SIMD3(repeating: 0.01) // it pops up from nothing
                entity.move(to: shown, relativeTo: root, duration: 0.6, timingFunction: .easeOut)
                newest = entity
            }
        }

        // Nobody walks through what is built or planted, except grass and
        // the animals' patches, which the animals trot in and out of, and a
        // cafe's aisle, which you walk into through its door.
        var grid = scenery
        var doorways: [LotComponent.Doorway] = []
        for (item, _) in placed.values where !(item.category == .plant && (item.animal != nil || Plants.isWalkable(item.kind))) {
            let aisle = item.building == .cafe ? Set(HangoutPlan.cafeAisle(of: item.area).map { Tile(x: $0.x, z: $0.y) }) : []
            for tile in item.area.tiles where !aisle.contains(Tile(x: tile.x, z: tile.y)) {
                grid.block(Tile(x: tile.x, z: tile.y))
            }
            if !aisle.isEmpty {
                doorways.append(wallIn(cafe: item.area, aisle: aisle, on: &grid))
            }
        }
        lot.grid = grid
        lot.doorways = doorways
        root.components.set(lot)
        showHangouts() // a restaurant or a cafe may have come or gone
        showBlueprints(things.blueprints)

        if let newest {
            camera.focus(on: newest.position)
        }
    }

    /// Walls in the cafe on `area` on `grid`, all but the front of its
    /// `aisle`, where its door is, and returns its door.
    private func wallIn(cafe area: LotArea, aisle: Set<Tile>, on grid: inout TileGrid) -> LotComponent.Doorway {
        let front = area.ys.upperBound - 1
        let doors = Set(aisle.filter { $0.z == front }.map { TileGrid.Wall($0, Tile(x: $0.x, z: front + 1)) })
        let inside = Set(area.tiles.map { Tile(x: $0.x, z: $0.y) })
        grid.wallIn(inside, doors: doors)
        let door = HangoutPlan.cafeDoor(of: area)
        return LotComponent.Doorway(inside: inside, position: lot.position(of: door, height: 0), outward: [0, 0, 1])
    }

    /// Whether `item` is `was` moved somewhere else, and nothing more.
    private static func hasOnlyMoved(_ was: LotItem, to item: LotItem) -> Bool {
        guard was.x != item.x || was.y != item.y else { return false }
        let movedBack = LotItem(
            id: item.id, category: item.category, kind: item.kind, name: item.name,
            area: LotArea(x: was.x, y: was.y, width: item.width, depth: item.depth), color: item.color
        )
        return movedBack == was
    }

    /// Glides `entity`, a building or a bed, over to stand on `area`.
    private func glide(_ entity: Entity, to area: LotArea, duration: TimeInterval) {
        let goal = Transform(scale: .one, rotation: entity.orientation, translation: centre(of: area))
        entity.move(to: goal, relativeTo: entity.parent, duration: duration, timingFunction: .easeInOut)
    }

    /// The middle of `area`, on the floor.
    func centre(of area: LotArea) -> SIMD3<Float> {
        let first = lot.position(of: Tile(x: area.x, z: area.y))
        let last = lot.position(of: Tile(x: area.xs.upperBound - 1, z: area.ys.upperBound - 1))
        return (first + last) / 2
    }

    // MARK: Blueprints

    /// The blueprints on the lot, each a hologram in the Builder's orange
    /// over its outline, by id.
    private var blueprints: [String: (blueprint: Blueprint, entity: Entity)] = [:]
    /// The Builder's shirt, which its blueprints are drawn in.
    private static let blueprintTint = PlatformColor(hex: "#F2A633") ?? PlatformColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1)

    /// Shows a hologram for each blueprint, and takes away the ones that
    /// were torn up. One whose building has gone up in its place fades away
    /// as the building pops up.
    private func showBlueprints(_ current: [Blueprint]) {
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, shown) in blueprints where byID[id] != shown.blueprint {
            if placed[shown.blueprint.file]?.item.area == shown.blueprint.area {
                Hologram.fadeOut(shown.entity)
            } else {
                shown.entity.removeFromParent()
            }
            blueprints[id] = nil
        }
        for blueprint in current where blueprints[blueprint.id] == nil {
            let area = blueprint.area
            let width = Float(area.width) * lot.tileSize
            let depth = Float(area.depth) * lot.tileSize
            let item = LotItem(id: "blueprint/\(blueprint.id)", category: .building, kind: blueprint.kind, name: "Planned: \(blueprint.name)", area: area)
            let entity = Hologram.make(item, width: width, depth: depth, tint: Self.blueprintTint, outline: Self.blueprintTint, calm: true)
            entity.name = "Blueprint"
            entity.position = centre(of: area)
            // Both are needed for a tap to find it, to tear it up.
            let shape = ShapeResource.generateBox(width: width, height: 2, depth: depth).offsetBy(translation: [0, 1, 0])
            entity.components.set(CollisionComponent(shapes: [shape]))
            entity.components.set(InputTargetComponent())
            root.addChild(entity)
            blueprints[blueprint.id] = (blueprint, entity)
        }
    }

    /// The blueprint `entity` is, or is part of.
    func blueprint(of entity: Entity) -> Blueprint? {
        var current: Entity? = entity
        while let candidate = current {
            if let shown = blueprints.values.first(where: { $0.entity === candidate }) {
                return shown.blueprint
            }
            current = candidate.parent
        }
        return nil
    }

    // MARK: Placing a building

    /// What the hologram being placed looks like, to build it again only
    /// when that changes.
    private struct PlacementLook: Equatable {
        var building: LotItem.Building
        var name: String
        var width: Int
        var depth: Int
    }

    /// The hologram being placed, over its outline.
    private var placingHolder: Entity?
    private var placingLook: PlacementLook?
    /// Whether its outline says it can go where it is.
    private var placingFits: Bool?
    /// Where each thing pushed aside while placing is shown, by id; the
    /// rest stand where they are.
    private var pushedAside: [String: LotArea] = [:]
    /// A faint outline where each thing pushed aside goes.
    private let asideOutlines = Entity()

    /// Shows the building being placed, if any, as a hologram over an
    /// outline of its tiles, green where it can go and red where it can't,
    /// and glides what is in its way aside, and what no longer is back
    /// home. Only the entities move: the floor plan and what is on the lot
    /// stay as they are until the server says otherwise.
    func showPlacement(_ placement: Placement?) {
        if asideOutlines.parent == nil { root.addChild(asideOutlines) }
        guard let placement else {
            placingHolder?.removeFromParent()
            placingHolder = nil
            placingLook = nil
            placingFits = nil
            preview([:])
            return
        }

        let area = placement.area
        let width = Float(area.width) * lot.tileSize
        let depth = Float(area.depth) * lot.tileSize
        let fits = placement.arrangement != nil
        let look = PlacementLook(building: placement.building, name: placement.shownName, width: area.width, depth: area.depth)
        let goal = centre(of: area)
        if look != placingLook || placingHolder == nil {
            placingHolder?.removeFromParent()
            let item = LotItem(id: "placing", category: .building, kind: placement.building.rawValue, name: placement.shownName, area: area)
            let holder = Hologram.make(item, width: width, depth: depth, tint: Hologram.placing, outline: fits ? Hologram.fits : Hologram.doesntFit, calm: false)
            holder.name = "Placing"
            holder.position = goal
            root.addChild(holder)
            placingHolder = holder
            placingLook = look
            placingFits = fits
        } else if let holder = placingHolder {
            if fits != placingFits {
                Hologram.setOutline(fits ? Hologram.fits : Hologram.doesntFit, on: holder, width: width, depth: depth)
                placingFits = fits
            }
            // From tile to tile, gliding the last bit.
            let transform = Transform(scale: .one, rotation: holder.orientation, translation: goal)
            holder.move(to: transform, relativeTo: holder.parent, duration: 0.12, timingFunction: .easeOut)
        }
        preview(placement.arrangement?.moves ?? [:])
    }

    /// Glides each thing in `moves` over to where it would be pushed, with a
    /// faint outline there, and everything else back to where it stands.
    private func preview(_ moves: [String: LotArea]) {
        for (id, shown) in placed {
            let goal = moves[id] ?? shown.item.area
            let was = pushedAside[id] ?? shown.item.area
            guard goal != was else { continue }
            glide(shown.entity, to: goal, duration: 0.25)
        }
        pushedAside = moves.filter { placed[$0.key] != nil }

        for outline in Array(asideOutlines.children) {
            outline.removeFromParent()
        }
        for area in pushedAside.values {
            let outline = Hologram.makeOutline(width: Float(area.width) * lot.tileSize, depth: Float(area.depth) * lot.tileSize, color: Hologram.aside, faint: true)
            outline.position = centre(of: area)
            asideOutlines.addChild(outline)
        }
    }

    /// A first spot for a building `width` by `depth` tiles: the nearest to
    /// you where nothing is in the way, or else the nearest it can go at all.
    func startingArea(width: Int, depth: Int, on things: Lot) -> LotArea {
        let you = lot.tile(at: character.position)
        /// The spots round you, nearest first, until `pick` takes one.
        func nearest(within reach: Int, _ pick: (LotArea) -> Bool) -> LotArea? {
            for ring in 0...reach {
                for dy in -ring...ring {
                    let dxs = abs(dy) == ring ? Array(-ring...ring) : [-ring, ring]
                    for dx in dxs {
                        let area = LotArea(x: you.x - width / 2 + dx, y: you.z - depth / 2 + dy, width: width, depth: depth)
                        if pick(area) { return area }
                    }
                }
            }
            return nil
        }
        // Where nothing is in the way, which is quick to tell; or else,
        // not too far off, where what is in the way can be pushed aside.
        let free = nearest(within: max(LotPlan.width, LotPlan.depth)) { area in
            !things.items.contains { $0.area.overlaps(area) } && MakeRoom.arrangement(for: area, on: things) != nil
        }
        return free
            ?? nearest(within: 8) { MakeRoom.arrangement(for: $0, on: things) != nil }
            ?? LotArea(x: 0, y: 0, width: width, depth: depth)
    }

    /// The tile of the lot under `point` in the view, a `size` points big,
    /// that shows the lot, or `nil` if it is off the lot or in the sky.
    func tile(at point: CGPoint, in size: CGSize) -> Tile? {
        guard let ray = camera.ray(through: point, in: size, relativeTo: root), ray.direction.y < -0.0001 else { return nil }
        let distance = -ray.origin.y / ray.direction.y
        guard distance > 0 else { return nil }
        let tile = lot.tile(at: ray.origin + ray.direction * distance)
        guard (0..<lot.grid.width).contains(tile.x), (0..<lot.grid.depth).contains(tile.z) else { return nil }
        return tile
    }

    /// The tile of the lot `entity` is, if it is one.
    func tile(of entity: Entity) -> Tile? {
        entity.components[TileComponent.self]?.tile
    }

    /// A building, a bed of plants or the Conservationist's animals, standing where it is on the lot.
    private func makeEntity(for item: LotItem) -> Entity {
        let area = item.area
        let centre = self.centre(of: area)

        let entity: Entity
        switch item.category {
        case .plant:
            let tiles = area.tiles.map { (x: $0.x, y: $0.y, position: lot.position(of: Tile(x: $0.x, z: $0.y)) - centre) }
            if let animal = item.animal {
                entity = Animals.make(item, as: animal, tiles: tiles)
            } else {
                entity = Plants.make(item, tiles: tiles, tileSize: lot.tileSize)
            }
        case .building, .unknown:
            entity = Buildings.make(item, width: Float(area.width) * lot.tileSize, depth: Float(area.depth) * lot.tileSize)
        }
        entity.position = centre
        return entity
    }

    // MARK: Building the lot

    /// The grass, in two meshes, one for the light tiles and one for the
    /// dark, on a slab of earth. Each tile is still an entity of its own, for
    /// a tap to land on, with nothing to draw.
    private func placeFloor() {
        let tileSize = lot.tileSize
        let half = tileSize / 2
        let shape = ShapeResource.generateBox(width: tileSize, height: 0.1, depth: tileSize)

        var light = (positions: [SIMD3<Float>](), indices: [UInt32]())
        var dark = light
        for tile in lot.grid.allTiles {
            let centre = lot.position(of: tile) // top face at y = 0
            let isLight = (tile.x + tile.z).isMultiple(of: 2)
            var squares = isLight ? light : dark
            let first = UInt32(squares.positions.count)
            squares.positions += [centre + [-half, 0, -half], centre + [-half, 0, half], centre + [half, 0, half], centre + [half, 0, -half]]
            squares.indices += [first, first + 1, first + 2, first, first + 2, first + 3] // facing up
            if isLight { light = squares } else { dark = squares }

            let target = Entity()
            target.position = centre - [0, 0.05, 0]
            target.components.set(TileComponent(tile: tile))
            // Both are needed for an entity to receive targeted gestures.
            target.components.set(CollisionComponent(shapes: [shape]))
            target.components.set(InputTargetComponent())
            root.addChild(target)
        }

        for (squares, color) in [
            (light, PlatformColor(red: 0.55, green: 0.78, blue: 0.38, alpha: 1)),
            (dark, PlatformColor(red: 0.48, green: 0.71, blue: 0.33, alpha: 1)),
        ] {
            var descriptor = MeshDescriptor(name: "Grass")
            descriptor.positions = MeshBuffers.Positions(squares.positions)
            descriptor.normals = MeshBuffers.Normals(Array(repeating: [0, 1, 0], count: squares.positions.count))
            descriptor.primitives = .triangles(squares.indices)
            guard let mesh = try? MeshResource.generate(from: [descriptor]) else { continue }
            root.addChild(ModelEntity(mesh: mesh, materials: [SimpleMaterial(color: color, roughness: 0.9, isMetallic: false)]))
        }

        let width = Float(lot.grid.width) * tileSize
        let depth = Float(lot.grid.depth) * tileSize
        let earth = ModelEntity(
            mesh: .generateBox(width: width, height: 0.3, depth: depth),
            materials: [SimpleMaterial(color: PlatformColor(red: 0.45, green: 0.34, blue: 0.24, alpha: 1), roughness: 1, isMetallic: false)]
        )
        earth.position = [0, -0.153, 0] // just under the grass
        root.addChild(earth)
    }

    /// Blocks the tiles along the office's walls on the floor plan, all but
    /// its two-tile doorway, so paths visibly route around them and in at
    /// the door to the lobby. The office itself is drawn by `showOffice()`,
    /// once the lot is built, with the floors of its rooms upstairs, which
    /// aren't on the floor plan, taking taps of their own.
    private func placeOffice() {
        let office = LotPlan.office
        let doorway = Set(LotPlan.doorway.map { Tile(x: $0.x, z: $0.y) })

        for spot in office.tiles where spot.x == office.xs.first || spot.x == office.xs.last || spot.y == office.ys.first || spot.y == office.ys.last {
            let tile = Tile(x: spot.x, z: spot.y)
            guard !doorway.contains(tile) else { continue }
            lot.grid.block(tile)
        }
    }

    private func placeBushes() {
        let mesh = MeshResource.generateSphere(radius: 0.4)
        let material = SimpleMaterial(color: PlatformColor(red: 0.2, green: 0.5, blue: 0.25, alpha: 1), roughness: 1.0, isMetallic: false)

        for tile in LotPlan.bushes.map({ Tile(x: $0.x, z: $0.y) }) {
            lot.grid.block(tile)
            let bush = ModelEntity(mesh: mesh, materials: [material])
            bush.position = lot.position(of: tile) + [0, 0.35, 0]
            root.addChild(bush)
        }
    }

    /// How high the middle of a character's head is over its feet, where
    /// the camera follows yours.
    private static let headHeight: Float = 0.85

    /// A character, with its head and nose named "Head" and "Nose", which
    /// the camera fades away as it comes into your own head.
    private static func makeCharacter(shirt: PlatformColor) -> Entity {
        let skin = SimpleMaterial(color: PlatformColor(red: 0.96, green: 0.8, blue: 0.67, alpha: 1), roughness: 0.6, isMetallic: false)
        let shirt = SimpleMaterial(color: shirt, roughness: 0.6, isMetallic: false)

        let body = ModelEntity(mesh: .generateBox(width: 0.32, height: 0.6, depth: 0.22, cornerRadius: 0.08), materials: [shirt])
        body.position = [0, 0.4, 0]

        let head = ModelEntity(mesh: .generateSphere(radius: 0.15), materials: [skin])
        head.name = "Head"
        head.position = [0, headHeight, 0]

        // A nose on +z, so you can see which way the character is facing.
        let nose = ModelEntity(mesh: .generateSphere(radius: 0.035), materials: [skin])
        nose.name = "Nose"
        nose.position = [0, headHeight, 0.15]

        let character = Entity()
        character.name = "Character"
        character.addChild(body)
        character.addChild(head)
        character.addChild(nose)
        return character
    }

    /// A helper's sheep: about half as tall as a character and built the same
    /// way, facing +z like one, with a scarf in its agent's shirt colour.
    private static func makeSheep(scarf: PlatformColor) -> Entity {
        let wool = SimpleMaterial(color: PlatformColor(red: 0.97, green: 0.96, blue: 0.92, alpha: 1), roughness: 0.9, isMetallic: false)
        let face = SimpleMaterial(color: PlatformColor(red: 0.3, green: 0.27, blue: 0.27, alpha: 1), roughness: 0.6, isMetallic: false)
        let scarf = SimpleMaterial(color: scarf, roughness: 0.6, isMetallic: false)

        let sheep = Entity()
        sheep.name = "Sheep"

        let leg = MeshResource.generateBox(width: 0.06, height: 0.16, depth: 0.06, cornerRadius: 0.02)
        for x: Float in [-0.08, 0.08] {
            for z: Float in [-0.11, 0.11] {
                let part = ModelEntity(mesh: leg, materials: [face])
                part.position = [x, 0.08, z]
                sheep.addChild(part)
            }
        }

        let body = ModelEntity(mesh: .generateBox(width: 0.3, height: 0.24, depth: 0.4, cornerRadius: 0.1), materials: [wool])
        body.position = [0, 0.27, 0]
        sheep.addChild(body)

        let collar = ModelEntity(mesh: .generateBox(width: 0.22, height: 0.07, depth: 0.1, cornerRadius: 0.03), materials: [scarf])
        collar.position = [0, 0.32, 0.2]
        sheep.addChild(collar)

        let head = ModelEntity(mesh: .generateSphere(radius: 0.09), materials: [face])
        head.position = [0, 0.38, 0.25]
        sheep.addChild(head)

        // One flat bar through the head makes both ears.
        let ears = ModelEntity(mesh: .generateBox(width: 0.28, height: 0.03, depth: 0.05, cornerRadius: 0.015), materials: [face])
        ears.position = [0, 0.41, 0.23]
        sheep.addChild(ears)

        // A tuft of wool on top of the head.
        let tuft = ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [wool])
        tuft.position = [0, 0.46, 0.23]
        sheep.addChild(tuft)

        return sheep
    }

    /// The sunlight, which `DaySystem` moves across the sky with the sun and
    /// fades out once it has set. It shines on top of the soft light from
    /// all round, and is the only light that casts shadows.
    private static func makeSun() -> DirectionalLight {
        let sun = DirectionalLight()
        sun.name = "Sunlight"
        sun.light.intensity = 2800
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 80, depthBias: 2)
        sun.look(at: .zero, from: [6, 10, 4], relativeTo: nil)
        return sun
    }

    /// The moonlight, dim and blue, which `DaySystem` moves across the sky
    /// with the moon and fades in at night, on top of the soft light from
    /// all round. It casts no shadows.
    private static func makeMoon() -> DirectionalLight {
        let moon = DirectionalLight()
        moon.name = "Moonlight"
        moon.light.intensity = 0
        moon.light.color = PlatformColor(SIMD3<Float>(0.62, 0.72, 1))
        moon.look(at: .zero, from: [-6, 10, -4], relativeTo: nil)
        return moon
    }
}

extension PlatformColor {
    /// The shirts for characters the server gives no colour, by slot.
    private static let spareShirts: [PlatformColor] = [
        PlatformColor(red: 0.85, green: 0.35, blue: 0.3, alpha: 1),
        PlatformColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1),
        PlatformColor(red: 0.3, green: 0.7, blue: 0.65, alpha: 1),
        PlatformColor(red: 0.8, green: 0.45, blue: 0.75, alpha: 1),
        PlatformColor(red: 0.5, green: 0.5, blue: 0.55, alpha: 1),
    ]

    /// A character's shirt: the colour the server gives it as `#RRGGBB`, or
    /// else a spare one for the character's slot. The lot and the panel both
    /// pick it here, so a character looks the same in both.
    static func shirt(hex: String?, slot: Int) -> PlatformColor {
        hex.flatMap { PlatformColor(hex: $0) } ?? spareShirts[slot % spareShirts.count]
    }
}
