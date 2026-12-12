#import "Procedural/Procedural.h"
#import "Track.h"

static float ClampF(float x, float a, float b) {
    return fminf(fmaxf(x, a), b);
}
static float Rand(SplitMix64 *r, float a, float b) {
    return SplitMix64Float(r, a, b);
}
static uint64_t Below(SplitMix64 *r, uint64_t n) {
    uint64_t threshold = (uint64_t)(-n) % n;
    for (;;) {
        __uint128_t product = (__uint128_t)SplitMix64Next(r) * n;
        if ((uint64_t)product >= threshold) return (uint64_t)(product >> 64);
    }
}
static NSInteger RandInt(SplitMix64 *r, NSInteger a, NSInteger b) {
    return a + (NSInteger)Below(r, (uint64_t)(b - a));
}
static simd_float3 *Points(NSData *d) {
    return (simd_float3 *)d.bytes;
}
static NSData *Data3(const simd_float3 *p, NSUInteger n) {
    return [NSData dataWithBytes:p length:n * sizeof(simd_float3)];
}

@implementation TrackCurve
- (instancetype)initWithRadius:(float)radius
                    pointCount:(NSInteger)count
                      altitude:(float)altitude
                     cornerCut:(NSNumber *)cut
                       corners:(NSData *)corners
                     deformers:(NSData *)deformers {
    if ((self = [super init])) {
        _radius = radius;
        _pointCount = count;
        _altitude = altitude;
        _cornerCut = [cut copy];
        _corners = [corners copy];
        _deformers = [deformers copy] ?: [NSData data];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[TrackCurve allocWithZone:zone] initWithRadius:_radius
                                                pointCount:_pointCount
                                                  altitude:_altitude
                                                 cornerCut:_cornerCut
                                                   corners:_corners
                                                 deformers:_deformers];
}
- (NSData *)controlPoints {
    NSInteger n = _corners ? (NSInteger)(_corners.length / sizeof(simd_float3)) : _pointCount;
    if (n <= 0) return [NSData data];
    NSMutableData *jit = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(float)];
    float *j = jit.mutableBytes;
    const CurveDeformer *ds = (const CurveDeformer *)_deformers.bytes;
    NSUInteger dn = _deformers.length / sizeof(CurveDeformer);
    for (NSUInteger k = 0; k < dn; k++)
        if (ds[k].kind == CurveDeformerJitter) {
            SplitMix64 r = SplitMix64Make(ds[k].value.jitter.seed);
            for (NSInteger i = 0; i < n; i++) j[i] += Rand(&r, -1, 1) * ds[k].value.jitter.amount;
        }
    NSMutableData *raw = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(simd_float3)];
    simd_float3 *p = raw.mutableBytes;
    if (_corners) {
        memcpy(p, _corners.bytes, raw.length);
    } else
        for (NSInteger i = 0; i < n; i++) {
            float a = (float)i / (float)n * (2 * (float)M_PI), r = _radius * (1 + j[i]), y = _altitude;
            for (NSUInteger k = 0; k < dn; k++) {
                CurveDeformer d = ds[k];
                switch (d.kind) {
                case CurveDeformerLobes:
                    r += _radius * d.value.lobes.amount *
                         sinf((float)d.value.lobes.count * a + d.value.lobes.phase);
                    break;
                case CurveDeformerPinch: {
                    float delta = remainderf(a - d.value.pinch.angle, 2 * (float)M_PI);
                    r -= _radius * d.value.pinch.amount *
                         expf(-(delta * delta) / (2 * d.value.pinch.width * d.value.pinch.width));
                    break;
                }
                case CurveDeformerHills:
                    y += d.value.hills.height * sinf((float)d.value.hills.count * a + d.value.hills.phase);
                    break;
                default:
                    break;
                }
            }
            p[i] = simd_make_float3(cosf(a) * r, y, sinf(a) * r);
        }
    for (NSUInteger k = 0; k < dn; k++) {
        CurveDeformer d = ds[k];
        if (d.kind == CurveDeformerStretch)
            for (NSInteger i = 0; i < n; i++) {
                p[i].x *= d.value.stretch.x;
                p[i].z *= d.value.stretch.z;
            }
        else if (d.kind == CurveDeformerShear)
            for (NSInteger i = 0; i < n; i++) p[i].x += p[i].z * d.value.shear;
        else if (d.kind == CurveDeformerWarp) {
            Noise2D *noise = [[Noise2D alloc] initWithSeed:d.value.warp.seed];
            for (NSInteger i = 0; i < n; i++) {
                float dx = [noise fbm:p[i].x / d.value.warp.scale
                                    y:p[i].z / d.value.warp.scale
                              octaves:2
                               period:0
                                 gain:0.5],
                      dz = [noise fbm:p[i].x / d.value.warp.scale + 37.3f
                                    y:p[i].z / d.value.warp.scale - 11.9f
                              octaves:2
                               period:0
                                 gain:0.5];
                p[i].x += dx * d.value.warp.amount * 2;
                p[i].z += dz * d.value.warp.amount * 2;
            }
        }
    }
    if (!_cornerCut) return raw;
    float cut = _cornerCut.floatValue;
    NSMutableData *path = [NSMutableData data];
    NSInteger longestStart = 0, longestCount = 0;
    float longest = 0;
    const float spacing = 30;
    for (NSInteger i = 0; i < n; i++) {
        simd_float3 a = p[(i + n - 1) % n], c = p[i], b = p[(i + 1) % n];
        float d = fminf(cut * fminf(simd_distance(a, c), simd_distance(c, b)), 170);
        simd_float3 entry = c + simd_normalize(a - c) * d, exit = c + simd_normalize(b - c) * d;
        NSInteger steps =
            (NSInteger)fmaxf(4, floorf((simd_distance(entry, c) + simd_distance(c, exit)) / spacing));
        for (NSInteger q = 0; q < steps; q++) {
            float t = (float)q / (float)steps, u = 1 - t;
            simd_float3 v = entry * (u * u) + c * (2 * u * t) + exit * (t * t);
            [path appendBytes:&v length:sizeof(v)];
        }
        simd_float3 nextC = p[(i + 1) % n], prev = p[i], next = p[(i + 2) % n];
        float nd = fminf(cut * fminf(simd_distance(prev, nextC), simd_distance(nextC, next)), 170);
        simd_float3 nextEntry = nextC + simd_normalize(prev - nextC) * nd;
        float len = simd_distance(exit, nextEntry);
        NSInteger straight = (NSInteger)fmaxf(1, floorf(len / spacing));
        if (len > longest) {
            longest = len;
            longestStart = (NSInteger)(path.length / sizeof(simd_float3));
            longestCount = straight;
        }
        for (NSInteger q = 0; q < straight; q++) {
            simd_float3 v = exit + (nextEntry - exit) * ((float)q / (float)straight);
            [path appendBytes:&v length:sizeof(v)];
        }
    }
    simd_float3 *pp = path.mutableBytes;
    NSInteger count = (NSInteger)(path.length / sizeof(simd_float3)),
              first = (longestStart + longestCount / 3) % count;
    NSMutableData *rot = [NSMutableData dataWithLength:path.length];
    simd_float3 *rp = rot.mutableBytes;
    for (NSInteger i = 0; i < count; i++) rp[i] = pp[(first + i) % count];
    if (_corners)
        for (NSInteger i = 0; i < count; i++) {
            float a = (float)i / (float)count * 2 * (float)M_PI, y = rp[i].y;
            for (NSUInteger k = 0; k < dn; k++)
                if (ds[k].kind == CurveDeformerHills)
                    y += ds[k].value.hills.height *
                         sinf((float)ds[k].value.hills.count * a + ds[k].value.hills.phase);
            rp[i].y = y;
        }
    return rot;
}
- (BOOL)isClearGap:(float)gap {
    NSData *d = [self controlPoints];
    const simd_float3 *p = d.bytes;
    NSInteger n = (NSInteger)(d.length / sizeof(*p));
    for (NSInteger i = 0; i < n; i++)
        for (NSInteger j = i + 1; j < n; j++) {
            NSInteger span = j - i;
            if (MIN(span, n - span) > 7) {
                simd_float2 v = simd_make_float2(p[i].x - p[j].x, p[i].z - p[j].z);
                if (simd_length_squared(v) < gap * gap) return NO;
            }
        }
    return YES;
}
+ (instancetype)circuitSeed:(uint64_t)seed {
    for (uint64_t attempt = 0; attempt < 24; attempt++) {
        uint64_t s = seed + attempt * 1009;
        SplitMix64 r = SplitMix64Make(s * UINT64_C(2654435761) + 17);
        NSInteger count = RandInt(&r, 5, 8);
        simd_float2 axes = simd_make_float2(Rand(&r, 620, 820), Rand(&r, 360, 500));
        float turn = Rand(&r, 0, 2 * (float)M_PI), cs = cosf(turn), sn = sinf(turn);
        simd_float2 base[7];
        for (NSInteger i = 0; i < count; i++) {
            float a = ((float)i + Rand(&r, -0.28f, 0.28f)) / (float)count * 2 * (float)M_PI,
                  rad = Rand(&r, 0.85f, 1.15f);
            simd_float2 v = simd_make_float2(cosf(a) * axes.x * rad, sinf(a) * axes.y * rad);
            base[i] = simd_make_float2(v.x * cs - v.y * sn, v.x * sn + v.y * cs);
        }
        simd_float2 centre = simd_make_float2(0, 0);
        for (NSInteger i = 0; i < count; i++) centre += base[i];
        centre /= count;
        simd_float2 corners[64];
        NSInteger cn = 0;
        for (NSInteger i = 0; i < count; i++) {
            simd_float2 a = base[i], b = base[(i + 1) % count];
            corners[cn++] = a;
            float length = simd_distance(a, b);
            simd_float2 along = (b - a) / length, mid = (a + b) * 0.5f,
                        inward = simd_make_float2(-along.y, along.x);
            if (simd_dot(inward, centre - mid) < 0) inward = -inward;
            float roll = Rand(&r, 0, 1);
            simd_float2 at = a + along * Rand(&r, 0.4f, 0.6f) * length;
            if (length > 420 && roll > 0.25f) {
                if (roll < 0.5f) {
                    float half = Rand(&r, 75, 110),
                          offset = Rand(&r, 35, 60) * (Rand(&r, 0, 1) < 0.5f ? -1 : 1);
                    corners[cn++] = at - along * half;
                    corners[cn++] = at + inward * offset;
                    corners[cn++] = at + along * half;
                } else {
                    BOOL outward = roll > 0.78f;
                    float width = fminf(Rand(&r, 190, 290), length * 0.42f), depth = Rand(&r, 150, 250);
                    if (!outward) depth = fminf(depth, simd_distance(mid, centre) * 0.5f);
                    if (depth > 120) {
                        simd_float2 normal = outward ? -inward : inward;
                        float taper = width * Rand(&r, 0.05f, 0.2f), half = width / 2;
                        corners[cn++] = at - along * half;
                        corners[cn++] = at - along * (half - taper) + normal * depth;
                        corners[cn++] = at + along * (half - taper) + normal * depth;
                        corners[cn++] = at + along * half;
                    }
                }
            }
        }
        CurveDeformer ds[3] = {
            {.kind = CurveDeformerHills, .value.hills = {1, Rand(&r, 24, 42), Rand(&r, 0, 2 * (float)M_PI)}},
            {.kind = CurveDeformerHills, .value.hills = {2, Rand(&r, 12, 22), Rand(&r, 0, 2 * (float)M_PI)}},
            {.kind = CurveDeformerHills, .value.hills = {3, Rand(&r, 4, 10), Rand(&r, 0, 2 * (float)M_PI)}}};
        simd_float3 cp[64];
        for (NSInteger i = 0; i < cn; i++) cp[i] = simd_make_float3(corners[i].x, 0, corners[i].y);
        TrackCurve *curve = [[self alloc] initWithRadius:330
                                              pointCount:48
                                                altitude:0
                                               cornerCut:@0.42
                                                 corners:Data3(cp, cn)
                                               deformers:[NSData dataWithBytes:ds length:sizeof(ds)]];
        if ([curve isClearGap:75]) return curve;
    }
    SplitMix64 r = SplitMix64Make(seed * UINT64_C(2654435761) + 17);
    NSInteger count = RandInt(&r, 5, 8);
    simd_float2 axes = simd_make_float2(Rand(&r, 620, 820), Rand(&r, 360, 500));
    float turn = Rand(&r, 0, 2 * (float)M_PI), cs = cosf(turn), sn = sinf(turn);
    simd_float2 base[7], centre = simd_make_float2(0, 0);
    for (NSInteger i = 0; i < count; i++) {
        float a = ((float)i + Rand(&r, -.28f, .28f)) / (float)count * 2 * (float)M_PI,
              rad = Rand(&r, .85f, 1.15f);
        simd_float2 v = simd_make_float2(cosf(a) * axes.x * rad, sinf(a) * axes.y * rad);
        base[i] = simd_make_float2(v.x * cs - v.y * sn, v.x * sn + v.y * cs);
        centre += base[i];
    }
    centre /= count;
    for (NSInteger i = 0; i < count; i++) {
        simd_float2 a = base[i], b = base[(i + 1) % count], along = (b - a) / simd_distance(a, b),
                    mid = (a + b) * .5f, inward = simd_make_float2(-along.y, along.x);
        if (simd_dot(inward, centre - mid) < 0) inward = -inward;
        (void)inward;
        Rand(&r, 0, 1);
        Rand(&r, .4f, .6f);
    }
    CurveDeformer ds[3] = {
        {.kind = CurveDeformerHills, .value.hills = {1, Rand(&r, 24, 42), Rand(&r, 0, 2 * (float)M_PI)}},
        {.kind = CurveDeformerHills, .value.hills = {2, Rand(&r, 12, 22), Rand(&r, 0, 2 * (float)M_PI)}},
        {.kind = CurveDeformerHills, .value.hills = {3, Rand(&r, 4, 10), Rand(&r, 0, 2 * (float)M_PI)}}};
    simd_float3 cp[7];
    for (NSInteger i = 0; i < count; i++) cp[i] = simd_make_float3(base[i].x, 0, base[i].y);
    return [[self alloc] initWithRadius:330
                             pointCount:48
                               altitude:0
                              cornerCut:@0.42
                                corners:Data3(cp, count)
                              deformers:[NSData dataWithBytes:ds length:sizeof(ds)]];
}
+ (instancetype)randomSeed:(uint64_t)seed {
    SplitMix64 r = SplitMix64Make(seed * 7919 + 13);
    CurveDeformer ds[10];
    NSInteger n = 0;
    ds[n++] = (CurveDeformer){
        .kind = CurveDeformerLobes,
        .value.lobes = {RandInt(&r, 2, 4), Rand(&r, 0.12f, 0.22f), Rand(&r, 0, 2 * (float)M_PI)}};
    ds[n++] = (CurveDeformer){.kind = CurveDeformerJitter, .value.jitter = {Rand(&r, 0.13f, 0.2f), seed + 7}};
    NSInteger pc = RandInt(&r, 1, 3);
    for (NSInteger i = 0; i < pc; i++)
        ds[n++] = (CurveDeformer){
            .kind = CurveDeformerPinch,
            .value.pinch = {Rand(&r, 0, 2 * (float)M_PI), Rand(&r, 0.2f, 0.32f), Rand(&r, 0.25f, 0.4f)}};
    for (NSInteger c = 1; c <= 3; c++) {
        float lo = c == 1 ? 16 : c == 2 ? 8 : 3, hi = c == 1 ? 28 : c == 2 ? 16 : 8;
        ds[n++] = (CurveDeformer){.kind = CurveDeformerHills,
                                  .value.hills = {c, Rand(&r, lo, hi), Rand(&r, 0, 2 * (float)M_PI)}};
    }
    ds[n++] = (CurveDeformer){.kind = CurveDeformerStretch,
                              .value.stretch = {Rand(&r, 0.85f, 1.35f), Rand(&r, 0.85f, 1.2f)}};
    ds[n++] = (CurveDeformer){.kind = CurveDeformerShear, .value.shear = Rand(&r, -0.25f, 0.25f)};
    return [[self alloc] initWithRadius:Rand(&r, 480, 560)
                             pointCount:RandInt(&r, 9, 13)
                               altitude:0
                              cornerCut:@(Rand(&r, 0.26f, 0.34f))
                                corners:nil
                              deformers:[NSData dataWithBytes:ds length:(NSUInteger)n * sizeof(*ds)]];
}
@end

TrackTheme TrackThemeStreetNight(TrackTheme t) {
    t.skyZenith = simd_make_float3(.052f, .064f, .11f);
    t.skyHorizon = simd_make_float3(.075f, .104f, .18f);
    t.skyGlow = simd_make_float3(.16f, .24f, .43f);
    t.stars = .28f;
    t.fogStart = 110;
    t.fogEnd = 850;
    t.sunColor = simd_make_float3(.77f, .85f, 1);
    t.sunIntensity = 975;
    t.sunAngles.x = -(float)M_PI / 3;
    t.ambient = 125;
    t.environment = .75;
    return t;
}
static TrackTheme MakeTheme(TrackLandmark landmark, TrackThemeEdge edge, simd_float3 zen, simd_float3 hor, simd_float3 glow,
                            float stars, simd_float3 a, simd_float3 b, simd_float3 paint, simd_float3 metal,
                            simd_float3 hull, simd_float3 window, float rust,
                            simd_float3 sun, float intensity, simd_float2 angles, float ambient, float env,
                            float fs, float fe) {
    TrackTheme t = {0};
    t.landmark = landmark;
    t.edge = edge;
    t.skyZenith = zen;
    t.skyHorizon = hor;
    t.skyGlow = glow;
    t.stars = stars;
    t.fogStart = fs;
    t.fogEnd = fe;
    t.neonA = a;
    t.neonB = b;
    t.paint = paint;
    t.metal = metal;
    t.hull = hull;
    t.window = window;
    t.rust = rust;
    t.sunColor = sun;
    t.sunIntensity = intensity;
    t.sunAngles = angles;
    t.ambient = ambient;
    t.environment = env;
    return t;
}
TrackTheme TrackThemeNeonNight(void) {
    return MakeTheme(TrackLandmarkBeacon, TrackThemeEdgeKerb, simd_make_float3(.015f, .02f, .07f),
                     simd_make_float3(.11f, .23f, .36f), simd_make_float3(.94f, .38f, .24f), 1,
                     simd_make_float3(.08f, .82f, 1), simd_make_float3(1, .19f, .068f),
                     simd_make_float3(.78f, .14f, .14f),
                     simd_make_float3(.62f, .66f, .74f), simd_make_float3(.2f, .22f, .28f),
                     simd_make_float3(1, .8f, .5f), .5f, simd_make_float3(.62f, .7f, 1), 700,
                     simd_make_float2(-(float)M_PI / 3.2f, (float)M_PI / 5), 140, 1.6f, 140, 1100);
}
TrackTheme TrackThemeEmber(void) {
    return MakeTheme(TrackLandmarkRing, TrackThemeEdgeKerb, simd_make_float3(.1f, .09f, .26f), simd_make_float3(.78f, .36f, .2f),
                     simd_make_float3(1, .62f, .18f), .3f, simd_make_float3(1, .5f, .08f),
                     simd_make_float3(.1f, .92f, .78f), simd_make_float3(.8f, .16f, .12f),
                     simd_make_float3(.72f, .64f, .57f),
                     simd_make_float3(.26f, .21f, .2f), simd_make_float3(1, .7f, .35f), .85f,
                     simd_make_float3(1, .66f, .4f), 1100,
                     simd_make_float2(-(float)M_PI / 9, -(float)M_PI / 3), 220, 1.3f, 140, 1100);
}
TrackTheme TrackThemeCryo(void) {
    TrackTheme t = MakeTheme(TrackLandmarkCableBridge, TrackThemeEdgeKerb, simd_make_float3(.2f, .42f, .74f),
                             simd_make_float3(.74f, .84f, .93f), simd_make_float3(1, .97f, .9f), 0,
                             simd_make_float3(.15f, .55f, 1), simd_make_float3(1, .3f, .08f),
                             simd_make_float3(.16f, .25f, .62f),
                             simd_make_float3(.82f, .84f, .88f), simd_make_float3(.46f, .5f, .56f),
                             simd_make_float3(.75f, .9f, 1), .15f, simd_make_float3(1, .97f, .92f), 1500,
                             simd_make_float2(-(float)M_PI / 3.5f, (float)M_PI / 6), 420, 1.1f, 220, 1300);
    return t;
}
TrackTheme TrackThemeAcid(void) {
    return MakeTheme(TrackLandmarkSpire, TrackThemeEdgeSawtooth, simd_make_float3(.03f, .05f, .3f),
                     simd_make_float3(.62f, .66f, .22f), simd_make_float3(1, .95f, .35f), .2f,
                     simd_make_float3(.2f, .85f, 1), simd_make_float3(.75f, .3f, 1),
                     simd_make_float3(.92f, .92f, .92f),
                     simd_make_float3(.58f, .62f, .7f), simd_make_float3(.16f, .17f, .24f),
                     simd_make_float3(1, .72f, .35f), .5f, simd_make_float3(1, .95f, .6f), 800,
                     simd_make_float2(-(float)M_PI / 8, -(float)M_PI / 4), 240, 1.4f, 140, 1100);
}
NSData *TrackThemeAll(void) {
    static NSData *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        TrackTheme t[4] = {TrackThemeNeonNight(), TrackThemeEmber(), TrackThemeCryo(), TrackThemeAcid()};
        d = [NSData dataWithBytes:t length:sizeof(t)];
    });
    return d;
}
EnclosureShape EnclosureKindShape(EnclosureKind k) {
    return k == EnclosureKindTunnel ? (EnclosureShape){1.2f, 7.4f, 2.4f} : (EnclosureShape){9, 15, 4.5f};
}
Enclosure EnclosureMake(EnclosureKind k, float start, float length) {
    return (Enclosure){k, start, length};
}
NSData *EnclosureRandom(uint64_t seed) {
    SplitMix64 r = SplitMix64Make(seed * 31 + 5);
    Enclosure t = {EnclosureKindTunnel, Rand(&r, .12f, .3f), Rand(&r, .07f, .11f)},
              h = {EnclosureKindHall, Rand(&r, .52f, .76f), Rand(&r, .06f, .09f)}, out[2];
    if (Rand(&r, 0, 1) < .5f) {
        out[0] = t;
        out[1] = h;
    } else {
        out[0] = (Enclosure){EnclosureKindHall, t.start, h.length};
        out[1] = (Enclosure){EnclosureKindTunnel, h.start, t.length};
    }
    return [NSData dataWithBytes:out length:sizeof(out)];
}
@implementation TrackDefinition
- (instancetype)initWithName:(NSString *)name
                        seed:(uint64_t)seed
                       curve:(TrackCurve *)curve
                       theme:(TrackTheme)theme
                   halfWidth:(float)width
              widthVariation:(float)var
                     banking:(float)bank
                  enclosures:(NSData *)enclosures {
    if ((self = [super init])) {
        _name = [name copy];
        _seed = seed;
        _curve = curve;
        _theme = theme;
        _halfWidth = width;
        _widthVariation = var;
        _banking = bank;
        _enclosures = [enclosures copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[TrackDefinition allocWithZone:zone] initWithName:_name
                                                         seed:_seed
                                                        curve:[_curve copy]
                                                        theme:_theme
                                                    halfWidth:_halfWidth
                                               widthVariation:_widthVariation
                                                      banking:_banking
                                                   enclosures:_enclosures];
}
@end
@implementation TrackLibrary
+ (NSArray<TrackDefinition *> *)all {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        TrackTheme *themes = (TrackTheme *)TrackThemeAll().bytes;
        uint64_t seeds[] = {11, 23, 37, 53};
        const float halfWidths[] = {10, 10, 8.25f, 10};
        NSString *names[] = {@"Neon Meridian", @"Ember Skyway", @"Cryo Loop", @"Acid Spire"};
        NSMutableArray *m = [NSMutableArray array];
        for (int i = 0; i < 4; i++)
            [m addObject:[[TrackDefinition alloc] initWithName:names[i]
                                                          seed:seeds[i]
                                                         curve:[TrackCurve circuitSeed:seeds[i]]
                                                         theme:themes[i]
                                                     halfWidth:halfWidths[i]
                                                widthVariation:halfWidths[i] * .20f
                                                       banking:i == 3 ? 1.3f : 1
                                                    enclosures:nil]];
        a = [m copy];
    });
    return a;
}
+ (NSArray<TrackDefinition *> *)career {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *names = @[
            @"Pit District", @"Breakwater East", @"Coldwater Loop",  @"Container Quay",
            @"Slag Road",    @"Signal Hill",     @"Meridian West",   @"Ash Viaduct",
            @"Lake Road",    @"Glassworks",      @"South Jetty",     @"Station Cut",
            @"Switchback",   @"Aurora Ridge",    @"Ironworks",       @"Reactor Ring",
            @"Service Cut",  @"Workshop Mile",   @"Signal Causeway", @"Omega Heights",
            @"Mirror Docks", @"Night Crossing",  @"West Approach",   @"Arcline Grand Circuit"
        ];
        TrackTheme *themes = (TrackTheme *)TrackThemeAll().bytes;
        NSMutableArray *m = [NSMutableArray array];
        for (NSInteger i = 0; i < names.count; i++) {
            uint64_t seed = 211 + 17 * i;
            [m addObject:[[TrackDefinition alloc] initWithName:names[i]
                                                          seed:seed
                                                         curve:[TrackCurve circuitSeed:seed]
                                                         theme:themes[i % 4]
                                                     halfWidth:9 + (i % 4)
                                                widthVariation:2
                                                       banking:.8f + (i % 3) * .2f
                                                    enclosures:nil]];
        }
        a = [m copy];
    });
    return a;
}
+ (TrackDefinition *)generatedSeed:(uint64_t)seed {
    TrackTheme *themes = (TrackTheme *)TrackThemeAll().bytes;
    return [[TrackDefinition alloc]
          initWithName:[NSString stringWithFormat:@"Sector %llu", (unsigned long long)seed]
                  seed:seed
                 curve:[TrackCurve circuitSeed:seed]
                 theme:themes[seed % 4]
             halfWidth:10
        widthVariation:2
               banking:1
            enclosures:nil];
}
@end
NSArray<NSNumber *> *DeckPatternAllCases(void) {
    return @[ @0, @1, @2, @3, @4, @5, @6, @7 ];
}
NSArray<NSNumber *> *WallPatternAllCases(void) {
    return @[ @0, @1, @2, @3 ];
}
PathDeckEdges PathSampleDeckEdges(PathSample s) {
    simd_float3 e = s.right * (s.halfWidth + TrackMeshBuilderBarrierOffset);
    return (PathDeckEdges){s.position - e, s.position + e};
}
