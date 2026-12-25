// Dust and gas are baked at registration. Stars, rings and the globe are analytic.
#include <metal_stdlib>
using namespace metal;

// Runtime Metal compilation cannot resolve SDK framework headers on devices.
// This is the public SceneKit frame-buffer layout through viewportSize.
enum { SCNVertexSemanticPosition = 0, SCNVertexSemanticColor = 3 };
struct SCNSceneBuffer {
    float4x4 viewTransform, inverseViewTransform, projectionTransform;
    float4x4 viewProjectionTransform, viewToCubeTransform, lastFrameViewProjectionTransform;
    float4 ambientLightingColor, fogColor;
    float3 fogParameters;
    float2 inverseResolution;
    float time, sinTime, cosTime, random01, motionBlurIntensity, environmentIntensity;
    float4x4 inverseProjectionTransform, inverseViewProjectionTransform;
    float2 nearFar;
    float4 viewportSize;
};

// First matrix of SceneKit's public per-node buffer; the background needs
// its orientation, not its position. The sampled direction is still in sky
// space, so planets, stars, galaxy and sun rotate as one environment.
struct SkyNodeBuffer { float4x4 modelTransform; };

struct SkyParams {
    float4 sunDir, galaxyNormal, galaxyCenter, planetDir, planetAxis;
    uint seed, probeEdge;
    uint hdr, pad;      // hdr: the frame is post-processed, so the sun and stars are written brighter than white
};
static uint3 pcg3d(uint3 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}

static float3 hash33(int3 c, uint seed) {
    uint3 h = pcg3d(as_type<uint3>(c) + uint3(seed, seed * 7u + 3u, seed * 13u + 5u));
    return float3(h) * (1.0 / 4294967295.0);
}

// Quintic gradient noise, roughly in [-0.8, 0.8].
static float gnoise(float3 p, uint seed) {
    int3 i = int3(floor(p));
    float3 f = p - floor(p);
    float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    #define G(ox, oy, oz) dot(hash33(i + int3(ox, oy, oz), seed) * 2.0 - 1.0, f - float3(ox, oy, oz))
    float n000 = G(0, 0, 0), n100 = G(1, 0, 0), n010 = G(0, 1, 0), n110 = G(1, 1, 0);
    float n001 = G(0, 0, 1), n101 = G(1, 0, 1), n011 = G(0, 1, 1), n111 = G(1, 1, 1);
    #undef G
    return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
               mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

static float fbm(float3 p, int octaves, uint seed) {
    float sum = 0.0, amp = 0.5;
    for (int k = 0; k < octaves; k++) {
        sum += amp * gnoise(p, seed + uint(k) * 101u);
        p = p * 2.03 + float3(1.7, 9.2, 3.1);
        amp *= 0.5;
    }
    return sum;
}


static float4 nebula(float3 d, constant SkyParams &P) {
    // Two emitting clouds behind a much closer, torn foreground dust sheet.
    float lat = dot(d, P.galaxyNormal.xyz);
    float3 q = d * 3.8;
    float fold = fbm(q, 4, P.seed);
    float spine = lat + .31 * fold + .055 * sin(d.x * 7.0);
    float cloud = exp(-8.0 * spine * spine);
    float3 warp = q + float3(fold, spine, -fold) * 1.1;
    float gas = fbm(warp * 1.9, 6, P.seed + 8u);
    float lane = fbm(warp * 3.7, 6, P.seed + 26u);
    float dust = smoothstep(-.16, .15, lane - .35 * gas) * exp(-48.0 * spine * spine);
    float heat = smoothstep(-.08, .28, gas + fold * .5);
    float3 cold = mix(float3(.018,.052,.125), float3(.04,.31,.44), heat);
    float3 fire = mix(float3(.28,.044,.017), float3(1.0,.62,.27), heat);
    float3 light = mix(cold, fire, smoothstep(.10,.51,d.x + .68 * lane));
    float filament = exp(-abs(spine + .16 * lane) * 30.0);
    float3 radiance = light * cloud * (.10 + .54 * heat + filament * .41);
    return float4(radiance * (1.0 - .88 * dust), 1.0 - .94 * dust);
}

kernel void bakeSky(texturecube<float, access::write> field [[texture(0)]],
                    device half4 *probe [[buffer(1)]],
                    constant SkyParams &P [[buffer(2)]],
                    uint3 gid [[thread_position_in_grid]]) {
    uint edge = field.get_width();
    if (gid.x >= edge || gid.y >= edge || gid.z >= 6) return;
    float2 uv = (float2(gid.xy) + .5) * (2.0 / float(edge)) - 1.0;
    float3 rays[] = {float3(1,-uv.y,-uv.x),float3(-1,-uv.y,uv.x),
                     float3(uv.x,1,uv.y),float3(uv.x,-1,-uv.y),
                     float3(uv.x,-uv.y,1),float3(-uv.x,-uv.y,-1)};
    float3 d = normalize(rays[gid.z]);
    // Deep space base, slightly bluer away from the galactic plane.
    float lat = dot(d, P.galaxyNormal.xyz);
    float3 col = mix(float3(0.0020, 0.0022, 0.0035), float3(0.0010, 0.0016, 0.0040), abs(lat));

    // Milky Way: gaussian band + bulge, broken up by fbm, cut by dust lanes.
    float band  = exp(-lat * lat / (2.0 * 0.13 * 0.13));
    float bulge = exp(-(1.0 - dot(d, P.galaxyCenter.xyz)) * 3.5) * exp(-lat * lat / (2.0 * 0.22 * 0.22));
    float structure = saturate(0.55 + 0.9 * fbm(d * 6.0, 5, P.seed + 40u));
    float lane = smoothstep(-0.05, 0.25, fbm(d * 4.5 + float3(3.0), 4, P.seed + 41u))
               * exp(-lat * lat / (2.0 * 0.045 * 0.045));
    // Keep the warm galactic core subdued beside the sun.
    float3 galaxy = (float3(0.50, 0.58, 0.78) * band * structure + float3(1.0, 0.78, 0.52) * bulge * 0.35) * 0.09;
    galaxy *= 1.0 - 0.9 * lane;
    col += galaxy;

    float4 nb = nebula(d, P);
    col = col * nb.a + nb.rgb;
    field.write(float4(sqrt(saturate(col)), 1.0), gid.xy, gid.z);
    uint stride = edge / P.probeEdge;
    if (all(gid.xy % stride == stride/2))
        probe[(gid.z * P.probeEdge + gid.y/stride) * P.probeEdge + gid.x/stride] = half4(half3(col), 1);
}

struct SkyVertex {
    float3 position [[attribute(SCNVertexSemanticPosition)]];
};
struct SkyVarying {
    float4 position [[position]];
    float3 direction;
};
vertex SkyVarying skyVertex(SkyVertex in [[stage_in]],
                            constant SCNSceneBuffer &scn_frame [[buffer(0)]],
                            constant SkyNodeBuffer &scn_node [[buffer(1)]]) {
    SkyVarying out;
    // Ignore translation: the sky stays infinitely far away as the ship moves.
    float4 view = scn_frame.viewTransform * scn_node.modelTransform * float4(in.position, 0);
    out.position = scn_frame.projectionTransform * view;
    out.position.z = out.position.w;
    out.direction = in.position;
    return out;
}

static float3 displaySky(float3 col) {
    // Keep the sky palette in the display range; the post-process leaves it as it is.
    col = max(col, 0.0);
    return col / (1.0 + col);
}

// The sun's disc when the frame is post-processed, in multiples of display white.
constant float kSunRadiance = 40.0;

static float skyVignette(float2 pixel, constant SCNSceneBuffer &frame) {
    // Match the old camera's sky falloff without retaining its postprocess targets.
    float2 q = (pixel - frame.viewportSize.zw) / frame.viewportSize.xy * 2 - 1;
    return clamp(1.045 - dot(q * q, float2(0.44, 0.34)), 0.2, 1.0);
}

// The planet centre is one unit away. Solve in that space so the far arc
// disappears behind the globe and the near arc can shadow the cloud tops.
static float ringDensity(float r, float footprint) {
    float bands = sin(r * 53.0) * .14 + sin(r * 103.0) * .09 + sin(r * 287.0) * .065;
    float profile = smoothstep(1.18, 1.52, r) * (1.0 - smoothstep(1.82,1.86,r))
                  + .51 * smoothstep(1.90,1.92,r) * (1.0 - smoothstep(2.12,2.18,r))
                  + .32 * smoothstep(2.24,2.25,r) * (1.0 - smoothstep(2.26,2.275,r));
    return profile * (.77 + bands * (1.0 - smoothstep(.01,.05,footprint)));
}
static float ringDistance(float3 d, constant SkyParams &P) {
    float den = dot(d,P.planetAxis.xyz);
    return abs(den) > .001 ? dot(P.planetDir.xyz,P.planetAxis.xyz) / den : -1.0;
}

fragment half4 skyFragment(SkyVarying in [[stage_in]],
                           texturecube<float> skyField [[texture(0)]],
                           constant SCNSceneBuffer &scn_frame [[buffer(0)]],
                           constant SkyParams &P [[buffer(2)]]) {
    float3 d = normalize(in.direction);
    float pix = max(length(dfdx(d)), length(dfdy(d)));
    constexpr sampler filtering(filter::linear);
    float3 encoded = skyField.sample(filtering,d).rgb;
    float3 col = encoded * encoded;
    float3 sun = 0.0;
    // The sun's disc and corona sit in the sky, so ships and the planet
    // occlude it like any other backdrop. sunDir.w is its angular radius.
    {
        float3 sd = P.sunDir.xyz;
        float sr = P.sunDir.w;
        float a = 2.0 * asin(min(length(d - sd) * 0.5, 1.0));    // angle from the sun's centre, precise near it
        float3 sunColour = float3(1.0, 0.93, 0.82);
        float disc = 1.0 - smoothstep(sr - pix, sr + pix, a);
        float limb = 0.55 + 0.45 * sqrt(saturate(1.0 - (a / sr) * (a / sr)));
        float outside = max(a - sr, 0.0);
        float corona = exp(-outside / (sr * 0.35)) * 1.6 + exp(-outside / (sr * 2.5)) * 0.25 + exp(-a / (sr * 14.0)) * 0.03;
        col += sunColour * corona * (1.0 - disc);
        sun = sunColour * disc * limb;
    }

    // Gas giant with atmosphere.
    float3 pc = P.planetDir.xyz;
    float pr = sin(P.planetDir.w);
    float b = dot(d, pc);
    float s = sqrt(max(1.0 - b * b, 0.0));             // sin of angle from planet centre
    if (b > 0.0) {
        float3 light = P.sunDir.xyz;
        // Halo: scattering in the outer atmosphere, brighter toward the sun.
        float h = (s - pr) / pr;
        if (h > 0.0) {
            float3 hn = normalize(d * b - pc);
            float lit = saturate(dot(hn, light) * 0.9 + 0.25);
            col += float3(0.35, 0.55, 1.0) * exp(-h * 22.0) * lit * 0.6;
        }
        float coverage = smoothstep(-pix, pix, pr - s);
        if (coverage > 0.0) {
            float disc = max(b * b - (1.0 - pr * pr), 0.0);
            float3 hit = d * (b - sqrt(disc));
            float3 N = normalize(hit - pc);
            float plat = dot(N, P.planetAxis.xyz);
            float warp = fbm(N * 3.0, 4, P.seed + 60u);
            float bands = fbm(float3(plat * 17.0 + warp * 1.15, warp * 0.5, 0.0), 4, P.seed + 61u);
            float3 surf = mix(float3(.88,.77,.57), float3(.26,.12,.075), smoothstep(-0.2, 0.25, bands));
            surf = mix(surf, float3(0.92, 0.88, 0.80), smoothstep(0.25, 0.45, fbm(N * 14.0, 3, P.seed + 62u)) * 0.3);
            float ndl = dot(N, light);
            float diff = smoothstep(-0.08, 0.35, ndl) * saturate(ndl * 0.8 + 0.2);
            float rim = pow(1.0 - saturate(dot(N, -d)), 3.0);
            float3 atm = float3(0.35, 0.55, 1.0) * rim * saturate(ndl + 0.35) * 0.9;
            float crossing = -pr * plat / dot(light, P.planetAxis.xyz);
            float shade = crossing > 0 ? ringDensity(length(N + light * crossing/pr), pix/pr) : 0;
            float3 night = float3(.003,.011,.029) * (.5 + rim);
            float3 planet = night + surf * diff * (1.0 - .69 * shade) + atm;
            col = mix(col, planet, coverage);
            sun *= 1.0 - coverage;
        }
    }

    float t = ringDistance(d, P);
    if (t > 0 && t < 1.7 && (b < 0 || s > pr || t < b - sqrt(max(pr*pr-s*s,0.0)))) {
        float3 v = d*t - pc;
        float r = length(v) / pr;
        float opacity = ringDensity(r, t*pix/pr);
        float night = step(dot(v,P.sunDir.xyz),0.0) *
                      (1.0 - smoothstep(.97,1.03,length(cross(v,P.sunDir.xyz))/pr));
        float3 ice = mix(float3(.54,.42,.29),float3(.87,.86,.78),smoothstep(1.5,2.1,r));
        col = mix(col, ice * (.77 - .73*night), opacity);
        sun *= 1.0 - opacity;
    }
    float vignette = skyVignette(in.position.xy, scn_frame);
    // Post-processed, the disc is written as bright as it is, far above white, and
    // blooms in proportion; the rest of the sky looks the same either way.
    if (P.hdr != 0) return half4(half3(displaySky(col * vignette) + sun * (kSunRadiance * vignette)), 1);
    return half4(half3(displaySky((col + sun * 9.0) * vignette)), 1);
}

struct StarVertex {
    float3 position [[attribute(SCNVertexSemanticPosition)]];
    float4 colour [[attribute(SCNVertexSemanticColor)]];
};
struct StarVarying {
    float4 position [[position]];
    float size [[point_size]];
    float scale;        // sprite size over a faint star's; bright stars get room for a halo
    half3 colour;
};
vertex StarVarying starVertex(StarVertex in [[stage_in]],
                              constant SCNSceneBuffer &scn_frame [[buffer(0)]],
                              constant SkyNodeBuffer &scn_node [[buffer(1)]],
                              constant SkyParams &P [[buffer(2)]]) {
    StarVarying out;
    float4 view = scn_frame.viewTransform * scn_node.modelTransform * float4(in.position, 0);
    out.position = scn_frame.projectionTransform * view;
    out.position.z = out.position.w;
    // Fixed angular radius keeps stars sharp independently of sky mesh density.
    float brightness = in.colour.a;
    out.scale = clamp(sqrt(brightness * 0.5), 1.0, 4.0);
    out.size = max(1.0, 0.00092 * 3.0 * scn_frame.projectionTransform[1][1] * scn_frame.viewportSize.y) * out.scale;
    if (dot(in.position, P.planetDir.xyz) > cos(P.planetDir.w)) brightness = 0;
    float t = ringDistance(in.position, P);
    if (t > 0) brightness *= 1.0 - ringDensity(length(in.position*t-P.planetDir.xyz)/sin(P.planetDir.w), .01);
    out.colour = half3(in.colour.rgb * brightness);
    return out;
}
fragment half4 starFragment(StarVarying in [[stage_in]], float2 uv [[point_coord]],
                            constant SCNSceneBuffer &scn_frame [[buffer(0)]],
                            constant SkyParams &P [[buffer(2)]]) {
    // r is measured in a faint star's core widths, so every core stays sharp;
    // the extra sprite area of a bright star holds a soft halo and faint spikes.
    float2 r = (uv - 0.5) * 6 * in.scale;
    float extra = in.scale - 1.0;
    float halo = exp(-dot(r, r) / (2.0 * in.scale * in.scale)) * 0.06 * extra;
    float spikes = (exp(-abs(r.x) * 2.5) * exp(-abs(r.y) / in.scale) + exp(-abs(r.y) * 2.5) * exp(-abs(r.x) / in.scale)) * 0.04 * extra;
    float edge = 1.0 - smoothstep(0.7, 1.0, length(uv - 0.5) * 2.0);
    float glow = (exp(-dot(r, r) * 0.5) + (halo + spikes) * edge) * skyVignette(in.position.xy, scn_frame);
    float3 c = float3(in.colour) * glow;
    if (P.hdr == 0) return half4(half3(displaySky(c)), 1);
    // Post-processed: the same curve on the strongest channel, which keeps the star's
    // colour for its bloom, and then the bright end stretched back out above white.
    // A faint star is left as it was; the brightest reach about ten times white.
    float peak = max(c.r, max(c.g, c.b));
    float y = peak / (1.0 + peak);
    return half4(half3(c / ((1.0 + peak) * (1.0 - y * y * y))), 1);
}
