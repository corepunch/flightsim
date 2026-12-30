#include <metal_stdlib>
using namespace metal;

// Even vertices sit on the lit hull. Odd vertices are the same point extruded
// away from the sun. Depth clamp keeps the far cap inside the clip volume.
struct FlightShadowVarying { float4 position [[position]]; };

vertex FlightShadowVarying flightShadowVolume(uint i [[vertex_id]],
                                              const device packed_float3 *points [[buffer(0)]],
                                              constant float4x4 &clip [[buffer(1)]],
                                              constant float4 &extrusion [[buffer(2)]]) {
    float3 p = float3(points[i >> 1]);
    if (i & 1) p -= extrusion.xyz;
    FlightShadowVarying out;
    out.position = clip * float4(p, 1);
    return out;
}

vertex FlightShadowVarying flightShadowResolve(uint i [[vertex_id]]) {
    FlightShadowVarying out;
    out.position = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1);
    return out;
}

fragment float4 flightShadowShade() { return float4(0); }
