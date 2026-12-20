#import "Tracks.h"
#import "../procedural/Procedural.h"

const NSInteger TrackPathSectionSamples = 8;
static simd_float3 Catmull(simd_float3 p0, simd_float3 p1, simd_float3 p2, simd_float3 p3, float t) {
    float t2 = t * t, t3 = t2 * t;
    simd_float3 constant = 2 * p1, linear = (-p0 + p2) * t, quadratic = (2 * p0 - 5 * p1) + 4 * p2 - p3,
                cubic = (-p0 + 3 * p1) - 3 * p2 + p3;
    return .5f * (constant + linear + quadratic * t2 + cubic * t3);
}
static float Clamp(float x, float a, float b) {
    return fminf(fmaxf(x, a), b);
}
@implementation TrackPath {
    PathSample *_sampleBuffer;
}
- (instancetype)initWithDefinition:(TrackDefinition *)definition spacing:(float)spacing {
    if (!(self = [super init])) return nil;
    _definition = definition;
    NSData *control = [definition.curve controlPoints];
    const simd_float3 *pts = control.bytes;
    NSInteger n = (NSInteger)(control.length / sizeof(simd_float3));
    if (n < 4) return nil;
    NSInteger dense = n * 64;
    simd_float3 *densePos = calloc((size_t)dense + 1, sizeof(*densePos));
    float *denseLen = calloc((size_t)dense + 1, sizeof(*denseLen));
    float acc = 0;
    for (NSInteger i = 0; i <= dense; i++) {
        float t = (float)i / (float)dense * (float)n;
        NSInteger seg = (NSInteger)t % n;
        float u = i == dense ? 0 : t - floorf(t);
        simd_float3 p = Catmull(pts[(seg - 1 + n) % n], pts[seg], pts[(seg + 1) % n], pts[(seg + 2) % n], u);
        if (i) acc += simd_length(p - densePos[i - 1]);
        densePos[i] = p;
        denseLen[i] = acc;
    }
    float length = acc;
    NSInteger count = MAX(8, (NSInteger)floorf(length / spacing / (float)TrackPathSectionSamples + 0.5f)) *
                      TrackPathSectionSamples;
    float step = length / (float)count;
    _stepCount = count;
    _totalLength = length;
    _sampleBuffer = calloc((size_t)count, sizeof(PathSample));
    simd_float3 *positions = calloc((size_t)count, sizeof(simd_float3));
    NSInteger j = 0;
    for (NSInteger i = 0; i < count; i++) {
        float target = (float)i * step;
        while (j < dense - 1 && denseLen[j + 1] < target) j++;
        float segLen = fmaxf(denseLen[j + 1] - denseLen[j], 1e-5f), f = (target - denseLen[j]) / segLen;
        positions[i] = densePos[j] + (densePos[j + 1] - densePos[j]) * f;
    }
    free(densePos);
    free(denseLen);
    simd_float3 *forward = calloc((size_t)count, sizeof(*forward));
    float *curvature = calloc((size_t)count, sizeof(*curvature));
    for (NSInteger i = 0; i < count; i++)
        forward[i] = simd_normalize(positions[(i + 1) % count] - positions[(i + count - 1) % count]);
    for (NSInteger i = 0; i < count; i++) {
        simd_float3 a = forward[(i - 3 + count) % count], b = forward[(i + 3) % count];
        simd_float2 ah = simd_normalize(simd_make_float2(a.x, a.z)),
                    bh = simd_normalize(simd_make_float2(b.x, b.z));
        float cross = ah.x * bh.y - ah.y * bh.x;
        curvature[i] = asinf(Clamp(cross, -1, 1)) / (6 * step);
    }
    for (int pass = 0; pass < 4; pass++) {
        float *next = malloc((size_t)count * sizeof(float));
        memcpy(next, curvature, (size_t)count * sizeof(float));
        for (NSInteger i = 0; i < count; i++) {
            float s = 0;
            for (NSInteger k = -4; k <= 4; k++) s += curvature[(i + k + count * 2) % count];
            next[i] = s / 9;
        }
        memcpy(curvature, next, (size_t)count * sizeof(float));
        free(next);
    }
    SplitMix64 rng = SplitMix64Make(definition.seed + 77);
    simd_float2 phase = simd_make_float2(SplitMix64Float(&rng, 0, 2 * (float)M_PI),
                                         SplitMix64Float(&rng, 0, 2 * (float)M_PI));
    float minX = FLT_MAX, minZ = FLT_MAX, maxX = -FLT_MAX, maxZ = -FLT_MAX;
    for (NSInteger i = 0; i < count; i++) {
        float progress = (float)i / (float)count;
        simd_float3 f = forward[i], flatRight = simd_normalize(simd_cross(f, simd_make_float3(0, 1, 0)));
        float bank = Clamp(curvature[i] * 26 * definition.banking, -.3f, .3f);
        simd_quatf q = simd_quaternion(bank, f);
        simd_float3 right = simd_act(q, flatRight), up = simd_normalize(simd_cross(right, f));
        float swell = .6f * sinf(progress * 4 * (float)M_PI + phase.x) +
                      .4f * sinf(progress * 10 * (float)M_PI + phase.y);
        _sampleBuffer[i] = (PathSample){.position = positions[i],
                                        .forward = f,
                                        .right = right,
                                        .up = up,
                                        .arcLength = (float)i * step,
                                        .halfWidth = definition.halfWidth + definition.widthVariation * swell,
                                        .curvature = curvature[i]};
        simd_float3 p = positions[i];
        minX = fminf(minX, p.x);
        maxX = fmaxf(maxX, p.x);
        minZ = fminf(minZ, p.z);
        maxZ = fmaxf(maxZ, p.z);
    }
    free(positions);
    free(forward);
    free(curvature);
    _samples = _sampleBuffer;
    _step = step;
    _boundsMin = simd_make_float2(minX - 20, minZ - 20);
    _boundsMax = simd_make_float2(maxX + 20, maxZ + 20);
    return self;
}
- (void)dealloc {
    free(_sampleBuffer);
}
- (NSInteger)sectionCount {
    return _stepCount / TrackPathSectionSamples;
}
- (NSInteger)closestSampleIndexTo:(simd_float3)world {
    NSInteger best = 0;
    float bestDist = FLT_MAX;
    for (NSInteger i = 0; i < _stepCount; i++) {
        PathSample s = _sampleBuffer[i];
        float d = simd_length_squared(simd_make_float2(world.x - s.position.x, world.z - s.position.z));
        if (d < bestDist) {
            bestDist = d;
            best = i;
        }
    }
    return best;
}
- (PathSample)sampleAt:(NSInteger)index {
    NSInteger i = ((index % _stepCount) + _stepCount) % _stepCount;
    return _sampleBuffer[i];
}
- (BOOL)groundAt:(simd_float3)p
            near:(float)distance
       clearance:(float *)clearance
          normal:(simd_float3 *)normal {
    NSInteger index = (NSInteger)floorf(distance / _step);
    for (NSInteger iter = 0; iter < _stepCount; iter++) {
        PathSample a = [self sampleAt:index], b = [self sampleAt:index + 1];
        if (simd_cross(a.right, p - a.position).y < -.0001f) {
            index--;
            continue;
        }
        if (simd_cross(b.right, p - b.position).y > .0001f) {
            index++;
            continue;
        }
        PathDeckEdges start = PathSampleDeckEdges(a), end = PathSampleDeckEdges(b);
        simd_float3 offset = p - start.left;
        if (simd_cross(end.right - start.right, p - start.right).y < -.001f ||
            simd_cross(start.left - end.left, p - end.left).y < -.001f)
            return NO;
        simd_float3 diagonal = end.right - start.left,
                    n = simd_cross(offset, diagonal).y >= 0 ? simd_cross(start.right - start.left, diagonal)
                                                            : simd_cross(diagonal, end.left - start.left);
        if (n.y <= 0) return NO;
        simd_float3 up = simd_normalize(n);
        if (clearance) *clearance = simd_dot(offset, up);
        if (normal) *normal = up;
        return YES;
    }
    return NO;
}
- (PathSample)frameAt:(float)distance {
    float f = distance / _step;
    NSInteger i = (NSInteger)floorf(f);
    float t = f - (float)i;
    PathSample a = [self sampleAt:i], b = [self sampleAt:i + 1];
    return (PathSample){.position = a.position + (b.position - a.position) * t,
                        .forward = simd_normalize(a.forward + (b.forward - a.forward) * t),
                        .right = simd_normalize(a.right + (b.right - a.right) * t),
                        .up = simd_normalize(a.up + (b.up - a.up) * t),
                        .arcLength = distance,
                        .halfWidth = a.halfWidth + (b.halfWidth - a.halfWidth) * t,
                        .curvature = a.curvature + (b.curvature - a.curvature) * t};
}
- (simd_float2)minimapPositionFor:(simd_float3)world {
    simd_float2 range = _boundsMax - _boundsMin;
    return simd_make_float2((world.x - _boundsMin.x) / range.x, (world.z - _boundsMin.y) / range.y);
}
@end
