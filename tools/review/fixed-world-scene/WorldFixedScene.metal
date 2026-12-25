#include <metal_stdlib>
using namespace metal;
#include <SceneKit/scn_metal>

// SceneKit bridge for the same fixed-function semantics. One shared program
// object binds the engine's immutable compiled library. SceneKit keeps actual
// native depth/stencil/actor/transparent ordering; no node-delegate draw or
// separately uploaded duplicate vertex/index buffer is required by this path.
struct WorldSceneVertex {
    float3 position [[attribute(SCNVertexSemanticPosition)]];
    float3 normal [[attribute(SCNVertexSemanticNormal)]];
    float4 color [[attribute(SCNVertexSemanticColor)]];
    float2 uv [[attribute(SCNVertexSemanticTexcoord0)]];
    float2 lightUV [[attribute(SCNVertexSemanticTexcoord1)]];
};
struct WorldSceneNode {
    float4x4 modelViewProjectionTransform;
    float4x4 modelViewTransform;
    float4x4 normalTransform;
};
struct WorldSceneMaterial {
    float4 tint,values,emissionAdd;
    uint4 samplerModes; // bit0 repeat S, bit1 repeat T; existing mip-linear photos
};
struct WorldSceneFrame {float4 position,color,fogRange;};
struct WorldSceneVarying {
    float4 position [[position]];
    float2 uv,lightUV;
    float4 color;
    float3 eye,normal;
};
vertex WorldSceneVarying fixedSceneVertex(WorldSceneVertex in [[stage_in]],
                                      constant WorldSceneNode &scn_node [[buffer(1)]]) {
    WorldSceneVarying out;
    float4 p=float4(in.position,1);
    out.position=scn_node.modelViewProjectionTransform*p;
    out.eye=(scn_node.modelViewTransform*p).xyz;
    out.normal=normalize((scn_node.normalTransform*float4(in.normal,0)).xyz);
    out.uv=in.uv;out.lightUV=in.lightUV;out.color=in.color;
    return out;
}
static float4 photo(texture2d<float> texture,float2 uv,uint mode) {
    constexpr sampler rr(filter::linear,mip_filter::linear,address::repeat,max_anisotropy(16));
    constexpr sampler rc(filter::linear,mip_filter::linear,s_address::repeat,t_address::clamp_to_edge,max_anisotropy(16));
    constexpr sampler cr(filter::linear,mip_filter::linear,s_address::clamp_to_edge,t_address::repeat,max_anisotropy(16));
    constexpr sampler cc(filter::linear,mip_filter::linear,address::clamp_to_edge,max_anisotropy(16));
    constexpr sampler rr0(filter::linear,address::repeat);
    constexpr sampler rc0(filter::linear,s_address::repeat,t_address::clamp_to_edge);
    constexpr sampler cr0(filter::linear,s_address::clamp_to_edge,t_address::repeat);
    constexpr sampler cc0(filter::linear,address::clamp_to_edge);
    switch(mode){
        case 0:return texture.sample(cc0,uv);
        case 1:return texture.sample(rc0,uv);
        case 2:return texture.sample(cr0,uv);
        case 3:return texture.sample(rr0,uv);
        case 5:return texture.sample(rc,uv);
        case 6:return texture.sample(cr,uv);
        case 7:return texture.sample(rr,uv);
        default:return texture.sample(cc,uv);
    }
}
fragment float4 fixedScenePixel(WorldSceneVarying in [[stage_in]],
                               constant SCNSceneBuffer &scn_frame [[buffer(0)]],
                               constant WorldSceneMaterial &worldMaterial [[buffer(2)]],
                               constant WorldSceneFrame &worldFrame [[buffer(3)]],
                               texture2d<float> worldBase [[texture(0)]],
                               texture2d<float> worldLight [[texture(1)]],
                               texture2d<float> worldEmission [[texture(2)]]) {
    constexpr sampler lightSampler(filter::linear,address::clamp_to_edge);
    float4 reflected=photo(worldBase,in.uv,worldMaterial.samplerModes.x)*in.color*worldMaterial.tint;
    if(reflected.a<worldMaterial.values.x)discard_fragment();
    float3 light=worldLight.sample(lightSampler,in.lightUV).rgb*worldMaterial.values.z;
    if(worldFrame.position.w>0){
        float3 delta=worldFrame.position.xyz-in.eye;
        float d2=dot(delta,delta),attenuation=max(0.0,1.0-d2/(worldFrame.position.w*worldFrame.position.w));
        float lambert=max(0.0,dot(normalize(in.normal),delta)*rsqrt(max(d2,.01)));
        light+=min(float3(1.65),worldFrame.color.rgb*(attenuation*attenuation*lambert));
    }
    float3 emit=photo(worldEmission,in.uv,worldMaterial.samplerModes.y).rgb*worldMaterial.values.y+worldMaterial.emissionAdd.rgb;
    float3 rgb=reflected.rgb*light+emit;
    if(worldFrame.fogRange.y>worldFrame.fogRange.x){
        float amount=pow(saturate((length(in.eye)-worldFrame.fogRange.x)/(worldFrame.fogRange.y-worldFrame.fogRange.x)),max(.001,worldFrame.fogRange.z));
        rgb=mix(rgb,scn_frame.fogColor.rgb,amount);
    }
    return float4(rgb,reflected.a);
}
