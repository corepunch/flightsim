#include <metal_stdlib>
using namespace metal;
#include <SceneKit/scn_metal>

// Shared with MeshSurface.m. Opaque, vertex-tinted constant surfaces only.
// All three vertices of a triangle select the same row via the fourth float.
struct Surface { float4 base, emission; };
struct Table { float4 fog; Surface rows[120]; };
struct Node { float4x4 modelViewTransform, modelViewProjectionTransform; };
struct Vertex {
    float3 position [[attribute(SCNVertexSemanticPosition)]];
    float4 color [[attribute(SCNVertexSemanticColor)]];
};
struct Raster {
    float4 position [[position]];
    float3 view, radiance;
    float3 fog [[flat]];
};
vertex Raster meshSurfaceVertex(Vertex in [[stage_in]], constant Node &scn_node [[buffer(1)]],
                                constant Table &surfaceTable [[buffer(2)]]) {
    Raster out;
    float4 p = float4(in.position, 1);
    out.position = scn_node.modelViewProjectionTransform * p;
    out.view = (scn_node.modelViewTransform * p).xyz;
    Surface row = surfaceTable.rows[uint(in.color.w)];
    out.radiance = in.color.rgb * row.base.rgb + row.emission.rgb;
    out.fog = surfaceTable.fog.xyz;
    return out;
}

fragment half4 meshSurfacePixel(Raster in [[stage_in]], constant SCNSceneBuffer &scn_frame [[buffer(0)]]) {
    float t = in.fog.y > in.fog.x ? saturate((length(in.view) - in.fog.x) / (in.fog.y - in.fog.x)) : 0;
    float fog = t > 0 ? pow(t, in.fog.z) : 0;
    return half4(half3(mix(in.radiance, scn_frame.fogColor.rgb, fog)), 1.0h);
}
