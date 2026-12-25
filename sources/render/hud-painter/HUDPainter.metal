#include <metal_stdlib>
using namespace metal;
#include "HUDPainter.h"

struct HUDVary {float4 position [[position]];float2 xy,uv;half4 tint;};
vertex HUDVary hudVertex(uint vertexID [[vertex_id]],uint instanceID [[instance_id]],
    const device HUDQuad *quads [[buffer(HUDInstances)]],constant HUDCanvas &canvas [[buffer(HUDProjection)]]) {
    const HUDQuad q=quads[instanceID]; const float2 edge=float2(vertexID&1,vertexID>>1);
    HUDVary v; v.xy=float2(q.x,q.y)+edge.x*float2(q.ax,q.ay)+edge.y*float2(q.bx,q.by);
    v.position=float4(v.xy*float2(2.0/canvas.width,2.0/canvas.height)-1.,0.,1.);
    v.uv=mix(float2(q.u0,q.v1),float2(q.u1,q.v0),edge);
    v.tint=half4(q.rgba&255,(q.rgba>>8)&255,(q.rgba>>16)&255,q.rgba>>24)/255.h;
    return v;
}
fragment half4 hudFragment(HUDVary v [[stage_in]],constant HUDState &s [[buffer(HUDPaintState)]],
    texture2d<half> page [[texture(HUDAtlas)]]) {
    if(any(v.xy<float2(s.clip.left,s.clip.bottom))||any(v.xy>=float2(s.clip.right,s.clip.top))) discard_fragment();
    float d=distance(v.xy,float2(s.clip.cx,s.clip.cy));
    half clip=s.clip.radius<0?1.h:half(clamp((s.clip.radius-d)/max(fwidth(d),0.0001f)+.5f,0.f,1.f));
    constexpr sampler filter(coord::normalized,address::clamp_to_edge,filter::linear);
    half4 src=half4(1);
    if(s.kind!=HUDSolid){src=page.sample(filter,v.uv);if(s.kind==HUDGlyphCoverage)src=src.rrrr;}
    return half4(src.rgb*v.tint.rgb,src.a)*(v.tint.a*clip);
}
