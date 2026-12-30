#import "Route.h"

// MARK: - Position-only topology
// Each directed edge belongs to one face. Join opposite half-edges once,
// independently of shading seams, light direction and camera motion.
typedef struct { uint16_t a,b,first,second; } RCEdge;
static void Check(BOOL ok,NSString *reason) {
    if (!ok) [NSException raise:@"CityShadows" format:@"%@",reason];
}

static int Order(const void *p,const void *q) {
    const RCEdge *a=p,*b=q;
    int x=(int)MIN(a->a,a->b)-MIN(b->a,b->b);
    return x ? x : (int)MAX(a->a,a->b)-MAX(b->a,b->b);
}

static NSUInteger Adjacency(const RCFace *faces,NSUInteger count,RCEdge *edges,BOOL closed) {
    Check(count && count<UINT16_MAX,@"Shadow face limit");
    for (unsigned i=0;i<count;i++) {
        RCFace t=faces[i];
        edges[3*i]=(RCEdge){t.a,t.b,i,UINT16_MAX};
        edges[3*i+1]=(RCEdge){t.b,t.c,i,UINT16_MAX};
        edges[3*i+2]=(RCEdge){t.c,t.a,i,UINT16_MAX};
    }
    qsort(edges,count*3,sizeof(*edges),Order);
    NSUInteger used=0;
    for (NSUInteger i=0;i<count*3;) {
        NSUInteger end=i+1;
        while (end<count*3 && !Order(edges+i,edges+end)) end++;
        if (closed) Check(end-i==2,@"Open or non-manifold caster");
        // An open sheet gets its own side at an unpaired edge. Pair only
        // opposite windings, allowing independent pieces to touch.
        while (i<end) {
            RCEdge edge=edges[i++];
            for (NSUInteger j=i;j<end;j++) if (edges[j].a==edge.b) {
                edge.second=edges[j].first;
                edges[j]=edges[i++];
                break;
            }
            if (closed) Check(edge.second!=UINT16_MAX,@"Inconsistent winding");
            edges[used++]=edge;
        }
    }
    return used;
}

@implementation RCShadowMesh {
@public
    simd_float3 *positions;
    RCFace *triangles;
    RCEdge *edges;
    NSUInteger vertices,faces,edgeCount;
}
- (void)dealloc { free(positions); free(triangles); free(edges); }

// For F closed faces and K lit caps, at most 3 * min(K,F-K) silhouette
// sides can be present. The whole batch therefore has at most 2F faces.
- (NSUInteger)volumeCapacity { return 12*vertices+2*faces*sizeof(RCFace); }
- (void)updatePositions:(const simd_float3 *)points count:(NSUInteger)n {
    Check(n==vertices,@"Changed topology during animation");
    memcpy(positions,points,n*sizeof(*positions));
}

+ (instancetype)points:(const simd_float3 *)points count:(NSUInteger)n
                 faces:(const RCFace *)source count:(NSUInteger)m closed:(BOOL)closed {
    Check(n && n<=UINT16_MAX && m && m<UINT16_MAX,@"Invalid shadow mesh size");
    RCShadowMesh *mesh=[self new];
    mesh->vertices=n;
    mesh->positions=malloc(n*sizeof(*points));
    mesh->triangles=malloc(m*sizeof(*source));
    mesh->edges=malloc(m*3*sizeof(RCEdge));
    Check(mesh->positions && mesh->triangles && mesh->edges,@"Cannot allocate topology");
    memcpy(mesh->positions,points,n*sizeof(*points));
    for (NSUInteger i=0;i<m;i++) {
        RCFace t=source[i];
        Check(t.a<n && t.b<n && t.c<n,@"Bad shadow index");
        if (t.a==t.b || t.b==t.c || t.c==t.a) {
            Check(!closed,@"Degenerate closed caster");
            continue;
        }
        mesh->triangles[mesh->faces++]=t;
    }
    mesh->edgeCount=Adjacency(mesh->triangles,mesh->faces,mesh->edges,closed);
    return mesh;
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
        boundary=Adjacency(shell,count,rim,NO);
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
    RCShadowMesh *mesh=[self points:points count:n*2 faces:shell count:count closed:YES];
    free(points);free(shell);free(rim);
    return mesh;
}

typedef struct { uint16_t xyz[3],source; } RCPosition;
static int PositionOrder(const void *p,const void *q) { return memcmp(p,q,6); }

+ (instancetype)packed:(const RCPMeshHeader *)h bytes:(NSUInteger)bytes {
    // Weld shading seams in the selected render mesh without changing its surface.
    const RCPPart *parts=(const RCPPart *)(h+1);
    const uint8_t *rows=(const uint8_t *)(parts+h->partCount);
    NSUInteger n=h->vertices,base=(rows-(const uint8_t *)h+n*h->stride+3)&~(NSUInteger)3;
    Check(n && n<=UINT16_MAX && h->stride>=6 && base+h->indexBytes==bytes,@"Invalid shadow LOD");
    RCPosition *keys=malloc(n*sizeof(*keys));
    uint16_t *remap=malloc(n*sizeof(*remap));
    simd_float3 *points=malloc(n*sizeof(*points));
    RCFace *faces=malloc(h->indexBytes);
    Check(keys && remap && points && faces,@"Cannot weld shadow positions");
    for (unsigned i=0;i<n;i++) {
        memcpy(keys[i].xyz,rows+i*h->stride,6);
        keys[i].source=i;
    }
    qsort(keys,n,sizeof(*keys),PositionOrder);
    unsigned used=0,count=0;
    for (unsigned i=0;i<n;i++) {
        if (!i || PositionOrder(keys+i-1,keys+i)) {
            const uint16_t *p=keys[i].xyz;
            points[used++]=RCPVector(h->low)+(simd_float3){p[0],p[1],p[2]}*(RCPVector(h->extent)/65535.f);
        }
        remap[keys[i].source]=used-1;
    }
    for (unsigned i=0;i<h->partCount;i++) {
        RCPPart part=parts[i];
        if (part.noShadow) continue;
        Check((part.width==2 || part.width==4) && !(part.count%3) &&
              part.offset+(uint64_t)part.count*part.width<=h->indexBytes &&
              (count+part.count/3)*sizeof(RCFace)<=h->indexBytes,@"Invalid prop range");
        const uint8_t *src=(const uint8_t *)h+base+part.offset;
        for (unsigned j=0;j<part.count;j+=3) {
            uint16_t triangle[3];
            for (unsigned k=0;k<3;k++) {
                uint32_t index=0;
                memcpy(&index,src+(j+k)*part.width,part.width);
                Check(index<n,@"Invalid prop vertex");
                triangle[k]=remap[index];
            }
            faces[count++]=(RCFace){triangle[0],triangle[1],triangle[2]};
        }
    }
    RCShadowMesh *mesh=[self points:points count:used faces:faces count:count closed:NO];
    free(keys);free(remap);free(points);free(faces);
    return mesh;
}
@end

// MARK: - Light-facing surfaces and silhouette edges
@implementation RCSunVolume {
@public
    id<MTLBuffer> buffer;
    uint32_t offset,sides,triangles;
}
- (NSUInteger)bytes {return buffer.length;}
- (NSUInteger)triangles {return triangles;}
- (NSUInteger)sideTriangles {return sides;}
- (void)draw:(id<MTLRenderCommandEncoder>)encoder instances:(NSUInteger)instances {
    // Z-fail needs the entire closed volume, even with the eye inside.
    [encoder setVertexBuffer:buffer offset:0 atIndex:0];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3*triangles
        indexType:MTLIndexTypeUInt16 indexBuffer:buffer indexBufferOffset:offset instanceCount:instances];
}
@end

@implementation RCShadowBatch {
    simd_float3 _sun;
    NSMutableData *_points,*_sides,*_caps,*_scratch;
    NSUInteger _pointCount,_sideCount,_capCount;
}
- (instancetype)initWithSun:(simd_float3)sun {
    if ((self=[super init])) {
        _sun=sun;
        _points=[NSMutableData data]; _sides=[NSMutableData data]; _caps=[NSMutableData data];
    }
    return self;
}
- (void)reset {
    _pointCount=_sideCount=_capCount=0;
}

// Reserve once per mesh. Keep the high-water capacity through the walk,
// independently of this frame's changing silhouette and cap counts.
static void *Reserve(NSMutableData *data,NSUInteger bytes) {
    if (data.length<bytes) data.length=bytes;
    return data.mutableBytes;
}

- (void)add:(RCShadowMesh *)mesh transform:(simd_float4x4)transform {
    // Classify once in local space. The transform is rigid or uniformly scaled.
    simd_float3 light=simd_mul(simd_transpose(transform),simd_make_float4(_sun,0)).xyz;
    NSUInteger bytes=mesh->vertices*sizeof(uint16_t)+mesh->faces;
    if (!_scratch) _scratch=[NSMutableData dataWithLength:bytes];
    if (_scratch.length<bytes) _scratch.length=bytes;
    uint16_t *map=_scratch.mutableBytes;
    memset(map,0,mesh->vertices*sizeof(*map));
    uint8_t *front=(uint8_t *)(map+mesh->vertices);
    float (*points)[3]=Reserve(_points,(_pointCount+mesh->vertices)*12);
    RCFace *caps=Reserve(_caps,(_capCount+mesh->faces)*sizeof(RCFace));
    RCFace *sides=Reserve(_sides,(_sideCount+mesh->edgeCount)*sizeof(RCFace));
    NSUInteger pointCount=_pointCount,capCount=_capCount,sideCount=_sideCount;
    const simd_float3 *p=mesh->positions;
    for (unsigned i=0;i<mesh->faces;i++) {
        RCFace f=mesh->triangles[i];
        front[i]=simd_dot(simd_cross(p[f.b]-p[f.a],p[f.c]-p[f.a]),light)>0;
        if (!front[i]) continue;
        uint16_t src[]={f.a,f.b,f.c},cap[3];
        for (int j=0;j<3;j++) {
            uint16_t v=src[j];
            if (!map[v]) {
                // Bias parallel to the ray, without moving the projected edge.
                simd_float3 point=simd_mul(transform,simd_make_float4(p[v],1)).xyz-.01f*_sun;
                Check(pointCount<UINT16_MAX,@"Shadow batch too large");
                memcpy(points[pointCount],&point,sizeof(*points));
                map[v]=(uint16_t)++pointCount;
            }
            cap[j]=map[v];
        }
        caps[capCount++]=(RCFace){cap[0],cap[1],cap[2]};
    }
    for (unsigned i=0;i<mesh->edgeCount;i++) {
        RCEdge e=mesh->edges[i];
        BOOL a=front[e.first],b=e.second!=UINT16_MAX && front[e.second];
        if (a==b) continue;
        // Parallel extrusion collapses the distant cap to index zero.
        RCFace side={map[a ? e.b : e.a],map[a ? e.a : e.b],0};
        sides[sideCount++]=side;
    }
    _pointCount=pointCount;
    _capCount=capCount;
    _sideCount=sideCount;
}
- (BOOL)isClosed {
    // Several loops can meet at infinity. Each half-edge still needs an
    // opposite, including the seam between the near cap and the sides.
    if (!_capCount || !_sideCount) return NO;
    NSMutableData *indices=[NSMutableData dataWithBytes:_sides.bytes length:_sideCount*sizeof(RCFace)];
    [indices appendBytes:_caps.bytes length:_capCount*sizeof(RCFace)];
    NSUInteger count=indices.length/sizeof(RCFace);
    RCEdge *edges=malloc(count*3*sizeof(*edges));
    Check(edges!=NULL,@"Cannot validate shadow volume");
    NSUInteger pairs=Adjacency(indices.bytes,count,edges,NO);
    free(edges);
    return 2*pairs==3*count;
}
- (RCSunVolume *)upload:(RCShadowAllocate)allocate {
    if (!_capCount) return nil;
    RCSunVolume *volume=[RCSunVolume new];
    volume->offset=(uint32_t)(_pointCount*12);
    volume->sides=(uint32_t)_sideCount;
    volume->triangles=(uint32_t)(_sideCount+_capCount);
    NSUInteger bytes=volume->offset+volume->triangles*sizeof(RCFace);
    volume->buffer=allocate(bytes);
    Check(volume->buffer.length>=bytes,@"Short sun volume allocation");
    uint8_t *dst=volume->buffer.contents;
    Check(dst!=NULL,@"Cannot allocate sun interaction");
    memcpy(dst,_points.bytes,volume->offset);
    memcpy(dst+volume->offset,_sides.bytes,_sideCount*sizeof(RCFace));
    memcpy(dst+volume->offset+_sideCount*sizeof(RCFace),_caps.bytes,_capCount*sizeof(RCFace));
    return volume;
}
@end
