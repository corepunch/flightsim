// Instanced rasterization of elevated rail shade covers. Included by RailInstances.metal.
struct RailCoverInstance {
    float2 center;
    float2 along;
    float2 radius;
    float underside;
};
struct RailCoverFrame {
    float2 origin;
    float2 size;
};
struct RailCoverVarying {
    float4 position [[position]];
    float2 center [[flat]];
    float2 along [[flat]];
    float2 radius [[flat]];
};

vertex RailCoverVarying RailCoverVS(uint vertexID [[vertex_id]],
                                    uint instanceID [[instance_id]],
                                    const device RailCoverInstance *covers [[buffer(0)]],
                                    constant RailCoverFrame &frame [[buffer(1)]]) {
    const device RailCoverInstance &cover = covers[instanceID];
    const float2 across = float2(cover.along.y, -cover.along.x);
    const float2 extent = abs(cover.along) * cover.radius.y + abs(across) * cover.radius.x;
    // One world unit is one raster texel; extend the quad by a full texel so
    // exact boundary hits are never lost before the fragment-level test.
    const float2 lo = cover.center - extent - 1.0;
    const float2 hi = cover.center + extent + 1.0;
    const float2 corners[6] = { float2(lo.x,lo.y), float2(hi.x,lo.y), float2(lo.x,hi.y),
                                float2(lo.x,hi.y), float2(hi.x,lo.y), float2(hi.x,hi.y) };
    const float2 world = corners[vertexID];
    const float2 local = (world-frame.origin)/frame.size;
    RailCoverVarying out;
    out.position = float4(2.0*local.x-1.0, 1.0-2.0*local.y, 0.0, 1.0);
    out.center = cover.center;
    out.along = cover.along;
    out.radius = cover.radius;
    return out;
}

fragment float4 RailCoverPS(RailCoverVarying in [[stage_in]],
                            constant RailCoverFrame &frame [[buffer(1)]]) {
    // [[position]] is the raster pixel center. This matches CPU x+.5,z+.5.
    const float2 across = float2(in.along.y, -in.along.x);
    const float2 centerLocal = in.center - frame.origin;
    const float2 d = in.position.xy - centerLocal;
    if (abs(dot(d,across)) > in.radius.x || abs(dot(d,in.along)) > in.radius.y) discard_fragment();
    return float4(1.0,0.0,0.0,1.0);
}
