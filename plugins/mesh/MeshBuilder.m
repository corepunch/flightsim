#import "Mesh.h"

static void AppendValue(NSMutableData *data, const void *value, NSUInteger size) {
    [data appendBytes:value length:size];
}
static simd_float3 MeshPoint(simd_float3 origin, simd_float3x3 basis, float x, float y, float z) {
    return origin + simd_mul(basis, (simd_float3){x, y, z});
}

@implementation MeshBuilder {
    NSMutableArray<NSMutableData *> *_mutableIndices;
}
- (instancetype)initWithMaterialCount:(NSInteger)count colors:(BOOL)colors secondUV:(BOOL)secondUV {
    if ((self = [super init])) {
        _positions = [NSMutableData data];
        _normals = [NSMutableData data];
        _uvs = [NSMutableData data];
        _colors = [NSMutableData data];
        _uvs2 = [NSMutableData data];
        _useColors = colors;
        _useUV2 = secondUV;
        _mutableIndices = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
        for (NSInteger i = 0; i < count; i++) [_mutableIndices addObject:[NSMutableData data]];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MeshBuilder *b = [[[self class] allocWithZone:zone] initWithMaterialCount:(NSInteger)_mutableIndices.count
                                                                       colors:_useColors
                                                                     secondUV:_useUV2];
    b.positions = [_positions mutableCopy];
    b.normals = [_normals mutableCopy];
    b.uvs = [_uvs mutableCopy];
    b.colors = [_colors mutableCopy];
    b.uvs2 = [_uvs2 mutableCopy];
    for (NSUInteger i = 0; i < _mutableIndices.count; i++)
        b->_mutableIndices[i] = [_mutableIndices[i] mutableCopy];
    return b;
}
- (NSArray<NSData *> *)indices {
    return [_mutableIndices copy];
}
- (BOOL)isEmpty {
    for (NSData *d in _mutableIndices)
        if (d.length) return NO;
    return YES;
}
- (uint32_t)vertex:(simd_float3)p
            normal:(simd_float3)n
                uv:(simd_float2)uv
             color:(simd_float3)color
               uv2:(simd_float2)uv2 {
    uint32_t index = (uint32_t)(_positions.length / sizeof(simd_float3));
    AppendValue(_positions, &p, sizeof(p));
    AppendValue(_normals, &n, sizeof(n));
    AppendValue(_uvs, &uv, sizeof(uv));
    if (_useColors) AppendValue(_colors, &color, sizeof(color));
    if (_useUV2) AppendValue(_uvs2, &uv2, sizeof(uv2));
    return index;
}
- (void)triangle:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c {
    NSMutableData *d = _mutableIndices[(NSUInteger)slot];
    [d appendBytes:&a length:4];
    [d appendBytes:&b length:4];
    [d appendBytes:&c length:4];
}
- (void)quad:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c d:(uint32_t)d {
    [self triangle:slot a:a b:b c:c];
    [self triangle:slot a:a b:c c:d];
}
- (void)flatQuad:(NSInteger)slot
               a:(simd_float3)a
               b:(simd_float3)b
               c:(simd_float3)c
               d:(simd_float3)d
        uvOrigin:(simd_float2)o
           color:(simd_float3)color {
    simd_float3 n = simd_normalize(simd_cross(b - a, d - a));
    float w = simd_length(b - a), h = simd_length(d - a);
    uint32_t i0 = [self vertex:a normal:n uv:o color:color uv2:simd_make_float2(0, 0)],
             i1 = [self vertex:b
                        normal:n
                            uv:simd_make_float2(o.x + w, o.y)
                         color:color
                           uv2:simd_make_float2(0, 0)];
    uint32_t i2 = [self vertex:c
                        normal:n
                            uv:simd_make_float2(o.x + w, o.y + h)
                         color:color
                           uv2:simd_make_float2(0, 0)],
             i3 = [self vertex:d
                        normal:n
                            uv:simd_make_float2(o.x, o.y + h)
                         color:color
                           uv2:simd_make_float2(0, 0)];
    [self quad:slot a:i0 b:i1 c:i2 d:i3];
}
- (void)box:(NSInteger)slot
     origin:(simd_float3)o
      basis:(simd_float3x3)b
       size:(simd_float3)s
      color:(simd_float3)color
        top:(BOOL)top
    topSlot:(NSNumber *)topSlot
    vOffset:(float)vOffset {
    float hx = s.x / 2, hz = s.z / 2, y1 = s.y;
    simd_float3 c[4] = {MeshPoint(o, b, -hx, 0, -hz), MeshPoint(o, b, hx, 0, -hz), MeshPoint(o, b, hx, 0, hz),
                        MeshPoint(o, b, -hx, 0, hz)};
    simd_float3 t[4] = {MeshPoint(o, b, -hx, y1, -hz), MeshPoint(o, b, hx, y1, -hz),
                        MeshPoint(o, b, hx, y1, hz), MeshPoint(o, b, -hx, y1, hz)};
    simd_float2 uv = simd_make_float2(0, vOffset), zero = simd_make_float2(0, 0);
    [self flatQuad:slot a:c[3] b:c[2] c:t[2] d:t[3] uvOrigin:uv color:color];
    [self flatQuad:slot a:c[2] b:c[1] c:t[1] d:t[2] uvOrigin:uv color:color];
    [self flatQuad:slot a:c[1] b:c[0] c:t[0] d:t[1] uvOrigin:uv color:color];
    [self flatQuad:slot a:c[0] b:c[3] c:t[3] d:t[0] uvOrigin:uv color:color];
    if (top)
        [self flatQuad:topSlot ? topSlot.integerValue : slot
                     a:t[3]
                     b:t[2]
                     c:t[1]
                     d:t[0]
              uvOrigin:zero
                 color:color];
}
typedef struct {
    int32_t x, y, z;
    NSUInteger index;
} MeshPositionKey;
static int CompareMeshPositionKey(const void *left, const void *right) {
    const MeshPositionKey *a = left, *b = right;
    if (a->x != b->x) return a->x < b->x ? -1 : 1;
    if (a->y != b->y) return a->y < b->y ? -1 : 1;
    if (a->z != b->z) return a->z < b->z ? -1 : 1;
    return a->index < b->index ? -1 : a->index > b->index;
}
- (void)smoothNormalsCreaseCosine:(float)crease {
    NSUInteger count = _positions.length / sizeof(simd_float3);
    if (count < 2) return;
    const simd_float3 *positions = (const simd_float3 *)_positions.bytes;
    simd_float3 *normals = (simd_float3 *)_normals.mutableBytes;
    simd_float3 *flat = malloc(count * sizeof(*flat));
    MeshPositionKey *keys = malloc(count * sizeof(*keys));
    memcpy(flat, normals, count * sizeof(*flat));
    for (NSUInteger i = 0; i < count; i++)
        keys[i] =
            (MeshPositionKey){(int32_t)roundf(positions[i].x * 2000), (int32_t)roundf(positions[i].y * 2000),
                              (int32_t)roundf(positions[i].z * 2000), i};
    qsort(keys, count, sizeof(*keys), CompareMeshPositionKey);
    for (NSUInteger first = 0; first < count;) {
        NSUInteger end = first + 1;
        while (end < count && keys[end].x == keys[first].x && keys[end].y == keys[first].y &&
               keys[end].z == keys[first].z)
            end++;
        if (end - first > 1)
            for (NSUInteger i = first; i < end; i++) {
                simd_float3 sum = simd_make_float3(0, 0, 0);
                for (NSUInteger j = first; j < end; j++)
                    if (simd_dot(flat[keys[i].index], flat[keys[j].index]) >= crease)
                        sum += flat[keys[j].index];
                normals[keys[i].index] = simd_normalize(sum);
            }
        first = end;
    }
    free(flat);
    free(keys);
}
- (SCNGeometry *)collisionGeometry {
    NSMutableData *all = [NSMutableData data];
    for (NSData *d in _mutableIndices) [all appendData:d];
    SCNGeometrySource *positions = MeshFloatSource(_positions, SCNGeometrySourceSemanticVertex,
                                                   3, 0, sizeof(simd_float3));
    return [SCNGeometry geometryWithSources:@[positions] elements:@[MeshTriangleElement(all)]];
}
- (SCNGeometry *)geometryMaterials:(NSArray<SCNMaterial *> *)materials
                          skipping:(NSSet<NSNumber *> *)skipping {
    return [self geometryMaterials:materials skipping:skipping secondaryUV:nil];
}
- (SCNGeometry *)geometryMaterials:(NSArray<SCNMaterial *> *)materials
                          skipping:(NSSet<NSNumber *> *)skipping
                       secondaryUV:(SCNGeometrySource *)secondaryUV {
    return [self geometryWithMaterialForSlot:^SCNMaterial *(NSInteger slot) {
        return [skipping containsObject:@(slot)] ? nil : materials[slot];
    } secondaryUV:secondaryUV];
}
- (SCNGeometry *)geometryWithMaterialForSlot:(SCNMaterial *(^)(NSInteger))resolve {
    return [self geometryWithMaterialForSlot:resolve secondaryUV:nil];
}
- (SCNGeometry *)geometryWithMaterialForSlot:(SCNMaterial *(^)(NSInteger))resolve
                                secondaryUV:(SCNGeometrySource *)secondaryUV {
    NSMutableArray *sources = [NSMutableArray arrayWithArray:@[
        MeshFloatSource(_positions, SCNGeometrySourceSemanticVertex, 3, 0, sizeof(simd_float3)),
        MeshFloatSource(_normals, SCNGeometrySourceSemanticNormal, 3, 0, sizeof(simd_float3)),
        MeshFloatSource(_uvs, SCNGeometrySourceSemanticTexcoord, 2, 0, sizeof(simd_float2)),
    ]];
    if (secondaryUV) {
        NSParameterAssert([secondaryUV.semantic isEqual:SCNGeometrySourceSemanticTexcoord] &&
                          secondaryUV.vectorCount == (NSInteger)(_positions.length / sizeof(simd_float3)));
        [sources addObject:secondaryUV];
    } else if (_useUV2)
        [sources addObject:MeshFloatSource(_uvs2, SCNGeometrySourceSemanticTexcoord, 2, 0, sizeof(simd_float2))];
    if (_useColors)
        [sources addObject:MeshFloatSource(_colors, SCNGeometrySourceSemanticColor, 3, 0, sizeof(simd_float3))];
    NSMutableArray *els = [NSMutableArray array], *used = [NSMutableArray array];
    for (NSUInteger i = 0; i < _mutableIndices.count; i++) {
        NSData *d = _mutableIndices[i];
        if (!d.length) continue;
        SCNMaterial *material = resolve((NSInteger)i);
        if (!material) continue;
        [els addObject:MeshTriangleElement(d)];
        [used addObject:material];
    }
    SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:els];
    g.materials = used;
    return g;
}
@end

// MARK: - Textured wheels

static uint16_t AddWheelVertex(MeshWheelData *mesh, simd_float3 p, simd_float3 n, float u, float v) {
    uint16_t index = mesh->vertexCount++;
    mesh->vertices[index] = (MeshWheelVertex){{p.x, p.y, p.z}, {n.x, n.y, n.z}, {u / 128, v / 128}};
    return index;
}

static void WheelTriangle(MeshWheelData *mesh, uint16_t a, uint16_t b, uint16_t c) {
    mesh->indices[mesh->indexCount++] = a;
    mesh->indices[mesh->indexCount++] = b;
    mesh->indices[mesh->indexCount++] = c;
}

static void WheelRing(MeshWheelData *mesh, uint16_t *ring, const simd_float3 *directions, int count,
                      float radius, float x, float scale, float axial, BOOL inward, float uvRadius) {
    for (int i = 0; i < count; i++) {
        simd_float3 radial = directions[i];
        simd_float3 normal = (simd_float3){axial, 0, 0} + radial * (inward ? -1 : 1) * sqrtf(1 - axial * axial);
        ring[i] = AddWheelVertex(mesh, MeshWheelRingPoint(x, radius * scale, radial), normal,
                                 64 + radial.z * uvRadius * 62, 64 - radial.y * uvRadius * 62);
    }
}

static void WheelStrip(MeshWheelData *mesh, const uint16_t *outer, const uint16_t *inner, int count) {
    MeshRingStrip(count, ^(NSUInteger i, NSUInteger j) {
        WheelTriangle(mesh, outer[i], outer[j], inner[i]);
        WheelTriangle(mesh, outer[j], inner[j], inner[i]);
    });
}

BOOL MeshBuildWheel(MeshWheelData *mesh, float radius, float width, int count, BOOL detail, BOOL separateCover) {
    if (count < 3 || count > MeshWheelMaxSegments || !isfinite(radius) || !isfinite(width) || radius <= 0 || width <= 0)
        return NO;

    mesh->vertexCount = mesh->indexCount = 0;
    simd_float3 directions[MeshWheelMaxSegments];
    float h = width / 2, shoulder = detail ? h * .74f : h;
    for (int i = 0; i < count; i++) {
        float angle = 2 * M_PI * (i + .5f) / count;
        directions[i] = -MeshWheelRingDirection(angle);
    }
    for (int i = 0; i < count; i++) {
        uint16_t corners[4];
        for (int j = 0; j < 4; j++) {
            BOOL outside = j >= 2;
            simd_float3 radial = directions[(i + j % 2) % count];
            float axial = outside ? .30f : -.23f;
            corners[j] = AddWheelVertex(mesh, MeshWheelRingPoint(outside ? shoulder : -h, radius, radial),
                                        (simd_float3){axial, 0, 0} + radial * sqrtf(1 - axial * axial),
                                        outside ? 17 : 2, j % 2 ? 18 : 2);
        }
        WheelTriangle(mesh, corners[0], corners[1], corners[2]);
        WheelTriangle(mesh, corners[1], corners[3], corners[2]);
    }
    float cover = .62f, recess = h * .68f, dishUV = .67f;
    if (detail) {
        float bead = .73f;
        simd_float2 slope = simd_normalize((simd_float2){(bead - cover) * radius, h - recess});
        simd_float2 roll = simd_normalize(slope + (simd_float2){1, 0});
        uint16_t rings[4][MeshWheelMaxSegments];
        WheelRing(mesh, rings[0], directions, count, radius, shoulder, 1, .3, NO, 1);
        WheelRing(mesh, rings[1], directions, count, radius, h, .90, .91, NO, .90);
        WheelRing(mesh, rings[2], directions, count, radius, h, bead, roll.x, YES, bead);
        WheelRing(mesh, rings[3], directions, count, radius, recess, cover, slope.x, YES, dishUV);
        for (int r = 1; r < 4; r++)
            WheelStrip(mesh, rings[r - 1], rings[r], count);
    } else if (separateCover) {
        uint16_t outer[MeshWheelMaxSegments], inner[MeshWheelMaxSegments];
        WheelRing(mesh, outer, directions, count, radius, h, 1, 1, NO, 1);
        WheelRing(mesh, inner, directions, count, radius, h, cover, 1, NO, cover);
        WheelStrip(mesh, outer, inner, count);
    }
    uint16_t coverStart = 0;
    for (int side = -1; side <= 1; side += 2) {
        BOOL outside = side > 0;
        BOOL dish = detail && outside;
        float x = dish ? recess : h * side;
        float size = outside && (detail || separateCover) ? cover : 1;
        if (outside) coverStart = mesh->indexCount;
        uint16_t center = AddWheelVertex(mesh, (simd_float3){x, 0, 0}, (simd_float3){side, 0, 0}, 64, 64);
        uint16_t rim[MeshWheelMaxSegments];
        WheelRing(mesh, rim, directions, count, radius, x, size, side, NO, dish && separateCover ? dishUV : size);
        for (int i = 0; i < count; i++) {
            int j = (i + 1) % count;
            WheelTriangle(mesh, center, rim[outside ? i : j], rim[outside ? j : i]);
        }
    }
    mesh->coverStart = coverStart;
    return YES;
}

SCNGeometry *MeshWheelGeometry(float radius, float width, int count, BOOL detail, BOOL separateCover,
                               NSHashTable<NSData *> *pool) {
    MeshWheelData mesh;
    if (!MeshBuildWheel(&mesh, radius, width, count, detail, separateCover)) return nil;
    uint16_t coverStart = mesh.coverStart;
    NSData *vertices = [NSData dataWithBytes:mesh.vertices length:mesh.vertexCount * sizeof(MeshWheelVertex)];
    NSArray *sources = @[MeshFloatSource(vertices, SCNGeometrySourceSemanticVertex, 3, offsetof(MeshWheelVertex, position), sizeof(MeshWheelVertex)),
                         MeshFloatSource(vertices, SCNGeometrySourceSemanticNormal, 3, offsetof(MeshWheelVertex, normal), sizeof(MeshWheelVertex)),
                         MeshFloatSource(vertices, SCNGeometrySourceSemanticTexcoord, 2, offsetof(MeshWheelVertex, uv), sizeof(MeshWheelVertex))];
    uint16_t neutralCount = separateCover ? coverStart : mesh.indexCount;
    NSData *neutral = [NSData dataWithBytes:mesh.indices length:neutralCount * sizeof(uint16_t)];
    SCNGeometryElement *tyre = MeshPooledTriangleElement16(pool, neutral);
    if (!separateCover) return [SCNGeometry geometryWithSources:sources elements:@[tyre]];
    NSData *paint = [NSData dataWithBytes:mesh.indices + coverStart length:(mesh.indexCount - coverStart) * sizeof(uint16_t)];
    return [SCNGeometry geometryWithSources:sources elements:@[tyre, MeshPooledTriangleElement16(pool, paint)]];
}
