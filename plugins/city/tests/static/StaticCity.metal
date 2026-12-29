#include <metal_stdlib>
#include "StaticCity.h"
using namespace metal;

// Same attribute slots as the SceneKit vertex semantics. The direct path
// needs neither the SceneKit framework nor its shader library.
struct Vertex {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
    float4 color [[attribute(3)]];
    float2 uv [[attribute(6)]];
};
struct Frame { float4x4 clip, light; float4 eye, sun; };
struct Surface { uint flags; packed_float4 tint; float uv[6]; };
struct Raster {
    float4 clip [[position]];
    float2 uv;
    float3 color, shadow;
    float distance, diffuse;
};

struct SunVertex { float3 position [[attribute(0)]]; };
vertex float4 sunVertex(SunVertex v [[stage_in]], constant Frame &camera [[buffer(2)]]) {
    return camera.light * float4(v.position,1);
}

vertex Raster cityVertex(Vertex v [[stage_in]], constant Frame &camera [[buffer(2)]],
                         constant Surface &surface [[buffer(3)]]) {
    float4 world = float4(v.position,1);
    Raster out;
    out.clip = camera.clip * world;
    out.shadow = (camera.light * world).xyz;
    out.distance = length(camera.eye.xyz - v.position);
    out.uv = float2(dot(float3(v.uv,1),float3(surface.uv[0],surface.uv[1],surface.uv[2])),
                    dot(float3(v.uv,1),float3(surface.uv[3],surface.uv[4],surface.uv[5])));
    float3 tint=surface.tint.xyz;
    out.color = tint * ((surface.flags&SCMonochromeLight) ? v.color.rrr : v.color.rgb);
    if (surface.flags&SCLand) out.uv=v.position.xz/4;
    if (surface.flags&SCSky) {
        out.clip.z=0;
        out.distance=-1;
        out.color=tint;
        out.shadow=v.position-camera.eye.xyz;
    }
    out.diffuse = saturate(dot(v.normal,camera.sun.xyz));
    return out;
}

fragment half4 cityPixel(Raster in [[stage_in]], texture2d<half> albedo [[texture(0)]],
                         depth2d<float> sunMap [[texture(1)]]) {
    constexpr sampler repeatUV(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
    constexpr sampler depthUV(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
    if (in.distance<0) {
        // Clear noon subset of HorizonTileSky.metal, in display RGB.
        float3 d=in.shadow;
        float h=max(max(abs(d.x),abs(d.z)),1e-5);
        float side=abs(d.z)>=abs(d.x) ? (d.z>=0 ? d.x : -d.x) : (d.x>=0 ? d.z : -d.z);
        float y=abs(d.y)/h;
        constexpr sampler skyUV(address::clamp_to_edge, filter::linear, mip_filter::linear);
        float3 sky=y<1 ? float3(albedo.sample(skyUV,float2(.5+.5*side/h,1-y)).rgb)
                       : float3(150,184,212)/255;
        return half4(half3(mix(in.color,sky,smoothstep(0.f,.14f,y))),1);
    }
    half4 texel = albedo.sample(repeatUV,in.uv);
    if (texel.a < 0.5h) discard_fragment();
    float2 st = in.shadow.xy * float2(.5,-.5)+.5;
    float visibility = 1;
    if (all(st>0) && all(st<1))
        visibility = sunMap.sample_compare(depthUV,st,in.shadow.z - .0003);
    float3 shade = float3(.65,.68,.73) + in.diffuse*visibility*float3(.51,.48,.43);
    float3 lit = float3(texel.rgb) * in.color * shade;
    float fog = pow(saturate((in.distance - 115.0)/410.0),2.4);
    return half4(half3(mix(lit,float3(.69,.80,.90),fog)),1);
}
