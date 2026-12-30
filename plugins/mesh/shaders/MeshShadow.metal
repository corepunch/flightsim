#include <metal_stdlib>
using namespace metal;

struct ShadowUniform { float4x4 lightModel; };
vertex float4 meshShadowVertex(uint id [[vertex_id]],
                               device const uchar *vertices [[buffer(0)]],
                               constant ShadowUniform &u [[buffer(1)]],
                               constant uint &stride [[buffer(2)]]) {
    device const packed_float3 *p = reinterpret_cast<device const packed_float3 *>(vertices + id * stride);
    return u.lightModel * float4(float3(*p), 1.0);
}
