#include <metal_stdlib>
using namespace metal;
#include <SceneKit/scn_metal>
// One minimal immutable program, no generated material source or function
// constants. This tiny ownership probe exercises the same documented native
// vertex and uniform/texture binding boundary as the real BSP candidate.
struct ProbeVertex{
    float3 position [[attribute(SCNVertexSemanticPosition)]];
    float2 uv [[attribute(SCNVertexSemanticTexcoord0)]];
    float4 color [[attribute(SCNVertexSemanticColor)]];
};
struct ProbeNode { float4x4 modelViewProjectionTransform; };
struct ProbeOut {float4 position [[position]];float2 uv;float4 color;};
struct ProbeMaterial {float4 tint;};
vertex ProbeOut fixedProbeVertex(ProbeVertex in [[stage_in]],constant ProbeNode &scn_node [[buffer(1)]]){
    return {scn_node.modelViewProjectionTransform*float4(in.position,1),in.uv,in.color};
}
fragment float4 fixedProbeFragment(ProbeOut in [[stage_in]],constant ProbeMaterial &probeMaterial [[buffer(2)]],
                                  texture2d<float> probeTexture [[texture(0)]]){
    constexpr sampler image(filter::nearest,address::clamp_to_edge);
    return probeTexture.sample(image,in.uv)*in.color*probeMaterial.tint;
}
