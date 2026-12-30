// The insertion points consume the game's own material modifiers. All lighting,
// directional shadows and draw submission outside those bodies belong to Metal.
#include <metal_stdlib>
using namespace metal;
struct Frame {
    float4x4 viewTransform,inverseViewTransform,projection;
    float4 ambient,sun,fill,sunDirection,fillDirection,fogColor,fog;
    float time,night,reflection,windows;
};
struct Node { float4x4 modelViewTransform,normalTransform; float2 shutter; };
struct Material { float4 tint,ambient,multiply,emission,uv0,uv1,params,args[12]; };
struct Geometry { float3 position,normal; float2 uv; float4 color; };
struct Raster {
    float4 clip [[position]];
    float3 viewPosition,viewNormal;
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
    if (scn_node.shutter.y>0)
        _geometry.position.y=min(_geometry.position.y+scn_node.shutter.x,scn_node.shutter.y);
    // @geometry
    float4 view=scn_node.modelViewTransform*float4(_geometry.position,1);
    out.clip=scn_frame.projection*view;
    out.viewPosition=view.xyz;
    out.viewNormal=normalize((scn_node.normalTransform*float4(_geometry.normal,0)).xyz);
    out.color=_geometry.color;
    out.uv=_geometry.uv;
    return out;
}

// Each material shades both direct-light outcomes on chip. Preserve the
// projection depth separately while testing receivers drawn by the scene pass.
struct CityPixel { float4 lit [[color(0)]], shaded [[color(1)]]; float depth [[color(2)]]; };
fragment CityPixel cityPixel(Raster in [[stage_in]], bool front [[front_facing]],
    constant Frame& scn_frame [[buffer(1)]], constant Material& mat [[buffer(2)]],
    constant CityLocalLightFrame& localLights [[buffer(3)]],
    texture2d<float> albedo [[texture(0)]],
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
    float3 direct=0;
    Contribution _lightingContribution={float3(0)};
    for (int k=0;k<2;k++) {
        Light _light;
        _light.direction=k==0 ? scn_frame.sunDirection.xyz : scn_frame.fillDirection.xyz;
        _light.intensity=k==0 ? scn_frame.sun : scn_frame.fill;
        // @lighting
        if (k==0) direct=_lightingContribution.diffuse;
    }
    if (localLights.counts.x && mat.params.x==0)
        _lightingContribution.diffuse+=cityLocalDiffuse(_surface.position,_surface.normal,localLights);
    float4 painted=_surface.diffuse*in.color;
    float3 lit=mat.params.x>0 ? painted.rgb :
        painted.rgb*_lightingContribution.diffuse+
        scn_frame.ambient.rgb*_surface.ambient.rgb*in.color.rgb;
    float haze=pow(saturate((length(in.viewPosition)-scn_frame.fog.x)/
                             (scn_frame.fog.y-scn_frame.fog.x)),scn_frame.fog.z);
    float range=scn_frame.sunDirection.w;
    float coverage=scn_frame.fog.w*(1.f-smoothstep(range*.9f,range,-in.viewPosition.z));
    float3 occluded=mat.params.x>0 ? float3(0) : painted.rgb*direct*coverage;
    CityPixel result;
    result.depth=in.clip.z;
    for (int side=0;side<2;side++) {
        float3 radiance=(lit-(side ? occluded : float3(0))+_surface.emission.rgb)*_surface.multiply.rgb;
        float alpha=painted.a*mat.params.y;
        Output _output={float4(radiance*mat.params.y,alpha)};
        {
            // @fragment
        }
        _output.color.rgb=mix(_output.color.rgb,scn_frame.fogColor.rgb*_output.color.a,haze);
        if (side) result.shaded=_output.color;
        else result.lit=_output.color;
    }
    return result;
}
