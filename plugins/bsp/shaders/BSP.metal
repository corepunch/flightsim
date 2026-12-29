#include <metal_stdlib>
using namespace metal;

// 36-byte cooked BSP row: position (12), normal (4), diffuse UV (8),
// atlas UV (8), vertex color (4). The atlas channel remains full float.
struct BSPVertex {
    packed_float3 position;
    char4 normal;
    packed_float2 diffuseUV;
    packed_float2 atlasUV;
    uchar4 color;
};
static_assert(sizeof(BSPVertex)==36, "BSP vertex layout");

struct BSPNode {
    float4x4 view;
    float4x4 clip;
};

struct BSPFragmentParameters {
    float4 tint;
    float4 emission;
    float4 effectPosition;
    float4 effectColor;
    float4 fogBounds;
};

struct BSPVarying {
    float4 position [[position]];
    float3 viewPosition;
    float3 viewNormal;
    float2 diffuseUV;
    float2 atlasUV;
    float4 color;
    float2 fogDeck;
};

vertex BSPVarying bspVertex(const device BSPVertex *vertices [[buffer(0)]],
                            constant BSPNode &node [[buffer(1)]],
                            uint vertexID [[vertex_id]]) {
    BSPVertex row = vertices[vertexID];
    float3 position = float3(row.position);
    float3 normal = float4(row.normal).xyz / 127.0;

    BSPVarying out;
    float4 worldPosition = float4(position, 1.0);
    out.position = node.clip * worldPosition;
    out.viewPosition = (node.view * worldPosition).xyz;
    float3x3 viewRotation = float3x3(node.view[0].xyz, node.view[1].xyz, node.view[2].xyz);
    out.viewNormal = viewRotation * normal;
    out.diffuseUV = row.diffuseUV;
    out.atlasUV = row.atlasUV;
    out.color = float4(row.color) / 255.0;
    out.fogDeck = position.xz;
    return out;
}

fragment float4 bspFragment(BSPVarying in [[stage_in]],
                            constant BSPFragmentParameters &parameters [[buffer(0)]],
                            texture2d<float> baseTexture [[texture(0)]],
                            texture2d<float> lightmapTexture [[texture(1)]],
                            texture2d<float> emissionTexture [[texture(2)]],
                            texture2d<float> fogTexture [[texture(3)]],
                            sampler baseSampler [[sampler(0)]]) {
    constexpr sampler surfaceSampler(filter::linear, address::clamp_to_edge);
    constexpr sampler fogSampler(filter::linear, address::clamp_to_zero);

    float4 base = baseTexture.sample(baseSampler, in.diffuseUV) * in.color;
    if (parameters.tint.a > 0.0 && base.a < parameters.tint.a) {
        discard_fragment();
    }

    float3 lightmap = lightmapTexture.sample(surfaceSampler, in.atlasUV).rgb;
    float3 movingLight = float3(0.0);
    if (parameters.effectPosition.w > 0.0) {
        float3 delta = parameters.effectPosition.xyz - in.viewPosition;
        float distanceSquared = dot(delta, delta);
        float radiusSquared = parameters.effectPosition.w * parameters.effectPosition.w;
        float attenuation = max(0.0, 1.0 - distanceSquared / radiusSquared);
        float3 n = in.viewNormal * rsqrt(max(dot(in.viewNormal,in.viewNormal), 1.e-8f));
        float lambert = max(0.0, dot(n, delta) * rsqrt(max(distanceSquared, 0.01)));
        movingLight = min(float3(1.65), parameters.effectColor.rgb * (attenuation * attenuation * lambert));
    }

    float3 diffuse = base.rgb * parameters.tint.rgb * (lightmap + movingLight);
    float3 emission = parameters.emission.xyz;
    if (parameters.emission.w > 0.0) {
        emission += emissionTexture.sample(baseSampler, in.diffuseUV).rgb * parameters.emission.w;
    }
    float3 color = diffuse + emission;

    if (parameters.fogBounds.z > 0.0) {
        float2 fogUV = (in.fogDeck - parameters.fogBounds.xy) * parameters.fogBounds.zw;
        float sight = fogTexture.sample(fogSampler, fogUV).r;
        float grey = dot(color, float3(0.2126, 0.7152, 0.0722));
        float3 memory = float3(0.65, 0.82, 1.0) * grey;
        float3 terrain = mix(memory, color, smoothstep(0.33, 1.0, sight));
        color = mix(float3(0.003, 0.006, 0.010), terrain, sight);
    }
    return float4(color, base.a);
}
