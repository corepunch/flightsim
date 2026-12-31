#import "CityRoutes.h"

// Runtime stores the authored geometry once; queries have flat C arrays and
// bounded memory. Edges (not projected intersections) own legal successors.
// The road planner is intentionally independent of NPC traffic and vehicles.
// The loader enforces these limits before narrowing. Offsets into the
// complete point and turn streams can exceed 65535 and stay 32-bit.
enum { NavMaxEdges=16000, NavMaxPointsPerEdge=4000, NavMaxTurns=24, NavSettled=-2 };
_Static_assert(NavMaxEdges<=INT16_MAX && NavMaxPointsPerEdge<=UINT16_MAX && NavMaxTurns<=UINT8_MAX,
               "Navigation record limits");
typedef struct {
    simd_float2 low,high;
    uint32_t first,turnFirst;
    float speed;
    uint16_t count;
    uint8_t turnCount;
} NavEdge;
typedef struct { uint32_t edge; float seconds; } NavTurn;
typedef struct { float x,y,z; } NavPoint3;
typedef struct { uint16_t edge,segment; float t,station,distance,penalty,alignment; } NavSnap;
_Static_assert(sizeof(NavPoint3)==12 && sizeof(NavEdge)==32 && sizeof(NavSnap)==24,"Navigation layout");

// The last station already holds the full length, including elevation.
static float NavLength(NavEdge edge,const float *stations) {
    return stations[edge.first+edge.count-1];
}

// Fixed-size binary heap with decrease-key; one slot per directed edge.
// This keeps even a much larger city route query bounded by its actual graph.
typedef struct { uint16_t *heap; int16_t *position; const float *cost; uint32_t count; } NavQueue;
static BOOL NavLess(NavQueue *q,uint32_t a,uint32_t b){return q->cost[a]<q->cost[b]||(q->cost[a]==q->cost[b]&&a<b);}
static void NavSwap(NavQueue *q,uint32_t a,uint32_t b){
    uint32_t v=q->heap[a];q->heap[a]=q->heap[b];q->heap[b]=v;q->position[q->heap[a]]=a;q->position[v]=b;
}
static void NavOffer(NavQueue *q,uint32_t edge){
    uint32_t at;
    if(q->position[edge]<0){at=q->count++;q->heap[at]=edge;q->position[edge]=at;}
    else at=(uint32_t)q->position[edge];
    while(at){uint32_t parent=(at-1)/2;if(!NavLess(q,q->heap[at],q->heap[parent]))break;NavSwap(q,at,parent);at=parent;}
}
static uint32_t NavPop(NavQueue *q){
    uint32_t result=q->heap[0];q->position[result]=NavSettled;
    if(--q->count){q->heap[0]=q->heap[q->count];q->position[q->heap[0]]=0;uint32_t at=0;
        for(;;){uint32_t child=at*2+1;if(child>=q->count)break;
            if(child+1<q->count&&NavLess(q,q->heap[child+1],q->heap[child]))child++;
            if(!NavLess(q,q->heap[child],q->heap[at]))break;NavSwap(q,at,child);at=child;}
    }
    return result;
}

@interface HNavigationRoute ()
@property(nonatomic) NSData *points;
@property(nonatomic) float metres,seconds,startAccess,goalAccess;
@property(nonatomic) float goalLevelDelta;
@property(nonatomic) NSString *road;
@end
@implementation HNavigationRoute
@end

static float NavNumber(id value) {
    return [value isKindOfClass:NSNumber.class]&&CFGetTypeID((__bridge CFTypeRef)value)!=CFBooleanGetTypeID()?[value floatValue]:NAN;
}
static NSInteger NavIndex(id value,NSInteger count) {
    float n=NavNumber(value);
    return n>=0&&n<count&&n==floorf(n)?(NSInteger)n:-1;
}
static BOOL NavPoint(id row,simd_float2 limit,simd_float3 *point) {
    if(![row isKindOfClass:NSArray.class]||[row count]!=3)return NO;
    // Wire format is [x,z,height], natural to the 2-D survey cooker.
    *point=(simd_float3){NavNumber(row[0]),NavNumber(row[2]),NavNumber(row[1])};
    return fabsf(point->x)<=limit.x+.01f&&fabsf(point->z)<=limit.y+.01f&&fabsf(point->y)<2000;
}
static simd_float2 NavXZ(simd_float3 p) {return (simd_float2){p.x,p.z};}
static simd_float3 NavPointAt(const NavPoint3 *points,uint32_t index) {
    NavPoint3 p=points[index];return (simd_float3){p.x,p.y,p.z};
}
static simd_float3 NavSnapPoint(NavSnap snap,const NavEdge *edges,const NavPoint3 *points) {
    NavEdge edge=edges[snap.edge];simd_float3 a=NavPointAt(points,edge.first+snap.segment),b=NavPointAt(points,edge.first+snap.segment+1);
    return a+(b-a)*snap.t;
}
static id NavInvalid(NSError **error) {
    if(error)*error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                                    userInfo:@{NSLocalizedDescriptionKey:@"Invalid city navigation graph"}];
    return nil;
}

@implementation LCCityNavigation {
    NSData *_edges,*_turns,*_points,*_stations;
    NSArray<NSString *> *_roads;
    NSArray<NSDictionary *> *_districts;
}
@synthesize districts=_districts;
- (instancetype)initWithJSON:(id)json limit:(simd_float2)limit error:(NSError **)error {
    if(!(self=[super init]))return nil;
    if(![json isKindOfClass:NSDictionary.class]||NavNumber(json[@"version"])!=1)return NavInvalid(error);
    NSArray *rows=json[@"edges"],*districts=json[@"districts"];
    if(![rows isKindOfClass:NSArray.class]||!rows.count||rows.count>NavMaxEdges||
       ![districts isKindOfClass:NSArray.class]||districts.count>128)return NavInvalid(error);
    NSMutableData *edges=[NSMutableData data],*turns=[NSMutableData data],*points=[NSMutableData data],*stations=[NSMutableData data];
    NSMutableArray *roads=[NSMutableArray arrayWithCapacity:rows.count];
    for(NSDictionary *row in rows) {
        if(![row isKindOfClass:NSDictionary.class])return NavInvalid(error);
        NSString *name=row[@"name"];NSArray *path=row[@"points"],*next=row[@"next"];
        float speed=NavNumber(row[@"speed"]);
        if(![name isKindOfClass:NSString.class]||name.length>120||!(speed>=1&&speed<=40)||
           ![path isKindOfClass:NSArray.class]||path.count<2||path.count>NavMaxPointsPerEdge||
           ![next isKindOfClass:NSArray.class]||next.count>NavMaxTurns||points.length/sizeof(NavPoint3)+path.count>500000)return NavInvalid(error);
        NavEdge edge={.first=(uint32_t)(points.length/sizeof(NavPoint3)),.count=(uint16_t)path.count,
            .turnFirst=(uint32_t)(turns.length/sizeof(NavTurn)),.turnCount=(uint8_t)next.count,.speed=speed};
        edge.low=INFINITY;edge.high=-INFINITY;
        float length=0;
        simd_float3 previous=0;
        for (NSInteger i=0;i<path.count;i++) {
            simd_float3 p;if(!NavPoint(path[i],limit,&p))return NavInvalid(error);
            edge.low=simd_min(edge.low,NavXZ(p));edge.high=simd_max(edge.high,NavXZ(p));
            if(i){float step=simd_distance(previous,p);if(!(step>.015f&&step<100))return NavInvalid(error);length+=step;}
            NavPoint3 stored={p.x,p.y,p.z};
            [points appendBytes:&stored length:sizeof(stored)];
            [stations appendBytes:&length length:sizeof(length)];
            previous=p;
        }
        NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
        for(NSArray *join in next) {
            if(![join isKindOfClass:NSArray.class]||join.count!=2)return NavInvalid(error);
            NSInteger dest=NavIndex(join[0],rows.count);float seconds=NavNumber(join[1]);
            if(dest<0||dest==roads.count||[seen containsIndex:dest]||!(seconds>=0&&seconds<120))return NavInvalid(error);
            [seen addIndex:dest];NavTurn turn={(uint32_t)dest,seconds};[turns appendBytes:&turn length:sizeof(turn)];
        }
        [edges appendBytes:&edge length:sizeof(edge)];[roads addObject:name];
    }
    // Disallow corrupt joins jumping between layers or unrelated streets.
    // Real terminal lane tapers have small xz offsets; elevation matches.
    const NavEdge *e=edges.bytes;const NavTurn *t=turns.bytes;const NavPoint3 *p=points.bytes;
    for(NSInteger i=0;i<rows.count;i++)for(int j=0;j<e[i].turnCount;j++){
        NavEdge b=e[t[e[i].turnFirst+j].edge];simd_float3 delta=NavPointAt(p,b.first)-NavPointAt(p,e[i].first+e[i].count-1);
        if(simd_length(NavXZ(delta))>14||fabsf(delta.y)>1.25f)return NavInvalid(error);
    }
    NSMutableArray *validDistricts=[NSMutableArray arrayWithCapacity:districts.count];
    NSMutableSet *names=[NSMutableSet set];
    for(NSDictionary *district in districts) {
        if(![district isKindOfClass:NSDictionary.class])return NavInvalid(error);
        NSString *name=district[@"name"];NSArray *bounds=district[@"bounds"];
        if(![name isKindOfClass:NSString.class]||!name.length||name.length>120||[names containsObject:name]||
           ![bounds isKindOfClass:NSArray.class]||bounds.count!=4)return NavInvalid(error);
        float x0=NavNumber(bounds[0]),z0=NavNumber(bounds[1]),x1=NavNumber(bounds[2]),z1=NavNumber(bounds[3]);
        if(!(x0<x1&&z0<z1&&fabsf(x0)<=limit.x&&fabsf(x1)<=limit.x&&fabsf(z0)<=limit.y&&fabsf(z1)<=limit.y))return NavInvalid(error);
        [names addObject:name];[validDistricts addObject:@{@"name":name,@"bounds":bounds}];
    }
    _roads=[roads copy];_districts=[validDistricts copy];_edges=[edges copy];_turns=[turns copy];_points=[points copy];_stations=[stations copy];
    return self;
}
- (NSString *)districtAt:(simd_float2)point {
    NSString *best=nil;float area=INFINITY;
    for(NSDictionary *r in _districts){NSArray *b=r[@"bounds"];float x0=[b[0] floatValue],z0=[b[1] floatValue],x1=[b[2] floatValue],z1=[b[3] floatValue];
        float a=(x1-x0)*(z1-z0);if(point.x>=x0&&point.x<=x1&&point.y>=z0&&point.y<=z1&&a<area){area=a;best=r[@"name"];}}
    return best;
}

// Snap only to roads within a real access distance and on the same level.
// Multiple nearby approaches matter at junctions, opposing directions, or
// a one-way destination. Keep the best projection per directed edge.
- (NSData *)snaps:(simd_float3)position yaw:(NSNumber *)yaw {
    const NavEdge *edges=_edges.bytes;const NavPoint3 *points=_points.bytes;const float *stations=_stations.bytes;
    NSMutableData *snaps=[NSMutableData data];NSUInteger count=_edges.length/sizeof(NavEdge);
    simd_float2 query=NavXZ(position),forward=yaw?(simd_float2){sinf(yaw.floatValue),-cosf(yaw.floatValue)}:0;
    // First pass finds the closest plausible road at this physical altitude.
    // Limit alternatives to this vicinity, not arbitrary opposite highways.
    float nearest=INFINITY,aligned=INFINITY;
    for(uint32_t i=0;i<count;i++) {
        NavEdge e=edges[i];NavSnap best={.distance=INFINITY};
        if(simd_any(query<e.low-32)||simd_any(query>e.high+32))continue;
        for(uint32_t j=0;j+1<e.count;j++){
            simd_float3 a=NavPointAt(points,e.first+j),b=NavPointAt(points,e.first+j+1);simd_float2 d=NavXZ(b-a);float d2=simd_length_squared(d);
            if(d2<.0001f)continue;
            float t=simd_clamp(simd_dot(query-NavXZ(a),d)/d2,0.f,1.f);simd_float3 p=a+(b-a)*t;
            float h=isfinite(position.y)?fabsf(position.y-p.y):0;if(h>2.25f)continue;
            float gap=simd_distance(query,NavXZ(p));if(gap>32)continue;
            float alignment=yaw?simd_dot(simd_normalize(d),forward):1;
            float penalty=gap/2.f+h*.5f+(yaw?8*(1-alignment):0);
            float score=gap+h;
            if(score<best.distance)best=(NavSnap){(uint16_t)i,(uint16_t)j,t,stations[e.first+j]+t*simd_distance(a,b),score,penalty,alignment};
        }
        if(isfinite(best.distance)){
            nearest=fminf(nearest,best.distance);
            if(best.alignment>.25f)aligned=fminf(aligned,best.distance);
            [snaps appendBytes:&best length:sizeof(best)];
        }
    }
    // A broad search radius permits off-road curb access with no fictitious
    // straight route. Near a road, not hopping across city blocks saves time.
    // A stable in-place filter preserves tie order and the single candidate buffer.
    NavSnap *values=snaps.mutableBytes;
    NSUInteger kept=0;
    BOOL followHeading=yaw&&aligned<=nearest+2;
    for(NSUInteger i=0;i<snaps.length/sizeof(NavSnap);i++){
        NavSnap value=values[i];
        if(value.distance<=nearest+8&&(!followHeading||value.alignment>=0))values[kept++]=value;
    }
    snaps.length=kept*sizeof(NavSnap);
    return snaps;
}

static void NavAppend(NSMutableData *list,simd_float3 point) {
    if(list.length){const simd_float3 *p=list.bytes;if(simd_distance_squared(p[list.length/sizeof(simd_float3)-1],point)<.00001f)return;}
    [list appendBytes:&point length:sizeof(point)];
}
- (HNavigationRoute *)routeFrom:(simd_float3)start yaw:(NSNumber *)yaw to:(simd_float3)destination allowOtherDestinationLevel:(BOOL)allowOtherLevel {
    if(!isfinite(start.x)||!isfinite(start.y)||!isfinite(start.z)||!isfinite(destination.x)||!isfinite(destination.y)||!isfinite(destination.z)||
       (yaw&&!isfinite(yaw.floatValue)))return nil;
    NSData *sources=[self snaps:start yaw:yaw],*goals=[self snaps:destination yaw:nil];
    // Map pins lack a vertical coordinate; prefer ground and only use a
    // different deck when there is no plausible road at the ground height.
    // Authored objectives never use this fallback.
    if(!goals.length&&allowOtherLevel){simd_float3 p=destination;p.y=NAN;goals=[self snaps:p yaw:nil];}
    const NavSnap *from=sources.bytes,*to=goals.bytes;NSInteger ns=sources.length/sizeof(NavSnap),ng=goals.length/sizeof(NavSnap);
    if(!ns||!ng)return nil;
    const NavEdge *edges=_edges.bytes;const NavTurn *turns=_turns.bytes;const NavPoint3 *points=_points.bytes;
    NSUInteger n=_edges.length/sizeof(NavEdge);
    // Dijkstra over edge exits. A finish can be partway through any edge.
    // Each settled edge has an exact predecessor and source projection.
    const float *stations=_stations.bytes;
    // There is at most one projection per edge. A signed 16-bit index
    // covers all predecessors and the unseen (-1) and settled (-2) states.
    NSMutableData *costData=[NSMutableData dataWithLength:n*sizeof(float)];
    NSMutableData *prevData=[NSMutableData dataWithLength:n*sizeof(int16_t)];
    NSMutableData *sourceData=[NSMutableData dataWithLength:n*sizeof(int16_t)];
    NSMutableData *positionData=[NSMutableData dataWithLength:n*sizeof(int16_t)];
    NSMutableData *heapData=[NSMutableData dataWithLength:(n+1)*sizeof(uint16_t)];
    float *cost=costData.mutableBytes;
    int16_t *prev=prevData.mutableBytes,*origin=sourceData.mutableBytes;
    NavQueue queue={heapData.mutableBytes,positionData.mutableBytes,cost,0};
    for(NSUInteger i=0;i<n;i++){cost[i]=INFINITY;prev[i]=origin[i]=queue.position[i]=-1;}
    float best=INFINITY;NSInteger bestSource=-1,bestGoal=-1,bestPrev=-1;
    for(NSInteger i=0;i<ns;i++) {
        NavSnap s=from[i];NavEdge edge=edges[s.edge];float c=s.penalty+(NavLength(edge,stations)-s.station)/edge.speed;
        if(c<cost[s.edge]){cost[s.edge]=c;origin[s.edge]=(int16_t)i;NavOffer(&queue,s.edge);}
        for(NSInteger j=0;j<ng;j++)if(to[j].edge==s.edge&&to[j].station>=s.station){
            float c=s.penalty+(to[j].station-s.station)/edge.speed+to[j].penalty;
            if(c<best){best=c;bestSource=i;bestGoal=j;bestPrev=-1;}
        }
    }
    while(queue.count) {
        uint32_t at=NavPop(&queue);float value=cost[at];
        if(value>=best)break;
        NavEdge edge=edges[at];
        for(uint32_t k=0;k<edge.turnCount;k++){
            NavTurn t=turns[edge.turnFirst+k];NavEdge b=edges[t.edge];
            float gap=simd_distance(NavPointAt(points,edge.first+edge.count-1),NavPointAt(points,b.first));
            float enter=value+t.seconds+gap/fminf(edge.speed,b.speed);
            // Evaluate partial final edges even if their full exit is already
            // settled via a different start projection (route can revisit one
            // physical street's opposite end without seeking fictitious U-turns).
            for(NSInteger j=0;j<ng;j++)if(to[j].edge==t.edge){
                float c=enter+to[j].station/b.speed+to[j].penalty;
                if(c<best){best=c;bestSource=origin[at];bestGoal=j;bestPrev=at;}
            }
            float c=enter+NavLength(b,stations)/b.speed;
            if(queue.position[t.edge]!=NavSettled&&c<cost[t.edge]){cost[t.edge]=c;prev[t.edge]=(int16_t)at;origin[t.edge]=origin[at];NavOffer(&queue,t.edge);}
        }
    }
    if(bestSource<0||bestGoal<0)return nil;
    NavSnap a=from[bestSource],b=to[bestGoal];
    // The heap is dead. Reuse its storage for at most n predecessors
    // plus the destination, which can revisit the starting edge.
    uint16_t *chain=queue.heap;
    NSInteger chainCount=0;
    chain[chainCount++]=b.edge;
    for (NSInteger at=bestPrev;at>=0;at=prev[at]) chain[chainCount++]=(uint16_t)at;
    simd_float3 startPoint=NavSnapPoint(a,edges,points),goalPoint=NavSnapPoint(b,edges,points);
    NSMutableData *path=[NSMutableData data];NavAppend(path,startPoint);
    float metres=0,seconds=0;
    for(NSInteger i=chainCount-1;i>=0;i--) {
        uint32_t index=chain[i];NavEdge edge=edges[index];
        uint32_t first=i==chainCount-1?a.segment+1:0,last=i==0?b.segment+1:edge.count;
        for(uint32_t j=first;j<last;j++)NavAppend(path,NavPointAt(points,edge.first+j));
        float begin=i==chainCount-1?a.station:0,end=i==0?b.station:NavLength(edge,stations);
        metres+=end-begin;seconds+=(end-begin)/edge.speed;
        if(i>0){
            uint32_t next=chain[i-1];NavEdge n=edges[next];
            float gap=simd_distance(NavPointAt(points,edge.first+edge.count-1),NavPointAt(points,n.first));
            metres+=gap;seconds+=gap/fminf(edge.speed,n.speed);
            for(uint32_t k=0;k<edge.turnCount;k++)if(turns[edge.turnFirst+k].edge==next){seconds+=turns[edge.turnFirst+k].seconds;break;}
        }
    }
    NavAppend(path,goalPoint);
    HNavigationRoute *route=[HNavigationRoute new];route.points=[path copy];route.metres=metres;route.seconds=seconds;
    route.startAccess=simd_distance(NavXZ(start),NavXZ(startPoint));route.goalAccess=simd_distance(NavXZ(destination),NavXZ(goalPoint));route.road=_roads[b.edge];
    route.goalLevelDelta=goalPoint.y-destination.y;
    return route;
}
@end
