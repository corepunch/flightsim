#include <metal_stdlib>
using namespace metal;
struct Frame {float4x4 view, inverseView, projection;};
struct V {float3 p [[attribute(0)]];};
struct VF {float4 clip [[position]];float3 d;};
struct Params {float4 scaleAndClouds,liftAndPad,clearHorizon,overcastHorizon;};
vertex VF horizonVertex(V v [[stage_in]],constant Frame& scn_frame [[buffer(0)]]) {
    VF o;float4 clip=scn_frame.projection*(scn_frame.view*float4(v.p,0));clip.z=clip.w;o.clip=clip;o.d=v.p;return o;
}
float3 toLinear(float3 c){return select(c/12.92,pow((c+.055)/1.055,float3(2.4)),c>.04045);}
fragment float4 horizonPixel(VF v [[stage_in]],texture2d<float> horizonTile [[texture(0)]],constant Params&params [[buffer(2)]]) {
    float3 d=normalize(v.d);float ax=abs(d.x),az=abs(d.z),h=max(ax,az);
    float vert=d.y/max(h,1e-5),y=abs(vert);float3 top=float3(150,184,212)/255.;
    float3 rgb=top;
    if(y<1.){
        // Faces around the horizon: forward / reversed / forward / reversed.
        float side=az>=ax ? (d.z>=0? d.x : -d.x) : (d.x>=0?d.z:-d.z);
        float2 uv=float2(.5+.5*side/max(h,1e-5),1.-y);
        constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        rgb=horizonTile.sample(s,uv).rgb;
    }
    // Same tile mirrors below the horizon only where a downward ray sees it; no lower pixels stored.
    float luma=dot(rgb,float3(.2126,.7152,.0722));
    // One authored tile is also the cloud-structure source. Grade the cloudy
    // tint against the measured legacy horizon, never another image.
    const float3 a=params.clearHorizon.xyz,b=params.overcastHorizon.xyz;
    const float cloudLuma=dot(a,float3(.2126,.7152,.0722));
    float3 overcast=saturate(b+(luma-cloudLuma)*.55+(.055*min(y,1.)));
    float cloud=clamp(params.scaleAndClouds.w,0.f,1.f);
    rgb=mix(rgb,overcast,cloud);
    // Real horizon and installed fog use the *same* source colors and
    // grade. Feather within 8 degrees, independent of azimuth/cube seams.
    rgb=mix(mix(a,b,cloud),rgb,smoothstep(0.f,.14f,y));
    float lat=1.-abs(asin(clamp(d.y,-1.,1.)))*(2./M_PI_F);
    rgb=saturate(rgb*params.scaleAndClouds.xyz+params.liftAndPad.xyz*lat*lat*lat);
    return float4(toLinear(rgb),1);
}
