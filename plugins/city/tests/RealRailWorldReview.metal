#include <metal_stdlib>
using namespace metal;
struct Params { float4x4 vp; int4 origin; int4 tile; float4 tint; float4 scale; int4 finish; };
struct FloatVertex { float3 p [[attribute(0)]];float3 n [[attribute(1)]];float2 uv [[attribute(2)]];float4 c [[attribute(3)]]; };
struct Surface { ushort4 p [[attribute(0)]];float3 n [[attribute(1)]];ushort2 uv [[attribute(2)]];float ao [[attribute(3)]];};
struct Out { float4 clip [[position]];float3 p;float3 n;float2 uv;float ao; };
static Out output(float3 p,float3 n,float2 uv,float ao,constant Params &s){
    Out o;o.p=p;o.n=n;o.uv=uv*s.scale.xy;o.ao=ao;float3 displayed=s.finish.z?float3(p.x-.25f*p.y,0.f,p.z-.40f*p.y):p;o.clip=s.vp*float4(displayed,1);return o;
}
vertex Out railFloat(FloatVertex v [[stage_in]],constant Params&s [[buffer(1)]]){return output(v.p,v.n,v.uv,v.c.r,s);}
vertex Out railStaticWorld(Surface v [[stage_in]],constant Params&s [[buffer(1)]],device const short *pages [[buffer(2)]]){
    float3 pos;float2 uv;meshDecodeWorldSurface(v.p,v.uv,pages,s.scale.z,pos,uv);return output(pos,v.n,uv,v.ao,s);
}
fragment float4 railSurface(Out i [[stage_in]],constant Params&s [[buffer(1)]],texture2d<float> tex [[texture(0)]],
                            texture2d<float> concrete [[texture(1)]],sampler actualSampler [[sampler(0)]]) {
    // Same production photo/tint/UV and sky-visibility data in both stages;
    // fixed ambient+sun lighting for this isolated direct-Metal comparison.
    if(s.finish.z)return float4(.10,.10,.10,1);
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
