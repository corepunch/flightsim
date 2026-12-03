#include <metal_stdlib>
using namespace metal;

// SceneKit's frame buffer begins with these matrices.
struct CloudFrame {
    float4x4 viewTransform, inverseViewTransform, projectionTransform, viewProjectionTransform;
};

struct CloudParams {
    float4 centre, size, sun, haze;
};

struct CloudVertex {
    float3 position [[attribute(0)]];
};

struct CloudFragment {
    float4 position [[position]];
    float3 local;
};

vertex CloudFragment cloudVolumeVertex(CloudVertex in [[stage_in]],
                                       constant CloudFrame &scn_frame [[buffer(0)]],
                                       constant CloudParams &cloud [[buffer(2)]]) {
    CloudFragment out;
    out.local = in.position;
    out.position = scn_frame.viewProjectionTransform * float4(in.position + cloud.centre.xyz, 1);
    return out;
}

static float2 cloudAt(texture2d<float> atlas, float3 p) {
    if (any(p < 0.0) || any(p > 1.0)) return 0.0;
    constexpr sampler atlasSampler(coord::pixel, address::clamp_to_edge, filter::linear);
    float slices = 48.0;
    float height = float(atlas.get_height()) / slices;
    float z = p.z * (slices - 1.0);
    float2 at = p.xy * float2(float(atlas.get_width()) - 1.0, height - 1.0) + 0.5;
    at.y += floor(z) * height;
    float2 lower = atlas.sample(atlasSampler, at).rg;
    float2 upper = atlas.sample(atlasSampler, at + float2(0, height)).rg;
    return mix(lower, upper, fract(z));
}

struct CloudSample {
    float4 colour [[color(0)]];
    float depth [[depth(any)]];
};

fragment CloudSample cloudVolumeFragment(CloudFragment in [[stage_in]], bool front [[front_facing]],
                                    constant CloudFrame &scn_frame [[buffer(0)]],
                                    constant CloudParams &cloud [[buffer(2)]],
                                    texture2d<float> densityAtlas [[texture(0)]]) {
    float3 origin = scn_frame.inverseViewTransform[3].xyz - cloud.centre.xyz;
    float3 ray = normalize(in.local - origin);
    float3 halfSize = cloud.size.xyz * 0.5;
    float3 inv = select(float3(-1.0), float3(1.0), ray >= 0.0) / max(abs(ray), 1e-6);
    float3 a = (-halfSize - origin) * inv, b = (halfSize - origin) * inv;
    float3 enters = min(a, b), exits = max(a, b);
    float entry = max(enters.x, max(enters.y, enters.z));
    float exit = min(exits.x, min(exits.y, exits.z));
    // Use exit faces when the near plane clips the entry surface.
    float4 entryClip = scn_frame.viewProjectionTransform * float4(origin + ray * entry + cloud.centre.xyz, 1);
    bool entryVisible = entry > 0.0 && entryClip.z >= 0.0 && entryClip.z <= entryClip.w;
    if (front != entryVisible) discard_fragment();
    entry = max(entry, 0.0);
    if (exit <= entry) discard_fragment();

    float3 invSize = 1.0 / cloud.size.xyz;
    float phase = pow(saturate(dot(ray, cloud.sun.xyz)), 8.0);
    float3 ambient = float3(0.21, 0.26, 0.34);
    float3 sunlight = float3(1.0, 0.91, 0.75) * (0.18 + 0.20 * sqrt(cloud.sun.w) + 0.08 * phase);
    float extinction = 5.0 / cloud.size.y;
    float stepLength = (exit - entry) / 32.0;
    float jitter = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715))));
    float4 sum = 0.0;
    float firstDensity = exit;
    for (int i = 0; i < 32 && sum.a < 0.99; ++i) {
        float t = entry + (float(i) + jitter) * stepLength;
        float3 p = (origin + ray * t) * invSize + 0.5;
        float2 sample = cloudAt(densityAtlas, p);
        if (sample.x < 0.005) continue;
        firstDensity = min(firstDensity, t);
        float3 colour = ambient * mix(0.76, 1.0, p.y) + sunlight * sample.y;
        float haze = 0.32 * (1.0 - exp(-t / cloud.haze.w));
        colour = mix(colour, cloud.haze.xyz, haze);
        float alpha = (1.0 - exp(-sample.x * stepLength * extinction)) * (1.0 - sum.a);
        sum += float4(colour * alpha, alpha);
    }
    if (sum.a < 0.002) discard_fragment();
    // Test against the first visible density rather than the surface of the proxy box.
    float4 hit = scn_frame.viewProjectionTransform * float4(origin + ray * firstDensity + cloud.centre.xyz, 1);
    // SceneKit blends custom shader output as premultiplied RGBA.
    return { sum, saturate(hit.z / hit.w) };
}
