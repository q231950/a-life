// The paper everything on the lot is made of: surface shaders for
// RealityKit's `CustomMaterial`, which `PaperMaterial` puts on the lot.
// Each keeps its material's colour and lays a fine grain of fibres over it,
// as card and paper have.

#include <metal_stdlib>
#include <RealityKit/RealityKit.h>

using namespace metal;

/// A number from 0 to 1 that looks random, the same each time for the same
/// corner of the grain.
static inline float paperHash(float3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

/// Smooth noise from 0 to 1, changing about once a unit.
static inline float paperNoise(float3 x) {
    float3 i = floor(x);
    float3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    float a = mix(paperHash(i + float3(0, 0, 0)), paperHash(i + float3(1, 0, 0)), f.x);
    float b = mix(paperHash(i + float3(0, 1, 0)), paperHash(i + float3(1, 1, 0)), f.x);
    float c = mix(paperHash(i + float3(0, 0, 1)), paperHash(i + float3(1, 0, 1)), f.x);
    float d = mix(paperHash(i + float3(0, 1, 1)), paperHash(i + float3(1, 1, 1)), f.x);
    return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

/// How much the grain shows at `p`: fully on the lot, fading out towards
/// the far walls and the city on them, where it would only shimmer.
static inline float paperNearness(float3 p) {
    return 1.0 - smoothstep(45.0, 110.0, length(p.xz));
}

/// Short fibres, a little longer one way than the other, as in paper.
static inline float paperFibres(float3 p) {
    float3 sheared = float3(p.x * 60.0 + p.z * 14.0, p.y * 60.0 + p.x * 14.0, p.z * 60.0 + p.y * 14.0);
    return paperNoise(sheared);
}

/// The grain at `p`, from 0 to 1: fibres over a soft, cloudy unevenness.
static inline float paperGrain(float3 p) {
    float cloud = paperNoise(p * 6.0);
    float fine = paperNoise(p * 140.0 + 17.0);
    return 0.55 * paperFibres(p) + 0.25 * fine + 0.2 * cloud;
}

/// Card and paper in the light: the material's colour, a little uneven with
/// the grain, matte (its roughness from the material, which `PaperMaterial`
/// keeps high), never metallic, with fibres that catch the light and edges
/// that glow faintly, as thin card does with light behind it. Tracing paper
/// is this, see-through, its fibres a little denser in places.
[[visible]]
void paperLitSurface(realitykit::surface_parameters params)
{
    auto geometry = params.geometry();
    auto constants = params.material_constants();
    auto surface = params.surface();

    float3 p = geometry.world_position();
    float nearness = paperNearness(p);
    float grain = paperGrain(p);

    half3 tint = half3(constants.base_color_tint().rgb);
    half3 color = tint * half(1.0 + 0.1 * (grain - 0.5) * nearness);
    surface.set_base_color(color);

    // The fibres tilt the surface a little: how the fibres change across a
    // short step each way, turned into the surface's own directions.
    float delta = 0.004;
    float here = paperFibres(p);
    float3 change = float3(
        paperFibres(p + float3(delta, 0, 0)) - here,
        paperFibres(p + float3(0, delta, 0)) - here,
        paperFibres(p + float3(0, 0, delta)) - here
    );
    float strength = 0.5 * nearness;
    float3 bump = float3(-strength * dot(change, geometry.tangent()), -strength * dot(change, geometry.bitangent()), 1.0);
    surface.set_normal(normalize(bump));

    surface.set_roughness(half(constants.roughness_scale()));
    surface.set_metallic(half(0.0));
    surface.set_specular(half(constants.specular_scale()));

    // A faint glow at the edges, as seen side on.
    float facing = abs(dot(normalize(geometry.normal()), normalize(geometry.view_direction())));
    float rim = pow(1.0 - facing, 3.0) * 0.04;
    surface.set_emissive_color(color * half(rim));

    float opacity = float(constants.opacity_scale()) * (0.9 + 0.2 * grain);
    surface.set_opacity(half(saturate(opacity)));
}

/// Paper lit from inside, for what glows: the neon, the lanterns, the signs
/// and the windows. It keeps its colour, unlit, with the grain showing
/// through a little darker.
[[visible]]
void paperGlowSurface(realitykit::surface_parameters params)
{
    auto constants = params.material_constants();
    auto surface = params.surface();

    float3 p = params.geometry().world_position();
    float grain = 0.6 * paperFibres(p) + 0.4 * paperNoise(p * 6.0);
    float shade = 1.0 - 0.1 * grain * paperNearness(p);

    half3 tint = half3(constants.base_color_tint().rgb);
    surface.set_base_color(tint * half(shade));
    surface.set_opacity(half(constants.opacity_scale()));
}
