import ALifeClient
import ALifeSharedUI
import CoreGraphics
import RealityKit

/// A modern hospital, on its own tiles: a flat-roofed block of white
/// concrete and glass round a courtyard under a glass roof with some panes
/// propped open, a Red Cross turning on top, a drive along the front for
/// ambulances that ends under a canopy at the entrance (with an ambulance
/// parked there, its light flashing), and beside the block a small park,
/// with a round wing of glass reaching into it and a pond of koi swimming
/// in circles. The glass glows at night (`NightLightsComponent`). The
/// turning and the blinking are `SpinComponent`'s and `BlinkComponent`'s,
/// done by `TurbineSystem`.
@MainActor
enum Hospital {
    /// A hospital standing on `width` by `depth` metres, its front (with the
    /// door and the drive) towards +z, centred on the origin, on the floor.
    static func add(to building: Entity, item: LotItem, width: Float, depth: Float) {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PlatformColor { PlatformColor(red: r, green: g, blue: b, alpha: 1) }
        let w = max(width - 0.2, 0.6)
        let d = max(depth - 0.2, 0.6)
        let left = -w / 2, right = w / 2, back = -d / 2, front = d / 2
        let h: Float = 1.1 // two storeys
        let storey = h / 2

        // The drive runs along the front, the block takes the left two
        // thirds behind it and the park the rest.
        let lane = min(0.9, max(0.45, d * 0.18))
        let bodyL = left, bodyR = left + w * 0.68, bodyB = back, bodyF = front - lane
        let bodyW = bodyR - bodyL, bodyD = bodyF - bodyB
        let bodyCx = (bodyL + bodyR) / 2, bodyCz = (bodyB + bodyF) / 2
        // The courtyard in the middle of the block, with a wing round it.
        let courtW = bodyW * 0.36, courtD = bodyD * 0.36
        let wingX = (bodyW - courtW) / 2, wingZ = (bodyD - courtD) / 2

        let white = Buildings.material(rgb(0.96, 0.97, 0.98), roughness: 0.5)
        let steel = Buildings.material(rgb(0.36, 0.4, 0.44), roughness: 0.3)
        let stone = Buildings.material(rgb(0.84, 0.83, 0.8), roughness: 0.85)
        let kerb = Buildings.material(rgb(0.68, 0.68, 0.68), roughness: 0.9)
        let asphalt = Buildings.material(rgb(0.22, 0.23, 0.25), roughness: 0.95)
        let sand = Buildings.material(rgb(0.87, 0.77, 0.53), roughness: 1)
        let lawn = Buildings.material(rgb(0.45, 0.72, 0.36), roughness: 0.95)
        let hedge = Buildings.material(rgb(0.24, 0.5, 0.26), roughness: 0.95)
        let wood = Buildings.material(rgb(0.6, 0.42, 0.28), roughness: 0.7)
        let paint = Buildings.material(rgb(0.95, 0.8, 0.15), roughness: 0.6)
        let red = UnlitMaterial(color: rgb(0.9, 0.08, 0.12))

        /// A box `size` across, its middle at `position` in `parent`, or else in the building.
        func box(_ size: SIMD3<Float>, at position: SIMD3<Float>, _ material: some Material, in parent: Entity? = nil) {
            let part = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z), materials: [material])
            part.position = position
            (parent ?? building).addChild(part)
        }
        /// An upright cylinder, its middle at `position`.
        func cylinder(height: Float, radius: Float, at position: SIMD3<Float>, _ material: some Material, in parent: Entity? = nil) {
            let part = ModelEntity(mesh: .generateCylinder(height: height, radius: radius), materials: [material])
            part.position = position
            (parent ?? building).addChild(part)
        }
        /// A ball squashed by `scale`, its middle at `position`.
        func ball(radius: Float, scale: SIMD3<Float> = [1, 1, 1], at position: SIMD3<Float>, _ material: some Material, in parent: Entity? = nil) {
            let part = ModelEntity(mesh: .generateSphere(radius: radius), materials: [material])
            part.scale = scale
            part.position = position
            (parent ?? building).addChild(part)
        }
        /// A pane of glass `width` by `height` standing on `position` in `parent`, dark by day and lit at night.
        func window(width: Float, height: Float, at position: SIMD3<Float>, in parent: Entity) {
            let outline: [SIMD2<Float>] = [[-width / 2, 0], [width / 2, 0], [width / 2, height], [-width / 2, height]]
            let pane = ModelEntity(mesh: Buildings.flatShape(outline), materials: [UnlitMaterial(color: PlatformColor(glassByDay)), UnlitMaterial(color: PlatformColor(glassByDay))])
            pane.position = position
            pane.components.set(NightLightsComponent(off: glassByDay, on: glassAtNight))
            parent.addChild(pane)
        }

        // MARK: The drive

        // A pavement along the block, then the road, which comes in from the
        // left and ends under the canopy; to the right of it paving leads on
        // to the park.
        let pavement: Float = 0.14
        let roadZ = bodyF + pavement
        let roadDepth = lane - pavement - 0.02
        let roadRight = min(0.45, right - 0.2)
        box([w, 0.012, pavement], at: [0, 0.006, bodyF + pavement / 2], stone)
        box([roadRight - left, 0.016, roadDepth], at: [(left + roadRight) / 2, 0.008, roadZ + roadDepth / 2], asphalt)
        if right - roadRight > 0.05 {
            box([right - roadRight, 0.016, roadDepth], at: [(roadRight + right) / 2, 0.008, roadZ + roadDepth / 2], stone)
        }
        // A dashed line down the middle of the road, and the ambulance bay
        // marked out in yellow under the canopy.
        let canopyL: Float = -0.85, canopyR: Float = roadRight
        var dash = left + 0.1
        while dash < canopyL - 0.2 {
            box([0.16, 0.004, 0.02], at: [dash + 0.08, 0.018, roadZ + roadDepth / 2], Buildings.material(PlatformColor(white: 0.95, alpha: 1)))
            dash += 0.32
        }
        for z in [roadZ + 0.03, roadZ + roadDepth - 0.03] {
            box([canopyR - canopyL, 0.004, 0.02], at: [(canopyL + canopyR) / 2, 0.018, z], paint)
        }

        // The canopy over the bay, on two slender columns, with a red edge
        // and a light under it.
        let canopyHeight: Float = 0.6
        let canopyDepth = lane - 0.1
        box([canopyR - canopyL, 0.04, canopyDepth], at: [(canopyL + canopyR) / 2, canopyHeight, bodyF + canopyDepth / 2], white)
        box([canopyR - canopyL, 0.05, 0.02], at: [(canopyL + canopyR) / 2, canopyHeight, bodyF + canopyDepth], Buildings.material(rgb(0.85, 0.12, 0.15), roughness: 0.4))
        for x in [canopyL + 0.05, canopyR - 0.05] {
            building.addChild(Buildings.line(from: [x, 0, bodyF + canopyDepth - 0.03], to: [x, canopyHeight, bodyF + canopyDepth - 0.03], thickness: 0.035, steel))
        }
        let bayLight = PointLight()
        bayLight.light.color = rgb(0.9, 0.95, 1)
        bayLight.light.intensity = 1500
        bayLight.light.attenuationRadius = 2
        bayLight.position = [(canopyL + canopyR) / 2, canopyHeight - 0.05, bodyF + canopyDepth / 2]
        building.addChild(bayLight)

        // An ambulance parked in the bay, nose to the right.
        let ambulance = makeAmbulance()
        ambulance.position = [-0.55, 0.016, roadZ + roadDepth / 2]
        building.addChild(ambulance)

        // MARK: The block

        // Four wings round the courtyard, of white concrete, under thin flat
        // roofs that reach out a little.
        let wings: [(size: SIMD3<Float>, at: SIMD3<Float>)] = [
            ([bodyW, h, wingZ], [bodyCx, h / 2, bodyF - wingZ / 2]),
            ([bodyW, h, wingZ], [bodyCx, h / 2, bodyB + wingZ / 2]),
            ([wingX, h, bodyD - 2 * wingZ], [bodyL + wingX / 2, h / 2, bodyCz]),
            ([wingX, h, bodyD - 2 * wingZ], [bodyR - wingX / 2, h / 2, bodyCz]),
        ]
        for wing in wings {
            box(wing.size, at: wing.at, white)
            box([wing.size.x + 0.08, 0.04, wing.size.z + 0.08], at: [wing.at.x, h + 0.02, wing.at.z], white)
        }
        // Slim columns at the corners.
        for x in [bodyL, bodyR] {
            for z in [bodyB, bodyF] {
                box([0.07, h, 0.07], at: [x, h / 2, z], steel)
            }
        }

        // The round wing, in the park: glass round a ring of mullions
        // between thin slabs, under a flat roof with a skylight.
        let parkL = bodyR, parkR = right, parkB = back, parkF = bodyF
        let parkW = parkR - parkL, parkD = parkF - parkB
        let roundRadius = max(0.3, min(0.62, parkW * 0.32))
        let roundHeight = h * 0.9
        let roundX = bodyR - 0.1
        let roundZ = bodyCz + bodyD * 0.2
        let roundWing = Entity()
        roundWing.position = [roundX, 0, roundZ]
        building.addChild(roundWing)
        cylinder(height: roundHeight, radius: roundRadius, at: [0, roundHeight / 2, 0], curtain, in: roundWing)
        cylinder(height: 0.06, radius: roundRadius + 0.025, at: [0, 0.03, 0], white, in: roundWing)
        cylinder(height: 0.035, radius: roundRadius + 0.025, at: [0, roundHeight / 2, 0], white, in: roundWing)
        cylinder(height: 0.04, radius: roundRadius + 0.1, at: [0, roundHeight + 0.02, 0], white, in: roundWing)
        for index in 0..<12 {
            let angle = Float(index) / 12 * 2 * .pi
            box([0.02, roundHeight, 0.02], at: [(roundRadius + 0.005) * sin(angle), roundHeight / 2, (roundRadius + 0.005) * cos(angle)], white, in: roundWing)
        }
        ball(radius: roundRadius * 0.6, scale: [1, 0.25, 1], at: [0, roundHeight + 0.045, 0], Buildings.glassMaterial, in: roundWing)

        // The windows: a ribbon of lit glass on each floor of every side,
        // between white mullions, with the entrance in the front and the
        // round wing's place left free on the right.
        let sides: [(angle: Float, at: SIMD3<Float>, span: Float, isFront: Bool)] = [
            (0, [bodyCx, 0, bodyF], bodyW, true),
            (.pi / 2, [bodyR, 0, bodyCz], bodyD, false),
            (.pi, [bodyCx, 0, bodyB], bodyW, false),
            (-.pi / 2, [bodyL, 0, bodyCz], bodyD, false),
        ]
        let doorX = -bodyCx // where the door is on the front, with the middle of the front at 0
        for side in sides {
            let face = Entity()
            face.orientation = simd_quatf(angle: side.angle, axis: [0, 1, 0])
            face.position = side.at
            building.addChild(face)
            box([side.span + 0.04, 0.03, 0.03], at: [0, storey, 0.005], white, in: face)

            var gaps: [(centre: Float, half: Float)] = []
            var groundGaps = gaps
            if side.isFront {
                groundGaps.append((doorX, 0.24))
            } else if side.angle == .pi / 2 {
                // On the right, local x runs towards -z.
                gaps.append((bodyCz - roundZ, roundRadius + 0.04))
                groundGaps = gaps
            }
            let floors: [(bottom: Float, top: Float, gaps: [(centre: Float, half: Float)])] = [
                (0.07, storey - 0.05, groundGaps),
                (storey + 0.05, h - 0.06, gaps),
            ]
            for floor in floors {
                for (from, to) in segments(span: side.span, margin: 0.1, gaps: floor.gaps) {
                    window(width: to - from, height: floor.top - floor.bottom, at: [(from + to) / 2, floor.bottom, 0.008], in: face)
                    let count = max(1, Int((to - from) / 0.45))
                    for index in 0...count {
                        let x = from + (to - from) * Float(index) / Float(count)
                        box([0.02, floor.top - floor.bottom + 0.02, 0.025], at: [x, (floor.bottom + floor.top) / 2, 0.012], white, in: face)
                    }
                }
            }
            guard side.isFront else { continue }

            // The entrance: glass doors in a white frame under the canopy.
            for x in [doorX - 0.2, doorX + 0.2] {
                box([0.04, 0.5, 0.05], at: [x, 0.25, 0.012], white, in: face)
            }
            box([0.44, 0.04, 0.05], at: [doorX, 0.5, 0.012], white, in: face)
            window(width: 0.36, height: 0.42, at: [doorX, 0.04, 0.012], in: face)
            box([0.012, 0.42, 0.02], at: [doorX, 0.25, 0.016], steel, in: face)
        }

        // MARK: The courtyard

        // Glass on its inner walls, a stone floor with a tree in a round
        // planter and a bench either side, and over it all a glass roof
        // of panes in a steel frame, some of them propped open.
        let innerHeight = h - 0.12
        let inner: [(size: SIMD3<Float>, at: SIMD3<Float>)] = [
            ([courtW, innerHeight, 0.012], [bodyCx, h / 2, bodyCz + courtD / 2 - 0.007]),
            ([courtW, innerHeight, 0.012], [bodyCx, h / 2, bodyCz - courtD / 2 + 0.007]),
            ([0.012, innerHeight, courtD], [bodyCx - courtW / 2 + 0.007, h / 2, bodyCz]),
            ([0.012, innerHeight, courtD], [bodyCx + courtW / 2 - 0.007, h / 2, bodyCz]),
        ]
        for wall in inner {
            box(wall.size, at: wall.at, curtain)
        }
        box([courtW, 0.02, courtD], at: [bodyCx, 0.01, bodyCz], stone)
        cylinder(height: 0.06, radius: 0.17, at: [bodyCx, 0.05, bodyCz], kerb)
        cylinder(height: 0.02, radius: 0.15, at: [bodyCx, 0.08, bodyCz], Buildings.material(rgb(0.35, 0.24, 0.16), roughness: 1))
        cylinder(height: 0.26, radius: 0.015, at: [bodyCx, 0.2, bodyCz], wood)
        ball(radius: 0.14, scale: [1, 0.85, 1], at: [bodyCx, 0.4, bodyCz], hedge)
        for side: Float in [-1, 1] {
            let x = bodyCx + side * (courtW / 2 - 0.2)
            box([0.06, 0.03, 0.22], at: [x, 0.07, bodyCz], wood)
            box([0.015, 0.05, 0.22], at: [x + side * 0.03, 0.045, bodyCz], steel)
            box([0.012, 0.07, 0.22], at: [x + side * 0.03, 0.1, bodyCz], wood)
        }

        let roofY = h + 0.03
        let cols = max(2, Int(courtW / 0.45)), rows = max(2, Int(courtD / 0.45))
        let paneW = courtW / Float(cols), paneD = courtD / Float(rows)
        for index in 0...rows {
            box([courtW + 0.04, 0.02, 0.02], at: [bodyCx, roofY, bodyCz - courtD / 2 + paneD * Float(index)], steel)
        }
        for index in 0...cols {
            box([0.02, 0.02, courtD + 0.04], at: [bodyCx - courtW / 2 + paneW * Float(index), roofY, bodyCz], steel)
        }
        for col in 0..<cols {
            for row in 0..<rows {
                let x = bodyCx - courtW / 2 + paneW * (Float(col) + 0.5)
                let z = bodyCz - courtD / 2 + paneD * (Float(row) + 0.5)
                let glass = ModelEntity(mesh: .generateBox(width: paneW - 0.03, height: 0.012, depth: paneD - 0.03), materials: [Buildings.glassMaterial])
                glass.components.set(DynamicLightShadowComponent(castsShadow: false))
                if (col + row) % 3 == 0 {
                    // Hinged at its back edge, with its front edge raised.
                    let hinge = Entity()
                    hinge.position = [x, roofY + 0.01, z - paneD / 2 + 0.015]
                    hinge.orientation = simd_quatf(angle: -0.4, axis: [1, 0, 0])
                    glass.position = [0, 0, paneD / 2 - 0.015]
                    hinge.addChild(glass)
                    building.addChild(hinge)
                } else {
                    glass.position = [x, roofY + 0.005, z]
                    building.addChild(glass)
                }
            }
        }

        // MARK: The Red Cross

        // A white roundel with a red cross on a pole over the entrance,
        // turning slowly, lit so it shines at night.
        let crossX: Float = 0, crossZ = bodyF - wingZ / 2
        let roof = h + 0.04
        box([0.14, 0.06, 0.14], at: [crossX, roof + 0.03, crossZ], steel)
        cylinder(height: 0.16, radius: 0.02, at: [crossX, roof + 0.14, crossZ], steel)
        let crossHeight = roof + 0.22 + 0.25
        let sign = Entity()
        sign.position = [crossX, crossHeight, crossZ]
        sign.components.set(SpinComponent(axis: [0, 1, 0], speed: 0.7))
        building.addChild(sign)
        let roundel = ModelEntity(mesh: .generateCylinder(height: 0.03, radius: 0.25), materials: [UnlitMaterial(color: PlatformColor(white: 0.97, alpha: 1))])
        roundel.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) // facing the front
        sign.addChild(roundel)
        for (cw, ch) in [(Float(0.36), Float(0.12)), (Float(0.12), Float(0.36))] {
            let bar = ModelEntity(mesh: .generateBox(width: cw, height: ch, depth: 0.045), materials: [red])
            sign.addChild(bar)
        }

        // MARK: The park

        // A soft lawn with a sandy path to the pond, hedges and trees, a
        // bench and a lamp; the round wing stands in it. Every flat layer
        // sits at a height of its own (the path 8 mm above the grass, the
        // road markings 4 mm above the road) so none of them flickers.
        box([parkW, 0.032, parkD], at: [(parkL + parkR) / 2, 0.016, (parkB + parkF) / 2], lawn)
        let lawnTop: Float = 0.032

        let pondRadius = max(0.2, min(0.6, min(parkW * 0.3, parkD * 0.17)))
        let pondX = parkL + parkW * 0.55
        let pondZ = parkB + parkD * 0.32

        let pathFrom = pondZ + pondRadius + 0.11 // clear of the ring of stones
        let pathTo = parkF - 0.03
        if pathTo - pathFrom > 0.1 {
            box([0.2, 0.012, pathTo - pathFrom], at: [pondX, lawnTop + 0.002, (pathFrom + pathTo) / 2], sand)
        }
        box([0.1, 0.07, parkD - 0.3], at: [parkR - 0.07, lawnTop + 0.03, (parkB + parkF) / 2], hedge)

        /// A tree with a round crown, `scale` times the usual size.
        func tree(at x: Float, _ z: Float, crown: PlatformColor, scale: Float = 1) {
            cylinder(height: 0.22 * scale, radius: 0.022 * scale, at: [x, lawnTop + 0.11 * scale, z], wood)
            ball(radius: 0.15 * scale, scale: [1, 0.9, 1], at: [x, lawnTop + 0.3 * scale, z], Buildings.material(crown, roughness: 0.9))
            ball(radius: 0.1 * scale, at: [x + 0.07 * scale, lawnTop + 0.22 * scale, z + 0.03 * scale], Buildings.material(crown, roughness: 0.9))
        }
        tree(at: parkL + 0.25, parkB + 0.3, crown: rgb(0.3, 0.6, 0.28))
        tree(at: parkR - 0.28, parkB + 0.32, crown: rgb(0.94, 0.62, 0.72), scale: 0.9)
        tree(at: parkR - 0.3, roundZ + 0.1, crown: rgb(0.36, 0.64, 0.3), scale: 1.1)
        for (x, z) in [(parkL + 0.15, parkB + parkD * 0.55), (pondX - 0.3, parkF - 0.18), (parkR - 0.25, parkF - 0.2)] {
            ball(radius: 0.08, scale: [1, 0.7, 1], at: [x, lawnTop + 0.05, z], hedge)
        }
        // A bench behind the pond, facing it.
        let benchZ = pondZ - pondRadius - 0.12
        box([0.26, 0.025, 0.07], at: [pondX, lawnTop + 0.06, benchZ], wood)
        box([0.26, 0.05, 0.012], at: [pondX, lawnTop + 0.1, benchZ - 0.03], wood)
        for x in [pondX - 0.1, pondX + 0.1] {
            box([0.02, 0.05, 0.06], at: [x, lawnTop + 0.03, benchZ], steel)
        }
        // A lamp by the path.
        cylinder(height: 0.3, radius: 0.01, at: [pondX + 0.16, lawnTop + 0.15, parkF - 0.2], steel)
        ball(radius: 0.035, at: [pondX + 0.16, lawnTop + 0.32, parkF - 0.2], UnlitMaterial(color: rgb(1, 0.9, 0.65)))

        // The pond: a dark bed in a ring of stones, under still water with a
        // few lily pads and a lotus on one.
        let pond = Entity()
        pond.position = [pondX, lawnTop, pondZ]
        building.addChild(pond)
        cylinder(height: 0.01, radius: pondRadius + 0.01, at: [0, 0.005, 0], Buildings.material(rgb(0.1, 0.22, 0.24), roughness: 1), in: pond)
        let stones = 16
        let ringRadius = pondRadius + 0.04
        let stoneWidth = 2 * .pi * ringRadius / Float(stones) * 1.05
        for index in 0..<stones {
            let angle = Float(index) / Float(stones) * 2 * .pi
            let rock = ModelEntity(mesh: .generateBox(width: stoneWidth, height: 0.05, depth: 0.09, cornerRadius: 0.012), materials: [kerb])
            rock.orientation = simd_quatf(angle: angle, axis: [0, 1, 0]) // its depth runs outwards
            rock.position = [ringRadius * sin(angle), 0.025, ringRadius * cos(angle)]
            pond.addChild(rock)
        }
        let water = ModelEntity(mesh: .generateCylinder(height: 0.026, radius: pondRadius), materials: [pondWater])
        water.position = [0, 0.025, 0] // from 12 mm, clear of the bed's top at 10 mm
        water.components.set(DynamicLightShadowComponent(castsShadow: false))
        pond.addChild(water)
        let padColor = Buildings.material(rgb(0.25, 0.55, 0.27), roughness: 0.8)
        for (x, z) in [(-0.4, 0.3), (0.45, -0.2), (0.15, 0.55)] {
            cylinder(height: 0.004, radius: pondRadius * 0.12, at: [pondRadius * Float(x), 0.042, pondRadius * Float(z)], padColor, in: pond)
        }
        ball(radius: pondRadius * 0.05, scale: [1, 0.7, 1], at: [pondRadius * 0.45, 0.046, -pondRadius * 0.2], Buildings.material(rgb(0.98, 0.7, 0.82), roughness: 0.6), in: pond)

        // The koi: each swims round on its own circle, because it hangs off
        // a pivot that turns (`TurbineSystem`), some one way and some the
        // other, in orange, white and red.
        let koi: [(body: PlatformColor, patch: PlatformColor, orbit: Float, speed: Float, phase: Float, shift: SIMD2<Float>)] = [
            (rgb(1, 0.5, 0.1), rgb(0.97, 0.96, 0.94), 0.55, 0.55, 0, [0, 0]),
            (rgb(0.97, 0.96, 0.94), rgb(0.9, 0.18, 0.1), 0.42, -0.7, 2.1, [0.05, -0.04]),
            (rgb(0.88, 0.16, 0.1), rgb(0.97, 0.96, 0.94), 0.62, 0.45, 4.0, [-0.04, 0.05]),
            (rgb(1, 0.58, 0.18), rgb(0.88, 0.16, 0.1), 0.3, -0.85, 1.0, [0.06, 0.03]),
            (rgb(0.97, 0.96, 0.94), rgb(1, 0.5, 0.1), 0.5, 0.6, 5.2, [-0.05, -0.05]),
        ]
        for fish in koi {
            let orbit = max(0.06, min(fish.orbit * pondRadius, pondRadius - 0.14))
            let pivot = Entity()
            pivot.position = [fish.shift.x * pondRadius, 0.02, fish.shift.y * pondRadius]
            pivot.orientation = simd_quatf(angle: fish.phase, axis: [0, 1, 0])
            pivot.components.set(SpinComponent(axis: [0, 1, 0], speed: fish.speed))
            pond.addChild(pivot)
            // Its head is towards -z, the way a pivot turning the right way round takes it.
            let swimmer = Entity()
            swimmer.position = [orbit, 0, 0]
            if fish.speed < 0 { swimmer.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0]) }
            pivot.addChild(swimmer)
            let skin = Buildings.material(fish.body, roughness: 0.4)
            ball(radius: 0.028, scale: [0.8, 0.55, 2.6], at: .zero, skin, in: swimmer)
            ball(radius: 0.017, scale: [1, 0.45, 1.7], at: [0, 0.011, 0.012], Buildings.material(fish.patch, roughness: 0.4), in: swimmer)
            box([0.005, 0.03, 0.045], at: [0, 0, 0.1], skin, in: swimmer) // the tail
            for side: Float in [-1, 1] {
                box([0.025, 0.004, 0.02], at: [side * 0.03, -0.004, -0.03], skin, in: swimmer) // a fin
            }
        }

        Buildings.addLabel(item.name, to: building, at: crossHeight + 0.25 + 0.45)
    }

    // MARK: Parts

    /// The ranges along a side `span` across, `margin` in from each end, that
    /// the `gaps` (each its middle and half its width) leave free.
    private static func segments(span: Float, margin: Float, gaps: [(centre: Float, half: Float)]) -> [(Float, Float)] {
        var result: [(Float, Float)] = []
        var start = -span / 2 + margin
        let end = span / 2 - margin
        for gap in gaps.sorted(by: { $0.centre < $1.centre }) {
            let gapStart = min(gap.centre - gap.half, end)
            if gapStart - start > 0.12 { result.append((start, gapStart)) }
            start = max(start, gap.centre + gap.half)
        }
        if end - start > 0.12 { result.append((start, end)) }
        return result
    }

    /// An ambulance about 0.5 metres long, white with a red stripe and a red
    /// cross on each side, nose to +x, on the floor, with a light bar that
    /// flashes blue and red (`BlinkComponent`).
    private static func makeAmbulance() -> Entity {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PlatformColor { PlatformColor(red: r, green: g, blue: b, alpha: 1) }
        let ambulance = Entity()
        let white = Buildings.material(rgb(0.97, 0.97, 0.98), roughness: 0.3)
        let red = Buildings.material(rgb(0.85, 0.1, 0.13), roughness: 0.4)
        let dark = Buildings.material(rgb(0.12, 0.13, 0.15), roughness: 0.5)
        func box(_ size: SIMD3<Float>, at position: SIMD3<Float>, _ material: some Material, in parent: Entity? = nil) {
            let part = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: size.z), materials: [material])
            part.position = position
            (parent ?? ambulance).addChild(part)
        }

        box([0.36, 0.2, 0.24], at: [-0.06, 0.14, 0], white) // the box at the back
        box([0.16, 0.14, 0.24], at: [0.2, 0.11, 0], white) // the cab
        box([0.012, 0.07, 0.2], at: [0.28, 0.14, 0], dark) // the windscreen
        box([0.364, 0.035, 0.248], at: [-0.06, 0.09, 0], red) // the stripe
        for z: Float in [-0.122, 0.122] {
            box([0.07, 0.02, 0.004], at: [-0.06, 0.18, z], red)
            box([0.02, 0.07, 0.004], at: [-0.06, 0.18, z], red)
        }
        for x: Float in [-0.12, 0.2] {
            for z: Float in [-0.115, 0.115] {
                let wheel = ModelEntity(mesh: .generateCylinder(height: 0.03, radius: 0.045), materials: [dark])
                wheel.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) // its axle along z
                wheel.position = [x, 0.045, z]
                ambulance.addChild(wheel)
            }
        }

        // The light bar on the back of the cab's roof; its lights, a blue
        // one, a red one and a glow, are shown and hidden together.
        box([0.04, 0.015, 0.14], at: [0.1, 0.2475, 0], dark)
        let strobe = Entity()
        strobe.position = [0.1, 0.275, 0]
        strobe.components.set(BlinkComponent(period: 0.7, onFraction: 0.5))
        ambulance.addChild(strobe)
        for (z, color) in [(Float(-0.045), rgb(0.1, 0.35, 1)), (Float(0.045), rgb(1, 0.1, 0.1))] {
            let lamp = ModelEntity(mesh: .generateBox(width: 0.035, height: 0.025, depth: 0.05), materials: [UnlitMaterial(color: color)])
            lamp.position = [0, 0, z]
            strobe.addChild(lamp)
        }
        let glow = PointLight()
        glow.light.color = rgb(0.3, 0.45, 1)
        glow.light.intensity = 400
        glow.light.attenuationRadius = 1
        glow.position = [0, 0.05, 0]
        strobe.addChild(glow)
        return ambulance
    }

    /// Tinted glass seen from the outside, a little darker than the sky's,
    /// for the round wing and the courtyard's inner walls.
    private static let curtain: PhysicallyBasedMaterial = {
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: PlatformColor(red: 0.3, green: 0.5, blue: 0.6, alpha: 1))
        glass.roughness = 0.1
        glass.metallic = 0.6
        return glass
    }()

    /// Still water in the koi pond, green-blue and clear enough to see fish.
    private static let pondWater: PhysicallyBasedMaterial = {
        var water = PhysicallyBasedMaterial()
        water.baseColor = .init(tint: PlatformColor(red: 0.2, green: 0.55, blue: 0.62, alpha: 1))
        water.roughness = 0.05
        water.metallic = 0.1
        water.blending = .transparent(opacity: 0.55)
        return water
    }()

    /// The colour of the windows by day, and lit at night.
    private static let glassByDay = SIMD3<Float>(0.3, 0.46, 0.56)
    private static let glassAtNight = SIMD3<Float>(0.85, 0.95, 1)
}
