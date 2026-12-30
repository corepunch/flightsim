#import "CityMetal.h"

// MARK: - Position-only topology
// Each directed edge belongs to one face. Join opposite half-edges once,
// independently of shading seams, light direction and camera motion.
typedef struct { uint16_t a,b,first,second; } RCEdge;
static void Check(BOOL ok,NSString *reason) {
    if (!ok) [NSException raise:@"CityShadows" format:@"%@",reason];
}

// One temporary open-addressed index per mesh. At most three new
// undirected edges per face, even when the mesh is entirely disconnected.
static unsigned TableSize(unsigned minimum) {
    return 1u << (32-__builtin_clz(minimum-1));
}

static BOOL Adjacency(const RCFace *faces,NSUInteger count,RCEdge *edges,BOOL closed,NSUInteger *result) {
    if (!count) return NO;
    Check(count<UINT16_MAX,@"Shadow face limit");
    unsigned capacity=TableSize(4*(unsigned)count);
    uint32_t local[64]={0};
    uint32_t *slots=capacity<=64 ? local : calloc(capacity,sizeof(*slots));
    Check(slots!=NULL,@"Cannot index shadow edges");
    unsigned used=0,unpaired=0,mask=capacity-1;
    BOOL valid=YES;
    for (unsigned i=0;i<count && valid;i++) {
        RCFace t=faces[i];
        const uint16_t vertex[]={t.a,t.b,t.c,t.a};
        for (unsigned j=0;j<3;j++) {
            uint16_t a=vertex[j],b=vertex[j+1];
            uint32_t key=MIN(a,b)*0x9e3779b1u+MAX(a,b)*0x85ebca6bu;
            unsigned slot=(key^(key>>16))&mask;
            for (;;slot=(slot+1)&mask) {
                if (!slots[slot]) {
                    slots[slot]=used+1;
                    edges[used++]=(RCEdge){a,b,i,UINT16_MAX};
                    unpaired++;
                    break;
                }
                RCEdge *edge=&edges[slots[slot]-1];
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
static void Connect(RCFace *neighbors,RCFace f,uint16_t vertex,uint16_t other) {
    if (f.a==vertex) neighbors->a=other;
    else if (f.b==vertex) neighbors->b=other;
    else neighbors->c=other;
}

@implementation RCShadowMesh {
@public
    simd_float3 *positions;
    RCFace *triangles,*neighbors;
    NSUInteger vertices,faces;
}
- (void)dealloc { free(positions); free(triangles); free(neighbors); }

- (NSUInteger)vertexCount { return vertices; }
- (void)updatePositions:(const simd_float3 *)points count:(NSUInteger)n {
    Check(n==vertices,@"Changed topology during animation");
    memcpy(positions,points,n*sizeof(*positions));
}

// Finished builders transfer their arrays. Pose templates supplied by the
// caller use the copying entry point below because those arrays stay live.
+ (instancetype)takePoints:(simd_float3 *)points count:(NSUInteger)n
                    faces:(RCFace *)source count:(NSUInteger)m closed:(BOOL)closed {
    RCShadowMesh *mesh=[self new];
    mesh->vertices=n;
    mesh->positions=points;
    mesh->triangles=source;
    for (NSUInteger i=0;i<m;i++) {
        RCFace t=source[i];
        Check(t.a<n && t.b<n && t.c<n,@"Bad shadow index");
        if (t.a==t.b || t.b==t.c || t.c==t.a) {
            Check(!closed,@"Degenerate closed caster");
            continue;
        }
        mesh->triangles[mesh->faces++]=t;
    }
    if (!mesh->faces) return nil;
    Check(mesh->faces<UINT16_MAX,@"Shadow face limit");
    NSUInteger edgeCount=0;
    RCEdge local[36];
    RCEdge *edges=mesh->faces<=12 ? local : malloc(mesh->faces*3*sizeof(*edges));
    Check(edges!=NULL,@"Cannot allocate shadow edges");
    BOOL valid=Adjacency(mesh->triangles,mesh->faces,edges,closed,&edgeCount);
    if (valid) {
        mesh->neighbors=malloc(mesh->faces*sizeof(RCFace));
        Check(mesh->neighbors!=NULL,@"Cannot allocate shadow neighbors");
        for (unsigned i=0;i<edgeCount;i++) {
            RCEdge e=edges[i];
            uint16_t second=e.second==UINT16_MAX ? (uint16_t)mesh->faces : e.second;
            Connect(mesh->neighbors+e.first,mesh->triangles[e.first],e.a,second);
            if (e.second!=UINT16_MAX)
                Connect(mesh->neighbors+second,mesh->triangles[second],e.b,e.first);
        }
    }
    if (edges!=local) free(edges);
    if (!valid) {
        Check(!closed,@"Open or non-manifold caster");
        return nil;
    }
    simd_float3 *compact=realloc(points,n*sizeof(*points));
    if (compact) mesh->positions=compact;
    RCFace *trimmed=realloc(source,mesh->faces*sizeof(*source));
    if (trimmed) mesh->triangles=trimmed;
    return mesh;
}

+ (instancetype)points:(const simd_float3 *)points count:(NSUInteger)n
                 faces:(const RCFace *)source count:(NSUInteger)m closed:(BOOL)closed {
    Check(n && n<=UINT16_MAX && m && m<UINT16_MAX,@"Invalid shadow mesh size");
    simd_float3 *copy=malloc(n*sizeof(*points));
    RCFace *triangles=malloc(m*sizeof(*source));
    Check(copy && triangles,@"Cannot allocate topology");
    memcpy(copy,points,n*sizeof(*points));
    memcpy(triangles,source,m*sizeof(*source));
    return [self takePoints:copy count:n faces:triangles count:m closed:closed];
}

// Triangulation may skip a collinear point after clipping an ear. Split
// the opposite long edge at that existing point so the two half-edges
// match. Work only on unmatched neighbours, never snap distinct positions.
static BOOL SplitJunction(const simd_float2 *xz,RCFace *roof,unsigned *count,
                          const RCEdge *rim,NSUInteger length,unsigned limit) {
    for (unsigned i=0;i<length;i++) {
        RCEdge e=rim[i];
        if (e.second!=UINT16_MAX) continue;
        simd_float2 d=xz[e.b]-xz[e.a];
        for (unsigned j=0;j<length;j++) {
            RCEdge q=rim[j];
            if (q.second!=UINT16_MAX || (q.a!=e.b && q.b!=e.a)) continue;
            uint16_t k=q.a==e.b ? q.b : q.a;
            simd_float2 left=xz[k]-xz[e.a],right=xz[k]-xz[e.b];
            if (simd_dot(left,right)>=0 || (double)d.x*left.y!=(double)d.y*left.x) continue;
            RCFace f=roof[e.first];
            uint16_t c=f.a==e.a ? f.c : f.b==e.a ? f.a : f.b;
            Check(*count<limit && k!=c,@"Invalid roof junction");
            roof[e.first]=(RCFace){e.a,k,c};
            roof[(*count)++]=(RCFace){k,e.b,c};
            return YES;
        }
    }
    return NO;
}

// The building plan can contain courtyards and disconnected contours.
// Extrude only boundary edges of the actual roof triangulation.
+ (instancetype)prism:(const simd_float2 *)xz count:(NSUInteger)n roof:(const uint16_t *)roof
                count:(NSUInteger)indices top:(float)top bottom:(float)bottom {
    Check(n && n<=UINT16_MAX/2 && indices && indices%3==0 && indices/3<UINT16_MAX && top>bottom,
          @"Invalid shadow prism");
    simd_float3 *points=malloc(2*n*sizeof(*points));
    unsigned limit=(unsigned)(indices/3+n);
    RCFace *shell=malloc(8*limit*sizeof(*shell));
    RCEdge *rim=malloc(3*limit*sizeof(*rim));
    Check(points && shell && rim,@"Cannot allocate shadow prism");
    for (unsigned i=0;i<n;i++) {
        points[i]=(simd_float3){xz[i].x,top,xz[i].y};
        points[i+n]=(simd_float3){xz[i].x,bottom,xz[i].y};
    }
    unsigned count=0;
    for (unsigned i=0;i<indices;i+=3) {
        uint16_t a=roof[i],b=roof[i+1],c=roof[i+2];
        Check(a<n && b<n && c<n,@"Invalid roof triangle");
        simd_float2 u=xz[b]-xz[a],v=xz[c]-xz[a];
        if (u.x*v.y>u.y*v.x) { uint16_t tmp=b;b=c;c=tmp; }
        shell[count++]=(RCFace){a,b,c};
    }
    NSUInteger boundary;
    do {
        Check(Adjacency(shell,count,rim,NO,&boundary),@"Invalid roof topology");
    } while (SplitJunction(xz,shell,&count,rim,boundary,limit));
    unsigned roofCount=count;
    for (unsigned i=0;i<roofCount;i++) {
        RCFace t=shell[i];
        shell[count++]=(RCFace){t.c+n,t.b+n,t.a+n};
    }
    for (unsigned i=0;i<boundary;i++) if (rim[i].second==UINT16_MAX) {
        uint16_t a=rim[i].a,b=rim[i].b;
        shell[count++]=(RCFace){b,a,a+n};
        shell[count++]=(RCFace){b,a+n,b+n};
    }
    free(rim);
    return [self takePoints:points count:n*2 faces:shell count:count closed:YES];
}

+ (instancetype)packed:(const RCPMeshHeader *)h bytes:(NSUInteger)bytes materials:(RCMetalMaterials *)materials {
    // Weld shading seams in the selected render mesh without changing its surface.
    Check(h && materials && bytes>=sizeof(*h),@"Invalid packed shadow mesh");
    Check(h->partCount<=(bytes-sizeof(*h))/sizeof(RCPPart),@"Invalid packed shadow parts");
    const RCPPart *parts=(const RCPPart *)(h+1);
    const uint8_t *rows=(const uint8_t *)(parts+h->partCount);
    NSUInteger n=h->vertices,partsEnd=(NSUInteger)(rows-(const uint8_t *)h);
    Check(h->partCount<=(bytes-sizeof(*h))/sizeof(RCPPart) && n && n<=UINT16_MAX && h->stride>=6 &&
          n<=(bytes-partsEnd)/h->stride && h->indexBytes<=bytes,@"Invalid shadow LOD");
    NSUInteger rowsEnd=partsEnd+n*h->stride,indexStart=bytes-h->indexBytes;
    Check(((rowsEnd+3)&~(NSUInteger)3)<=indexStart,@"Invalid packed shadow layout");
    NSUInteger faceCapacity=0;
    for (unsigned i=0;i<h->partCount;i++) {
        RCPPart part=parts[i];
        if (part.noShadow) continue;
        RCPMaterial material=[materials material:part.material];
        if (!(material.flags&RCPWritesDepth) || (material.flags&(RCPBlend|RCPCutout|RCPDiscard|RCPDisplaced))) continue;
        Check((part.width==2 || part.width==4) && !(part.count%3) && part.offset<=h->indexBytes &&
              part.count<=(h->indexBytes-part.offset)/part.width,@"Invalid prop range");
        faceCapacity+=part.count/3;
        if (faceCapacity>=UINT16_MAX) return nil;
    }
    if (!faceCapacity) return nil;
    // Visit referenced rows only. Equal integer positions share a vertex
    // even if the original rows have different normals, UVs or materials.
    unsigned capacity=TableSize(2*(unsigned)n),mask=capacity-1;
    uint16_t *slots=calloc(capacity+n,sizeof(*slots));
    simd_float3 *points=malloc(n*sizeof(*points));
    RCFace *faces=malloc(faceCapacity*sizeof(*faces));
    if (!slots || !points || !faces) {
        free(slots); free(points); free(faces);
        return nil;
    }
    uint16_t *remap=slots+capacity;
    unsigned used=0,count=0;
    simd_float3 low=RCPVector(h->low),step=RCPVector(h->extent)/65535.f;
    const uint8_t *indices=(const uint8_t *)h+indexStart;
    for (unsigned i=0;i<h->partCount;i++) {
        RCPPart part=parts[i];
        if (part.noShadow) continue;
        RCPMaterial material=[materials material:part.material];
        if (!(material.flags&RCPWritesDepth) || (material.flags&(RCPBlend|RCPCutout|RCPDiscard|RCPDisplaced))) continue;
        const uint8_t *src=indices+part.offset;
        for (unsigned j=0;j<part.count;j+=3) {
            uint16_t triangle[3];
            for (unsigned k=0;k<3;k++) {
                uint32_t index=0;
                memcpy(&index,src+(j+k)*part.width,part.width);
                Check(index<n,@"Invalid prop vertex");
                if (!remap[index]) {
                    const uint8_t *row=rows+index*h->stride;
                    uint16_t p[3];
                    memcpy(p,row,sizeof(p));
                    uint32_t key=p[0]*73856093u ^ p[1]*19349663u ^ p[2]*83492791u;
                    unsigned slot=(key^(key>>16))&mask;
                    while (slots[slot]) {
                        unsigned prev=slots[slot]-1;
                        if (!memcmp(row,rows+prev*h->stride,sizeof(p))) {
                            remap[index]=remap[prev];
                            break;
                        }
                        slot=(slot+1)&mask;
                    }
                    if (!slots[slot]) {
                        slots[slot]=index+1;
                        points[used]=low+(simd_float3){p[0],p[1],p[2]}*step;
                        remap[index]=++used;
                    }
                }
                triangle[k]=remap[index]-1;
            }
            faces[count++]=(RCFace){triangle[0],triangle[1],triangle[2]};
        }
    }
    free(slots);
    return [self takePoints:points count:used faces:faces count:count closed:NO];
}
@end

// MARK: - Light-facing surfaces and silhouette edges
@implementation RCSunVolume {
@public
    id<MTLBuffer> buffer;
    uint32_t offset,triangles;
    BOOL wide;
}
- (NSUInteger)bytes {return buffer.length;}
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
typedef struct { uint16_t a,b,c,mask; } RCCap;

@implementation RCShadowBatch {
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

- (void)add:(RCShadowMesh *)mesh transform:(simd_float4x4)transform {
    [self add:mesh transform:transform shutter:(simd_float2){0}];
}
- (void)add:(RCShadowMesh *)mesh transform:(simd_float4x4)transform shutter:(simd_float2)shutter {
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
        RCFace f=mesh->triangles[i];
        simd_float3 a=p[f.a],b=p[f.b],c=p[f.c];
        if (shutter.y>0) {
            a.y=fminf(a.y+shutter.x,shutter.y);
            b.y=fminf(b.y+shutter.x,shutter.y);
            c.y=fminf(c.y+shutter.x,shutter.y);
        }
        front[i]=simd_dot(simd_cross(b-a,c-a),light)>0;
        capCount+=front[i];
    }
    if (capCount==_capCount) return;
    Check(capCount<=UINT32_MAX/24,@"Shadow batch index count overflow");
    float (*points)[3]=Reserve(_points,(_pointCount+mesh->vertices)*12);
    RCCap *caps=Reserve(_caps,capCount*sizeof(RCCap));
    NSUInteger pointCount=_pointCount,capAt=_capCount,sideCount=_sideCount;
    for (unsigned i=0;i<mesh->faces;i++) if (front[i]) {
        RCFace f=mesh->triangles[i];
        uint16_t src[]={f.a,f.b,f.c},cap[3];
        for (int j=0;j<3;j++) {
            uint16_t v=src[j];
            if (!map[v]) {
                Check(pointCount<UINT16_MAX,@"Shadow batch too large");
                simd_float3 source=p[v];
                if (shutter.y>0) source.y=fminf(source.y+shutter.x,shutter.y);
                simd_float3 point=simd_mul(transform,simd_make_float4(source,1)).xyz-.01f*_sun;
                memcpy(points[pointCount],&point,sizeof(*points));
                map[v]=(uint16_t)++pointCount;
            }
            cap[j]=map[v];
        }
        RCFace n=mesh->neighbors[i];
        unsigned mask=(!front[n.a]) | (!front[n.b]<<1) | (!front[n.c]<<2);
        caps[capAt++]=(RCCap){cap[0],cap[1],cap[2],mask};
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
    const RCCap *caps=_caps.bytes;
    NSUInteger cursor=0;
    for (NSUInteger i=0;i<_capCount;i++) {
        RCCap f=caps[i];
        uint32_t a=2*(f.a-1),b=2*(f.b-1),c=2*(f.c-1);
        Emit(buffer,wide,cursor++,a,b,c,NO);
        if (f.mask&1) Emit(buffer,wide,cursor++,b,a,a+1,YES);
        if (f.mask&2) Emit(buffer,wide,cursor++,c,b,b+1,YES);
        if (f.mask&4) Emit(buffer,wide,cursor++,a,c,c+1,YES);
    }
    Check(cursor==_sideCount+_capCount,@"Shadow topology count changed");
}
- (BOOL)isClosed {
    if (!_capCount || !_sideCount || _pointCount>32768) return NO;
    NSUInteger count=2*(_sideCount+_capCount);
    NSMutableData *indices=[NSMutableData dataWithLength:count*sizeof(RCFace)];
    [self writeIndices:indices.mutableBytes wide:NO];
    RCEdge *edges=malloc(count*3*sizeof(*edges));
    Check(edges!=NULL,@"Cannot validate shadow volume");
    NSUInteger pairs=0;
    BOOL valid=Adjacency(indices.bytes,count,edges,NO,&pairs);
    free(edges);
    return valid && 2*pairs==3*count;
}
- (RCSunVolume *)upload:(RCShadowAllocate)allocate {
    if (!_capCount) return nil;
    Check(allocate && _sideCount+_capCount<=UINT32_MAX/6,@"Invalid shadow volume allocation");
    RCSunVolume *volume=[RCSunVolume new];
    volume->offset=(uint32_t)(_pointCount*12);
    volume->wide=_pointCount>32768;
    volume->triangles=(uint32_t)(2*(_sideCount+_capCount));
    NSUInteger bytes=volume->offset+volume->triangles*(volume->wide ? 12u : 6u);
    volume->buffer=allocate(bytes);
    Check(volume->buffer.length>=bytes,@"Short sun volume allocation");
    uint8_t *dst=volume->buffer.contents;
    Check(dst!=NULL,@"Cannot allocate sun interaction");
    memcpy(dst,_points.bytes,volume->offset);
    [self writeIndices:dst+volume->offset wide:volume->wide];
    return volume;
}
@end
