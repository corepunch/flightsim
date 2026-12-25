#include <metal_stdlib>
using namespace metal;
struct Pixel {float4 c[[color(0)]];};
float4 de(float4 v){return select(v/12.92,pow((v+.055)/1.055,float4(2.4)),v>float4(.04045));}
float3 en(float3 v){v=clamp(v,0.f,1.f);return select(v*12.92,1.055*pow(v,float3(1./2.4))-.055,v>float3(.0031308));}
kernel void hudSave(imageblock<Pixel,imageblock_layout_implicit> b,threadgroup uchar4* saved[[threadgroup(0)]],ushort2 tid[[thread_position_in_threadgroup]]){float4 c=b.read(tid).c;saved[tid.y*16+tid.x]=uchar4(rint(saturate(c)*255.));Pixel z;z.c=0.;b.write(z,tid);}
kernel void hudMerge(imageblock<Pixel,imageblock_layout_implicit> b,threadgroup uchar4* saved[[threadgroup(0)]],ushort2 tid[[thread_position_in_threadgroup]]){float4 w=float4(saved[tid.y*16+tid.x])/255.;float4 h=b.read(tid).c;if(all(h==0.)){Pixel c;c.c=w;b.write(c,tid);return;}float4 L=de(h);float3 c=en(L.rgb+de(w).rgb*(1.-L.a));Pixel o;o.c=float4(c,L.a+w.a*(1.-L.a));b.write(o,tid);}

vertex float4 hudScreenTriangle(uint id [[vertex_id]]) {
    float2 xy=float2((id<<1)&2,id&2); return float4(xy*2.-1.,0.,1.);
}
// SpriteKit writes premultiplied components in its display-encoded target.
// Match the native group conversion, including coverage, before hardware blending.
fragment float4 hudLinearLayer(float4 pos [[position]], texture2d<float, access::read> layer [[texture(0)]]) {
    return de(layer.read(uint2(pos.xy)));
}
