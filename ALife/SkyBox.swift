import ALifeClient
import ALifeSharedUI
import CoreGraphics
import Foundation
import Metal
import RealityKit

/// The sky in the lot's box: painted on the walls, behind the world on them
/// (see `Horizon`), and on a flat sky over the top, coloured from the
/// horizon up, with the sun crossing it by day, the moon by night, and the
/// stars, with a shooting star now and then, and a few soft clouds
/// drifting across it (see `Clouds`). The sun
/// and the moon are balls hanging just inside the sky, each with a soft
/// halo painted on the sky round it; the rest is painted on the sky. Each
/// is where you would see it from the middle of the lot
/// (`HorizonPlan.skyPoint`). `DaySystem` keeps it, the sun's and the moon's
/// light and the world on the walls in step with the time of day, from
/// `DayClock`.
@MainActor
enum SkyBox {
    /// How wide the sun and the moon look, in radians, from the middle of
    /// the lot.
    nonisolated static let sunSize: Float = 0.062
    nonisolated static let moonSize: Float = 0.044
    /// How far in from the sky the halos round the sun and the moon and the
    /// stars are painted, in front of the sky but behind the world on the
    /// walls, and the least gap between the sun or the moon and the sky.
    nonisolated static let bodyInset: Float = 0.03
    nonisolated static let starInset: Float = 0.02
    /// The clouds are in front of the halos and the stars, and behind the
    /// world on the walls, which starts 5 cm in.
    nonisolated static let cloudInset: Float = 0.04
    /// How wide the sun's halo and the moon's glow are, as many times the
    /// sun's or the moon's own size.
    nonisolated static let sunHaloSize: Float = 4.5
    nonisolated static let moonGlowSize: Float = 3.2

    /// The order the sky and what is in it are drawn in, back to front: the
    /// sky, the stars, the halos, the sun and the moon, the world on the
    /// walls (see `Horizon`), the clouds, and the shading along the box's
    /// edges (see `BoxEdges`). The sun and the moon hang well in front of
    /// the walls but don't mark how near they are, so the world on the
    /// walls, drawn after them, still covers them as they rise and set, and
    /// so do the clouds.
    static let order = ModelSortGroup()
    static let skyOrder: Int32 = 0
    static let starOrder: Int32 = 1
    static let haloOrder: Int32 = 2
    static let bodyOrder: Int32 = 3
    static let worldOrder: Int32 = 4
    static let cloudOrder: Int32 = 5
    static let edgeOrder: Int32 = 6

    /// The sky, which lights the lot with `sunlight` by day and `moonlight`
    /// by night, on top of a soft light from all round that every entity
    /// under `root` takes in, which stays the main light at every hour.
    static func make(sunlight: DirectionalLight, moonlight: DirectionalLight, root: Entity) -> Entity {
        let sky = Entity()
        sky.name = "Sky"

        let gradient = makeGradient(for: Sky(phase: 0.5))
        var paint = UnlitMaterial(applyPostProcessToneMap: false)
        if let gradient {
            paint.color = .init(tint: .white, texture: .init(gradient))
        }
        let painted = makeSky(material: paint)
        painted.components.set(ModelSortGroupComponent(group: order, order: skyOrder))
        sky.addChild(painted)

        let ball = makeBall()
        let sun = ModelEntity(mesh: ball, materials: [makeFace(makeGrey(width: faceSize, height: faceSize, value: sunFace))])
        sun.name = "Sun"
        sky.addChild(sun)
        let sunHalo = makeHalo(named: "Sun halo", size: sunHaloSize, tint: [1, 0.93, 0.75])
        sky.addChild(sunHalo)

        let moon = ModelEntity(mesh: ball, materials: [makeFace(makeGrey(width: faceSize, height: faceSize, value: moonFace))])
        moon.name = "Moon"
        sky.addChild(moon)
        let moonGlow = makeHalo(named: "Moon glow", size: moonGlowSize, tint: [0.75, 0.8, 1])
        sky.addChild(moonGlow)

        var starMaterial = UnlitMaterial(applyPostProcessToneMap: false)
        starMaterial.color = .init(tint: PlatformColor(SIMD3(0.95, 0.96, 1)))
        starMaterial.blending = .transparent(opacity: .init(floatLiteral: 0))
        let stars = ModelEntity()
        stars.name = "Stars"
        // A material for each group of stars, so each twinkles in its own time.
        stars.model = ModelComponent(
            mesh: .generatePlane(width: 0.01, height: 0.01),
            materials: Array(repeating: starMaterial, count: Sky.twinkleGroups)
        )
        stars.isEnabled = false
        sky.addChild(stars)

        let shootingStar = makeShootingStar()
        sky.addChild(shootingStar)

        let clouds = makeClouds()
        sky.addChild(clouds)

        // The stars and the shooting stars first, then the halos, the sun
        // and the moon, and the clouds in front of them all.
        for starry in [stars, shootingStar] {
            starry.components.set(ModelSortGroupComponent(group: order, order: starOrder))
        }
        for halo in [sunHalo, moonGlow] {
            halo.components.set(ModelSortGroupComponent(group: order, order: haloOrder))
        }
        for body in [sun, moon] {
            body.components.set(ModelSortGroupComponent(group: order, order: bodyOrder))
        }
        clouds.components.set(ModelSortGroupComponent(group: order, order: cloudOrder))

        // A soft light from all round, the sky's and the ground's: pale by
        // day, and a dimmer, cool blue at night.
        let ambience = Entity()
        ambience.name = "Ambience"
        let dayAmbience = makeAmbienceImage(sky: ([0.78, 0.84, 0.9], [0.55, 0.7, 0.92]), ground: ([0.5, 0.52, 0.42], [0.35, 0.32, 0.26]))
            .flatMap { try? EnvironmentResource(equirectangular: $0) }
        let nightAmbience = makeAmbienceImage(sky: ([0.42, 0.5, 0.72], [0.32, 0.4, 0.68]), ground: ([0.22, 0.25, 0.33], [0.16, 0.18, 0.25]))
            .flatMap { try? EnvironmentResource(equirectangular: $0) }
        if let environment = dayAmbience ?? nightAmbience {
            ambience.components.set(ImageBasedLightComponent(source: .single(environment)))
            root.components.set(ImageBasedLightReceiverComponent(imageBasedLight: ambience))
        }
        sky.addChild(ambience)

        sky.visit { $0.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        sky.components.set(SkyComponent(
            clock: SkyClock(),
            sunlight: sunlight,
            moonlight: moonlight,
            gradient: gradient,
            sun: sun,
            sunHalo: sunHalo,
            moon: moon,
            moonGlow: moonGlow,
            stars: stars,
            shootingStar: shootingStar,
            clouds: clouds,
            ambience: ambience,
            dayAmbience: dayAmbience,
            nightAmbience: nightAmbience
        ))
        return sky
    }

    // MARK: Colours

    /// The sky's colour `elevation` radians over the horizon, or under it.
    nonisolated static func color(at elevation: Float, in sky: Sky) -> SIMD3<Float> {
        let daylight = Float(sky.daylight), glow = Float(sky.glow)
        let night = (zenith: SIMD3<Float>(0.01, 0.015, 0.05), horizon: SIMD3<Float>(0.05, 0.08, 0.16))
        let day = (zenith: SIMD3<Float>(0.22, 0.47, 0.85), horizon: SIMD3<Float>(0.72, 0.85, 0.97))
        let dusk = (zenith: SIMD3<Float>(0.24, 0.26, 0.52), horizon: SIMD3<Float>(1, 0.55, 0.25))

        let zenith = mix(mix(night.zenith, day.zenith, daylight), dusk.zenith, glow * 0.5)
        let horizon = mix(mix(night.horizon, day.horizon, daylight), dusk.horizon, glow * 0.95)
        let degrees = elevation * 180 / .pi
        if degrees >= 0 {
            return mix(horizon, zenith, pow(min(1, degrees / 90), 0.45))
        }
        // A haze under the horizon, behind the world on the walls.
        return mix(horizon, horizon * 0.8, min(1, -degrees / 10))
    }

    /// The colour of the sun's disc: white when high, orange near the horizon.
    nonisolated static func sunColor(in sky: Sky) -> SIMD3<Float> {
        mix(SIMD3(1, 0.5, 0.22), SIMD3(1, 0.97, 0.86), smoothstep(0, 20, Float(sky.sun.elevation) * 180 / .pi))
    }

    /// The colour the clouds are lit in: white by day, warm at dawn and
    /// dusk, and a dark moonlit blue at night.
    nonisolated static func cloudColor(in sky: Sky) -> SIMD3<Float> {
        let daylight = Float(sky.daylight), glow = Float(sky.glow)
        let night = SIMD3<Float>(0.13, 0.15, 0.24)
        let warm = SIMD3<Float>(1, 0.62, 0.48)
        return mix(mix(night, SIMD3(1, 1, 1), daylight), warm, glow * 0.85)
    }

    /// The light the world on the walls is painted in: full by day, warm at
    /// dawn and dusk, and a dim blue at night.
    nonisolated static func paintLight(in sky: Sky) -> SIMD3<Float> {
        let night = SIMD3<Float>(0.15, 0.18, 0.32)
        let light = mix(night, SIMD3(1, 1, 1), Float(sky.daylight))
        return mix(light, light * SIMD3(1, 0.78, 0.62), Float(sky.glow) * 0.6)
    }

    /// A strip of the sky's colours from the top of the sky, at the top of
    /// the image, to the bottom.
    nonisolated static func gradientImage(for sky: Sky) -> CGImage? {
        let rows = 256, columns = 4
        var pixels = [UInt8](repeating: 255, count: rows * columns * 4)
        for row in 0..<rows {
            let elevation = (0.5 - Float(row) / Float(rows - 1)) * .pi
            let color = color(at: elevation, in: sky)
            for column in 0..<columns {
                let index = (row * columns + column) * 4
                pixels[index] = UInt8(max(0, min(1, color.x)) * 255)
                pixels[index + 1] = UInt8(max(0, min(1, color.y)) * 255)
                pixels[index + 2] = UInt8(max(0, min(1, color.z)) * 255)
            }
        }
        return makeImage(pixels, width: columns, height: rows)
    }

    private static func makeGradient(for sky: Sky) -> TextureResource? {
        guard let image = gradientImage(for: sky) else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .none))
    }

    /// What the soft light from all round comes from: a sky, from its colour
    /// at the horizon to its colour straight up, over ground, from its
    /// colour at the horizon to its colour straight down.
    private static func makeAmbienceImage(
        sky: (horizon: SIMD3<Float>, top: SIMD3<Float>),
        ground: (horizon: SIMD3<Float>, bottom: SIMD3<Float>)
    ) -> CGImage? {
        let width = 64, height = 32
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let up = 1 - Float(row) / Float(height - 1) * 2 // 1 at the top, -1 at the bottom
            let color = up > 0
                ? mix(sky.horizon, sky.top, up)
                : mix(ground.horizon, ground.bottom, -up)
            for column in 0..<width {
                let index = (row * width + column) * 4
                pixels[index] = UInt8(color.x * 255)
                pixels[index + 1] = UInt8(color.y * 255)
                pixels[index + 2] = UInt8(color.z * 255)
            }
        }
        return makeImage(pixels, width: width, height: height)
    }

    nonisolated private static func makeImage(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    nonisolated static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
        a + (b - a) * amount
    }

    /// 0 up to `low`, 1 from `high`, and an S-curve in between.
    nonisolated static func smoothstep(_ low: Float, _ high: Float, _ value: Float) -> Float {
        let t = max(0, min(1, (value - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    // MARK: Parts

    /// The sky painted on the inside of the box: on the four walls from the
    /// grass to the top, and flat over them, with the gradient running from
    /// under the horizon to straight up, as seen from the middle of the lot.
    private static func makeSky(material: UnlitMaterial) -> ModelEntity {
        let half = HorizonPlan.halfWidth, top = HorizonPlan.wallHeight
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        /// A grid of `columns` by `rows` points, `point(column, row)`,
        /// facing `inward`.
        func addGrid(columns: Int, rows: Int, inward: SIMD3<Float>, point: (Int, Int) -> SIMD3<Float>) {
            let first = UInt32(positions.count)
            for row in 0..<rows {
                for column in 0..<columns {
                    let spot = point(column, row)
                    positions.append(spot)
                    normals.append(inward)
                    // Just inside the gradient's ends, so the very top doesn't
                    // wrap round to the bottom.
                    coordinates.append([0.5, min(0.995, max(0.005, (HorizonPlan.skyElevation(at: spot) + .pi / 2) / .pi))])
                }
            }
            for row in 0..<(rows - 1) {
                for column in 0..<(columns - 1) {
                    let a = first + UInt32(row * columns + column), b = a + 1
                    let c = a + UInt32(columns), d = c + 1
                    // Wound to face `inward`.
                    let cross = simd_cross(positions[Int(b)] - positions[Int(a)], positions[Int(c)] - positions[Int(a)])
                    indices += simd_dot(cross, inward) > 0 ? [a, b, c, b, d, c] : [a, c, b, b, c, d]
                }
            }
        }

        // Closer together low down, where the colours change most.
        let heights: [Float] = [0, 1, 2, 3, 4, 5.5, 7, 9, 11, 14, 17, 21, 25, 30, top]
        let steps = 16
        for start in stride(from: Float(0), to: HorizonPlan.perimeter, by: 2 * half) {
            // From one corner of a wall to the next.
            let corner = start + half
            let inward = HorizonPlan.wallSpot(around: corner + half).wall.inward
            addGrid(columns: steps + 1, rows: heights.count, inward: inward) { column, row in
                HorizonPlan.wallPoint(around: corner + Float(column) / Float(steps) * 2 * half, height: heights[row])
            }
        }
        addGrid(columns: steps + 1, rows: steps + 1, inward: [0, -1, 0]) { column, row in
            [-half + Float(column) / Float(steps) * 2 * half, top, -half + Float(row) / Float(steps) * 2 * half]
        }

        var descriptor = MeshDescriptor(name: "Sky")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        descriptor.primitives = .triangles(indices)
        let sky = ModelEntity()
        sky.name = "Painted sky"
        if let mesh = try? MeshResource.generate(from: [descriptor]) {
            sky.model = ModelComponent(mesh: mesh, materials: [material])
        }
        return sky
    }

    // MARK: The sun and the moon

    /// A ball of radius 1 for the sun and the moon, its front (+z) to face
    /// the middle of the lot, with its face's picture laid over it as seen
    /// from straight in front, so the face looks as drawn from there.
    private static func makeBall() -> MeshResource {
        let rings = 24, segments = 32
        var positions: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for ring in 0...rings {
            let polar = Float(ring) / Float(rings) * .pi // from straight up
            for segment in 0...segments {
                let around = Float(segment) / Float(segments) * 2 * .pi
                let point = SIMD3<Float>(sin(polar) * sin(around), cos(polar), sin(polar) * cos(around))
                positions.append(point)
                coordinates.append([point.x * 0.5 + 0.5, point.y * 0.5 + 0.5])
            }
        }
        for ring in 0..<rings {
            for segment in 0..<segments {
                let a = UInt32(ring * (segments + 1) + segment), b = a + 1
                let c = a + UInt32(segments + 1), d = c + 1
                for triangle in [[a, b, c], [b, d, c]] {
                    let corners = triangle.map { positions[Int($0)] }
                    let cross = simd_cross(corners[1] - corners[0], corners[2] - corners[0])
                    // The points at the poles.
                    guard simd_length_squared(cross) > 1e-12 else { continue }
                    // Wound to face outwards.
                    let outward = corners[0] + corners[1] + corners[2]
                    indices += simd_dot(cross, outward) > 0 ? triangle : [triangle[0], triangle[2], triangle[1]]
                }
            }
        }
        var descriptor = MeshDescriptor(name: "Ball")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(positions)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? .generateSphere(radius: 1)
    }

    /// How many pixels across the pictures of the sun's and the moon's
    /// faces are.
    nonisolated private static let faceSize = 128

    /// Where a pixel of a face's picture is on the face, from -1 to 1
    /// across and up, and how far from its middle, out to 1 at its edge.
    nonisolated private static func faceSpot(_ column: Int, _ row: Int) -> (x: Float, y: Float, out: Float) {
        let x = (Float(column) + 0.5) / Float(faceSize) * 2 - 1
        let y = 1 - (Float(row) + 0.5) / Float(faceSize) * 2
        return (x, y, min(1, (x * x + y * y).squareRoot()))
    }

    /// The sun's face: brightest in the middle, a little dimmer towards its
    /// edge, as the real one is.
    nonisolated private static func sunFace(_ column: Int, _ row: Int) -> Float {
        let out = faceSpot(column, row).out
        return 0.8 + 0.2 * pow(max(0, 1 - out * out), 0.4)
    }

    /// The darker seas on the moon's face, and a bright crater or two: where
    /// each is, how far it reaches, and how much darker it makes the moon.
    nonisolated private static let maria: [(x: Float, y: Float, reach: Float, depth: Float)] = [
        (-0.25, 0.3, 0.3, 0.22), (0.15, 0.4, 0.22, 0.18), (0.3, 0.05, 0.25, 0.2),
        (-0.05, -0.15, 0.2, 0.15), (-0.4, -0.2, 0.18, 0.14), (0.2, -0.45, 0.14, 0.12),
        (0.05, -0.7, 0.07, -0.12), (-0.55, 0.45, 0.05, -0.08),
    ]

    /// The moon's face: pale grey, with its darker seas, a fine grain, and
    /// shading towards its edge, so it looks like a ball rather than a disc.
    nonisolated private static func moonFace(_ column: Int, _ row: Int) -> Float {
        let (x, y, out) = faceSpot(column, row)
        var dark: Float = 0
        for sea in maria {
            let gap = ((x - sea.x) * (x - sea.x) + (y - sea.y) * (y - sea.y)) / (sea.reach * sea.reach)
            dark += sea.depth * exp(-gap)
        }
        let hash = (column &* 73_856_093) ^ (row &* 19_349_663)
        let grain = Float((hash >> 3) & 255) / 255 * 0.06 - 0.03
        let edge = 0.78 + 0.22 * max(0, 1 - out * out).squareRoot()
        return (0.92 - min(0.35, dark) + grain) * edge
    }

    /// What the sun or the moon is drawn in: its face, lit by itself, not
    /// toned down with the rest of the scene. It doesn't mark how near it
    /// is, so the world on the walls, drawn after it, covers it.
    private static func makeFace(_ face: TextureResource?) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        if let face {
            material.color = .init(tint: .white, texture: .init(face))
        }
        material.writesDepth = false
        return material
    }

    /// Hangs the sun or the moon where it is seen in `direction` from the
    /// middle of the lot, as big as it looks from there, as far out as it
    /// goes while keeping clear of the walls and the top of the sky, and
    /// turned to face the middle of the lot, upright.
    nonisolated static func place(_ body: Entity, toward direction: SIMD3<Float>, size: Float) {
        let way = simd_normalize(direction), centre = HorizonPlan.skyCentre
        let half = HorizonPlan.halfWidth
        // How far it is from the middle, for each unit of its radius.
        let radius = size / 2
        // As far as it goes before it comes within its own radius, and a
        // little more, of the top or any wall.
        let gaps: [(room: Float, along: Float)] = [
            (HorizonPlan.wallHeight - centre.y, max(0, way.y)),
            (half - centre.x * (way.x < 0 ? -1 : 1), abs(way.x)),
            (half - centre.z * (way.z < 0 ? -1 : 1), abs(way.z)),
        ]
        let distance = gaps.map { ($0.room - bodyInset) / ($0.along + radius) }.min() ?? 1
        body.position = centre + way * distance
        body.scale = .one * (radius * distance)

        // Its front to the middle of the lot, its top up.
        let front = -way
        let up: SIMD3<Float> = abs(front.y) > 0.99 ? [1, 0, 0] : [0, 1, 0]
        let side = simd_normalize(simd_cross(up, front))
        body.orientation = simd_quatf(simd_float3x3(side, simd_cross(front, side), front))
    }

    /// Paints a halo on the sky round where the sun or the moon is seen in
    /// `direction`, as big as it looks from the middle of the lot.
    nonisolated static func paint(_ halo: Entity, toward direction: SIMD3<Float>, size: Float) {
        let (point, inward) = HorizonPlan.skyPoint(direction: direction)
        halo.position = point + inward * bodyInset
        halo.orientation = facing(inward)
        halo.scale = .one * (size / 2 * simd_distance(point, HorizonPlan.skyCentre))
    }

    /// Turns something facing +z to face `inward`.
    nonisolated private static func facing(_ inward: SIMD3<Float>) -> simd_quatf {
        inward.z < -0.5 ? simd_quatf(angle: .pi, axis: [0, 1, 0]) : simd_quatf(from: [0, 0, 1], to: inward)
    }

    /// A soft halo in `tint`, `size` times as wide as the sun or the moon it
    /// goes round, painted on the sky behind it. It is strongest over the sun
    /// or the moon itself, which is drawn after it so it never washes over
    /// its face, and fades out from its edge. It is not left clear over the
    /// ball: seen from off to the side, the ball sits a little away from
    /// where the halo is painted, and a clear spot would show up as a dark
    /// blob beside it, like a shadow.
    private static func makeHalo(named name: String, size: Float, tint: SIMD3<Float>) -> ModelEntity {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: PlatformColor(tint))
        material.writesDepth = false
        let pixels = 64, inner = 1 / size
        let falloff = makeGrey(width: pixels, height: pixels) { column, row in
            let x = (Float(column) + 0.5) / Float(pixels) * 2 - 1, y = (Float(row) + 0.5) / Float(pixels) * 2 - 1
            let out = min(1, (x * x + y * y).squareRoot())
            let fade = max(0, min(1, 1 - (out - inner) / (1 - inner)))
            return fade * fade
        }
        if let falloff {
            material.blending = .transparent(opacity: .init(scale: 0, texture: .init(falloff)))
        }
        let halo = ModelEntity(mesh: .generatePlane(width: 2 * size, height: 2 * size), materials: [material])
        halo.name = name
        return halo
    }

    // MARK: Clouds

    /// The clouds, painted on the inside of the box like the sky, in front
    /// of it, with a texture of them all round the sky by azimuth and
    /// elevation (see `Clouds`). They drift by sliding the texture round,
    /// so the mesh is built only once.
    private static func makeClouds() -> ModelEntity {
        let clouds = ModelEntity()
        clouds.name = "Clouds"
        guard let mesh = makeCloudMesh() else { return clouds }

        let width = 512, height = 128
        /// The azimuth and elevation of a pixel; the top row is straight up.
        func spot(_ column: Int, _ row: Int) -> (azimuth: Double, elevation: Double) {
            ((Double(column) + 0.5) / Double(width) * 2 * .pi, (1 - (Double(row) + 0.5) / Double(height)) * .pi / 2)
        }
        let light = makeGrey(width: width, height: height) { column, row in
            let (azimuth, elevation) = spot(column, row)
            return Float(Clouds.light(azimuth: azimuth, elevation: elevation))
        }
        let cover = makeGrey(width: width, height: height) { column, row in
            let (azimuth, elevation) = spot(column, row)
            return Float(Clouds.cover(azimuth: azimuth, elevation: elevation))
        }
        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.sAddressMode = .repeat
        sampler.tAddressMode = .clampToEdge
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.writesDepth = false
        if let light {
            material.color = .init(tint: .white, texture: .init(light, sampler: .init(sampler)))
        }
        if let cover {
            material.blending = .transparent(opacity: .init(scale: 1, texture: .init(cover, sampler: .init(sampler))))
        }
        clouds.model = ModelComponent(mesh: mesh, materials: [material])
        return clouds
    }

    /// The part of the box's inside where clouds can be, a little in front
    /// of the sky, with each spot's azimuth and elevation, seen from the
    /// middle of the lot, as its texture coordinates.
    private static func makeCloudMesh() -> MeshResource? {
        let half = HorizonPlan.halfWidth, top = HorizonPlan.wallHeight
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = []

        /// Where a spot on the box shows in the clouds' texture.
        func coordinate(_ spot: SIMD3<Float>) -> SIMD2<Float> {
            [HorizonPlan.bearing(x: spot.x, z: spot.z) / (2 * .pi), HorizonPlan.skyElevation(at: spot) / (.pi / 2)]
        }
        let lowest = Float(Clouds.lowest) / (.pi / 2) - 0.01, highest = Float(Clouds.highest) / (.pi / 2) + 0.01
        func addTriangle(_ corners: [SIMD3<Float>], inward: SIMD3<Float>) {
            var uv = corners.map(coordinate)
            // Only where there may be clouds.
            guard uv.contains(where: { $0.y > lowest }), uv.contains(where: { $0.y < highest }) else { return }
            // Across north, where the azimuth goes from all the way round
            // back to 0, carry on past 1 instead; the texture repeats.
            if (uv.map(\.x).max() ?? 0) - (uv.map(\.x).min() ?? 0) > 0.5 {
                uv = uv.map { $0.x < 0.5 ? [$0.x + 1, $0.y] : $0 }
            }
            var points = corners.map { $0 + inward * cloudInset }
            // Wound to face `inward`.
            if simd_dot(simd_cross(points[1] - points[0], points[2] - points[0]), inward) < 0 {
                points.swapAt(1, 2)
                uv.swapAt(1, 2)
            }
            positions += points
            normals += [inward, inward, inward]
            coordinates += uv
        }
        /// A grid of `columns` by `rows` cells, with corners at `point`.
        func addGrid(columns: Int, rows: Int, inward: SIMD3<Float>, point: (Int, Int) -> SIMD3<Float>) {
            for row in 0..<rows {
                for column in 0..<columns {
                    let a = point(column, row), b = point(column + 1, row)
                    let c = point(column, row + 1), d = point(column + 1, row + 1)
                    addTriangle([a, b, c], inward: inward)
                    addTriangle([b, d, c], inward: inward)
                }
            }
        }

        // Finer than the sky's, so the clouds keep their shape.
        let steps = 32, rows = 24
        for start in stride(from: Float(0), to: HorizonPlan.perimeter, by: 2 * half) {
            let corner = start + half
            let inward = HorizonPlan.wallSpot(around: corner + half).wall.inward
            addGrid(columns: steps, rows: rows, inward: inward) { column, row in
                HorizonPlan.wallPoint(around: corner + Float(column) / Float(steps) * 2 * half, height: Float(row) / Float(rows) * top)
            }
        }
        addGrid(columns: steps, rows: steps, inward: [0, -1, 0]) { column, row in
            [-half + Float(column) / Float(steps) * 2 * half, top, -half + Float(row) / Float(steps) * 2 * half]
        }

        var descriptor = MeshDescriptor(name: "Clouds")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        descriptor.primitives = .triangles((0..<UInt32(positions.count)).map { $0 })
        return try? MeshResource.generate(from: [descriptor])
    }

    /// A grey image, `value(column, row)` from 0 to 1 for each pixel, from
    /// the top row down, as a texture.
    nonisolated static func makeGrey(width: Int, height: Int, value: (Int, Int) -> Float) -> TextureResource? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let level = UInt8(max(0, min(1, value(column, row))) * 255)
                let index = (row * width + column) * 4
                pixels[index] = level
                pixels[index + 1] = level
                pixels[index + 2] = level
            }
        }
        guard let image = makeImage(pixels, width: width, height: height) else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .raw, mipmapsMode: .none))
    }

    // MARK: Stars

    /// About 2,000 stars all round the sky, by the way each is seen from the
    /// middle of the lot at midnight, and how big it looks, in radians: big
    /// enough to show on the walls from across the lot, too.
    nonisolated static let starField: [(direction: SIMD3<Float>, size: Float)] = {
        var random = SceneryRandom(seed: 3)
        return (0..<2000).map { _ in
            let up = random.next(in: -1...1), angle = random.next(in: 0...(2 * .pi))
            let across = (1 - up * up).squareRoot()
            let direction = SIMD3<Float>(across * sin(angle), up, across * cos(angle))
            let size = random.next(in: 0...1) < 0.07 ? random.next(in: 0.0065...0.0095) : random.next(in: 0.003...0.0055)
            return (direction, size)
        }
    }()

    /// The stars, turned by `turn` round the sky's pole, painted on the sky
    /// as little squares, in `Sky.twinkleGroups` parts, one for each group
    /// that twinkles together. Those under the walls' tops show between the
    /// world painted on them; those under the horizon are left out.
    nonisolated static func makeStars(turn: simd_quatf) -> MeshResource? {
        var batch = MeshBatch(parts: Sky.twinkleGroups)
        for (index, star) in starField.enumerated() {
            let direction = turn.act(star.direction)
            guard direction.y > 0.02 else { continue }
            let (point, inward) = HorizonPlan.skyPoint(direction: direction)
            let size = star.size * simd_distance(point, HorizonPlan.skyCentre)
            let centre = point + inward * starInset
            let side = simd_normalize(simd_cross(inward, abs(inward.y) < 0.9 ? [0, 1, 0] : [1, 0, 0])) * size / 2
            let other = simd_cross(inward, side)
            batch.addQuad(centre - side - other, centre + side - other, centre + side + other, centre - side + other, awayFrom: centre - inward, part: index % Sky.twinkleGroups)
        }
        return batch.makeMesh(named: "Stars")
    }

    // MARK: Shooting stars

    /// How thick a shooting star's streak looks, in radians, from the
    /// middle of the lot.
    nonisolated static let shootingStarWidth: Float = 0.004

    /// A shooting star's streak: a thin strip of length 1 along x, brightest
    /// at its head (+x) and fading away along its tail, laid along its path
    /// on the sky by `streak`. `DaySystem` shows it while one flies.
    private static func makeShootingStar() -> ModelEntity {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: PlatformColor(SIMD3(0.95, 0.97, 1)))
        material.writesDepth = false
        let width = 64, height = 8
        let falloff = makeGrey(width: width, height: height) { column, row in
            let along = (Float(column) + 0.5) / Float(width) // 0 at the end of its tail, 1 at its head
            let across = abs((Float(row) + 0.5) / Float(height) * 2 - 1)
            return along * along * (1 - across * across)
        }
        if let falloff {
            material.blending = .transparent(opacity: .init(scale: 0, texture: .init(falloff)))
        }
        let star = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [material])
        star.name = "Shooting star"
        star.isEnabled = false
        return star
    }

    /// Lays a shooting star's streak on the sky, from the end of its tail,
    /// seen in `tail` from the middle of the lot, to its head, seen in
    /// `head`, just in front of the stars.
    nonisolated static func streak(_ star: Entity, from tail: SIMD3<Float>, to head: SIMD3<Float>) {
        let (point, inward) = HorizonPlan.skyPoint(direction: head)
        let end = HorizonPlan.skyPoint(direction: tail).point
        // Flat on the sky where its head is.
        let toward = (point - end) - inward * simd_dot(point - end, inward)
        let length = simd_length(toward)
        guard length > 1e-5 else { return }
        let along = toward / length
        star.position = point + inward * starInset - along * (length / 2)
        star.orientation = simd_quatf(simd_float3x3(along, simd_cross(inward, along), inward))
        star.scale = [length, shootingStarWidth * simd_distance(point, HorizonPlan.skyCentre), 1]
    }
}

/// The sky's parts, for `DaySystem` to keep in step with the time of day.
struct SkyComponent: Component {
    /// The time of day the sky shows: the lot's day for the usage window,
    /// easing over to a new one when it changes.
    var clock: SkyClock
    /// The light from the sun by day, which casts the shadows.
    let sunlight: DirectionalLight
    /// The dim blue light from the moon by night.
    let moonlight: DirectionalLight
    /// The sky's colours, drawn again as the day goes on.
    let gradient: TextureResource?
    let sun: ModelEntity
    /// The soft halo round the sun.
    let sunHalo: ModelEntity
    let moon: ModelEntity
    /// The soft glow round the moon.
    let moonGlow: ModelEntity
    let stars: ModelEntity
    /// The streak of a shooting star, shown while one flies.
    let shootingStar: ModelEntity
    /// When the shooting stars fly, and the one in the sky.
    var shootingStars = ShootingStars()
    let clouds: ModelEntity
    /// The soft light from all round, and what it comes from by day and by
    /// night, which it blends between.
    let ambience: Entity
    let dayAmbience: EnvironmentResource?
    let nightAmbience: EnvironmentResource?
    /// When the sky was last brought up to date.
    var updated: Date?
    /// How far round the stars were turned when they were last painted.
    var starTurn: Float?
}
