#import "City.h"

typedef struct { simd_float2 a,b; } FootwayEdge;
typedef struct { FootwayEdge edge; BOOL verge; } FootwayBank;

BOOL LCFootwaySlot(uint8_t slot) { return slot == LCMeshSidewalk || slot == LCMeshPavers; }
static NSData *EdgeKey(FootwayEdge edge) {
    return [NSData dataWithBytes:&edge length:sizeof(edge)];
}
static NSData *CurbKey(simd_float3 a, simd_float3 b) {
    float points[] = {a.x,a.y,a.z,b.x,b.y,b.z};
    return [NSData dataWithBytes:points length:sizeof(points)];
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
    NSMutableDictionary<NSData *, NSData *> *_positions;
}
- (instancetype)init {
    if ((self = [super init])) _positions = [NSMutableDictionary dictionary];
    return self;
}
- (void)addFrom:(simd_float3)a to:(simd_float3)b origin:(simd_float2)origin {
    if (simd_equal(a,b)) return;
    if (a.x==b.x && (a.x==origin.x || a.x==origin.x+100)) return;
    if (a.z==b.z && (a.z==origin.y || a.z==origin.y+100)) return;
    NSData *reverse = CurbKey(b,a);
    if (_positions[reverse]) [_positions removeObjectForKey:reverse];
    else {
        LCCurbEdge edge = {a,b};
        _positions[CurbKey(a,b)] = [NSData dataWithBytes:&edge length:sizeof(edge)];
    }
}
- (NSData *)edges {
    NSMutableData *edges = [NSMutableData dataWithCapacity:_positions.count*sizeof(LCCurbEdge)];
    for (NSData *edge in _positions.allValues) [edges appendData:edge];
    return edges;
}
+ (NSData *)boundaryFromRaisedFaces:(NSData *)faces origin:(simd_float2)origin {
    __attribute__((objc_precise_lifetime)) NSData *owner=faces;
    return [self boundaryFromRaisedView:LCGroundNativeView(owner) origin:origin];
}
+ (NSData *)boundaryFromRaisedView:(LCGroundFaceView)view origin:(simd_float2)origin {
    NSUInteger count=view.count;
    NSMutableData *segments = [NSMutableData data], *vertices = [NSMutableData data];
    for (NSUInteger i = 0; i < count; ++i) {
        if (!LCTerrainRaised(LCGroundViewSlot(view,i))) continue;
        LCCityTriangle face=LCGroundViewTriangle(view,i);
        simd_float3 tri[3] = {SnapCurb(face.a), SnapCurb(face.b), SnapCurb(face.c)};
        for (int j = 0; j < 3; ++j) {
            LCCurbEdge edge = {tri[j], tri[(j+1)%3]};
            [segments appendBytes:&edge length:sizeof(edge)];
            [vertices appendBytes:&tri[j] length:sizeof(tri[j])];
        }
    }
    NSMutableData *bins[24][24] = {};
    const simd_float3 *points = vertices.bytes;
    NSUInteger pointCount = vertices.length/sizeof(*points);
    for (NSUInteger i = 0; i < pointCount; ++i) {
        int x = CurbBinIndex(points[i].x, origin.x), z = CurbBinIndex(points[i].z, origin.y);
        NSMutableData *bin = bins[z][x];
        if (!bin) bins[z][x] = bin = [NSMutableData data];
        [bin appendBytes:&points[i] length:sizeof(points[i])];
    }
    LCCurbEdges *curbs = [LCCurbEdges new];
    const LCCurbEdge *edges = segments.bytes;
    NSUInteger edgeCount = segments.length/sizeof(*edges);
    for (NSUInteger i = 0; i < edgeCount; ++i) {
        simd_float3 a = edges[i].start, b = edges[i].end;
        simd_float3 cuts[64] = {a, b};
        float position[64] = {0, 1};
        int ncuts = 2;
        int x0 = CurbBinIndex(fminf(a.x,b.x), origin.x), x1 = CurbBinIndex(fmaxf(a.x,b.x), origin.x);
        int z0 = CurbBinIndex(fminf(a.z,b.z), origin.y), z1 = CurbBinIndex(fmaxf(a.z,b.z), origin.y);
        for (int z = z0; z <= z1; ++z) for (int x = x0; x <= x1; ++x) {
            NSData *bin = bins[z][x];
            const simd_float3 *samples = bin.bytes;
            for (NSUInteger k = 0; k < bin.length/sizeof(*samples) && ncuts < 64; ++k) {
                float t = 0;
                if (!CurbSplit(samples[k], a, b, &t)) continue;
                BOOL seen = NO;
                for (int n = 0; n < ncuts; ++n) seen |= fabsf(position[n]-t) < 1.f/256.f;
                if (seen) continue;
                cuts[ncuts] = samples[k];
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
static NSValue *FootwayBin(simd_float2 point) {
    return HBox((simd_float2){floorf(point.x/10),floorf(point.y/10)});
}
static void IndexFootway(NSMutableDictionary<NSValue *, NSMutableData *> *index, FootwayEdge edge,
                         const void *value, NSUInteger size) {
    simd_float2 low = simd_min(edge.a,edge.b)-5, high = simd_max(edge.a,edge.b)+5;
    for (int z = (int)floorf(low.y/10); z <= (int)floorf(high.y/10); ++z) {
        for (int x = (int)floorf(low.x/10); x <= (int)floorf(high.x/10); ++x) {
            NSValue *key = HBox((simd_float2){x,z});
            NSMutableData *data = index[key];
            if (!data) index[key] = data = [NSMutableData data];
            [data appendBytes:value length:size];
        }
    }
}
@implementation LCFootwayEdges {
    NSMutableSet<NSData *> *_ground, *_paving;
    NSMutableDictionary<NSValue *, NSNumber *> *_ends;
    NSMutableDictionary<NSValue *, NSMutableData *> *_nearby, *_curbs;
}
- (instancetype)initWithFaces:(NSData *)data trails:(NSIndexSet *)trails useCurbs:(BOOL)useCurbs {
    __attribute__((objc_precise_lifetime)) NSData *owner=data;
    return [self initWithFaceView:LCGroundNativeView(owner) trails:trails useCurbs:useCurbs];
}
- (instancetype)initWithFaceView:(LCGroundFaceView)view trails:(NSIndexSet *)trails useCurbs:(BOOL)useCurbs {
    if (!(self = [super init])) return nil;
    _ground = [NSMutableSet set];
    _paving = [NSMutableSet set];
    _ends = [NSMutableDictionary dictionary];
    _nearby = [NSMutableDictionary dictionary];
    _curbs = [NSMutableDictionary dictionary];

    NSUInteger count=view.count;
    for (NSUInteger i = 0; i < count; ++i) {
        if (!(trails ? [trails containsIndex:i] : LCFootwaySlot(LCGroundViewSlot(view,i)))) continue;
        FootwayEdge edges[3];
        FootwaySides(LCGroundViewTriangle(view,i),edges);
        for (int j = 0; j < 3; ++j) [_paving addObject:EdgeKey(edges[j])];
    }
    if (!_paving.count) return self;
    for (NSUInteger i = 0; i < count; ++i) {
        uint8_t slot = LCGroundViewSlot(view,i);
        BOOL paved = trails && slot==LCMeshGroundConcrete;
        BOOL street = useCurbs && (slot==1 || slot==9 || slot==LCMeshBikeLane);
        if (!paved && !street && slot!=0 && slot!=LCMeshVerge) continue;
        FootwayEdge sides[3];
        FootwaySides(LCGroundViewTriangle(view,i),sides);
        for (int j = 0; j < 3; ++j) {
            FootwayEdge edge = {sides[j].b,sides[j].a};
            NSData *key = EdgeKey(edge);
            if (![_paving containsObject:key] || simd_equal(edge.a,edge.b)) continue;
            if (street) {
                IndexFootway(_curbs,edge,&edge,sizeof(edge));
                continue;
            }
            simd_float2 delta = edge.b-edge.a;
            float dominant = fabsf(delta.x)>fabsf(delta.y) ? delta.x : delta.y;
            BOOL verge = trails ? dominant<=0 : slot!=0;
            [_ground addObject:key];
            NSValue *a = HBox(edge.a), *b = HBox(edge.b);
            NSUInteger mask = verge ? 2 : 1;
            _ends[a] = @(_ends[a].unsignedIntegerValue|mask);
            _ends[b] = @(_ends[b].unsignedIntegerValue|mask);
            FootwayBank bank = {edge,verge};
            IndexFootway(_nearby,edge,&bank,sizeof(bank));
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
    return [_ground containsObject:EdgeKey((FootwayEdge){a,b})];
}
- (BOOL)bordersPathFrom:(simd_float2)a to:(simd_float2)b {
    return [_paving containsObject:EdgeKey((FootwayEdge){b,a})];
}
- (simd_float2)depths:(simd_float2)p onVerge:(BOOL)onVerge {
    NSData *local = _nearby[FootwayBin(p)];
    const FootwayBank *banks = local.bytes;
    simd_float2 squared = {25,25};
    for (NSUInteger i = 0; i < local.length/sizeof(*banks); ++i) {
        int bank = banks[i].verge ? 1 : 0;
        squared[bank] = fminf(squared[bank],EdgeDistance(banks[i].edge,p));
    }
    return (simd_float2){sqrtf(squared.x),(onVerge ? -1 : 1)*sqrtf(squared.y)};
}
- (BOOL)curbAt:(simd_float2)p origin:(simd_float2 *)origin heading:(simd_float2 *)heading {
    NSData *local = _curbs[FootwayBin(p)];
    const FootwayEdge *edges = local.bytes;
    float best = 25;
    for (NSUInteger i = 0; i < local.length/sizeof(*edges); ++i) {
        float d = EdgeDistance(edges[i],p);
        if (d>=best) continue;
        best = d;
        *origin = edges[i].a;
        *heading = simd_normalize(edges[i].b-edges[i].a);
    }
    return best<25;
}
- (BOOL)chordFrom:(simd_float2)a to:(simd_float2)b {
    NSUInteger aa = _ends[HBox(a)].unsignedIntegerValue, bb = _ends[HBox(b)].unsignedIntegerValue;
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
