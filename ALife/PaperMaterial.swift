import Metal
import RealityKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the lot is made of: paper. Everything in the light is matte card in
/// its colour, with a fine grain of fibres that catches the light; glass is
/// tracing paper; and what glows, such as the neon, the lanterns and the
/// signs, is paper lit from inside, in its colour. The surface shaders for
/// it are in `Paper.metal`. Where they can't be had, as in the Simulator,
/// everything is drawn in the plain materials it had before paper.
enum PaperMaterial {
    /// Whether the lot is made of paper. Turn it off, before the lot is
    /// built, to draw everything in the plain materials it had before.
    static var isEnabled = true

    /// Card in `color`, for anything lit by the sun, the moon and the lamps.
    /// The higher its `roughness`, the more matte the card; it is always
    /// fairly matte, and never metallic. Without paper, it is a plain
    /// material with this `roughness`, metallic if `isMetallic`.
    static func lit(_ color: PlatformColor, roughness: Float = 0.75, isMetallic: Bool = false) -> any Material {
        let card = makePaper(for: Key(.lit, color, roughness: roughness), shader: shaders?.lit, lightingModel: .lit) { paper in
            paper.roughness.scale = 0.86 + 0.14 * min(max(roughness, 0), 1)
            paper.specular.scale = 0.25
        }
        if let card { return card }
        return SimpleMaterial(color: color, roughness: .float(roughness), isMetallic: isMetallic)
    }

    /// Tracing paper, a little frosted, tinted `color`, for glass you can
    /// see through. Without paper, it is the glass the office and the
    /// restaurants had before: shiny, a little blue and mostly clear.
    static func tracingPaper(_ color: PlatformColor) -> any Material {
        let frosted = color.mixed(with: .white, by: 0.4)
        let tracing = makePaper(for: Key(.tracing, color), shader: shaders?.lit, lightingModel: .lit) { paper in
            paper.baseColor.tint = frosted
            paper.roughness.scale = 0.9
            paper.specular.scale = 0.3
            paper.blending = .transparent(opacity: .init(floatLiteral: 0.32))
        }
        if let tracing { return tracing }
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: color)
        glass.roughness = 0.05
        glass.metallic = 0.5
        glass.blending = .transparent(opacity: 0.2)
        return glass
    }

    /// Paper lit from inside in `color`, unlit by anything else, for what
    /// glows. Without paper, it is a plain unlit material in `color`.
    static func unlit(_ color: PlatformColor) -> any Material {
        let glowing = makePaper(for: Key(.glow, color), shader: shaders?.glow, lightingModel: .unlit) { _ in }
        if let glowing { return glowing }
        return UnlitMaterial(color: color)
    }

    /// `existing`, glowing in `color` now, for what changes colour as the
    /// day goes by: the world on the walls and the city's windows. Paper is
    /// only given a new colour, rather than made again; anything else is
    /// made again, as `unlit(_:)` would make it.
    static func unlit(_ color: PlatformColor, replacing existing: (any Material)?) -> any Material {
        if var paper = existing as? CustomMaterial {
            paper.baseColor.tint = color
            return paper
        }
        return unlit(color)
    }

    // MARK: Making paper

    /// The surface shaders in `Paper.metal`, loaded once, or `nil` if they
    /// can't be had. RealityKit's custom materials don't draw in the
    /// Simulator, so there it never tries.
    private static let shaders: (lit: CustomMaterial.SurfaceShader, glow: CustomMaterial.SurfaceShader)? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else { return nil }
        return (
            lit: CustomMaterial.SurfaceShader(named: "paperLitSurface", in: library),
            glow: CustomMaterial.SurfaceShader(named: "paperGlowSurface", in: library)
        )
        #endif
    }()

    /// Whether paper could be made, until it once couldn't.
    private static var isAvailable = true

    /// The paper made so far, one for each kind and colour (and roughness),
    /// so the same paper is shared rather than made again.
    private static var made: [Key: CustomMaterial] = [:]

    /// The paper for `key`, made with `shader` and set up by `setUp` with
    /// its colour in place, or `nil` if paper is off or can't be had.
    private static func makePaper(
        for key: Key, shader: CustomMaterial.SurfaceShader?, lightingModel: CustomMaterial.LightingModel,
        _ setUp: (inout CustomMaterial) -> Void
    ) -> CustomMaterial? {
        guard isEnabled, isAvailable, let shader else { return nil }
        if let paper = made[key] { return paper }
        do {
            var paper = try CustomMaterial(surfaceShader: shader, lightingModel: lightingModel)
            paper.baseColor.tint = key.color
            paper.metallic.scale = 0
            setUp(&paper)
            made[key] = paper
            return paper
        } catch {
            isAvailable = false // so it doesn't try again for everything on the lot
            return nil
        }
    }

    /// Which paper: its kind, its colour to within a 255th, and its roughness.
    private struct Key: Hashable {
        enum Kind: Hashable {
            case lit, tracing, glow
        }

        let kind: Kind
        let rgba: SIMD4<UInt16>
        let roughness: UInt16
        /// The colour itself, which doesn't take part in telling papers apart.
        let color: PlatformColor

        init(_ kind: Kind, _ color: PlatformColor, roughness: Float = 0) {
            self.kind = kind
            self.color = color
            self.rgba = Self.parts(of: color)
            self.roughness = UInt16((min(max(roughness, 0), 1) * 255).rounded())
        }

        static func == (a: Key, b: Key) -> Bool {
            a.kind == b.kind && a.rgba == b.rgba && a.roughness == b.roughness
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(kind)
            hasher.combine(rgba)
            hasher.combine(roughness)
        }

        /// `color`'s red, green, blue and alpha in 255ths, up to 255 times over
        /// for the brighter-than-white colours the sky can have.
        private static func parts(of color: PlatformColor) -> SIMD4<UInt16> {
            #if os(macOS)
            let color = color.usingColorSpace(.sRGB) ?? color
            #endif
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            func part(_ value: CGFloat) -> UInt16 {
                UInt16((min(max(value, 0), 255) * 255).rounded())
            }
            return SIMD4(part(red), part(green), part(blue), part(alpha))
        }
    }
}
