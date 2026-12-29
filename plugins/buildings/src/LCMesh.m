#import "LCBuilding.h"

NSError *LCMeshReadError(void) {
    return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
}

BOOL LCReadMeshBytes(LCMeshReader *reader, void *target, NSUInteger size) {
    NSUInteger length = reader->data.length;
    if (reader->failed || reader->offset > length || size > length - reader->offset) {
        reader->failed = YES;
        return NO;
    }
    if (size) [reader->data getBytes:target range:NSMakeRange(reader->offset, size)];
    reader->offset += size;
    return YES;
}

NSData *LCReadMeshData(LCMeshReader *reader, NSUInteger size) {
    NSUInteger length = reader->data.length;
    if (reader->failed || reader->offset > length || size > length - reader->offset) {
        reader->failed = YES;
        return nil;
    }
    NSRange range = NSMakeRange(reader->offset, size);
    reader->offset += size;
    return [reader->data subdataWithRange:range];
}

#define LC_READ(type, suffix) \
type LCReadMesh##suffix(LCMeshReader *reader) { \
    type value = 0; \
    LCReadMeshBytes(reader, &value, sizeof(value)); \
    return value; \
}
LC_READ(uint8_t, Byte)
LC_READ(uint16_t, Short)
LC_READ(uint32_t, UInt)
LC_READ(float, Float)
#undef LC_READ

float LCReadMeshMeters(LCMeshReader *reader) {
    float value = LCReadMeshFloat(reader);
    if (!(fabsf(value) < 10000)) reader->failed = YES;
    return value;
}

vector_float2 LCReadMeshPosition(LCMeshReader *reader) {
    float x = LCReadMeshMeters(reader);
    float y = LCReadMeshMeters(reader);
    return (vector_float2){x, y};
}

vector_float3 LCReadMeshPoint(LCMeshReader *reader) {
    float v[3] = {0};
    LCReadMeshBytes(reader, v, sizeof(v));
    if (!isfinite(v[0]) || !isfinite(v[1]) || !isfinite(v[2])) reader->failed = YES;
    return (vector_float3){v[0], v[1], v[2]};
}

BOOL LCSurveyGridInit(LCSurveyGrid *grid, vector_float2 origin) {
    if (!(origin.x <= -50 && origin.x >= -5000 && origin.y <= -50 && origin.y >= -5000)) return NO;
    *grid = (LCSurveyGrid){-origin.x / 50, -origin.y / 50};
    return origin.x == -50 * grid->columns && origin.y == -50 * grid->rows;
}

BOOL LCMeshTriangleHeight(LCMeshTriangle triangle, vector_float2 point, float *height) {
    vector_float2 u = triangle.b.xz - triangle.a.xz;
    vector_float2 v = triangle.c.xz - triangle.a.xz;
    vector_float2 d = point - triangle.a.xz;
    float det = u.x * v.y - u.y * v.x;
    if (fabsf(det) <= 0.000001f) return NO;
    float s = (d.x * v.y - d.y * v.x) / det;
    float t = (u.x * d.y - u.y * d.x) / det;
    if (s < -0.00001f || t < -0.00001f || s + t > 1.00001f) return NO;
    *height = triangle.a.y + (triangle.b.y - triangle.a.y) * s + (triangle.c.y - triangle.a.y) * t;
    return YES;
}

static float LCTurn(const vector_float2 *points, uint16_t a, uint16_t b, uint16_t c) {
    vector_float2 u = points[b] - points[a], v = points[c] - points[a];
    return u.x * v.y - u.y * v.x;
}

NSData *LCContourTriangles(const vector_float2 *points, NSUInteger count) {
    if (count < 3 || count > UINT16_MAX + 1U) return nil;
    float area = 0;
    for (NSUInteger i = 2; i < count; i++) area += LCTurn(points, 0, (uint16_t)i - 1, (uint16_t)i);
    if (!area) return nil;

    NSMutableData *ringData = [NSMutableData dataWithLength:count * sizeof(uint16_t)];
    uint16_t *ring = ringData.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) ring[i] = (uint16_t)(area > 0 ? count - 1 - i : i);
    NSMutableData *faces = [NSMutableData dataWithCapacity:(count - 2) * 3 * sizeof(uint16_t)];
    while (count > 3) {
        BOOL clipped = NO;
        for (NSUInteger i = 0; i < count; i++) {
            uint16_t a = ring[(i + count - 1) % count], b = ring[i], c = ring[(i + 1) % count];
            float bend = LCTurn(points, a, b, c);
            if (bend > 0) continue;
            if (bend < 0) {
                BOOL contains = NO;
                for (NSUInteger k = 0; k < count; k++) {
                    uint16_t j = ring[k];
                    if (j != a && j != b && j != c && LCTurn(points, a, b, j) <= 0 &&
                        LCTurn(points, b, c, j) <= 0 && LCTurn(points, c, a, j) <= 0) {
                        contains = YES;
                        break;
                    }
                }
                if (contains) continue;
                uint16_t face[] = {a, b, c};
                [faces appendBytes:face length:sizeof(face)];
            }
            memmove(&ring[i], &ring[i + 1], (--count - i) * sizeof(*ring));
            clipped = YES;
            break;
        }
        if (!clipped) return nil;
    }
    if (LCTurn(points, ring[0], ring[1], ring[2]) < 0) [faces appendBytes:ring length:3 * sizeof(*ring)];
    return faces;
}

@implementation LCMeshGroup
- (instancetype)initWithSlot:(NSInteger)slot indices:(NSData *)indices {
    if ((self = [super init])) {
        _slot = slot;
        _indices = [indices copy];
    }
    return self;
}
@end

@implementation LCMesh
- (instancetype)initWithVertices:(NSData *)vertices colors:(NSData *)colors groups:(NSArray<LCMeshGroup *> *)groups {
    if ((self = [super init])) {
        _vertices = [vertices copy];
        _colors = [colors copy];
        _groups = [groups copy];
    }
    return self;
}
@end

// A consumed batch is the only mutable owner. Keep its storage alive behind
// an immutable view, so copying the view into the mesh retains the same bytes.
static NSData *LCMeshConsumeData(NSMutableData *owner) {
    if (!owner.length) return [NSData data];
    return [[NSData alloc] initWithBytesNoCopy:owner.mutableBytes length:owner.length
        deallocator:^(void *bytes, NSUInteger length) { (void)owner; }];
}

@implementation LCMeshBatch {
    NSMutableData *_vertices, *_colors;
    NSMutableDictionary<NSNumber *, NSMutableData *> *_indices;
}

- (instancetype)init {
    if ((self = [super init])) {
        _vertices = [NSMutableData data];
        _colors = [NSMutableData data];
        _indices = [NSMutableDictionary dictionary];
    }
    return self;
}

- (uint32_t)vertexCount {
    return (uint32_t)(_vertices.length / LCMeshStride);
}

- (uint32_t)vertex:(vector_float3)p normal:(vector_float3)n uv:(vector_float2)uv color:(vector_float4)color {
    uint32_t index = self.vertexCount;
    float packed[] = {p.x, p.y, p.z, n.x, n.y, n.z, uv.x, uv.y};
    [_vertices appendBytes:packed length:sizeof(packed)];
    [_colors appendBytes:&color length:sizeof(color)];
    return index;
}

- (uint32_t)vertex:(vector_float3)p normal:(vector_float3)n uv:(vector_float2)uv light:(float)light {
    return [self vertex:p normal:n uv:uv color:(vector_float4){light, light, light, 1}];
}

- (void)setColorW:(float)value atVertex:(uint32_t)index {
    if (index >= self.vertexCount)
        [NSException raise:NSRangeException format:@"Color vertex %u is outside the mesh batch",index];
    vector_float4 *colors = _colors.mutableBytes;
    colors[index].w = value;
}

- (NSMutableData *)indicesForSlot:(NSInteger)slot {
    NSNumber *key = @(slot);
    NSMutableData *indices = _indices[key];
    if (!indices) _indices[key] = indices = [NSMutableData data];
    return indices;
}

- (void)appendTriangles:(NSData *)triangles slot:(NSInteger)slot offset:(uint32_t)offset {
    NSMutableData *indices = [self indicesForSlot:slot];
    const uint16_t *source = triangles.bytes;
    for (NSUInteger i = 0; i < triangles.length / sizeof(*source); i++) {
        uint32_t index = offset + source[i];
        [indices appendBytes:&index length:sizeof(index)];
    }
}

- (void)triangle:(NSInteger)slot {
    uint32_t i = self.vertexCount - 3;
    [self triangle:slot a:i b:i + 1 c:i + 2];
}

- (void)triangle:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c {
    uint32_t indices[] = {a, b, c};
    [[self indicesForSlot:slot] appendBytes:indices length:sizeof(indices)];
}

- (void)quad:(NSInteger)slot {
    uint32_t i = self.vertexCount - 4;
    uint32_t indices[] = {i, i + 1, i + 2, i, i + 2, i + 3};
    [[self indicesForSlot:slot] appendBytes:indices length:sizeof(indices)];
}

// Compact in insertion order after all vertex edits. The table stores
// offsets into the compacted prefix, never a second copy of the attributes.
- (void)mergeMatchingVertices {
    NSUInteger count = _vertices.length / LCMeshStride;
    if (!count || count > UINT32_MAX || count > SIZE_MAX / 32) return;

    NSUInteger capacity = 4;
    while (capacity < 2*count) capacity *= 2;
    uint32_t *slots = calloc(capacity + count, sizeof(uint32_t));
    if (!slots) return;
    uint32_t *remap = slots + capacity;
    for (NSData *group in _indices.objectEnumerator) {
        const uint32_t *ids = group.bytes;
        for (NSUInteger i=0; i<group.length/sizeof(*ids); ++i) {
            if (ids[i] >= count) { free(slots); return; }
            remap[ids[i]] = 1;
        }
    }
    uint8_t *vertices = _vertices.mutableBytes, *colors = _colors.mutableBytes;
    const size_t paint = sizeof(vector_float4);
    uint32_t used = 0;
    for (NSUInteger i=0; i<count; ++i) {
        if (!remap[i]) continue;
        uint8_t *v = vertices + i*LCMeshStride, *c = colors + i*paint;
        uint32_t words[(LCMeshStride+sizeof(vector_float4))/sizeof(uint32_t)];
        memcpy(words,v,LCMeshStride);
        memcpy(words+LCMeshStride/sizeof(uint32_t),c,paint);
        uint32_t hash = 2166136261u;
        for (NSUInteger k=0; k<sizeof(words)/sizeof(*words); ++k) hash = (hash ^ words[k])*16777619u;
        NSUInteger slot = (hash ^ (hash>>16)) & (capacity-1);
        while (slots[slot]) {
            NSUInteger j = slots[slot]-1;
            if (!memcmp(vertices+j*LCMeshStride,v,LCMeshStride) && !memcmp(colors+j*paint,c,paint)) break;
            slot = (slot+1) & (capacity-1);
        }
        if (!slots[slot]) {
            if (used != i) {
                memcpy(vertices+used*LCMeshStride,v,LCMeshStride);
                memcpy(colors+used*paint,c,paint);
            }
            slots[slot] = ++used;
        }
        remap[i] = slots[slot]-1;
    }
    if (used < count) {
        for (NSMutableData *group in _indices.objectEnumerator) {
            uint32_t *ids = group.mutableBytes;
            for (NSUInteger i=0; i<group.length/sizeof(*ids); ++i) ids[i] = remap[ids[i]];
        }
        _vertices.length = used*LCMeshStride;
        _colors.length = used*paint;
    }
    free(slots);
}

- (LCMesh *)buildMeshConsuming:(BOOL)consume {
    if (!_vertices.length) return nil;
    NSMutableArray *groups = [NSMutableArray arrayWithCapacity:_indices.count];
    for (NSNumber *slot in [_indices.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSMutableData *indices = _indices[slot];
        if (indices.length) {
            NSData *data = consume ? LCMeshConsumeData(indices) : indices;
            [groups addObject:[[LCMeshGroup alloc] initWithSlot:slot.integerValue indices:data]];
        }
    }
    NSData *vertices = consume ? LCMeshConsumeData(_vertices) : _vertices;
    NSData *colors = consume ? LCMeshConsumeData(_colors) : _colors;
    if (consume) {
        _vertices = [NSMutableData data];
        _colors = [NSMutableData data];
        [_indices removeAllObjects];
    }
    return [[LCMesh alloc] initWithVertices:vertices colors:colors groups:groups];
}

- (LCMesh *)mesh { return [self buildMeshConsuming:NO]; }
- (LCMesh *)finishMesh { return [self buildMeshConsuming:YES]; }
@end
