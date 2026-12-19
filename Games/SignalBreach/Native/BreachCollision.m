#import "BreachCollision.h"
#import <math.h>
#import <float.h>

// Contact with the depot is evaluated on the fixed gameplay plane, above trim
// on the floor and below the top of the shortest solid cover.
static const float ContactHeight=.18f;

static float BreachSweep(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind) {
    BSPQuake3Collision *collision=(__bridge BSPQuake3Collision *)context;
    uint32_t mask=kind==BreachTraceMotion ? BSPContentsSolid|BSPContentsPlayerClip : BSPContentsSolid;
    simd_float3 extents={radius,0,radius};
    BSPCollisionTrace trace=[collision traceFrom:(simd_float3){from.x,ContactHeight,from.z}
                                               to:(simd_float3){to.x,ContactHeight,to.z}
                                             mins:-extents maxs:extents contents:mask];
    return trace.hit ? trace.fraction : INFINITY;
}

#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
typedef struct { simd_float3 lo, hi; } BreachBox;
typedef struct { float left, far, right, near; } BreachDeckSpan;

static BOOL FloatsFromRow(id row, int count, float *values) {
    if (![row isKindOfClass:NSArray.class] || [row count]!=count) return NO;
    for (int i=0;i<count;++i) {
        id n=row[i];
        if (![n isKindOfClass:NSNumber.class]) return NO;
        values[i]=[n floatValue];
        if (!isfinite(values[i]) || fabsf(values[i])>128) return NO;
    }
    return YES;
}


// Same expanded-brush sweep as the BSP path, specialized for axis-aligned boxes.
static BSPCollisionTrace StudyBoxTrace(BreachBox bounds, simd_float3 from, simd_float3 to, simd_float3 pad) {
    BSPCollisionTrace hit={.fraction=1};
    simd_float3 lo=bounds.lo-pad, hi=bounds.hi+pad, delta=to-from;
    float enter=-INFINITY, leave=INFINITY;
    simd_float3 normal={0,0,0};
    for (int axis=0;axis<3;++axis) {
        if (fabsf(delta[axis])<FLT_EPSILON) {
            if (from[axis]<lo[axis] || from[axis]>hi[axis]) return hit;
            continue;
        }
        float a=(lo[axis]-from[axis])/delta[axis], b=(hi[axis]-from[axis])/delta[axis];
        if (fminf(a,b)>enter) {
            enter=fminf(a,b);
            normal=(simd_float3){0,0,0};
            normal[axis]=-copysignf(1,delta[axis]);
        }
        leave=fminf(leave,fmaxf(a,b));
        if (leave<enter) return hit;
    }
    if (enter>1 || leave<0) return hit;
    // A tangent outward sweep from a surface is not an impact.
    BOOL inside=(simd_all(from>=lo) && simd_all(from<=hi));
    if (inside && leave<=0 && simd_length_squared(delta)>0) return hit;
    hit.hit=YES;
    hit.startSolid=inside;
    hit.fraction=fmaxf(0,enter);
    hit.normal=normal;
    return hit;
}

@interface BreachCollision (Study)
- (BSPCollisionTrace)traceStudyFrom:(simd_float3)start to:(simd_float3)end pad:(simd_float3)pad;
- (int)studyCorners:(BreachPoint *)points capacity:(int)capacity radius:(float)radius;
@end

static float StudySweep(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind) {
    BreachCollision *collision=(__bridge BreachCollision *)context;
    BSPCollisionTrace trace=[collision traceStudyFrom:(simd_float3){from.x,ContactHeight,from.z}
                                                 to:(simd_float3){to.x,ContactHeight,to.z}
                                                pad:(simd_float3){radius,0,radius}];
    return trace.hit ? trace.fraction : INFINITY;
}

static int StudyCorners(void *context, float radius, BreachPoint *points, int capacity) {
    return [(__bridge BreachCollision *)context studyCorners:points capacity:capacity radius:radius];
}
#endif

@implementation BreachCollision {
    BSPQuake3Collision *_collision;
#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
    NSData *_studyBoxes, *_studyDeck;
    NSIndexSet *_studyNavigation;
    BreachRoute _studyRoute;
#endif
}
- (instancetype)initWithBSPFile:(NSData *)file {
    if (!(self=[super init]) || !file) return nil;
    _collision=[[BSPQuake3Collision alloc] initWithFile:file scale:32];
    return _collision ? self : nil;
}
#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
- (instancetype)initWithStudySolids:(NSArray *)solids deck:(NSArray *)deck navigation:(NSArray *)navigation route:(NSDictionary *)route {
    if (!(self=[super init]) || ![solids isKindOfClass:NSArray.class] ||
        !solids.count || solids.count>128 || ![deck isKindOfClass:NSArray.class] ||
        !deck.count || deck.count>32 || ![navigation isKindOfClass:NSArray.class] ||
        !navigation.count || navigation.count>solids.count) return nil;
    NSMutableData *boxes=[NSMutableData dataWithCapacity:solids.count*sizeof(BreachBox)];
    for (id row in solids) {
        float cell[6];
        if (!FloatsFromRow(row,6,cell)) return nil;
        BreachBox box={{cell[0],cell[1],cell[2]},{cell[3],cell[4],cell[5]}};
        if (!simd_all(box.lo<box.hi)) return nil;
        [boxes appendBytes:&box length:sizeof box];
    }
    NSMutableData *spans=[NSMutableData dataWithCapacity:deck.count*sizeof(BreachDeckSpan)];
    for (id row in deck) {
        float m[4];
        if (!FloatsFromRow(row,4,m) || m[0]>=m[2] || m[1]>=m[3]) return nil;
        BreachDeckSpan span={m[0],m[1],m[2],m[3]};
        [spans appendBytes:&span length:sizeof span];
    }
    _studyBoxes=boxes;
    _studyDeck=spans;
    NSMutableIndexSet *indices=[NSMutableIndexSet indexSet];
    for (id n in navigation) {
        if (![n isKindOfClass:NSNumber.class]) return nil;
        double i=[n doubleValue];
        if (!isfinite(i) || i<0 || i>=solids.count || i!=floor(i)) return nil;
        [indices addIndex:(NSUInteger)i];
    }
    _studyNavigation=indices;
    if (![route isKindOfClass:NSDictionary.class]) return nil;
    float start[3];
    NSArray *stages=route[@"gates"];
    if (!FloatsFromRow(route[@"arrival"],3,start) ||
        ![stages isKindOfClass:NSArray.class] || stages.count!=BreachSectorCount) return nil;
    _studyRoute.arrival=(BreachPoint){start[0],start[1]};
    _studyRoute.heading=start[2];
    for (int i=0;i<BreachSectorCount;++i) {
        float v[5+2*BreachSectorSpawnCount];
        if (!FloatsFromRow(stages[i],5+2*BreachSectorSpawnCount,v) ||
            fabsf(hypotf(v[2],v[3])-1)>.001f || v[4]<=0) return nil;
        BreachRouteSector *s=&_studyRoute.sectors[i];
        s->gate=(BreachPoint){v[0],v[1]};
        s->forward=(BreachPoint){v[2],v[3]};
        s->halfWidth=v[4];
        for (int j=0;j<BreachSectorSpawnCount;++j) s->spawns[j]=(BreachPoint){v[5+2*j],v[6+2*j]};
    }
    return self;
}

- (BSPCollisionTrace)traceStudyFrom:(simd_float3)start to:(simd_float3)end pad:(simd_float3)pad {
    BSPCollisionTrace result={.fraction=1};
    const BreachBox *boxes=_studyBoxes.bytes;
    for (NSUInteger i=0,n=_studyBoxes.length/sizeof(*boxes);i<n;++i) {
        const BSPCollisionTrace hit=StudyBoxTrace(boxes[i],start,end,pad);
        if (hit.hit && (!result.hit || hit.fraction<result.fraction)) result=hit;
    }
    return result;
}

- (int)studyCorners:(BreachPoint *)points capacity:(int)capacity radius:(float)radius {
    const BreachBox *boxes=_studyBoxes.bytes;
    float d=radius+.28f;
    const BreachDeckSpan *spans=_studyDeck.bytes;
    int count=0;
    for (NSUInteger i=_studyNavigation.firstIndex;i!=NSNotFound;i=[_studyNavigation indexGreaterThanIndex:i]) {
        BreachBox box=boxes[i];
        if (box.lo.y>ContactHeight || box.hi.y<ContactHeight) continue;
        for (int x=0;x<2;++x) for (int z=0;z<2;++z) {
            BreachPoint point={x ? box.hi.x+d : box.lo.x-d,z ? box.hi.z+d : box.lo.z-d};
            BOOL onDeck=NO;
            for (NSUInteger j=0,m=_studyDeck.length/sizeof(*spans);j<m;++j) {
                BreachDeckSpan span=spans[j];
                if (span.left<point.x && point.x<span.right && span.far<point.z && point.z<span.near) {
                    onDeck=YES;
                    break;
                }
            }
            if (!onDeck) continue;
            const simd_float3 at={point.x,ContactHeight,point.z}, pad={radius,0,radius};
            if ([self traceStudyFrom:at to:at pad:pad].hit) continue;
            BOOL duplicate=NO;
            for (int j=0;j<count;++j) {
                if (fabsf(points[j].x-point.x)<.001f && fabsf(points[j].z-point.z)<.001f) {
                    duplicate=YES;
                    break;
                }
            }
            if (duplicate) continue;
            if (count==capacity) return count;
            points[count++]=point;
        }
    }
    return count;
}
#endif

- (BreachWorld)world {
#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
    if (_studyBoxes) return (BreachWorld){.context=(__bridge void *)self,.sweep=StudySweep,.corners=StudyCorners,.route=&_studyRoute};
#endif
    return (BreachWorld){.context=(__bridge void *)_collision,.sweep=BreachSweep};
}
- (BSPCollisionTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius {
    const simd_float3 extent = {radius, radius, radius};
#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
    if (_studyBoxes) return [self traceStudyFrom:from to:to pad:extent];
#endif
    return [_collision traceFrom:from to:to mins:-extent maxs:extent contents:BSPContentsSolid];
}
@end
