#include <metal_stdlib>
using namespace metal;

// All spans are in metres or authored UV units. Mesh rows are aligned to
// two bytes. Float channels are only used in four-byte-aligned records.
// Exact RCPMeshHeader at byte zero of the immutable geometry buffer.
struct PackedDecode {
    packed_float3 low,extent;
    packed_float2 uvLow,uvExtent;
    uint vertices,indexBytes;
    ushort partCount;
    uchar stride,flags;
};
static_assert(sizeof(PackedDecode)==52, "Invalid city mesh header");

static float3 fetchPosition(device const uchar *p,constant PackedDecode& d) {
    float3 q=float3(*reinterpret_cast<device const packed_ushort3 *>(p));
    return fma(q*(1.f/65535.f),float3(d.extent),float3(d.low));
}

static float2 fetchUV(device const uchar *p,constant PackedDecode& d) {
    if (d.flags&1) return *reinterpret_cast<device const packed_float2 *>(p+12);
    float2 q=float2(*reinterpret_cast<device const packed_ushort2 *>(p+10));
    return fma(q*(1.f/65535.f),float2(d.uvExtent),float2(d.uvLow));
}

static float4 fetchColor(device const uchar *rows,device const uchar *p,constant PackedDecode& d) {
    if (d.flags&2) return float4(1);
    device const uchar *end=p+d.stride;
    if (d.flags&64) {
        ushort code=*reinterpret_cast<device const ushort *>(p+((d.flags&1) ? 10 : 14));
        uint bytes=(d.flags&8) ? 16 : (d.flags&4) ? 8 : 4;
        end=rows+d.vertices*d.stride+(uint(code)+1)*bytes;
    }
    if (d.flags&4) return float4(*reinterpret_cast<device const packed_half4 *>(end-8));
    if (d.flags&8) return *reinterpret_cast<device const packed_float4 *>(end-16);
    if (d.flags&16) return float4(*reinterpret_cast<device const packed_uchar4 *>(end-4))/255.f;
    float value=float(p[9])/255.f;
    if (d.flags&32) return float4(float3(value),1);
    return float4(value,0,0,1);
}

vertex float4 probeDepth(uint i [[vertex_id]],device const uchar *rows [[buffer(0)]],
                         constant float4x4& clip [[buffer(1)]],constant PackedDecode& d [[buffer(3)]]) {
    return clip*float4(fetchPosition(rows+i*d.stride,d),1);
}
// Match the two transforms in cityVertex. Combining them on the CPU can
// change sample coverage at building edges. Building rows are in world space.
vertex float4 cityDepth(uint i [[vertex_id]],device const uchar *rows [[buffer(0)]],
                        constant float4x4& view [[buffer(1)]],constant float4x4& projection [[buffer(2)]],
                        constant PackedDecode& d [[buffer(3)]]) {
    float4 v=view*float4(fetchPosition(rows+i*d.stride,d),1);
    return projection*v;
}

// A finite cap below the active ground keeps extruded sides small on
// screen, even for narrow casters near the camera.
vertex float4 volumeVertex(uint i [[vertex_id]],device const packed_float3 *points [[buffer(0)]],
                           constant float4x4& clip [[buffer(1)]],constant float4& extrusion [[buffer(2)]]) {
    float3 p=float3(points[i>>1]);
    if (i&1) p-=max(0.f,p.y-extrusion.w)*extrusion.xyz;
    return clip*float4(p,1);
}
vertex float4 resolveVertex(uint i [[vertex_id]]) {
    return float4(i==1 ? 3.f : -1.f,i==2 ? 3.f : -1.f,0,1);
}
struct ShadowResult { half4 color [[color(0)]]; half coverage [[color(3)]]; };
fragment ShadowResult resolveShadow(half4 shaded [[color(1)]]) {
    return {shaded,1.h};
}
// SceneKit reprojects actor vertices. Restore the exact city depth so that
// differing rounding of the actor prepass can never clip the final surface.
struct WorldDepth { float depth [[depth(any)]]; };
fragment WorldDepth restoreWorldDepth(float z [[color(2)]]) { return {z}; }
