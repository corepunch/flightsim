#include <metal_stdlib>
using namespace metal;
struct Params { float4x4 vp; int4 origin; int4 tile; float4 tint; float4 scale; int4 finish; };
struct FloatVertex { float3 p [[attribute(0)]];float3 n [[attribute(1)]];float2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct Lit { ushort3 p [[attribute(0)]];float3 n [[attribute(1)]];ushort2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct Baked { ushort3 p [[attribute(0)]];ushort2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct WideLit { ushort3 p [[attribute(0)]];float3 n [[attribute(1)]];float2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct WideBaked { ushort3 p [[attribute(0)]];float2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
// Diagnostic alternative: preserve original float32 positions while storing
// the same admitted compact normal/UV/AO data. Different descriptor/layout;
// not a change to the portable MPV1 wire format.
struct ExactLit { float3 p [[attribute(0)]];float3 n [[attribute(1)]];ushort2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct ExactBaked { float3 p [[attribute(0)]];ushort2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct ExactWideLit { float3 p [[attribute(0)]];float3 n [[attribute(1)]];float2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct ExactWideBaked { float3 p [[attribute(0)]];float2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct Out { float4 clip [[position]];float3 p;float3 n;float2 uv;float ao; };
static float3 position(ushort3 p,constant Params &s){return float3(int3(p)+s.origin.xyz)/512.f;}
static float2 texcoord(ushort2 q,constant Params &s){return s.tile.z==1?float2(q)/65535.f:float2(int2(q)+s.tile.xy*2048)/2048.f;}
static Out output(float3 p,float3 n,float2 uv,float ao,constant Params &s){
    Out o;o.p=p;o.n=n;o.uv=uv*s.scale.xy;o.ao=ao;o.clip=s.vp*float4(p,1);return o;
}
vertex Out railFloat(FloatVertex v [[stage_in]],constant Params&s [[buffer(1)]]){return output(v.p,v.n,v.uv,v.c.r,s);}
vertex Out railLit(Lit v [[stage_in]],constant Params&s [[buffer(1)]]){return output(position(v.p,s),v.n,texcoord(v.uv,s),v.c.r,s);}
vertex Out railBaked(Baked v [[stage_in]],constant Params&s [[buffer(1)]]){return output(position(v.p,s),float3(0,1,0),texcoord(v.uv,s),v.c.r,s);}
vertex Out railWideLit(WideLit v [[stage_in]],constant Params&s [[buffer(1)]]){return output(position(v.p,s),v.n,v.uv,v.c.r,s);}
vertex Out railWideBaked(WideBaked v [[stage_in]],constant Params&s [[buffer(1)]]){return output(position(v.p,s),float3(0,1,0),v.uv,v.c.r,s);}
vertex Out railExactLit(ExactLit v [[stage_in]],constant Params&s [[buffer(1)]]){return output(v.p,v.n,texcoord(v.uv,s),v.c.r,s);}
vertex Out railExactBaked(ExactBaked v [[stage_in]],constant Params&s [[buffer(1)]]){return output(v.p,float3(0,1,0),texcoord(v.uv,s),v.c.r,s);}
vertex Out railExactWideLit(ExactWideLit v [[stage_in]],constant Params&s [[buffer(1)]]){return output(v.p,v.n,v.uv,v.c.r,s);}
vertex Out railExactWideBaked(ExactWideBaked v [[stage_in]],constant Params&s [[buffer(1)]]){return output(v.p,float3(0,1,0),v.uv,v.c.r,s);}
fragment float4 railSurface(Out i [[stage_in]],constant Params&s [[buffer(1)]],texture2d<float> tex [[texture(0)]],
                            texture2d<float> concrete [[texture(1)]],sampler actualSampler [[sampler(0)]]) {
    // Same production photo/tint/UV and sky-visibility data in both stages;
    // fixed ambient+sun lighting for this isolated direct-Metal comparison.
    float3 col=tex.sample(actualSampler,i.uv).rgb*s.tint.rgb;
    if(s.finish.x==1) {
        // Actual City TrimShader world-coordinate weathering.
        constexpr sampler tiled(filter::linear,mip_filter::linear,address::repeat);
        float3 n=normalize(i.n);float2 wall=float2(dot(i.p.xz,float2(-n.z,n.x)),i.p.y);
        float2 uv=abs(n.y)>0.7?i.p.xz:wall;
        float streak=concrete.sample(tiled,uv*float2(.36,.12)).g,damp=concrete.sample(tiled,uv*float2(.083,.21)).g;
        col*=1.0-.07*(1.0-smoothstep(.045,.088,streak))*(1.0-smoothstep(.06,.105,damp));
    } else if(s.finish.x==2) {
        // Actual City WarningShader tactile dot profile.
        float2 p=i.p.xz*20.0,dotUV=fract(p)-.5;
        float weight=saturate(1.0-length(fwidth(p)));
        col*=1.0+weight*(1.9*dotUV.y-.24)*(1.0-smoothstep(.18,.27,length(dotUV)));
    }
    if(s.finish.y)col*=.50*i.ao+.50*max(dot(normalize(i.n),normalize(float3(.25,1,.4))),0.f);
    return float4(col,1);
}
