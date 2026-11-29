#include <metal_stdlib>
using namespace metal;

// Where the iOS Simulator's SDK has no RealityKit shaders, this is left out,
// and the box simply has no outside there (see BoxShell.swift).
#if __has_include(<RealityKit/RealityKit.h>)
#include <RealityKit/RealityKit.h>

/// The outside of the lot's box, with a round hole cut in it in the middle
/// of what the camera sees, so you look in at the lot through it, and a
/// soft, dark rim round the hole, like the cut edge of a thick wall.
///
/// The custom parameter says where the hole is: xyz is the way the camera
/// looks, in the scene's space, and w is the cosine of the angle from there
/// to the hole's edge. A w over 1 cuts nothing. The test is made both ways
/// along the camera's line, so it holds whichever way round the view
/// direction is given; nothing behind the camera is drawn anyway.
[[visible]]
void boxShellSurface(realitykit::surface_parameters params)
{
    half3 color = half3(params.material_constants().base_color_tint());
    float4 cut = params.uniforms().custom_parameter();
    if (cut.w <= 1.0) {
        float3 look = normalize(params.geometry().view_direction());
        float apart = acos(clamp(abs(dot(look, cut.xyz)), 0.0, 1.0));
        float hole = acos(clamp(cut.w, -1.0, 1.0));
        if (apart < hole) {
            discard_fragment();
        }
        // Darkest right at the edge, fading out over a couple of degrees.
        float rim = 1.0 - smoothstep(hole, hole + 0.04, apart);
        color *= half(1.0 - 0.5 * rim);
    }
    params.surface().set_base_color(color);
    params.surface().set_roughness(half(0.85));
    params.surface().set_metallic(half(0.0));
}
#endif
