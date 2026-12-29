
// Appended only to materials that clip by fragment alpha. Share the authored
// discard expression with the colour pass, including the foliage threshold.
struct Cutout { float4 clip [[position]]; float2 uv; };
vertex Cutout cutoutVertex(Vertex v [[stage_in]],constant float4x4& clip [[buffer(1)]]) {
    return {clip*float4(v.position,1),v.uv};
}
fragment void cutoutPixel(Cutout in [[stage_in]],constant Material& mat [[buffer(2)]],
                          texture2d<float> albedo [[texture(0)]],sampler diffuseSampler [[sampler(0)]]) {
    float3 tc=float3(in.uv,1);
    float2 uv=float2(dot(tc,mat.uv0.xyz),dot(tc,mat.uv1.xyz));
    Output _output={albedo.sample(diffuseSampler,uv)*mat.tint};
    _output.color.a*=mat.params.y;
    // @fragment
}
