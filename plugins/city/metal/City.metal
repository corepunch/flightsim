// The insertion points consume the game's own material modifiers. All lighting,
// shadow projection and draw submission outside those bodies belong to Metal.
#include <metal_stdlib>
using namespace metal;
struct Frame {
    float4x4 viewTransform,inverseViewTransform,projection,light;
    float4 ambient,sun,fill,sunDirection,fillDirection,fogColor,fog;
    float time,night,reflection,windows;
};
struct Node { float4x4 modelViewTransform,normalTransform; float2 shutter; };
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
#endif
    if (scn_node.shutter.y>0)
        _geometry.position.y=min(_geometry.position.y+scn_node.shutter.x,scn_node.shutter.y);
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

static float sunVisibility(float3 p,depth2d<float> depth,float opacity,float radius) {
    if (opacity<=0) return 1;
    constexpr sampler cmp(coord::normalized,address::clamp_to_edge,filter::linear,compare_func::less_equal);
    float2 uv=p.xy*float2(.5,-.5)+.5;
    if (any(uv<0) || any(uv>1) || p.z<=0 || p.z>=1) return 1;
    float visible=0;
    for (int i=0;i<8;i++) {
        float a=float(i)*(M_PI_F*.25f);
        // Four samples in each equal-area half of the filter disk.
        float r=(i&1) ? .8660254f : .5f;
        float2 offset=float2(cos(a),sin(a))*(r*radius/float(depth.get_width()));
        visible+=depth.sample_compare(cmp,uv+offset,p.z);
    }
    return mix(1.f,visible*.125f,opacity);
}

fragment float4 cityPixel(Raster in [[stage_in]], bool front [[front_facing]],
    constant Frame& scn_frame [[buffer(1)]], constant Material& mat [[buffer(2)]],
    constant CityLocalLightFrame& localLights [[buffer(3)]],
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
    if (mat.params.w>0) _surface.emission.rgb+=_surface.diffuse.rgb*(1.15f*scn_frame.night);
    {
        // @surface
    }
    float shade=sunVisibility(in.shadowPosition,shadow,scn_frame.fog.w,scn_frame.sunDirection.w);
    Contribution _lightingContribution={float3(0)};
    for (int k=0;k<2;k++) {
        Light _light;
        _light.direction=k==0 ? scn_frame.sunDirection.xyz : scn_frame.fillDirection.xyz;
        _light.intensity=k==0 ? scn_frame.sun : scn_frame.fill;
        // @lighting
    }
    if (localLights.counts.x && mat.params.x==0)
        _lightingContribution.diffuse+=cityLocalDiffuse(_surface.position,_surface.normal,localLights);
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
    return _output.color;
}
