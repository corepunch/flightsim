#include <metal_stdlib>
using namespace metal;
#include "RailInstances.h"
#include "RailCover.h"

// The output is simultaneously SceneKit's pick surface and the vertex
// stream for its lit and shadow passes. No intermediate float mesh.
struct RailSurface {
    packed_float3 position;
    packed_float2 uv;
};
static_assert(sizeof(RailSurface)==20, "MeshPickableVertex ABI");

// Map each corner to its own texel in the section's 16-bit address
// space. Flat attributes preserve hard edges and independent UV seams.
struct RailCorner {
    float4 address [[position]];
    float size [[point_size]];
    float3 world [[flat]];
    float2 uv [[flat]];
    uint index [[flat]];
};

vertex RailCorner railSurface(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                              device const RailInstance *instances [[buffer(0)]]) {
    const RailInstance m=instances[instanceID];
    uint3 d=uint3(m.grid.xyz);
    uint sides=(d.y+1)*(d.z+1), flats=(d.z+1)*(d.x+1);
    uint v=vertexID;
    uint axis=0;
    float4 normal=m.x, u=m.y, w=m.z;
    if(v>=2*sides) {
        v-=2*sides;
        axis=1; normal=m.y; u=m.z; w=m.x;
        if(v>=2*flats) {
            v-=2*flats;
            axis=2; normal=m.z; u=m.x; w=m.y;
        }
    }
    uint columns=d[(axis+1)%3], rows=d[(axis+2)%3];
    uint count=(columns+1)*(rows+1);
    bool reverse=v>=count;
    if(reverse) {
        normal.xyz=-normal.xyz;
        u.xyz=-u.xyz;
        v-=count;
    }
    float a=float(v%(columns+1))*u.w/float(columns);
    float b=float(v/(columns+1))*w.w/float(rows);
    float3 origin=m.center.xyz+(normal.xyz*normal.w-u.xyz*u.w-w.xyz*w.w)*.5f;
    float3 p=origin+u.xyz*a+w.xyz*b;
    float2 uv=float2(a,b);
    uint mode=m.grid.w;
    if(mode==RailCurve) {
        // Blend the transverse frames shared with the adjacent spans.
        float t=RailCurveWeight(axis==0,reverse,v%(columns+1),v/(columns+1),columns,rows);
        float2 across=m.across.xy+(m.across.zw-m.across.xy)*t;
        p.xz+=(across-m.x.xz)*RailCurveOffset(axis==0,reverse,b,m.x.w);
    } else if(axis==0 && mode==RailWallUV) {
        float s=b/w.w, t=a/u.w;
        uv=reverse ? float2(s,(1+t)*.5f) : float2(1-s,(1-t)*.5f);
    } else if(axis==0 && mode==RailTileUV) uv=uv.yx;
    uint i=m.first+vertexID;
    float2 pixel=float2(i&255u,i>>8)+.5f;
    float4 address=float4(pixel.x/128-1,1-pixel.y/128,0,1);
    return {address,1.f,p,uv,i};
}

// The attachment is transient. Only the tightly packed surface survives.
fragment float railStore(RailCorner in [[stage_in]], device RailSurface *surface [[buffer(0)]]) {
    surface[in.index]={packed_float3(in.world),packed_float2(in.uv)};
    return 1.f;
}
