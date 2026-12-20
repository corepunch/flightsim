#import "Procedural.h"

SplitMix64 SplitMix64Make(uint64_t seed) {
    return (SplitMix64){.state = seed + UINT64_C(0x9E3779B97F4A7C15)};
}
uint64_t SplitMix64Next(SplitMix64 *rng) {
    rng->state += UINT64_C(0x9E3779B97F4A7C15);
    uint64_t z = rng->state;
    z = (z ^ (z >> 30)) * UINT64_C(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)) * UINT64_C(0x94D049BB133111EB);
    return z ^ (z >> 31);
}
static uint64_t SplitMix64Bounded(SplitMix64 *rng, uint64_t bound) {
    uint64_t threshold = (uint64_t)(-bound) % bound;
    for (;;) {
        __uint128_t product = (__uint128_t)SplitMix64Next(rng) * bound;
        if ((uint64_t)product >= threshold) return (uint64_t)(product >> 64);
    }
}
float SplitMix64Float(SplitMix64 *rng, float minimum, float maximum) {
    uint32_t bits = (uint32_t)SplitMix64Next(rng);
    float unit = (float)bits / 4294967295.0f;
    return minimum + (maximum - minimum) * unit;
}

static NSInteger NoiseWrap(NSInteger v, NSInteger period) {
    return period > 0 ? ((v % period) + period) % period : v;
}
static float NoiseGrad(NSInteger h, float x, float y) {
    switch (h & 7) {
    case 0:
        return x + y;
    case 1:
        return -x + y;
    case 2:
        return x - y;
    case 3:
        return -x - y;
    case 4:
        return x * 1.4142f;
    case 5:
        return -x * 1.4142f;
    case 6:
        return y * 1.4142f;
    default:
        return -y * 1.4142f;
    }
}
static float NoiseFade(float t) {
    return t * t * t * (t * (t * 6 - 15) + 10);
}

@implementation Noise2D {
    NSInteger _perm[512];
}
- (instancetype)initWithSeed:(uint64_t)seed {
    if ((self = [super init])) {
        SplitMix64 rng = SplitMix64Make(seed);
        NSInteger p[256];
        for (NSInteger i = 0; i < 256; i++) p[i] = i;
        for (NSInteger i = 0; i < 255; i++) {
            NSInteger j = i + (NSInteger)SplitMix64Bounded(&rng, (uint64_t)(256 - i));
            NSInteger t = p[i];
            p[i] = p[j];
            p[j] = t;
        }
        for (NSInteger i = 0; i < 512; i++) _perm[i] = p[i & 255];
    }
    return self;
}
- (NSInteger)hash:(NSInteger)x y:(NSInteger)y {
    return _perm[_perm[x & 255] + (y & 255)];
}
- (float)noise:(float)x y:(float)y period:(NSInteger)period {
    float xf = floorf(x), yf = floorf(y);
    NSInteger xi = (NSInteger)xf, yi = (NSInteger)yf;
    NSInteger x0 = NoiseWrap(xi, period), x1 = NoiseWrap(xi + 1, period), y0 = NoiseWrap(yi, period),
              y1 = NoiseWrap(yi + 1, period);
    float fx = x - xf, fy = y - yf, u = NoiseFade(fx), v = NoiseFade(fy);
    float a = NoiseGrad([self hash:x0 y:y0], fx, fy), b = NoiseGrad([self hash:x1 y:y0], fx - 1, fy);
    float c = NoiseGrad([self hash:x0 y:y1], fx, fy - 1), d = NoiseGrad([self hash:x1 y:y1], fx - 1, fy - 1);
    float ab = a + (b - a) * u, cd = c + (d - c) * u;
    return (ab + (cd - ab) * v) * 0.7f;
}
- (float)fbm:(float)x y:(float)y octaves:(NSInteger)octaves period:(NSInteger)period gain:(float)gain {
    float sum = 0, amp = 1, norm = 0;
    float fx = x, fy = y;
    NSInteger p = period;
    for (NSInteger i = 0; i < octaves; i++) {
        sum += [self noise:fx y:fy period:p] * amp;
        norm += amp;
        amp *= gain;
        fx *= 2;
        fy *= 2;
        p *= 2;
    }
    return sum / norm;
}
- (float)ridged:(float)x y:(float)y octaves:(NSInteger)octaves period:(NSInteger)period {
    float sum = 0, amp = 0.5f, norm = 0, weight = 1, fx = x, fy = y;
    NSInteger p = period;
    for (NSInteger i = 0; i < octaves; i++) {
        float n = 1 - fabsf([self noise:fx y:fy period:p]);
        n *= n * weight;
        weight = fminf(fmaxf(n * 2, 0), 1);
        sum += n * amp;
        norm += amp;
        amp *= 0.5f;
        fx *= 2;
        fy *= 2;
        p *= 2;
    }
    return sum / norm;
}
- (Noise2DCellular)cellular:(float)x y:(float)y cells:(NSInteger)cells {
    NSInteger cx = (NSInteger)floorf(x), cy = (NSInteger)floorf(y);
    float f1 = 9, f2 = 9;
    NSInteger ident = 0;
    for (NSInteger oy = -1; oy <= 1; oy++)
        for (NSInteger ox = -1; ox <= 1; ox++) {
            NSInteger gx = cx + ox, gy = cy + oy, wx = NoiseWrap(gx, cells), wy = NoiseWrap(gy, cells),
                      h = [self hash:wx y:wy];
            float jx = (float)(h & 15) / 15 * 0.8f + 0.1f;
            float jy = (float)([self hash:wy + 17 y:wx + 31] & 15) / 15 * 0.8f + 0.1f;
            float dx = (float)gx + jx - x, dy = (float)gy + jy - y, d = sqrtf(dx * dx + dy * dy);
            if (d < f1) {
                f2 = f1;
                f1 = d;
                ident = h;
            } else if (d < f2)
                f2 = d;
        }
    return (Noise2DCellular){.f1 = f1, .f2 = f2, .id = ident};
}
@end
float smoothstep(float e0, float e1, float x) {
    float t = fminf(fmaxf((x - e0) / (e1 - e0), 0), 1);
    return t * t * (3 - 2 * t);
}
float mix(float a, float b, float t) {
    return a + (b - a) * t;
}
