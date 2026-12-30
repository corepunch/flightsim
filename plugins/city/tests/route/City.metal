// The insertion points consume the game's own material modifiers. All lighting,
// shadow projection and draw submission outside those bodies belong to Metal.
#include <metal_stdlib>
using namespace metal;
struct Frame {
    float4x4 viewTransform,inverseViewTransform,projection,light;
    float4 ambient,sun,fill,sunDirection,fillDirection,fogColor,fog;
    float time;
};
struct Node { float4x4 modelViewTransform,normalTransform; uint shadeWords; };
struct Material { float4 tint,ambient,multiply,emission,uv0,uv1,params,args[12]; };
struct Vertex {
    float3 position [[attribute(0)]];
    float2 uv [[attribute(1)]];
};
struct Geometry { float3 position,normal; float2 uv; float4 color; };
struct Raster {
    float4 clip [[position]];
    float3 viewPosition,viewNormal,shadowPosition;
    float2 uv;
    float4 color;
    // @varyings
};
struct Surface {
    float4 reflective;
    float4 ambient,diffuse,multiply,emission;
    float3 position,normal,view;
    float2 diffuseTexcoord;
};
struct Light { float3 direction; float4 intensity; };
struct Contribution { float3 diffuse; };
struct Output { float4 color; };

#ifdef RC_DIRECT
vertex Raster cityVertex(uint index [[vertex_id]], device const uchar *rows [[buffer(0)]],
                         constant Frame& scn_frame [[buffer(1)]],
                         constant Node& scn_node [[buffer(2)]],
                         constant PackedDecode& d [[buffer(3)]]) {
    Raster out;
    device const uchar *p=rows+index*d.stride;
    Geometry _geometry;
    _geometry.position=fetchPosition(p,d);
    _geometry.uv=fetchUV(p,d);
    _geometry.normal=max(float3(*reinterpret_cast<device const packed_char3 *>(p+6))/127.f,-1.f);
    _geometry.color=fetchColor(rows,p,d);
#else
// Read shared MeshShadingVertex and MeshTerrain[Float]Shading allocations
// directly. The stride in words is uniform over each draw.
vertex Raster cityVertex(Vertex v [[stage_in]], uint index [[vertex_id]],
                         device const uint *shading [[buffer(3)]],
                         constant Frame& scn_frame [[buffer(1)]],
                         constant Node& scn_node [[buffer(2)]]) {
    Raster out;
    uint words=scn_node.shadeWords;
    device const uint *s=shading+words*index;
    Geometry _geometry;
    _geometry.position=v.position;
    _geometry.uv=v.uv;
    if (words==7) {
        _geometry.normal=as_type<float3>(uint3(s[0],s[1],s[2]));
        _geometry.color=as_type<float4>(uint4(s[3],s[4],s[5],s[6]));
    } else {
        _geometry.normal=max(float3(as_type<char4>(s[0]).xyz)/127.f,-1.f);
        if (words==1) _geometry.color=float4(float(s[0]>>24)/255.f,0,0,1);
        else if (words==3) _geometry.color=float4(as_type<half4>(uint2(s[1],s[2])));
        else _geometry.color=as_type<float4>(uint4(s[1],s[2],s[3],s[4]));
    }
#endif
    // @geometry
    float4 view=scn_node.modelViewTransform*float4(_geometry.position,1);
    out.clip=scn_frame.projection*view;
    out.viewPosition=view.xyz;
    out.shadowPosition=(scn_frame.light*(scn_frame.inverseViewTransform*view)).xyz;
    out.viewNormal=normalize((scn_node.normalTransform*float4(_geometry.normal,0)).xyz);
    out.color=_geometry.color;
    out.uv=_geometry.uv;
    return out;
}

static float sunVisibility(float3 p,depth2d<float> depth,float opacity) {
    constexpr sampler cmp(coord::normalized,address::clamp_to_edge,filter::linear,compare_func::less_equal);
    float2 uv=p.xy*float2(.5,-.5)+.5;
    if (any(uv<0) || any(uv>1) || p.z<=0 || p.z>=1) return 1;
    float visible=0;
    for (int i=0;i<8;i++) {
        float a=float(i)*(M_PI_F*.25f);
        float2 offset=float2(cos(a),sin(a))*(.5f/float(depth.get_width()));
        visible+=depth.sample_compare(cmp,uv+offset,p.z);
    }
    return mix(1.f,visible*.125f,opacity);
}

#ifdef RC_VOLUMES
// The tile holds both lighting results until the depth-fail stencil chooses
// one. Apply fog, emission and each material's own response to both.
struct CityPixel { float4 lit [[color(0)]], shaded [[color(1)]]; };
#else
typedef float4 CityPixel;
#endif

fragment CityPixel cityPixel(Raster in [[stage_in]], bool front [[front_facing]],
    constant Frame& scn_frame [[buffer(1)]], constant Material& mat [[buffer(2)]],
    texture2d<float> albedo [[texture(0)]], depth2d<float> shadow [[texture(1)]],
    sampler diffuseSampler [[sampler(0)]] /* @maps */) {
    // @uniforms
    Surface _surface;
    _surface.position=in.viewPosition;
    _surface.view=-normalize(in.viewPosition);
    _surface.normal=normalize(in.viewNormal)*(front ? 1.f : -1.f);
    float3 tc=float3(in.uv,1);
    _surface.diffuseTexcoord=float2(dot(tc,mat.uv0.xyz),dot(tc,mat.uv1.xyz));
    _surface.diffuse=albedo.sample(diffuseSampler,_surface.diffuseTexcoord)*mat.tint;
    _surface.ambient=mat.params.z>0 ? _surface.diffuse : mat.ambient;
    _surface.multiply=mat.multiply;
    _surface.emission=mat.emission;
    {
        // @surface
    }
#ifdef RC_VOLUMES
    CityPixel result;
    float3 p=in.shadowPosition;
    bool covered=all(abs(p.xy)<=1.f) && p.z>0 && p.z<1;
    for (int side=0;side<2;side++) {
    float shade=side && covered ? 1.f-scn_frame.fog.w : 1.f;
#else
    float shade=sunVisibility(in.shadowPosition,shadow,scn_frame.fog.w);
#endif
    Contribution _lightingContribution={float3(0)};
    for (int k=0;k<2;k++) {
        Light _light;
        _light.direction=k==0 ? scn_frame.sunDirection.xyz : scn_frame.fillDirection.xyz;
        _light.intensity=k==0 ? scn_frame.sun : scn_frame.fill;
        // @lighting
    }
    float4 painted=_surface.diffuse*in.color;
    float3 lit=mat.params.x>0 ? painted.rgb :
        painted.rgb*_lightingContribution.diffuse+
        scn_frame.ambient.rgb*_surface.ambient.rgb*in.color.rgb;
    float3 radiance=(lit+_surface.emission.rgb)*_surface.multiply.rgb;
    float alpha=painted.a*mat.params.y;
    Output _output={float4(radiance*mat.params.y,alpha)};
    {
        // @fragment
    }
    float haze=pow(saturate((length(in.viewPosition)-scn_frame.fog.x)/
                             (scn_frame.fog.y-scn_frame.fog.x)),scn_frame.fog.z);
    _output.color.rgb=mix(_output.color.rgb,scn_frame.fogColor.rgb*_output.color.a,haze);
#ifdef RC_VOLUMES
    if (side) result.shaded=_output.color;
    else result.lit=_output.color;
    }
    return result;
#else
    return _output.color;
#endif
}
