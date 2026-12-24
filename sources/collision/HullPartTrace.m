#import "Collision.h"

// The retained tree references the geometry's original vertex data. Temporary
// triangle bounds make splitting cheap and are released after building.
typedef struct { uint32_t a, b, c; } Triangle;
typedef struct { simd_float3 low, high; } HullBounds;
typedef struct {
    Triangle triangle;
    HullBounds bounds;
} BuildTriangle;
typedef struct {
    HullBounds bounds;
    NSUInteger first, count, right;
} HullBranch;

static HullBounds BoundsOfTriangle(simd_float3 a, simd_float3 b, simd_float3 c) {
    return (HullBounds){simd_min(a, simd_min(b, c)), simd_max(a, simd_max(b, c))};
}

static void BuildBranches(NSMutableData *branches, BuildTriangle *triangles, NSUInteger first, NSUInteger count) {
    HullBranch branch = { .bounds = triangles[first].bounds, .first = first, .count = count };
    for (NSUInteger i = first + 1; i < first + count; i++) {
        branch.bounds.low = simd_min(branch.bounds.low, triangles[i].bounds.low);
        branch.bounds.high = simd_max(branch.bounds.high, triangles[i].bounds.high);
    }
    NSUInteger offset = branches.length;
    [branches appendBytes:&branch length:sizeof(branch)];
    if (count <= 8) return;

    simd_float3 span = branch.bounds.high - branch.bounds.low;
    NSUInteger axis = span.x > span.y ? 0 : 1;
    if (span.z > span[axis]) axis = 2;
    float split = branch.bounds.low[axis] + branch.bounds.high[axis];
    NSUInteger left = first, right = first + count;
    while (left < right) {
        HullBounds bounds = triangles[left].bounds;
        if (bounds.low[axis] + bounds.high[axis] < split) {
            left++;
        } else {
            BuildTriangle moved = triangles[left];
            triangles[left] = triangles[--right];
            triangles[right] = moved;
        }
    }
    // Bound the tree depth when many triangles cross the split plane.
    NSUInteger leftCount = left - first;
    if (leftCount < count / 8 || leftCount > count - count / 8) leftCount = count / 2;
    branch.count = 0;
    branch.first = branches.length / sizeof(branch);
    BuildBranches(branches, triangles, first, leftCount);
    branch.right = branches.length / sizeof(branch);
    BuildBranches(branches, triangles, first + leftCount, count - leftCount);
    [branches replaceBytesInRange:NSMakeRange(offset, sizeof(branch)) withBytes:&branch];
}

static simd_float3 HullVertex(const uint8_t *vertices, NSUInteger stride, uint32_t index) {
    float position[3];
    memcpy(position, vertices + stride * index, sizeof(position));
    return simd_make_float3(position[0], position[1], position[2]);
}

static uint32_t HullIndex(const uint8_t *indices, NSUInteger width, NSUInteger index) {
    uint32_t value = 0;
    memcpy(&value, indices + width * index, width);
    return value;
}

static BOOL SegmentBounds(HullBounds bounds, simd_double3 start, simd_double3 delta, double limit) {
    double near = 0, far = limit;
    for (NSUInteger axis = 0; axis < 3; axis++) {
        if (delta[axis] == 0) {
            if (start[axis] < bounds.low[axis] || start[axis] > bounds.high[axis]) return NO;
            continue;
        }
        double a = (bounds.low[axis] - start[axis]) / delta[axis];
        double b = (bounds.high[axis] - start[axis]) / delta[axis];
        near = fmax(near, fmin(a, b));
        far = fmin(far, fmax(a, b));
        if (near > far) return NO;
    }
    return YES;
}

static BOOL SegmentTriangle(simd_double3 start, simd_double3 delta, simd_double3 a, simd_double3 b, simd_double3 c,
                            double *limit) {
    simd_double3 ab = b - a, ac = c - a, offset = start - a;
    simd_double3 p = simd_cross(delta, ac), q = simd_cross(offset, ab);
    double det = simd_dot(ab, p);
    if (det == 0) return NO;
    double u = simd_dot(offset, p) / det, v = simd_dot(delta, q) / det;
    if (u < 0 || v < 0 || u + v > 1) return NO;
    double t = simd_dot(ac, q) / det;
    if (t < 0 || t > *limit) return NO;
    *limit = t;
    return YES;
}

typedef struct {
    const HullBranch *branches;
    const Triangle *triangles;
    const uint8_t *vertices;
    NSUInteger stride;
    simd_double3 start, delta;
} HullRay;

static BOOL TraceBranch(HullRay ray, NSUInteger index, double *limit) {
    HullBranch branch = ray.branches[index];
    if (!SegmentBounds(branch.bounds, ray.start, ray.delta, *limit)) return NO;
    if (!branch.count) {
        BOOL left = TraceBranch(ray, branch.first, limit);
        BOOL right = TraceBranch(ray, branch.right, limit);
        return left || right;
    }
    BOOL hit = NO;
    for (NSUInteger i = branch.first; i < branch.first + branch.count; i++) {
        Triangle triangle = ray.triangles[i];
        simd_double3 a = simd_double(HullVertex(ray.vertices, ray.stride, triangle.a));
        simd_double3 b = simd_double(HullVertex(ray.vertices, ray.stride, triangle.b));
        simd_double3 c = simd_double(HullVertex(ray.vertices, ray.stride, triangle.c));
        if (SegmentTriangle(ray.start, ray.delta, a, b, c, limit)) hit = YES;
    }
    return hit;
}

@implementation HullPartTrace {
    NSData *_positions, *_triangles, *_branches;
    NSUInteger _offset, _stride;
    simd_float4x4 _inverse;
}

- (instancetype)initWithNode:(SCNNode *)node part:(int)part {
    if (!(self = [super init])) return nil;
    SCNGeometry *geometry = node.geometry;
    SCNGeometrySource *positions = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    if (!positions.floatComponents || positions.bytesPerComponent != sizeof(float) || positions.componentsPerVector != 3)
        return nil;
    _part = part;
    _positions = positions.data;
    _offset = positions.dataOffset;
    _stride = positions.dataStride;
    _inverse = simd_inverse(node.simdTransform);
    const uint8_t *vertices = (const uint8_t *)_positions.bytes + _offset;

    NSMutableData *build = [NSMutableData data];
    for (SCNGeometryElement *element in geometry.geometryElements) {
        BOOL strip = element.primitiveType == SCNGeometryPrimitiveTypeTriangleStrip;
        if (!strip && element.primitiveType != SCNGeometryPrimitiveTypeTriangles) continue;
        NSUInteger width = element.bytesPerIndex;
        const uint8_t *indices = element.data.bytes;
        if (width != 1 && width != 2 && width != 4) continue;
        NSUInteger indexCount = strip ? element.primitiveCount + 2 : element.primitiveCount * 3;
        if (element.data.length < indexCount * width) continue;
        NSUInteger end = build.length;
        build.length += element.primitiveCount * sizeof(BuildTriangle);
        BuildTriangle *triangles = (BuildTriangle *)((uint8_t *)build.mutableBytes + end);
        for (NSUInteger i = 0; i < element.primitiveCount; i++) {
            NSUInteger j = strip ? i : i * 3;
            Triangle t = {HullIndex(indices, width, j), HullIndex(indices, width, j + 1), HullIndex(indices, width, j + 2)};
            if (t.a >= positions.vectorCount || t.b >= positions.vectorCount || t.c >= positions.vectorCount) return nil;
            triangles[i] = (BuildTriangle){t, BoundsOfTriangle(HullVertex(vertices, _stride, t.a),
                            HullVertex(vertices, _stride, t.b), HullVertex(vertices, _stride, t.c))};
        }
    }
    NSUInteger count = build.length / sizeof(BuildTriangle);
    if (!count) return nil;
    BuildTriangle *source = build.mutableBytes;
    NSMutableData *branches = [NSMutableData data];
    BuildBranches(branches, source, 0, count);
    NSMutableData *triangles = [NSMutableData dataWithLength:count * sizeof(Triangle)];
    Triangle *out = triangles.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) out[i] = source[i].triangle;
    _triangles = triangles;
    _branches = branches;
    return self;
}

- (BOOL)traceFrom:(simd_float3)start to:(simd_float3)end fraction:(double *)fraction {
    simd_double3 a = simd_double(simd_mul(_inverse, simd_make_float4(start, 1)).xyz);
    simd_double3 b = simd_double(simd_mul(_inverse, simd_make_float4(end, 1)).xyz);
    HullRay ray = { .branches = _branches.bytes, .triangles = _triangles.bytes,
        .vertices = (const uint8_t *)_positions.bytes + _offset, .stride = _stride, .start = a, .delta = b - a };
    return TraceBranch(ray, 0, fraction);
}

@end
