// A cutout casts through its authored alpha. Each original triangle uses
// the same ground-bounded extrusion as solid caps. The UV planes are constant
// along sunlight, so both sides of a volume test exactly the same texel at
// a receiver, including receivers in front of the card or inside its bounds.
struct LeafRaster {
    float4 clip [[position]];
    float4 u [[flat]],v [[flat]];
};
vertex LeafRaster leafVolume(uint id [[vertex_id]],device const uchar *rows [[buffer(0)]],
                             constant Frame& frame [[buffer(1)]],constant float4x4& modelView [[buffer(2)]],
                             constant PackedDecode& d [[buffer(3)]],device const uchar *indices [[buffer(4)]],
                             constant uint& width [[buffer(5)]],constant float& floorY [[buffer(6)]]) {
    uint first=(id/24)*3;
    float3 p[3];
    float2 uv[3];
    for (uint j=0;j<3;j++) {
        uint index=width==2 ? uint(reinterpret_cast<device const ushort *>(indices)[first+j])
                            : reinterpret_cast<device const uint *>(indices)[first+j];
        device const uchar *row=rows+index*d.stride;
        p[j]=(modelView*float4(fetchPosition(row,d),1)).xyz;
        uv[j]=fetchUV(row,d);
    }
    float3 sun=frame.sunDirection.xyz;
    float3 a=p[1]-p[0],b=p[2]-p[0];
    float3 s=cross(b,sun),t=cross(sun,a);
    float det=dot(a,s);
    LeafRaster out;
    if (abs(det)<1.e-7f) {
        out.clip=float4(0,0,0,1);
        out.u=out.v=0;
        return out;
    }
    float3 du=((uv[1].x-uv[0].x)*s+(uv[2].x-uv[0].x)*t)/det;
    float3 dv=((uv[1].y-uv[0].y)*s+(uv[2].y-uv[0].y)*t)/det;
    out.u=float4(du,uv[0].x-dot(du,p[0]));
    out.v=float4(dv,uv[0].y-dot(dv,p[0]));
    // A card can overlap many others. Close its volume just below the
    // lowest streamed receiver, so no distant extrusion shades empty tiles.
    constexpr uint corners[24]={0,1,2, 3,5,4, 1,0,3, 1,3,4, 2,1,4, 2,4,5, 0,2,5, 0,5,3};
    uint j=corners[id%24],index=j%3;
    float3 point=p[det<0 ? 2-index : index];
    float offset=.01f;
    if (j>=3) {
        float height=(frame.inverseViewTransform*float4(point,1)).y-floorY;
        float elevation=(frame.inverseViewTransform*float4(sun,0)).y;
        offset=max(offset,height/max(elevation,.001f));
    }
    out.clip=frame.projection*float4(point-offset*sun,1);
    return out;
}

fragment void leafCoverage(LeafRaster in [[stage_in]],float world [[color(2)]],half actor [[color(4)]],
                           constant float4& ray [[buffer(0)]],constant Frame& frame [[buffer(1)]],
                           constant Material& mat [[buffer(2)]],texture2d<float> albedo [[texture(0)]],
                           sampler diffuseSampler [[sampler(0)]]) {
    float z=actor>0 ? float(actor) : frame.projection[3].z/(world+frame.projection[2].z);
    if (z>frame.sunDirection.w) discard_fragment();
    float4 p=float4((in.clip.xy*ray.xy+ray.zw)*z,-z,1);
    float3 tc=float3(dot(in.u,p),dot(in.v,p),1);
    float2 uv=float2(dot(tc,mat.uv0.xyz),dot(tc,mat.uv1.xyz));
    // Depth jumps at curbs and silhouettes. Differentiate the projected
    // texcoord planes at this depth rather than mixing adjacent receivers.
    float2 dx=float2(in.u.x,in.v.x)*(ray.x*z);
    float2 dy=float2(in.u.y,in.v.y)*(ray.y*z);
    Output _output={albedo.sample(diffuseSampler,uv,gradient2d(dx,dy))*mat.tint*mat.params.y};
    // @coverage
}
