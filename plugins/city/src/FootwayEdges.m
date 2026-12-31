#import "CityGround.h"
#import "../native/CityNative.h"
#include "../../../sources/shared/WordIndex.h"

typedef struct { simd_float2 a,b; } FootwayEdge;
_Static_assert(sizeof(FootwayEdge)==16,"Directed edge keys are four float words");

BOOL LCFootwaySlot(uint8_t slot) { return slot == LCMeshSidewalk || slot == LCMeshPavers; }
static NSData *EdgeKey(FootwayEdge edge) {
    return [NSData dataWithBytes:&edge length:sizeof(edge)];
}
typedef struct { float xyz[6]; } CurbKey;
static CurbKey CurbPoints(simd_float3 a,simd_float3 b) {
    return (CurbKey){{a.x,a.y,a.z,b.x,b.y,b.z}};
}
static simd_float3 SnapCurb(simd_float3 p) {
    return (simd_float3){roundf(p.x*256.f)/256.f, roundf(p.y*256.f)/256.f, roundf(p.z*256.f)/256.f};
}
static int CurbBinIndex(float value, float origin) {
    int i = (int)floorf((value-origin)/5.f)+2;
    return MIN(23, MAX(0, i));
}
static BOOL CurbSplit(simd_float3 p, simd_float3 a, simd_float3 b, float *t) {
    simd_float2 d = LCXZ(b)-LCXZ(a), v = LCXZ(p)-LCXZ(a);
    float length = simd_length_squared(d);
    if (length < 1e-8f) return NO;
    float along = simd_dot(v,d)/length;
    if (along <= 1.f/256.f || along >= 1.f-1.f/256.f) return NO;
    return simd_length_squared(v-d*along) <= 0.02f*0.02f ? (*t = along, YES) : NO;
}
@implementation LCCurbEdges {
    WordIndex _positions;
    NSUInteger _live;
}
- (instancetype)init {
    if ((self=[super init])) _positions.keyWords=6;
    return self;
}
- (void)dealloc {
    WordIndexRelease(&_positions);
}
- (void)addFrom:(simd_float3)a to:(simd_float3)b origin:(simd_float2)origin {
    if (simd_equal(a,b)) return;
    if (a.x==b.x && (a.x==origin.x || a.x==origin.x+100)) return;
    if (a.z==b.z && (a.z==origin.y || a.z==origin.y+100)) return;
    // Keep one entry per undirected segment. A duplicate in the same
    // direction leaves it present. Its reverse cancels it, including
    // when several shorter segments meet a split grid edge.
    CurbKey key=CurbPoints(a,b);
    uint32_t direction=1;
    if (memcmp(key.xyz,key.xyz+3,3*sizeof(float))>0) {
        key=CurbPoints(b,a);
        direction=2;
    }
    bool found;
    uint32_t *value=WordIndexSlot(&_positions,&key,&found);
    if (!value) [NSException raise:NSMallocException format:@"Cannot index curb"];
    if (!found || !*value) { *value=direction; _live++; }
    else if (*value!=direction) { *value=0; _live--; }
}
- (NSData *)edges {
    NSMutableData *edges=[NSMutableData dataWithLength:_live*sizeof(LCCurbEdge)];
    LCCurbEdge *out=edges.mutableBytes;
    for (size_t i=0;i<_positions.capacity;i++) {
        const uint32_t *p=_positions.slots+i*(_positions.keyWords+2);
        if (!p[0] || !p[1]) continue;
        CurbKey k;
        memcpy(&k,p+2,sizeof(k));
        simd_float3 a={k.xyz[0],k.xyz[1],k.xyz[2]},b={k.xyz[3],k.xyz[4],k.xyz[5]};
        *out++=p[1]==1 ? (LCCurbEdge){a,b} : (LCCurbEdge){b,a};
    }
    return edges;
}
+ (NSData *)boundaryFromRaisedFaces:(NSData *)faces origin:(simd_float2)origin {
    __attribute__((objc_precise_lifetime)) NSData *owner=faces;
    return [self boundaryFromRaisedView:LCGroundNativeView(owner) origin:origin];
}
+ (NSData *)boundaryFromRaisedView:(LCGroundFaceView)view origin:(simd_float2)origin {
    NSUInteger count=view.count;
    // Store each raised corner just once. The next corner of the same
    // triangle supplies the segment end. Bin offsets preserve sample order.
    size_t raised=0;
    for (NSUInteger i=0;i<count;i++) raised+=LCTerrainRaised(LCGroundViewSlot(view,i))!=0;
    if (!raised) return [NSData data];
    if (raised>UINT32_MAX/3) [NSException raise:NSRangeException format:@"Too many curb corners"];
    uint32_t n=(uint32_t)raised*3;
    __attribute__((objc_precise_lifetime)) NSMutableData *storage=[NSMutableData dataWithLength:n*(sizeof(simd_float3)+sizeof(uint32_t))];
    simd_float3 *points=storage.mutableBytes;
    uint32_t *order=(uint32_t *)(points+n);
    enum { Bins=24*24 };
    uint32_t ends[Bins+1]={0},cursor=0;
    for (NSUInteger i=0;i<count;i++) {
        if (!LCTerrainRaised(LCGroundViewSlot(view,i))) continue;
        LCCityTriangle face=LCGroundViewTriangle(view,i);
        points[cursor++]=SnapCurb(face.a);
        points[cursor++]=SnapCurb(face.b);
        points[cursor++]=SnapCurb(face.c);
    }
    for (uint32_t i=0;i<n;i++)
        ends[24*CurbBinIndex(points[i].z,origin.y)+CurbBinIndex(points[i].x,origin.x)]++;
    for (int i=1;i<=Bins;i++) ends[i]+=ends[i-1];
    for (uint32_t i=n;i-->0;) {
        int bin=24*CurbBinIndex(points[i].z,origin.y)+CurbBinIndex(points[i].x,origin.x);
        order[--ends[bin]]=i;
    }
    LCCurbEdges *curbs=[LCCurbEdges new];
    for (uint32_t i=0;i<n;i++) {
        simd_float3 a=points[i],b=points[i%3==2 ? i-2 : i+1];
        simd_float3 cuts[64] = {a, b};
        float position[64] = {0, 1};
        int ncuts = 2;
        int x0 = CurbBinIndex(fminf(a.x,b.x), origin.x), x1 = CurbBinIndex(fmaxf(a.x,b.x), origin.x);
        int z0 = CurbBinIndex(fminf(a.z,b.z), origin.y), z1 = CurbBinIndex(fmaxf(a.z,b.z), origin.y);
        for (int z = z0; z <= z1; ++z) for (int x = x0; x <= x1; ++x) {
            int bin=24*z+x;
            for (uint32_t k=ends[bin];k<ends[bin+1] && ncuts<64;k++) {
                simd_float3 sample=points[order[k]];
                float t = 0;
                if (!CurbSplit(sample,a,b,&t)) continue;
                BOOL seen = NO;
                for (int n = 0; n < ncuts; ++n) seen |= fabsf(position[n]-t) < 1.f/256.f;
                if (seen) continue;
                cuts[ncuts] = sample;
                position[ncuts++] = t;
            }
        }
        for (int n = 1; n < ncuts; ++n) {
            float t = position[n];
            simd_float3 p = cuts[n];
            int m = n-1;
            while (m >= 0 && position[m] > t) {
                position[m+1] = position[m];
                cuts[m+1] = cuts[m];
                --m;
            }
            position[m+1] = t;
            cuts[m+1] = p;
        }
        for (int n = 1; n < ncuts; ++n) [curbs addFrom:cuts[n-1] to:cuts[n] origin:origin];
    }
    return curbs.edges;
}
@end

static void FootwaySides(LCCityTriangle triangle, FootwayEdge edges[3]) {
    simd_float2 a = LCXZ(triangle.a), b = LCXZ(triangle.b), c = LCXZ(triangle.c);
    edges[0] = (FootwayEdge){a,b};
    edges[1] = (FootwayEdge){b,c};
    edges[2] = (FootwayEdge){c,a};
}
static float EdgeDistance(FootwayEdge edge, simd_float2 p) {
    simd_float2 d = edge.b-edge.a, v = p-edge.a;
    return simd_length_squared(v-d*simd_clamp(simd_dot(v,d)/simd_length_squared(d),0,1));
}
// Every patch has its own directed edge table. Keep the original float
// bits for equality. Lookup misses must never insert a new edge.
static uint32_t *FootwaySlot(WordIndex *index,const void *key) {
    bool found;
    uint32_t *p=WordIndexSlot(index,key,&found);
    if (!p) [NSException raise:NSMallocException format:@"Cannot grow footway index"];
    if (!found) *p=0;
    return p;
}
static uint32_t FootwayValue(const WordIndex *index,const void *key) {
    const uint32_t *p=WordIndexFind(index,key);
    return p ? *p : 0;
}

// A bin head and a link are one-based. Zero is the empty list. Build the
// chains backwards so equidistant curbs retain survey order.
typedef struct { FootwayEdge edge; uint32_t next,verge; } FootwayLink;
typedef struct { WordIndex heads; FootwayLink *links; uint32_t count,capacity; } FootwayGrid;

static simd_int2 FootwayBin(simd_float2 p) {
    return simd_make_int2((int)floorf(p.x/10),(int)floorf(p.y/10));
}
static uint32_t FirstEdge(const FootwayGrid *grid,simd_float2 p) {
    simd_int2 key=FootwayBin(p);
    return FootwayValue(&grid->heads,&key);
}
static void IndexFootway(FootwayGrid *grid,FootwayEdge edge,BOOL verge) {
    simd_int2 lo=FootwayBin(simd_min(edge.a,edge.b)-5),hi=FootwayBin(simd_max(edge.a,edge.b)+5);
    for (int z=lo.y;z<=hi.y;z++) for (int x=lo.x;x<=hi.x;x++) {
        if (grid->count==grid->capacity) {
            uint32_t cap=grid->capacity ? grid->capacity*2 : 32;
            FootwayLink *links=cap>grid->capacity ? realloc(grid->links,(size_t)cap*sizeof(*links)) : NULL;
            if (!links) [NSException raise:NSMallocException format:@"Cannot grow footway bins"];
            grid->links=links;
            grid->capacity=cap;
        }
        simd_int2 key={x,z};
        uint32_t *head=FootwaySlot(&grid->heads,&key);
        grid->links[grid->count]=(FootwayLink){edge,*head,verge};
        *head=++grid->count;
    }
}
enum { PathEdge=1, GroundEdge=2 };
@implementation LCFootwayEdges {
    WordIndex _sides,_ends;
    FootwayGrid _nearby,_curbs;
}
- (void)dealloc {
    WordIndexRelease(&_sides);
    WordIndexRelease(&_ends);
    WordIndexRelease(&_nearby.heads);
    WordIndexRelease(&_curbs.heads);
    free(_nearby.links);
    free(_curbs.links);
}
- (instancetype)initWithFaces:(NSData *)data trails:(NSIndexSet *)trails useCurbs:(BOOL)useCurbs {
    __attribute__((objc_precise_lifetime)) NSData *owner=data;
    return [self initWithFaceView:LCGroundNativeView(owner) trails:trails useCurbs:useCurbs];
}
- (instancetype)initWithFaceView:(LCGroundFaceView)view trails:(NSIndexSet *)trails useCurbs:(BOOL)useCurbs {
    if (!(self = [super init])) return nil;
    _sides.keyWords=4;
    _ends.keyWords=_nearby.heads.keyWords=_curbs.heads.keyWords=2;
    NSUInteger count=view.count;
    for (NSUInteger i = 0; i < count; ++i) {
        if (!(trails ? [trails containsIndex:i] : LCFootwaySlot(LCGroundViewSlot(view,i)))) continue;
        FootwayEdge edges[3];
        FootwaySides(LCGroundViewTriangle(view,i),edges);
        for (int j=0;j<3;j++) *FootwaySlot(&_sides,edges+j)|=PathEdge;
    }
    if (!_sides.count) return self;
    for (NSUInteger i=count;i-->0;) {
        uint8_t slot = LCGroundViewSlot(view,i);
        BOOL paved = trails && slot==LCMeshGroundConcrete;
        BOOL street = useCurbs && (slot==1 || slot==9 || slot==LCMeshBikeLane);
        if (!paved && !street && slot!=0 && slot!=LCMeshVerge) continue;
        FootwayEdge sides[3];
        FootwaySides(LCGroundViewTriangle(view,i),sides);
        for (int j=2;j>=0;j--) {
            FootwayEdge edge={sides[j].b,sides[j].a};
            if (!(FootwayValue(&_sides,&edge)&PathEdge) || simd_equal(edge.a,edge.b)) continue;
            if (street) {
                IndexFootway(&_curbs,edge,NO);
                continue;
            }
            simd_float2 delta = edge.b-edge.a;
            float dominant = fabsf(delta.x)>fabsf(delta.y) ? delta.x : delta.y;
            BOOL verge = trails ? dominant<=0 : slot!=0;
            *FootwaySlot(&_sides,&edge)|=GroundEdge;
            uint32_t mask=verge ? 2 : 1;
            *FootwaySlot(&_ends,&edge.a)|=mask;
            *FootwaySlot(&_ends,&edge.b)|=mask;
            IndexFootway(&_nearby,edge,verge);
        }
    }
    return self;
}
+ (NSIndexSet *)trailsInFaces:(NSData *)data inRoad:(BOOL (^)(simd_float2))inRoad {
    __attribute__((objc_precise_lifetime)) NSData *owner=data;
    return [self trailsInFaceView:LCGroundNativeView(owner) inRoad:inRoad];
}
+ (NSIndexSet *)trailsInFaceView:(LCGroundFaceView)view inRoad:(BOOL (^)(simd_float2))inRoad {

    NSUInteger count=view.count;
    NSMutableIndexSet *result = [NSMutableIndexSet indexSet];
    NSMutableDictionary<NSData *, NSNumber *> *candidates = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < count; ++i) {
        if (LCGroundViewSlot(view,i)==LCMeshNaturalWalk) [result addIndex:i];
        if (LCGroundViewSlot(view,i)!=LCMeshCycleway) continue;
        LCCityTriangle t = LCGroundViewTriangle(view,i);
        if (inRoad(LCXZ(t.a+t.b+t.c)/3)) continue;
        FootwayEdge sides[3];
        FootwaySides(t,sides);
        for (int j = 0; j < 3; ++j) candidates[EdgeKey(sides[j])] = @(i);
    }
    if (!candidates.count) return result;
    NSMutableArray<NSNumber *> *pending = [NSMutableArray array];
    void (^visit)(LCCityTriangle) = ^(LCCityTriangle t) {
        FootwayEdge sides[3];
        FootwaySides(t,sides);
        for (int j = 0; j < 3; ++j) {
            NSNumber *candidate = candidates[EdgeKey((FootwayEdge){sides[j].b,sides[j].a})];
            if (candidate && ![result containsIndex:candidate.unsignedIntegerValue]) {
                [result addIndex:candidate.unsignedIntegerValue];
                [pending addObject:candidate];
            }
        }
    };
    for (NSUInteger i = 0; i < count; ++i) if (!LCGroundViewSlot(view,i)) visit(LCGroundViewTriangle(view,i));
    while (pending.count) {
        NSUInteger i = pending.lastObject.unsignedIntegerValue;
        [pending removeLastObject];
        visit(LCGroundViewTriangle(view,i));
    }
    return result;
}
- (BOOL)bordersGroundFrom:(simd_float2)a to:(simd_float2)b {
    return (FootwayValue(&_sides,&(FootwayEdge){a,b})&GroundEdge)!=0;
}
- (BOOL)bordersPathFrom:(simd_float2)a to:(simd_float2)b {
    return (FootwayValue(&_sides,&(FootwayEdge){b,a})&PathEdge)!=0;
}
- (simd_float2)depths:(simd_float2)p onVerge:(BOOL)onVerge {
    simd_float2 squared = {25,25};
    for (uint32_t i=FirstEdge(&_nearby,p);i;) {
        const FootwayLink *link=_nearby.links+i-1;
        int bank=link->verge;
        squared[bank]=fminf(squared[bank],EdgeDistance(link->edge,p));
        i=link->next;
    }
    return (simd_float2){sqrtf(squared.x),(onVerge ? -1 : 1)*sqrtf(squared.y)};
}
- (BOOL)curbAt:(simd_float2)p origin:(simd_float2 *)origin heading:(simd_float2 *)heading {
    float best=25;
    for (uint32_t i=FirstEdge(&_curbs,p);i;) {
        const FootwayLink *link=_curbs.links+i-1;
        i=link->next;
        float d=EdgeDistance(link->edge,p);
        if (d>=best) continue;
        best=d;
        *origin=link->edge.a;
        *heading=simd_normalize(link->edge.b-link->edge.a);
    }
    return best<25;
}
- (BOOL)chordFrom:(simd_float2)a to:(simd_float2)b {
    uint32_t aa=FootwayValue(&_ends,&a),bb=FootwayValue(&_ends,&b);
    return (aa&bb) && ![self bordersGroundFrom:a to:b] && ![self bordersGroundFrom:b to:a];
}
- (void)draw:(LCCityTriangle)triangle emit:(void (^)(simd_float3,simd_float3,simd_float3))emit {
    simd_float3 a = triangle.a, b = triangle.b, c = triangle.c;
    BOOL ab = [self chordFrom:LCXZ(a) to:LCXZ(b)], bc = [self chordFrom:LCXZ(b) to:LCXZ(c)];
    if (ab || bc || [self chordFrom:LCXZ(c) to:LCXZ(a)]) {
        simd_float3 p = ab ? a : bc ? b : c, q = ab ? b : bc ? c : a, r = ab ? c : bc ? a : b;
        simd_float3 mid = (p+q)*0.5f;
        simd_float3 corners[] = {q,r,p};
        for (int i = 0; i < 2; ++i) {
            simd_float3 x = corners[i], y = corners[i+1];
            if ([self chordFrom:LCXZ(x) to:LCXZ(y)]) {
                simd_float3 m = (x+y)*0.5f;
                emit(x,m,mid);
                emit(m,y,mid);
            } else emit(x,y,mid);
        }
    } else if ([self bordersGroundFrom:LCXZ(a) to:LCXZ(b)] &&
               [self bordersGroundFrom:LCXZ(b) to:LCXZ(c)] && [self bordersGroundFrom:LCXZ(c) to:LCXZ(a)]) {
        simd_float3 center = (a+b+c)/3;
        emit(a,b,center);
        emit(b,c,center);
        emit(c,a,center);
    } else emit(a,b,c);
}
@end

simd_float2 LCTrailUV(LCTrailVertex vertex, simd_float2 heading) {
    return (simd_float2){vertex.u,simd_dot(LCXZ(vertex.point),heading)/3.6f};
}
typedef void (^TrailEmit)(LCTrailVertex,LCTrailVertex,LCTrailVertex,simd_float2,BOOL);
@implementation LCTrailStrip {
    LCFootwayEdges *_banks;
    NSMutableDictionary<NSValue *, NSNumber *> *_offsets;
}
- (instancetype)initWithBanks:(LCFootwayEdges *)banks {
    if ((self = [super init])) {
        _banks = banks;
        _offsets = [NSMutableDictionary dictionary];
    }
    return self;
}
- (LCTrailVertex)vertex:(simd_float3)point {
    simd_float2 p = LCXZ(point);
    NSValue *key = HBox(p);
    NSNumber *u = _offsets[key];
    if (!u) {
        simd_float2 depths = [_banks depths:p onVerge:NO];
        float span = fminf(0.9f,depths.x+depths.y);
        _offsets[key] = u = @(span>0 ? 0.5f+(depths.x-depths.y)/(2*span) : 0.5f);
    }
    return (LCTrailVertex){point,u.floatValue};
}
- (void)draw:(LCCityTriangle)triangle emit:(TrailEmit)emit {
    [self draw:triangle depth:0 emit:emit];
}
- (void)draw:(LCCityTriangle)triangle depth:(int)depth emit:(TrailEmit)emit {
    LCTrailVertex ring[6] = {[self vertex:triangle.a],[self vertex:triangle.b],[self vertex:triangle.c]};
    if (depth < 6) {
        float longest = 0.16f;
        int split = -1;
        for (int i = 0; i < 3; ++i) {
            LCTrailVertex p = ring[i], q = ring[(i+1)%3];
            float size = simd_distance_squared(p.point,q.point);
            if (size<=longest) continue;
            LCTrailVertex mid = [self vertex:(p.point+q.point)*0.5f];
            if (fabsf(mid.u-(p.u+q.u)*0.5f)*0.9f > 0.05f) { longest = size; split = i; }
        }
        if (split>=0) {
            simd_float3 p = ring[split].point, q = ring[(split+1)%3].point, r = ring[(split+2)%3].point;
            simd_float3 mid = (p+q)*0.5f;
            [self draw:(LCCityTriangle){p,mid,r} depth:depth+1 emit:emit];
            [self draw:(LCCityTriangle){mid,q,r} depth:depth+1 emit:emit];
            return;
        }
    }
    simd_float2 tangent = LCXZ(triangle.b-triangle.a)*(ring[2].u-ring[0].u)-
                          LCXZ(triangle.c-triangle.a)*(ring[1].u-ring[0].u);
    simd_float2 heading = LCRoadStripHeading(tangent);
    int count = 3;
    for (int edge = 0; edge <= 1; ++edge) {
        if (!count) return;
        LCTrailVertex inside[6], outside[6], last = ring[count-1];
        int inner = 0, outer = 0;
        BOOL strict = NO;
        for (int i = 0; i < count; ++i) {
            LCTrailVertex point = ring[i];
            LCTrailVertex lo = last.u<point.u ? last : point, hi = last.u<point.u ? point : last;
            if (lo.u<edge && hi.u>edge) {
                LCTrailVertex cut = {lo.point+(hi.point-lo.point)*((edge-lo.u)/(hi.u-lo.u)),edge};
                inside[inner++] = cut;
                outside[outer++] = cut;
            }
            if (edge ? point.u<=edge : point.u>=edge) inside[inner++] = point;
            if (edge ? point.u>=edge : point.u<=edge) {
                outside[outer++] = point;
                strict |= point.u!=edge;
            }
            last = point;
        }
        if (strict) for (int i = 2; i < outer; ++i) emit(outside[0],outside[i-1],outside[i],heading,NO);
        memcpy(ring,inside,inner*sizeof(*inside));
        count = inner;
    }
    for (int i = 2; i < count; ++i) emit(ring[0],ring[i-1],ring[i],heading,YES);
}
@end
