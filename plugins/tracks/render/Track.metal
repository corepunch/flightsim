#include <metal_stdlib>
using namespace metal;

struct Frame {
    float4x4 view;
    float4 shadowProjection;
    float2 shadowRange;
    float4 projection, sun, radiance, atmosphere, horizon;
    float4 lamps[24];
};
struct Vertex { packed_float3 p; char4 n; half2 uv; };
struct Surface {
    float4 position [[position]];
    float3 world, normal;
    float2 uv;
    half shelter;
};
struct Screen { float4 position [[position]]; float2 uv; };

constexpr sampler tile(address::repeat, filter::linear, mip_filter::linear);
constexpr sampler stone(address::repeat, filter::linear, mip_filter::linear, max_anisotropy(4));
constexpr sampler screen(address::clamp_to_edge, filter::linear);
constexpr sampler nearestDepth(address::clamp_to_edge, filter::nearest);

vertex Screen trackScreen(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv * float2(2,-2) + float2(-1,1), 0, 1), uv };
}
float2 skyUV(float3 ray) {
    return float2(atan2(ray.z,ray.x)*.15915494f,.5f-asin(clamp(ray.y,-1.f,1.f))*.31830989f);
}
half3 weatherSky(half3 color, float rain) {
    half grey=dot(color,half3(.24h,.66h,.10h));
    return mix(color,grey*half3(.62h,.72h,.86h),half(rain)*.75h);
}
fragment half4 trackSky(Screen in [[stage_in]], constant Frame &f [[buffer(1)]],
                        texture2d<half> sky [[texture(0)]]) {
    float2 p = (in.uv * 2 - 1) * float2(1,-1) / f.projection.xy;
    float3 ray = normalize((float4(p, -1, 0) * f.view).xyz);
    return half4(weatherSky(sky.sample(tile,skyUV(ray)).rgb,f.atmosphere.z),1);
}

// TrackDeck stores bare asphalt at 0.08 metalness (20/255). Both paint
// and emission reduce it by their opacity, including along filtered edges.
float asphaltCoverage(half metalness) {
    return saturate(float(metalness)*(255.f/20.f));
}

struct Asphalt {
    float grain, water;
    float2 ripple;
};
// Fixed world scales prevent the road's repeated stencil UV from repeating
// the waterline. The shallow ridges of aggregate break through the film first.
Asphalt pavement(texture2d<half> detail, float2 metres, float rough) {
    float2 grit=float2(detail.sample(stone,metres*.32f).rg)-.5f;
    float2 pores=float2(detail.sample(stone,metres*.023f).rg)-.5f;
    float grain=grit.x+.18f*pores.x;
    float basin=pores.y+.14f*grit.y-.045f*grain+(.52f-rough)*.48f;
    return {grain,smoothstep(.005f,.225f,basin),float2(grit.y+.4f*pores.x,pores.x+.6f*grit.x)};
}
// Dry bitumen has a faint sheen. In rain the hollows fill first, while
// the roof keeps the tunnel deck dry through the portal transition.
float wetness(Asphalt road, float rain, half shelter) {
    float exposure=rain*(1-float(shelter));
    return road.water*exposure;
}
// Closed directional volumes use the same reverse-Z projection as the road.
// The low index bit selects the extruded endpoint of the stored position.
float4 shadowClip(float3 world, constant Frame &f) {
    float3 p=(f.view*float4(world,1)).xyz;
    return float4(p.xy*f.shadowProjection.xy-p.z*f.shadowProjection.zw,p.z*f.projection.z+f.projection.w,-p.z);
}
vertex float4 trackVolume(uint id [[vertex_id]], device const packed_float3 *points [[buffer(0)]],
                          constant Frame &f [[buffer(1)]]) {
    float3 p=points[id>>1];
    if (id&1) p-=f.sun.xyz*f.shadowRange.x;
    return shadowClip(p,f);
}
vertex float4 trackReceiver(uint id [[vertex_id]], device const Vertex *v [[buffer(0)]],
                            constant Frame &f [[buffer(1)]]) {
    return shadowClip(float3(v[id].p),f);
}
vertex Surface trackSurface(uint id [[vertex_id]], device const Vertex *v [[buffer(0)]],
                            constant Frame &f [[buffer(1)]]) {
    float3 world = v[id].p;
    float3 pos = (f.view * float4(world,1)).xyz;
    float4 clip = float4(pos.xy*f.projection.xy, pos.z*f.projection.z+f.projection.w, -pos.z);
    return {clip,world,float3(v[id].n.xyz)/127.f,float2(v[id].uv),half(v[id].n.w)/127.h};
}

fragment half4 trackShade(Surface in [[stage_in]], constant Frame &f [[buffer(1)]],
                          constant float4 &material [[buffer(2)]],
                          texture2d<half> base [[texture(0)]], texture2d<half> glow [[texture(1)]],
                          texture2d<half> bump [[texture(2)]],
                          texture2d<half> detail [[texture(4)]]) {
    half4 a=base.sample(tile,in.uv), e=glow.sample(tile,in.uv);
    float3 n=normalize(in.normal);
    if (material.z>0) {
        float3 t=dfdx(in.world)*dfdy(in.uv.y)-dfdy(in.world)*dfdx(in.uv.y);
        float3 b=dfdy(in.world)*dfdx(in.uv.x)-dfdx(in.world)*dfdy(in.uv.x);
        float2 delta=float2(bump.sample(tile,in.uv).rg)*2-1;
        float scale=rsqrt(max(max(dot(t,t),dot(b,b)),1e-12f));
        n=normalize(n+(delta.x*t+delta.y*b)*scale);
    }
    float3 view=(f.view*float4(in.world,1)).xyz;
    float3 v=normalize((float4(-view,0)*f.view).xyz);
    float3 illumination=f.radiance.xyz*saturate(dot(n,f.sun.xyz));
    float3 halfVector=normalize(f.sun.xyz+v);
    float rough=a.a;
    float3 albedo=float3(a.rgb);
    if (material.y>0) {
        Asphalt road=pavement(detail,in.world.xz,rough);
        float coverage=asphaltCoverage(e.a);
        float wet=wetness(road,f.atmosphere.z,in.shelter)*coverage;
        albedo*=max(.25f,1+road.grain*(.82f-.30f*wet)*coverage)*(1-.18f*wet);
        rough=mix(rough,.12f,wet);
        // Scattered light on the aggregate between pools. Retain the dark
        // tyre paths and let the existing lights illuminate the paint.
        float grazing=1-saturate(dot(n,v));
        albedo*=1+.12f*grazing*coverage*(1-wet);
    }
    float glossy=pow(saturate(dot(n,halfVector)),mix(110.f,9.f,rough));
    float3 result=albedo*(f.radiance.w+illumination)+float3(e.rgb)*material.x;
    result+=illumination*glossy*(.045f+.14f*e.a);
    for (uint j=0;j<uint(f.sun.w);++j) {
        float3 ray=in.world-f.lamps[j*3].xyz;
        float d2=max(dot(ray,ray),1.f);
        float3 dir=ray*rsqrt(d2);
        float3 forward=f.lamps[j*3+1].xyz, right=f.lamps[j*3+2].xyz;
        float axis=dot(dir,forward);
        if (axis<.73f) continue;
        float spread=abs(dot(dir,right))*.536f/axis;
        float elevation=abs(dot(dir,cross(right,forward)))*.536f/axis;
        float beam=(1-smoothstep(.14f,.29f,spread))*(1-smoothstep(.31f,.49f,elevation))/
                   (1+pow(elevation/.026f,2.55f));
        float spot=beam*smoothstep(.73f,.84f,axis)*saturate(-dot(dir,n))*saturate(1-d2/(95*95));
        result+=albedo*(float3(.75f,.91f,1)*spot*min(36.f,3000/d2));
    }
    float fog=smoothstep(f.atmosphere.x,f.atmosphere.y,length(view))*f.horizon.w;
    return half4(half3(mix(result,f.horizon.xyz,fog)),1);
}

// The second draw uses only the road triangles. Its depth must match the final
// depth (including actors) before marching the reflected ray through this frame.
float2 project(float3 p, float4 projection) {
    return .5f + float2(.5f,-.5f)*projection.xy*p.xy/(-p.z);
}
float distanceAt(float2 uv, depth2d<float> depths, float4 proj) {
    return proj.w/(depths.sample(nearestDepth,uv)+proj.z);
}
fragment half4 trackReflection(Surface in [[stage_in]], constant Frame &f [[buffer(1)]],
                               texture2d<half> base [[texture(0)]],
                               texture2d<half> color [[texture(1)]], depth2d<float> depths [[texture(2)]],
                               texture2d<half> detail [[texture(4)]], texture2d<half> glow [[texture(5)]],
                               texture2d<half> sky [[texture(6)]]) {
    float3 p=(f.view*float4(in.world,1)).xyz;
    float3 n=normalize((f.view*float4(in.normal,0)).xyz);
    float4 proj=f.projection;
    float2 start=project(p,proj);
    float rough=base.sample(tile,in.uv).a;
    float coverage=asphaltCoverage(glow.sample(tile,in.uv).a);
    Asphalt road=pavement(detail,in.world.xz,rough);
    float distance=-p.z;
    float incidence=-dot(normalize(p),n);
    if (distance>68 || incidence<.025f || coverage<.04f || rough>.67f ||
        abs(distanceAt(start,depths,proj)-distance)>.018f+.0025f*distance) discard_fragment();
    float3 r=reflect(normalize(p),n);
    float wet=wetness(road,f.atmosphere.z,in.shelter);
    float grazing=1-saturate(incidence);
    // Only the water film has a sharp reflection. A short ray suffices
    // for the dim, broad glints from nearby lamps on exposed aggregate.
    float strength=mix(.052f,.62f,wet)*(.49f+.51f*grazing*grazing)*
                   coverage*(1-smoothstep(35.f,68.f,distance));
    float2 offset=road.ripple*mix(float2(.010f,.039f),float2(.004f,.015f),wet);
    float reach=min(64.f,distance*4.5f);
    if (r.z>0) reach=min(reach,(distance-.5f)/r.z);
    float3 end=p+r*reach;
    float2 dir=project(end,proj)-start;
    float2 invZ=1/float2(distance,-end.z);
    float lo=0;
    half3 hit=0;
    float confidence=0;
    // Keep the wider damp fringe on the short trace.
    uint steps=wet>.18f ? 14 : 7;
    for (uint i=1;i<=steps;++i) {
        float hi=float(i*(i+3))/238.f;
        float2 uv=start+dir*hi;
        if (any(uv<=0) || any(uv>=1)) break;
        float z=1/mix(invZ.x,invZ.y,hi);
        float sceneZ=distanceAt(uv,depths,proj);
        if (z>sceneZ+.025f && sceneZ>distance-.05f) {
            // Refine against depth, not colour. A silhouette in front of the
            // ray cannot contribute the pixels behind it.
            for (int j=0;j<3;++j) {
                float mid=(lo+hi)*.5f;
                float sampleZ=distanceAt(start+dir*mid,depths,proj);
                if (1/mix(invZ.x,invZ.y,mid)>sampleZ) hi=mid; else lo=mid;
            }
            uv=start+dir*hi;
            z=1/mix(invZ.x,invZ.y,hi);
            float difference=z-distanceAt(uv,depths,proj);
            if (difference<0 || difference>.36f+.029f*z+(z-1/mix(invZ.x,invZ.y,lo))) break;
            float2 border=min(uv,1-uv);
            confidence=smoothstep(0.f,.06f,min(border.x,border.y))*(1-smoothstep(.78f,1.f,hi));
            uv+=offset;
            float2 blur=float2(0,mix(.022f,.005f,wet));
            hit=color.sample(screen,uv).rgb*.5h+
                (color.sample(screen,uv+blur).rgb+color.sample(screen,uv-blur).rgb)*.25h;
            break;
        }
        lo=hi;
    }
    // Beyond the short trace, reproject the distant skyline. Reject nearby
    // silhouettes and fade smoothly to the same panorama that lit the road.
    float environment=(1-confidence)*wet*.46f;
    half3 radiance=hit*half(confidence);
    if (environment>0) {
        float3 ray=(float4(r,0)*f.view).xyz;
        half3 distant=weatherSky(sky.sample(tile,skyUV(ray)+offset,level(0)).rgb,f.atmosphere.z);
        if (r.z<-.1f) {
            float2 uv=project(r,proj)+offset;
            float2 border=min(uv,1-uv);
            float margin=smoothstep(0.f,.09f,min(border.x,border.y));
            float z=distanceAt(uv,depths,proj);
            distant=mix(distant,color.sample(screen,uv).rgb,half(margin*smoothstep(38.f,86.f,z)));
        }
        radiance+=distant*half(environment);
    }
    return half4(radiance*half(strength),half(strength*(confidence+environment)));
}
// Restore the soft edge of hot lamps and signs after the scene-managed HDR
// pass is replaced. Share the half-resolution reflection target and upsample.
struct Highlights {
    half4 color [[color(0)]];
    float depth [[depth(any)]];
};
fragment Highlights trackHighlights(Screen in [[stage_in]], constant Frame &f [[buffer(1)]],
                               texture2d<half> color [[texture(0)]], depth2d<float> depths [[texture(2)]]) {
    float2 step=1.6f/float2(color.get_width(),color.get_height());
    half3 bright=0;
    for (int j=-1;j<=1;j+=2) for (int i=-1;i<=1;i+=2) {
        half3 c=color.sample(screen,in.uv+float2(i,j)*step).rgb;
        bright+=c*smoothstep(.69h,.98h,max(max(c.x,c.y),c.z));
    }
    uint2 pixel=min(uint2(in.position.xy)*2+1,uint2(color.get_width(),color.get_height())-1);
    float depth=depths.read(pixel);
    float z=f.projection.w/(depth+f.projection.z);
    // Resolve rain haze once against the final depth, including cars and the
    // skyline. Keep the chase camera and nearby road outside the mist.
    float haze=max(0.f,z-18.f)*.0085f;
    half mist=half(f.atmosphere.z*f.horizon.w*.73f*haze*haze/(1+haze*haze));
    half3 air=weatherSky(half3(f.horizon.rgb),1)*.84h+half3(.048h,.062h,.08h);
    half3 light=mix(bright*.042h,air,mist);
    return {half4(light,mist),depth};
}

// The stencil test selects the union of car and course shadows once.
// Blend occlusion into the free alpha channel without obscuring emissive lamps.
fragment half4 trackShadeShadow(Screen in [[stage_in]], constant Frame &f [[buffer(1)]],
                                texture2d<half> color [[texture(0)]], depth2d<float> depths [[texture(2)]]) {
    float z=distanceAt(in.uv,depths,f.projection);
    half3 hot=color.sample(screen,in.uv).rgb;
    half luminous=smoothstep(.33h,.92h,max(hot.r,max(hot.g,hot.b)));
    half fade=half(1-smoothstep(.72f*f.shadowRange.y,f.shadowRange.y,z));
    return half4(0,0,0,.55h*(1-luminous)*fade);
}
fragment half4 trackComposite(Screen in [[stage_in]], texture2d<half> reflections [[texture(0)]]) {
    float2 d=1.f/float2(reflections.get_width(),reflections.get_height());
    half4 center=reflections.sample(screen,in.uv);
    half3 streak=center.rgb*.28h;
    for (int i=-1;i<=1;i+=2) {
        streak+=reflections.sample(screen,in.uv+d*float2(i*1.14f,i*1.64f)).rgb*.18h;
        streak+=reflections.sample(screen,in.uv+d*float2(-i*1.14f,i*1.64f)).rgb*.18h;
    }
    return half4(streak,center.a);
}

// MARK: - Rain

struct RainBand { float4 start, end, startEdge, endEdge; };
struct Drop {
    float4 position [[position]];
    half2 uv;
    half opacity;
};

// Integer noise keeps each column fixed on its own section when nearby
// sections enter or leave the active window.
uint rainHash(uint x) {
    x=(x^(x>>16))*0x7feb352du;
    x=(x^(x>>15))*0x846ca68bu;
    return x^(x>>16);
}
vertex Drop trackDrop(uint corner [[vertex_id]], uint instance [[instance_id]],
                      constant RainBand *bands [[buffer(0)]], constant Frame &f [[buffer(1)]],
                      constant float4 &motion [[buffer(2)]]) {
    RainBand band=bands[instance>>10];
    uint seed=rainHash((uint(band.start.w)<<10)|(instance&1023u));
    float along=float(seed&65535u)/65536.f;
    float across=float(seed>>16)/32768.f-1;
    float3 ground=mix(band.start.xyz,band.end.xyz,along)+across*mix(band.startEdge.xyz,band.endEdge.xyz,along);
    uint random=rainHash(seed+1);
    // Integer speeds over an eight-metre column make the eight-second clock
    // wrap continuous, including when the game is paused and resumed.
    float speed=7+float(random&3u);
    float height=8*fract(float(random>>16)/65536.f-speed*f.atmosphere.w*.125f);
    float3 head=ground+float3(0,height,0);
    float3 p=(f.view*float4(head,1)).xyz;
    float z=-p.z;
    if (z<1.1f || z>29 || abs(p.x)*f.projection.x>z+2 || abs(p.y)*f.projection.y>z+2)
        return {float4(2,2,0,1),half2(0),0};
    // Project the relative velocity over a short shutter. Expand normal to
    // the streak in pixels so thin drops survive at racing speed.
    float3 trail=(f.view*float4(motion.xyz+float3(0,speed,0),0)).xyz*.011f;
    float2 axis=trail.xy+p.xy*(trail.z/z);
    float2 normal=float2(-axis.y,axis.x)*rsqrt(max(dot(axis,axis),1.e-9f));
    float side=(corner&1u) ? 1.f : -1.f;
    float end=float(corner>>1);
    p+=end*trail;
    float size=float((random>>2)&255u)/255.f;
    float4 clip=float4(p.xy*f.projection.xy,p.z*f.projection.z+f.projection.w,-p.z);
    clip.xy+=normal*side*motion.w*(.68f+.48f*size)*clip.w*float2(f.projection.x/f.projection.y,1);
    float fade=smoothstep(1.1f,2.4f,z)*(1-smoothstep(13.f,29.f,z))*(1-smoothstep(6.f,8.f,height));
    return {clip,half2(side,end),half(fade*(.14f+.26f*size)*f.atmosphere.z)};
}
fragment half4 trackRain(Drop in [[stage_in]], depth2d<float> depths [[texture(1)]]) {
    if (in.position.z<depths.read(uint2(in.position.xy))) discard_fragment();
    half opacity=in.opacity*(1-abs(in.uv.x))*(1-in.uv.y*.88h);
    return half4(half3(.65h,.81h,1.h)*opacity,opacity);
}
