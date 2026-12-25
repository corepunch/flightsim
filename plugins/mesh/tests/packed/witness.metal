#include <metal_stdlib>
using namespace metal;
struct Params { int4 origin; int4 tile; float4 camera; };
struct Readback { float4 position; float4 normal; float4 uv; float4 rgba; uint4 meta; };
struct Out { float4 clip [[position]]; float4 color; float2 uv; };
struct Lit { ushort3 p [[attribute(0)]]; float3 n [[attribute(1)]]; ushort2 uv [[attribute(2)]]; float4 c [[attribute(3)]]; };
struct Baked { ushort3 p [[attribute(0)]]; ushort2 uv [[attribute(2)]]; float4 c [[attribute(3)]]; };
struct WideLit { ushort3 p [[attribute(0)]]; float3 n [[attribute(1)]]; float2 uv [[attribute(2)]]; float4 c [[attribute(3)]]; };
struct WideBaked { ushort3 p [[attribute(0)]]; float2 uv [[attribute(2)]]; float4 c [[attribute(3)]]; };
struct Metadata { ushort3 p [[attribute(0)]]; ushort2 uv [[attribute(2)]]; uint data [[attribute(3)]]; };
struct Reference { float3 p [[attribute(0)]]; float3 n [[attribute(1)]]; float2 uv [[attribute(2)]]; float4 c [[attribute(3)]]; uint data [[attribute(4)]]; };
static float3 position(ushort3 p,constant Params &s){ return float3(int3(p)+s.origin.xyz)/512.f; }
static float2 texcoord(ushort2 q,constant Params &s) {
    return s.tile.z==1?float2(q)/65535.f:float2(int2(q)+s.tile.xy*2048)/2048.f;
}
static float4 payload(float4 c,constant Params&s){return s.tile.w==2?float4(c.xxx,1):c;}
static Out output(float3 p,float3 n,float2 uv,float4 c,uint meta,bool lit,constant Params &s,device Readback*r,uint id){
    r[id].position=float4(p,1);r[id].normal=float4(n,0);r[id].uv=float4(uv,0,0);r[id].rgba=c;r[id].meta=uint4(meta,0,0,0);
    float4 color=c;
    if(s.tile.w==3) color=float4(float(meta&255u)/255,0.65f,0.85f,1);
    if(lit) color.rgb*=0.3f+0.7f*max(dot(normalize(n),normalize(float3(0.35,0.85,0.2))),0.f);
    Out out;out.clip=float4((p.x-s.camera.x)*s.camera.z,(p.y-s.camera.y)*s.camera.w,0.5f+p.z*.01f,1);
    out.uv=uv;out.color=color;return out;
}
vertex Out litVertex(Lit v [[stage_in]],constant Params&s [[buffer(1)]],device Readback*r [[buffer(2)]],uint id [[vertex_id]]){
    return output(position(v.p,s),v.n,texcoord(v.uv,s),payload(v.c,s),0,true,s,r,id);
}
vertex Out bakedVertex(Baked v [[stage_in]],constant Params&s [[buffer(1)]],device Readback*r [[buffer(2)]],uint id [[vertex_id]]){
    return output(position(v.p,s),float3(0),texcoord(v.uv,s),payload(v.c,s),0,false,s,r,id);
}
vertex Out wideLitVertex(WideLit v [[stage_in]],constant Params&s [[buffer(1)]],device Readback*r [[buffer(2)]],uint id [[vertex_id]]){
    return output(position(v.p,s),v.n,v.uv,payload(v.c,s),0,true,s,r,id);
}
vertex Out wideBakedVertex(WideBaked v [[stage_in]],constant Params&s [[buffer(1)]],device Readback*r [[buffer(2)]],uint id [[vertex_id]]){
    return output(position(v.p,s),float3(0),v.uv,payload(v.c,s),0,false,s,r,id);
}
vertex Out metaVertex(Metadata v [[stage_in]],constant Params&s [[buffer(1)]],device Readback*r [[buffer(2)]],uint id [[vertex_id]]){
    return output(position(v.p,s),float3(0),texcoord(v.uv,s),float4(0),v.data,false,s,r,id);
}
vertex Out referenceVertex(Reference v [[stage_in]],constant Params&s [[buffer(1)]],device Readback*r [[buffer(2)]],uint id [[vertex_id]]){
    return output(v.p,s.origin.w!=0?v.n:float3(0),v.uv,s.tile.w==3?float4(0):v.c,s.tile.w==3?v.data:0,s.origin.w!=0,s,r,id);
}
fragment float4 surface(Out i [[stage_in]],texture2d<float> tex [[texture(0)]]) {
    constexpr sampler repeat(coord::normalized,address::repeat,filter::linear);
    return float4(i.color.rgb * tex.sample(repeat,i.uv).rgb,1);
}
