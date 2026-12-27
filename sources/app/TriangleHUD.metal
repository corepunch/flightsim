#include <metal_stdlib>
using namespace metal;
struct HUDVertex { float2 point; ushort2 uv; uint rgba; };
struct HUDDraw { float4 linear; float2 offset; uint color,mesh; };
struct HUDFragment {
    float4 position [[position]];
    float2 uv;
    half4 color;
    uint mode [[flat]];
};
vertex HUDFragment hudTriangleVertex(uint index [[vertex_id]], const device HUDVertex *stream [[buffer(0)]],
                                      constant float2 &size [[buffer(1)]], constant HUDDraw &draw [[buffer(2)]]) {
    HUDVertex v;
    if(draw.mesh) {
        float2 p=reinterpret_cast<const device float2 *>(stream)[index];
        v.point=draw.linear.xy*p.x+draw.linear.zw*p.y+draw.offset;
        v.uv=ushort2(65535,0);
        v.rgba=draw.color;
    } else v=stream[index];
    HUDFragment out;
    out.position=float4(v.point*2.0f/size-1.0f,0,1);
    out.uv=float2(v.uv.x & 32767,v.uv.y)/float2(32766,65535);
    out.mode=v.uv.x==65535 ? 0u : (v.uv.x>=32768 ? 2u : 1u);
    float4 color=float4(v.rgba>>24,(v.rgba>>16)&255,(v.rgba>>8)&255,v.rgba&255)/255.0f;
    float3 c=color.rgb;
    out.color=half4(half3(select(pow((c+0.055f)/1.055f,float3(2.4f)),c/12.92f,c<=0.04045f)),half(color.a));
    return out;
}
fragment half4 hudTriangleFragment(HUDFragment in [[stage_in]], texture2d<half> glyphs [[texture(0)]],
                                   texture2d<half> photo [[texture(1)]]) {
    constexpr sampler linearFilter(coord::normalized, address::clamp_to_edge, filter::linear);
    half4 color=in.color;
    if (in.mode==1) color.a*=glyphs.sample(linearFilter,in.uv).r;
    else if (in.mode==2) color*=photo.sample(linearFilter,in.uv);
    return color;
}
