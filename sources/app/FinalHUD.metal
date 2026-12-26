#include <metal_stdlib>
using namespace metal;

// These two pipelines are compiled into one shared metallib. There are no
// material variants and no source compilation in the game. The existing
// SpriteKit draw list is encoded between these tile commands.
struct HUDPixel {
    float4 color [[color(0)]];
};

constant uint kTileWidth = 16;

inline float4 linearFromSRGB(float4 encoded) {
    return select(encoded / 12.92f, pow((encoded + .055f) / 1.055f, float4(2.4f)),
                  encoded > float4(.04045f));
}

inline float3 sRGBFromLinear(float3 linear) {
    linear = saturate(linear);
    return select(linear * 12.92f, 1.055f * pow(linear, float3(1.f / 2.4f)) - .055f,
                  linear > float3(.0031308f));
}

kernel void hudSave(imageblock<HUDPixel, imageblock_layout_implicit> pixels,
                    threadgroup uchar4 *world [[threadgroup(0)]],
                    ushort2 tileXY [[thread_position_in_threadgroup]]) {
    const uint index = tileXY.y * kTileWidth + tileXY.x;
    world[index] = uchar4(rint(saturate(pixels.read(tileXY).color) * 255.f));
    HUDPixel transparent;
    transparent.color = 0.f;
    pixels.write(transparent, tileXY);
}

kernel void hudMerge(imageblock<HUDPixel, imageblock_layout_implicit> pixels,
                     threadgroup uchar4 *saved [[threadgroup(0)]],
                     ushort2 tileXY [[thread_position_in_threadgroup]]) {
    const float4 world = float4(saved[tileXY.y * kTileWidth + tileXY.x]) / 255.f;
    const float4 hud = pixels.read(tileXY).color;
    HUDPixel result;
    if (all(hud == 0.f)) {
        result.color = world; // Don't round-trip untouched color through a transfer function.
    } else {
        // SceneKit converts all four display-encoded HUD components before
        // linear premultiplied composition, including the edge coverage.
        const float4 foreground = linearFromSRGB(hud);
        const float3 rgb = foreground.rgb + linearFromSRGB(world).rgb * (1.f - foreground.a);
        result.color = float4(sRGBFromLinear(rgb), foreground.a + world.a * (1.f - foreground.a));
    }
    pixels.write(result, tileXY);
}

vertex float4 hudFallbackVertex(uint vertexID [[vertex_id]]) {
    return float4(vertexID == 1 ? 3.f : -1.f, vertexID == 2 ? 3.f : -1.f, 0.f, 1.f);
}

fragment float4 hudFallbackFragment(float4 position [[position]],
                                    texture2d<float, access::read> overlay [[texture(0)]]) {
    const float4 hud = overlay.read(uint2(position.xy));
    if (all(hud == 0.f)) discard_fragment();
    return linearFromSRGB(hud);
}
