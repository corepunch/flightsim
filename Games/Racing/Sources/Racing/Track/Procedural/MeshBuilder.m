#import "Procedural.h"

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
static SCNGeometrySource *MeshSource(NSData *data, SCNGeometrySourceSemantic semantic, NSInteger components) {
    return [SCNGeometrySource
        geometrySourceWithData:data
                      semantic:semantic
                   vectorCount:(NSInteger)(data.length /
                                           (components == 2 ? sizeof(simd_float2) : sizeof(simd_float3)))
               floatComponents:YES
           componentsPerVector:components
             bytesPerComponent:4
                    dataOffset:0
                    dataStride:components == 2 ? sizeof(simd_float2) : sizeof(simd_float3)];
}
- (SCNGeometry *)collisionGeometry {
    NSMutableData *all = [NSMutableData data];
    for (NSData *d in _mutableIndices) [all appendData:d];
    SCNGeometryElement *e = [SCNGeometryElement geometryElementWithData:all
                                                          primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                         primitiveCount:(NSInteger)(all.length / 12)
                                                          bytesPerIndex:4];
    return [SCNGeometry geometryWithSources:@[ MeshSource(_positions, SCNGeometrySourceSemanticVertex, 3) ]
                                   elements:@[ e ]];
}
- (SCNGeometry *)geometryMaterials:(NSArray<SCNMaterial *> *)materials
                          skipping:(NSSet<NSNumber *> *)skipping {
    NSMutableArray *sources =
        [NSMutableArray arrayWithObjects:MeshSource(_positions, SCNGeometrySourceSemanticVertex, 3),
                                         MeshSource(_normals, SCNGeometrySourceSemanticNormal, 3),
                                         MeshSource(_uvs, SCNGeometrySourceSemanticTexcoord, 2), nil];
    if (_useUV2)
        [sources addObject:[SCNGeometrySource
                               geometrySourceWithData:_uvs2
                                             semantic:SCNGeometrySourceSemanticTexcoord
                                          vectorCount:(NSInteger)(_uvs2.length / sizeof(simd_float2))
                                      floatComponents:YES
                                  componentsPerVector:2
                                    bytesPerComponent:4
                                           dataOffset:0
                                           dataStride:sizeof(simd_float2)]];
    if (_useColors) [sources addObject:MeshSource(_colors, SCNGeometrySourceSemanticColor, 3)];
    NSMutableArray *els = [NSMutableArray array], *used = [NSMutableArray array];
    for (NSUInteger i = 0; i < _mutableIndices.count; i++) {
        NSData *d = _mutableIndices[i];
        if (d.length && ![skipping containsObject:@(i)]) {
            [els addObject:[SCNGeometryElement geometryElementWithData:d
                                                         primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                        primitiveCount:(NSInteger)(d.length / 12)
                                                         bytesPerIndex:4]];
            [used addObject:materials[i]];
        }
    }
    SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:els];
    g.materials = used;
    return g;
}
@end
