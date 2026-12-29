#include <metal_stdlib>
using namespace metal;

// All spans are in metres or authored UV units. Mesh rows are aligned to
// two bytes. Float channels are only used in four-byte-aligned records.
struct PackedDecode { float4 low,extent,uv; uint stride,flags; };

static float3 fetchPosition(device const uchar *p,constant PackedDecode& d) {
    float3 q=float3(*reinterpret_cast<device const packed_ushort3 *>(p));
    return fma(q*(1.f/65535.f),d.extent.xyz,d.low.xyz);
}

static float2 fetchUV(device const uchar *p,constant PackedDecode& d) {
    if (d.flags&1) return *reinterpret_cast<device const packed_float2 *>(p+12);
    float2 q=float2(*reinterpret_cast<device const packed_ushort2 *>(p+10));
    return fma(q*(1.f/65535.f),d.uv.zw,d.uv.xy);
}

static float4 fetchColor(device const uchar *p,constant PackedDecode& d) {
    if (d.flags&2) return float4(1);
    if (d.flags&4) return float4(*reinterpret_cast<device const packed_half4 *>(p+d.stride-8));
    if (d.flags&8) return *reinterpret_cast<device const packed_float4 *>(p+d.stride-16);
    if (d.flags&16) return float4(*reinterpret_cast<device const packed_uchar4 *>(p+d.stride-4))/255.f;
    float value=float(p[9])/255.f;
    if (d.flags&32) return float4(float3(value),1);
    return float4(value,0,0,1);
}

vertex float4 castShadow(uint i [[vertex_id]],device const uchar *rows [[buffer(0)]],
                         constant float4x4& clip [[buffer(1)]],constant PackedDecode& d [[buffer(3)]]) {
    return clip*float4(fetchPosition(rows+i*d.stride,d),1);
}
