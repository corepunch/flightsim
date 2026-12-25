#include <metal_stdlib>
using namespace metal;

// The sole basic fixed-function world program. Keep in lockstep with the
// typed WorldFixedFrame/Draw layout. No material source generation, defines,
// function constants, extra programs, or per-material pipeline construction.
struct FixedFrame {
    float4x4 viewProjection, view;
    float4 fogColor, fogRange;
    float4 effectPosition,effectColor;
};
struct FixedDraw {
    float4x4 model;
    uint4 layout, channels;
    float4 tint, values, emissionAdd;
};
struct FixedVaryings {
    float4 position [[position]];
    float2 uv, lightUV;
    float4 color;
    float3 eye,normal;
    float depth;
};
vertex FixedVaryings worldFixedVertex(uint id [[vertex_id]],
                                      const device float *vertices [[buffer(0)]],
                                      constant FixedFrame &frame [[buffer(1)]],
                                      constant FixedDraw &draw [[buffer(2)]]) {
    const device float *row=vertices+id*draw.layout.x;
    float3 pos=float3(row[draw.layout.y],row[draw.layout.y+1],row[draw.layout.y+2]);
    float4 world=draw.model*float4(pos,1);
    FixedVaryings out;
    out.position=frame.viewProjection*world;
    out.eye=(frame.view*world).xyz;
    out.depth=-out.eye.z;
    out.normal=draw.channels.y==0xffffffffu ? float3(0) :
        normalize((frame.view*draw.model*float4(row[draw.channels.y],row[draw.channels.y+1],row[draw.channels.y+2],0)).xyz);
    out.uv=float2(row[draw.layout.z],row[draw.layout.z+1]);
    out.lightUV=draw.layout.w==0xffffffffu ? float2(0.5) : float2(row[draw.layout.w],row[draw.layout.w+1]);
    out.color=draw.channels.x==0xffffffffu ? float4(1) :
        float4(row[draw.channels.x],row[draw.channels.x+1],row[draw.channels.x+2],row[draw.channels.x+3]);
    return out;
}
fragment float4 worldFixedPixel(FixedVaryings in [[stage_in]],
                                constant FixedFrame &frame [[buffer(1)]],
                                constant FixedDraw &draw [[buffer(2)]],
                                texture2d<float> base [[texture(0)]], sampler baseSampler [[sampler(0)]],
                                texture2d<float> lightmap [[texture(1)]], sampler lightSampler [[sampler(1)]],
                                texture2d<float> emission [[texture(2)]], sampler emitSampler [[sampler(2)]]) {
    float4 reflected=base.sample(baseSampler,in.uv)*in.color*draw.tint;
    if (reflected.a<draw.values.x) discard_fragment();
    float3 light=lightmap.sample(lightSampler,in.lightUV).rgb*draw.values.z;
    if (frame.effectPosition.w>0 && draw.channels.y!=0xffffffffu) {
        float3 delta=frame.effectPosition.xyz-in.eye;
        float d2=dot(delta,delta),attenuation=max(0.0,1.0-d2/(frame.effectPosition.w*frame.effectPosition.w));
        float lambert=max(0.0,dot(normalize(in.normal),delta)*rsqrt(max(d2,0.01)));
        light+=min(float3(1.65),frame.effectColor.rgb*(attenuation*attenuation*lambert));
    }
    float3 emit=emission.sample(emitSampler,in.uv).rgb*draw.values.y+draw.emissionAdd.rgb;
    float3 rgb=reflected.rgb*light+emit;
    if (frame.fogRange.w>0.5) {
        float fraction=saturate((in.depth-frame.fogRange.x)/max(.001,frame.fogRange.y-frame.fogRange.x));
        rgb=mix(rgb,frame.fogColor.rgb,pow(fraction,max(.001,frame.fogRange.z)));
    }
    return float4(rgb,reflected.a);
}
