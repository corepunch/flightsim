#import "Mesh.h"

// MARK: - Position-only topology
// Each directed edge belongs to one face. Join opposite half-edges once,
// independently of shading seams, light direction and camera motion.
typedef struct { uint16_t a,b,first,second; } ShadowEdge;
static void Check(BOOL ok,NSString *reason) {
    if (!ok) [NSException raise:@"MeshShadows" format:@"%@",reason];
}

// One temporary open-addressed index per mesh. At most three new
// undirected edges per face, even when the mesh is entirely disconnected.
static unsigned TableSize(unsigned minimum) {
    return 1u << (32-__builtin_clz(minimum-1));
}

static BOOL Adjacency(const MeshShadowFace *faces,NSUInteger count,ShadowEdge *edges,BOOL closed,NSUInteger *result) {
    if (!count) return NO;
    if (count>=UINT16_MAX) return NO;
    unsigned capacity=TableSize(4*(unsigned)count);
    uint32_t local[64]={0};
    uint32_t *slots=capacity<=64 ? local : calloc(capacity,sizeof(*slots));
    if (!slots) return NO;
    unsigned used=0,unpaired=0,mask=capacity-1;
    BOOL valid=YES;
    for (unsigned i=0;i<count && valid;i++) {
        MeshShadowFace t=faces[i];
        const uint16_t vertex[]={t.a,t.b,t.c,t.a};
        for (unsigned j=0;j<3;j++) {
            uint16_t a=vertex[j],b=vertex[j+1];
            uint32_t key=MIN(a,b)*0x9e3779b1u+MAX(a,b)*0x85ebca6bu;
            unsigned slot=(key^(key>>16))&mask;
            for (;;slot=(slot+1)&mask) {
                if (!slots[slot]) {
                    slots[slot]=used+1;
                    edges[used++]=(ShadowEdge){a,b,i,UINT16_MAX};
                    unpaired++;
                    break;
                }
                ShadowEdge *edge=&edges[slots[slot]-1];
                if (edge->a==b && edge->b==a && edge->second==UINT16_MAX) {
                    edge->second=i;
                    unpaired--;
                    break;
                }
                // A sealed mesh requires exactly one oppositely wound pair.
                // Open render surfaces may share a seam across several sheets.
                if (closed && ((edge->a==a && edge->b==b) || (edge->a==b && edge->b==a))) {
                    valid=NO;
                    break;
                }
            }
        }
    }
    if (slots!=local) free(slots);
    *result=used;
    return valid && (!closed || !unpaired);
}

// A face only needs to know which face (if any) touches each of its
// directed edges. The face count is the sentinel for an open boundary.
static void Connect(MeshShadowFace *neighbors,MeshShadowFace f,uint16_t vertex,uint16_t other) {
    if (f.a==vertex) neighbors->a=other;
    else if (f.b==vertex) neighbors->b=other;
    else neighbors->c=other;
}

static uint32_t PositionBits(float value) {
    if (value == 0) return 0;
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static uint32_t PositionHash(simd_float3 point) {
    uint32_t hash = PositionBits(point.x) * 0x9e3779b1u
                  ^ PositionBits(point.y) * 0x85ebca6bu
                  ^ PositionBits(point.z) * 0xc2b2ae35u;
    return hash ^ (hash >> 16);
}

@implementation MeshShadowHull {
@public
    simd_float3 *positions;
    MeshShadowFace *triangles,*neighbors;
    NSUInteger vertices,faces;
}
- (void)dealloc { free(positions); free(triangles); free(neighbors); }

+ (instancetype)takePoints:(simd_float3 *)points count:(NSUInteger)n
                    faces:(MeshShadowFace *)source count:(NSUInteger)m closed:(BOOL)closed {
    MeshShadowHull *mesh=[self new];
    mesh->vertices=n;
    mesh->positions=points;
    mesh->triangles=source;
    for (NSUInteger i=0;i<m;i++) {
        MeshShadowFace t=source[i];
        if (t.a>=n || t.b>=n || t.c>=n) return nil;
        if (t.a==t.b || t.b==t.c || t.c==t.a) {
            if (closed) return nil;
            continue;
        }
        mesh->triangles[mesh->faces++]=t;
    }
    if (!mesh->faces) return nil;
    NSUInteger edgeCount=0;
    ShadowEdge local[36];
    ShadowEdge *edges=mesh->faces<=12 ? local : malloc(mesh->faces*3*sizeof(*edges));
    if (!edges) return nil;
    BOOL valid=Adjacency(mesh->triangles,mesh->faces,edges,closed,&edgeCount);
    if (valid) {
        mesh->neighbors=malloc(mesh->faces*sizeof(MeshShadowFace));
        valid=mesh->neighbors!=NULL;
    }
    if (valid) {
        for (unsigned i=0;i<edgeCount;i++) {
            ShadowEdge e=edges[i];
            uint16_t second=e.second==UINT16_MAX ? (uint16_t)mesh->faces : e.second;
            Connect(mesh->neighbors+e.first,mesh->triangles[e.first],e.a,second);
            if (e.second!=UINT16_MAX)
                Connect(mesh->neighbors+second,mesh->triangles[second],e.b,e.first);
        }
    }
    if (edges!=local) free(edges);
    if (!valid) return nil;
    MeshShadowFace *trimmed=realloc(source,mesh->faces*sizeof(*source));
    if (trimmed) mesh->triangles=trimmed;
    return mesh;
}

+ (instancetype)points:(const simd_float3 *)points count:(NSUInteger)n
                 faces:(const MeshShadowFace *)source count:(NSUInteger)m closed:(BOOL)closed {
    if (!points || !source || !n || n>UINT16_MAX || !m || m>=UINT16_MAX) return nil;
    simd_float3 *copy=malloc(n*sizeof(*points));
    MeshShadowFace *triangles=malloc(m*sizeof(*source));
    if (!copy || !triangles) {
        free(copy);
        free(triangles);
        return nil;
    }
    memcpy(copy,points,n*sizeof(*points));
    memcpy(triangles,source,m*sizeof(*source));
    return [self takePoints:copy count:n faces:triangles count:m closed:closed];
}

+ (instancetype)weldedPoints:(const simd_float3 *)points count:(NSUInteger)n
                       faces:(const MeshShadowFace *)source count:(NSUInteger)m {
    if (!points || !source || !n || n > UINT16_MAX || !m || m >= UINT16_MAX) return nil;
    NSUInteger limit = MIN(n, 3 * m);
    unsigned capacity = TableSize(2 * (unsigned)limit);
    uint16_t *table = calloc(n + capacity, sizeof(*table));
    simd_float3 *welded = malloc(limit * sizeof(*welded));
    MeshShadowFace *triangles = malloc(m * sizeof(*triangles));
    if (!table || !welded || !triangles) {
        free(table);
        free(welded);
        free(triangles);
        return nil;
    }

    uint16_t *slots = table + n;
    unsigned mask = capacity - 1;
    NSUInteger count = 0;
    BOOL valid = YES;
    for (NSUInteger i = 0; i < m && valid; i++) {
        MeshShadowFace face = source[i];
        const uint16_t corners[] = {face.a, face.b, face.c};
        uint16_t remap[3];
        for (unsigned j = 0; j < 3; j++) {
            uint16_t index = corners[j];
            if (index >= n) {
                valid = NO;
                break;
            }
            if (!table[index]) {
                simd_float3 point = points[index];
                if (!isfinite(point.x) || !isfinite(point.y) || !isfinite(point.z)) {
                    valid = NO;
                    break;
                }
                unsigned slot = PositionHash(point) & mask;
                while (slots[slot] && !simd_equal(welded[slots[slot] - 1], point))
                    slot = (slot + 1) & mask;
                if (!slots[slot]) {
                    welded[count] = point;
                    slots[slot] = (uint16_t)++count;
                }
                table[index] = slots[slot];
            }
            remap[j] = table[index] - 1;
        }
        if (valid) triangles[i] = (MeshShadowFace){remap[0], remap[1], remap[2]};
    }
    free(table);
    if (!valid) {
        free(welded);
        free(triangles);
        return nil;
    }
    if (count < limit) {
        simd_float3 *trimmed = realloc(welded, count * sizeof(*welded));
        if (trimmed) welded = trimmed;
    }
    return [self takePoints:welded count:count faces:triangles count:m closed:NO];
}

@end

@implementation MeshSunVolume {
@public
    id<MTLBuffer> buffer;
    uint32_t offset,triangles;
    BOOL wide;
}
- (NSUInteger)bufferByteCount {return buffer.length;}
- (NSUInteger)triangles {return triangles;}
- (void)draw:(id<MTLRenderCommandEncoder>)encoder {
    // Z-fail needs the entire closed volume, even with the eye inside.
    [encoder setVertexBuffer:buffer offset:0 atIndex:0];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3*triangles
        indexType:wide ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16 indexBuffer:buffer indexBufferOffset:offset];
}
@end

// One lit triangle describes the near and far caps plus up to three
// boundary quads. Expand them only when writing the final GPU indices.
typedef struct { uint16_t a,b,c,mask; } ShadowCap;

@implementation MeshShadowBatch {
    simd_float3 _sun;
    NSMutableData *_points,*_caps,*_scratch;
    NSUInteger _pointCount,_sideCount,_capCount;
}
- (instancetype)init { return [self initWithSun:(simd_float3){0,1,0}]; }
- (instancetype)initWithSun:(simd_float3)sun {
    if ((self=[super init])) {
        _sun=sun;
        _points=[NSMutableData data]; _caps=[NSMutableData data];
    }
    return self;
}
- (NSUInteger)vertexCount { return _pointCount; }
- (void)reset {
    _pointCount=_sideCount=_capCount=0;
}
- (void)resetWithSun:(simd_float3)sun {
    _sun=sun;
    [self reset];
}

// Reserve once per mesh. Keep the high-water capacity through the walk,
// independently of this frame's changing silhouette and cap counts.
static void *Reserve(NSMutableData *data,NSUInteger bytes) {
    if (data.length<bytes) data.length=bytes;
    return data.mutableBytes;
}

- (void)add:(MeshShadowHull *)mesh transform:(simd_float4x4)transform {
    // Convert the light ray to model space, including nonuniform scales.
    simd_float3x3 basis={.columns={transform.columns[0].xyz,transform.columns[1].xyz,transform.columns[2].xyz}};
    simd_float3 light=simd_mul(simd_inverse(basis),_sun);
    NSUInteger bytes=mesh->vertices*sizeof(uint16_t)+mesh->faces+1;
    if (!_scratch) _scratch=[NSMutableData dataWithLength:bytes];
    if (_scratch.length<bytes) _scratch.length=bytes;
    uint16_t *map=_scratch.mutableBytes;
    memset(map,0,mesh->vertices*sizeof(*map));
    uint8_t *front=(uint8_t *)(map+mesh->vertices);
    const simd_float3 *p=mesh->positions;
    front[mesh->faces]=0;
    NSUInteger capCount=_capCount;
    for (unsigned i=0;i<mesh->faces;i++) {
        MeshShadowFace f=mesh->triangles[i];
        simd_float3 a=p[f.a],b=p[f.b],c=p[f.c];
        front[i]=simd_dot(simd_cross(b-a,c-a),light)>0;
        capCount+=front[i];
    }
    if (capCount==_capCount) return;
    Check(capCount<=UINT32_MAX/24,@"Shadow batch index count overflow");
    float (*points)[3]=Reserve(_points,(_pointCount+mesh->vertices)*12);
    ShadowCap *caps=Reserve(_caps,capCount*sizeof(ShadowCap));
    NSUInteger pointCount=_pointCount,capAt=_capCount,sideCount=_sideCount;
    for (unsigned i=0;i<mesh->faces;i++) if (front[i]) {
        MeshShadowFace f=mesh->triangles[i];
        uint16_t src[]={f.a,f.b,f.c},cap[3];
        for (int j=0;j<3;j++) {
            uint16_t v=src[j];
            if (!map[v]) {
                Check(pointCount<UINT16_MAX,@"Shadow batch too large");
                simd_float3 point=simd_mul(transform,simd_make_float4(p[v],1)).xyz-.01f*_sun;
                memcpy(points[pointCount],&point,sizeof(*points));
                map[v]=(uint16_t)++pointCount;
            }
            cap[j]=map[v];
        }
        MeshShadowFace n=mesh->neighbors[i];
        unsigned mask=(!front[n.a]) | (!front[n.b]<<1) | (!front[n.c]<<2);
        caps[capAt++]=(ShadowCap){cap[0],cap[1],cap[2],mask};
        sideCount+=__builtin_popcount(mask);
    }
    _pointCount=pointCount;
    _capCount=capCount;
    _sideCount=sideCount;
}
// Bit zero selects the extruded endpoint. One stored position supplies
// both vertices. Winding flips on the far cap and the two side triangles
// always share their diagonal in opposite directions.
static inline void Emit(void *dst,BOOL wide,NSUInteger offset,uint32_t a,uint32_t b,uint32_t c,BOOL side) {
    uint32_t indices[]={a,b,c,side ? a : a+1,side ? c : c+1,side ? a+1 : b+1};
    if (wide) memcpy((uint32_t *)dst+6*offset,indices,sizeof(indices));
    else for (unsigned j=0;j<6;j++) ((uint16_t *)dst)[6*offset+j]=(uint16_t)indices[j];
}

- (void)writeIndices:(void *)buffer wide:(BOOL)wide {
    const ShadowCap *caps=_caps.bytes;
    NSUInteger cursor=0;
    for (NSUInteger i=0;i<_capCount;i++) {
        ShadowCap f=caps[i];
        uint32_t a=2*(f.a-1),b=2*(f.b-1),c=2*(f.c-1);
        Emit(buffer,wide,cursor++,a,b,c,NO);
        if (f.mask&1) Emit(buffer,wide,cursor++,b,a,a+1,YES);
        if (f.mask&2) Emit(buffer,wide,cursor++,c,b,b+1,YES);
        if (f.mask&4) Emit(buffer,wide,cursor++,a,c,c+1,YES);
    }
    Check(cursor==_sideCount+_capCount,@"Shadow topology count changed");
}
static int CompareEdgeKeys(const void *left, const void *right) {
    uint64_t a = *(const uint64_t *)left, b = *(const uint64_t *)right;
    return (a > b) - (a < b);
}

- (BOOL)isClosed {
    if (!_capCount || !_sideCount) return NO;
    NSUInteger indexCount = 6 * (_sideCount + _capCount);
    BOOL wide = _pointCount > 32768;
    NSMutableData *indices = [NSMutableData dataWithLength:indexCount * (wide ? sizeof(uint32_t) : sizeof(uint16_t))];
    [self writeIndices:indices.mutableBytes wide:wide];
    uint64_t *edges = malloc(indexCount * sizeof(*edges));
    if (!edges) return NO;
    const uint16_t *narrowIndices = indices.bytes;
    const uint32_t *wideIndices = indices.bytes;
    for (NSUInteger i = 0; i < indexCount; i += 3) {
        uint32_t triangle[3];
        for (unsigned j = 0; j < 3; j++) triangle[j] = wide ? wideIndices[i + j] : narrowIndices[i + j];
        for (unsigned j = 0; j < 3; j++) {
            uint32_t a = triangle[j], b = triangle[(j + 1) % 3];
            edges[i + j] = ((uint64_t)MIN(a, b) << 33) | ((uint64_t)MAX(a, b) << 1) | (a > b);
        }
    }
    qsort(edges, indexCount, sizeof(*edges), CompareEdgeKeys);
    BOOL closed = YES;
    for (NSUInteger i = 0; i < indexCount && closed;) {
        uint64_t key = edges[i] >> 1;
        NSInteger winding = 0;
        do {
            winding += (edges[i++] & 1) ? 1 : -1;
        } while (i < indexCount && (edges[i] >> 1) == key);
        closed = winding == 0;
    }
    free(edges);
    return closed;
}

- (MeshSunVolume *)upload:(MeshShadowAllocate)allocate {
    if (!_capCount || !allocate || _sideCount+_capCount>UINT32_MAX/6) return nil;
    MeshSunVolume *volume=[MeshSunVolume new];
    volume->offset=(uint32_t)(_pointCount*12);
    volume->wide=_pointCount>32768;
    volume->triangles=(uint32_t)(2*(_sideCount+_capCount));
    NSUInteger bytes=volume->offset+(NSUInteger)volume->triangles*(volume->wide ? 12u : 6u);
    volume->buffer=allocate(bytes);
    if (volume->buffer.length<bytes) return nil;
    uint8_t *dst=volume->buffer.contents;
    if (!dst) return nil;
    memcpy(dst,_points.bytes,volume->offset);
    [self writeIndices:dst+volume->offset wide:volume->wide];
    return volume;
}
@end
