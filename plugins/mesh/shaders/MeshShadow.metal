#include <metal_stdlib>
using namespace metal;

struct ShadowUniform { float4x4 clip; };
vertex float4 meshReceiverDepth(uint id [[vertex_id]],
                               device const uchar *vertices [[buffer(0)]],
                               constant ShadowUniform &u [[buffer(1)]],
                               constant uint &stride [[buffer(2)]]) {
    device const packed_float3 *p = reinterpret_cast<device const packed_float3 *>(vertices + id * stride);
    return u.clip * float4(float3(*p), 1.0);
}

// The tile keeps the visible actor depth for alpha-card projection only.
struct ReceiverDepth { half distance [[color(4)]]; };
fragment ReceiverDepth meshReceiverDistance(float4 position [[position]]) {
    return {half(1.f/position.w)};
}
