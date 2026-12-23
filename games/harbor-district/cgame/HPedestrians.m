#import "Harbor.h"

// Immutable sparse graph. Pedestrian geometry is cooked from clear footways,
// not road centerlines. Whole zebra traversals own their signal controller.
typedef struct { uint32_t to; int32_t crossing; float cost; uint8_t lanes; } HWalkEdge;
typedef struct { int32_t node,kind; } HWalkStop;
typedef struct { int32_t node,goal,home,work,kind; uint32_t trips; float arrival; BOOL pending,dwelling; } HRemoteWalker;
typedef struct { int node; float score; } HWalkQueue;
// Exact line/circle entrance distance; a trip may end beyond the active
// neighborhood yet naturally walk through it. Never move an actor to create
// local density. Only admit journeys that actually reach the area in time.
static float WalkEntry(simd_float2 a,simd_float2 b,simd_float2 focus,float radius) {
    simd_float2 start=a-focus,delta=b-a;
    float length=simd_length(delta),r2=radius*radius;
    if(simd_length_squared(start)<=r2)return 0;
    if(length<.001f)return INFINITY;
    simd_float2 u=delta/length;
    float axis=-simd_dot(start,u),perpendicular=simd_length_squared(start+u*axis);
    if(axis<0||perpendicular>r2)return INFINITY;
    float entry=axis-sqrtf(fmaxf(0,r2-perpendicular));
    return entry<=length ? fmaxf(0,entry) : INFINITY;
}
static float TripEntry(NSArray<NSValue *> *route,NSInteger next,simd_float2 here,simd_float2 focus,float radius) {
    float distance=0;
    for(NSInteger i=next;i<(NSInteger)route.count;i++) {
        simd_float2 p=HVec(route[i]);float entry=WalkEntry(here,p,focus,radius);
        if(isfinite(entry))return distance+entry;
        distance+=simd_distance(here,p);here=p;
    }
    return INFINITY;
}
static BOOL NeighborhoodTrip(NSArray<NSValue *> *route,NSInteger next,simd_float2 here,simd_float2 focus) {
    return TripEntry(route,next,here,focus,60)<80;
}
static uint32_t Mix(uint32_t x) {
    x^=x>>16; x*=0x7feb352d; x^=x>>15; x*=0x846ca68b; return x^(x>>16);
}
static uint32_t Read32(const uint8_t **p) { uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v); }
static float ReadFloat(const uint8_t **p) {uint32_t bits=Read32(p);float v;memcpy(&v,&bits,4);return v;}
static BOOL Index(id value,int limit,int *out) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    double v=[value doubleValue];
    if (!isfinite(v) || v<0 || v>=limit || v!=floor(v)) return NO;
    *out=(int)v; return YES;
}
static void Push(NSMutableData *heap,HWalkQueue item) {
    NSUInteger i=heap.length/sizeof(item); [heap appendBytes:&item length:sizeof(item)];
    HWalkQueue *q=heap.mutableBytes;
    while(i) { NSUInteger p=(i-1)/2; if(q[p].score<=item.score) break; q[i]=q[p]; i=p; }
    q[i]=item;
}
static HWalkQueue Pop(NSMutableData *heap) {
    HWalkQueue *q=heap.mutableBytes,out=q[0]; NSUInteger n=heap.length/sizeof(*q)-1;
    HWalkQueue last=q[n]; NSUInteger i=0;
    while(2*i+1<n) {NSUInteger j=2*i+1;if(j+1<n&&q[j+1].score<q[j].score) j++;
        if(q[j].score>=last.score) break;q[i]=q[j];i=j;}
    if(n) q[i]=last;
    heap.length=n*sizeof(*q); return out;
}

@interface HWalkAgenda ()
@property(nonatomic,readwrite) NSUInteger completedTrips;
@property(nonatomic,readwrite) HWalkPlace destination;
@property(nonatomic,readwrite) float dwellUntil;
@property(nonatomic,readwrite) NSInteger seed;
@property(nonatomic,weak) HWalkNetwork *network;
@property(nonatomic) NSInteger current,goal,home,work,lastNode;
@property(nonatomic) BOOL dwelling, transient;
@property(nonatomic) float pedestrianRetryAt, pedestrianRerouteAt;
@property(nonatomic) float blockedAge, trafficYieldUntil, trafficSince, trafficRetryAt;
@property(nonatomic) BOOL trafficHolding;
@property(nonatomic) simd_float2 trafficPoint;
@property(nonatomic) NSInteger retreat;
@property(nonatomic,weak) HPerson *yieldTo;
@property(nonatomic) NSDictionary<NSNumber *,id<HSignal>> *gates;
@property(nonatomic) NSDictionary<NSNumber *,NSNumber *> *nodesAt;
@end

@interface HWalkNetwork ()
- (simd_float2)point:(int)i;
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed;
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed focus:(const simd_float2 *)focus;
- (BOOL)route:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time;
- (BOOL)trafficDetour:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time;
- (BOOL)passBlockage:(HWalkAgenda *)a person:(HPerson *)p time:(float)time;
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
- (BOOL)goalOccupied:(NSInteger)goal except:(HWalkAgenda *)agenda;
@end

@implementation HWalkNetwork {
    id<HCity> _city;
    NSData *_nodes,*_edges,*_offsets,*_components,*_places;
    NSArray<NSNumber *> *_seeds;
    NSMutableDictionary<NSNumber *,NSValue *> *_remote;
    NSMutableDictionary<NSNumber *,NSString *> *_appearances;
    __weak NSMutableArray<HPerson *> *_activePeople;
    simd_float2 _populationFocus;
    float _populationTime, _nextTrafficDetour, _nextPedestrianBypass;
    NSInteger _nextDisplacedSeed;
    BOOL _hasPopulationFocus;
}
- (instancetype)initWithData:(NSDictionary *)data city:(id<HCity>)city {
    if (!(self=[super init])) return nil;
    _city=city;
    NSString *encoded=data[@"packed"];NSArray *reserved=data[@"reservedWalks"];
    if(![encoded isKindOfClass:NSString.class]||encoded.length>16*1024*1024) return nil;
    NSData *compressed=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
    NSData *graph=[compressed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];
    if(graph.length<16||memcmp(graph.bytes,"PWN1",4)!=0)return nil;
    const uint8_t *read=(const uint8_t *)graph.bytes+4;
    uint32_t n=Read32(&read),linkCount=Read32(&read),placeCount=Read32(&read);
    if(!n||n>200000||!linkCount||linkCount>1000000||placeCount>200000||
        graph.length!=16+8*(NSUInteger)n+13*(NSUInteger)linkCount+5*(NSUInteger)placeCount)return nil;
    NSMutableData *nodes=[NSMutableData dataWithLength:n*sizeof(simd_float2)];
    simd_float2 *xy=nodes.mutableBytes;
    for(uint32_t i=0;i<n;i++) {
        float x=ReadFloat(&read),z=ReadFloat(&read);xy[i]=(simd_float2){x,z};
        if(!isfinite(x)||!isfinite(z)||![city contains:xy[i] margin:0])return nil;
    }
    NSMutableData *offsets=[NSMutableData dataWithLength:(n+1)*sizeof(uint32_t)];
    uint32_t *off=offsets.mutableBytes;
    NSMutableData *relations=[NSMutableData dataWithCapacity:linkCount*2*sizeof(HWalkEdge)];
    typedef struct {uint32_t from;HWalkEdge edge;} HRelation;
    relations.length=linkCount*2*sizeof(HRelation);
    HRelation *pairs=relations.mutableBytes; NSUInteger used=0;
    for(uint32_t i=0;i<linkCount;i++) {
        uint32_t a=Read32(&read),b=Read32(&read);int32_t w=(int32_t)Read32(&read);uint8_t lanes=*read++;
        if(a>=n||b>=n||a==b||w< -1||w>=city.walkCount||lanes>3)return nil;
        float cost=simd_distance(xy[a],xy[b]);
        if(w>=0) {
            NSArray *path=[city walkPoints:w]; NSUInteger end=path.count/2;
            if(end<1) return nil;
            simd_float2 p=HVec(path[0]),q=HVec(path[end]);
            if (fminf(simd_distance(p,xy[a])+simd_distance(q,xy[b]),
                      simd_distance(q,xy[a])+simd_distance(p,xy[b]))>.4f) return nil;
            cost=0; for(NSUInteger j=1;j<=end;j++) cost+=simd_distance(HVec(path[j]),HVec(path[j-1]));
            if ([city crossing:w]) cost+=8; // prefer an equally short, ungated sidewalk
        } else if(cost>26 || cost<.015f) return nil;
        off[a+1]++;off[b+1]++;
        pairs[used++]=(HRelation){a,{b,w,cost,lanes}};
        pairs[used++]=(HRelation){b,{a,w,cost,(uint8_t)(((lanes&1)<<1)|((lanes&2)>>1))}};
    }
    for(uint32_t i=1;i<=n;i++) off[i]+=off[i-1];
    NSMutableData *adj=[NSMutableData dataWithLength:used*sizeof(HWalkEdge)];
    HWalkEdge *e=adj.mutableBytes;
    NSMutableData *cursor=[offsets mutableCopy];uint32_t *c=cursor.mutableBytes;
    for(NSUInteger i=0;i<used;i++) e[c[pairs[i].from]++]=pairs[i].edge;
    NSMutableData *component=[NSMutableData dataWithLength:n*sizeof(int)];
    int *roots=component.mutableBytes; for(uint32_t i=0;i<n;i++) roots[i]=-1;
    NSMutableData *stack=[NSMutableData dataWithCapacity:n*sizeof(int)];
    for(int k=0;k<(int)n;k++) if(roots[k]<0) {
        roots[k]=k; [stack appendBytes:&k length:sizeof(k)];
        for(NSUInteger j=0;j<stack.length/sizeof(int);j++) {
            int a=((const int *)stack.bytes)[j];
            for(uint32_t t=off[a];t<off[a+1];t++) if(roots[e[t].to]<0) {
                int b=(int)e[t].to;roots[b]=k;[stack appendBytes:&b length:sizeof(b)];
            }
        }
        stack.length=0;
    }
    NSMutableData *stopData=[NSMutableData data];
    for(uint32_t i=0;i<placeCount;i++) {
        uint32_t p=Read32(&read);uint8_t k=*read++;
        if(p>=n||k>=5)return nil;
        HWalkStop stop={(int)p,k};[stopData appendBytes:&stop length:sizeof(stop)];
    }
    if(reserved && ![reserved isKindOfClass:NSArray.class])return nil;
    NSMutableIndexSet *mission=[NSMutableIndexSet indexSet];
    for(id value in reserved ?: @[]) {int i;if(!Index(value,(int)city.walkCount,&i)) return nil;[mission addIndex:i];}
    _reservedWalks=mission.copy;
    // At most one logical person per 3.8m street cell. Nodes on zebra
    // endpoints are excluded; the actual crowd follows paths across them.
    NSMutableDictionary<NSNumber *,NSNumber *> *cells=[NSMutableDictionary dictionary];
    NSMutableArray *seeds=[NSMutableArray array];
    simd_float2 low=city.low;
    int width=(int)ceilf((city.high.x-low.x)/3.8f)+1;
    for(int i=0;i<(int)n;i++) {
        if(off[i+1]==off[i]) continue;
        BOOL crossing=NO;for(uint32_t j=off[i];j<off[i+1];j++) crossing|=e[j].crossing>=0;
        if(crossing) continue;
        simd_float2 tile=(xy[i]-low)/3.8f;
        simd_int2 at={(int)floorf(tile.x),(int)floorf(tile.y)};
        NSNumber *key=@(at.y*width+at.x);
        if(cells[key]) continue;
        cells[key]=@(i);[seeds addObject:@(i)];
    }
    _nodes=nodes;_edges=adj;_offsets=offsets;_components=component;_places=stopData;
    _seeds=seeds;_remote=[NSMutableDictionary dictionary];_appearances=[NSMutableDictionary dictionary];
    return self;
}
- (NSUInteger)logicalCount {return _seeds.count;}
- (simd_float2)point:(int)i {return ((const simd_float2 *)_nodes.bytes)[i];}
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed {
    return [self choose:kind from:from seed:seed focus:NULL];
}
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed focus:(const simd_float2 *)focus {
    const HWalkStop *p=_places.bytes;const int *roots=_components.bytes;
    float best=INFINITY; NSInteger found=-1; simd_float2 here=[self point:(int)from];
    for(NSUInteger i=0;i<_places.length/sizeof(*p);i++) {
        if(p[i].kind!=kind||roots[p[i].node]!=roots[from]) continue;
        simd_float2 target=[self point:p[i].node];
        float d=simd_distance(target,here); if(d<24||d>(focus?215:155))continue;
        float entry=focus ? WalkEntry(here,target,*focus,60) : 0;
        if(entry>100||[self goalOccupied:p[i].node except:nil])continue;
        float rank=(Mix(seed^(uint32_t)p[i].node)%10000)/10000.f + fabsf(d-76)/105 + entry/48;
        if(rank<best){best=rank;found=p[i].node;}
    }
    return found;
}
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt {
    return [self path:from to:goal gates:gates nodesAt:nodesAt avoid:(simd_int2){-1,-1}];
}
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt avoid:(simd_int2)avoid {
    NSArray *path=[self path:from to:goal gates:gates nodesAt:nodesAt lanes:YES avoid:avoid];
    if(!path) {
        [gates removeAllObjects];[nodesAt removeAllObjects];
        path=[self path:from to:goal gates:gates nodesAt:nodesAt lanes:NO avoid:avoid];
    }
    return path;
}
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt lanes:(BOOL)lanes avoid:(simd_int2)avoid {
    int n=(int)(_nodes.length/sizeof(simd_float2));
    const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    const simd_float2 *points=_nodes.bytes; const int *roots=_components.bytes;
    if(from==goal||roots[from]!=roots[goal]) return nil;
    NSMutableData *distData=[NSMutableData dataWithLength:n*sizeof(float)],*prevData=[NSMutableData dataWithLength:n*sizeof(int)],
        *viaData=[NSMutableData dataWithLength:n*sizeof(HWalkEdge)],*closedData=[NSMutableData dataWithLength:n];
    float *d=distData.mutableBytes; int *prev=prevData.mutableBytes;HWalkEdge *via=viaData.mutableBytes; uint8_t *closed=closedData.mutableBytes;
    // Plan through less occupied sidewalk junctions rather than feed the
    // same narrow corner. These are penalties, never a new/blocked edge.
    NSMutableData *crowd=[NSMutableData dataWithLength:n*sizeof(float)];
    float *congestion=crowd.mutableBytes;
    for(HPerson *walker in _activePeople) {
        HWalkAgenda *agenda=walker.agenda;HPatrol *path=walker.patrol;
        if(!agenda||!path||agenda.dwelling)continue;
        if(agenda.lastNode>=0&&agenda.lastNode<n)congestion[agenda.lastNode]+=5;
        for(int i=(int)path.next;i<MIN((NSInteger)path.route.count,path.next+18);++i) {
            NSNumber *node=agenda.nodesAt[@(i)];
            if(node&&node.unsignedIntegerValue<(NSUInteger)n)congestion[node.unsignedIntegerValue]+=2.5f;
        }
    }
    for(int i=0;i<n;i++)d[i]=INFINITY;
    d[from]=0;prev[from]=-1;
    NSMutableData *heap=[NSMutableData data]; Push(heap,(HWalkQueue){from,simd_distance(points[from],points[goal])});
    NSUInteger expansions=0;
    while(heap.length&&expansions<3500) {
        int a=Pop(heap).node; if(closed[a]) continue;closed[a]=1;expansions++;
        if(a==goal)break;
        for(uint32_t j=off[a];j<off[a+1];j++) {
            HWalkEdge e=edges[j];int b=e.to;float cost=d[a]+e.cost+fminf(20,congestion[b]);
            if(e.crossing<0)cost+=e.cost*(e.lanes==0?.45f:e.lanes==3?0:.15f);
            if((a==avoid.x&&b==avoid.y)||(a==avoid.y&&b==avoid.x))continue;
            if(cost>=d[b]||cost>440)continue;
            d[b]=cost;prev[b]=a;via[b]=e;
            Push(heap,(HWalkQueue){b,cost+simd_distance(points[b],points[goal])});
        }
    }
    if(!closed[goal])return nil;
    float routeCost=0;for(int i=goal;i!=from;i=prev[i])routeCost+=via[i].cost;
    if(routeCost>310)return nil;
    NSMutableArray *back=[NSMutableArray array];for(int i=goal;i!=from;i=prev[i])[back addObject:@(i)];
    NSMutableArray *route=[NSMutableArray arrayWithObject:HBox(points[from])];
    void (^append)(simd_float2)=^(simd_float2 v){
        if(simd_distance(HVec(route.lastObject),v)>.012f)[route addObject:HBox(v)];
    };
    int last=from;
    for(NSNumber *step in back.reverseObjectEnumerator){
        int next=step.intValue,w=via[next].crossing;
        simd_float2 along=simd_normalize(points[next]-points[last]),side=(simd_float2){-along.y,along.x};
        simd_float2 offset=(lanes&&(via[next].lanes&1))?.68f*side:(simd_float2){0,0};
        simd_float2 start=points[last]+offset;
        // Straight adjoining lanes share the exact same offset. At a curve
        // or junction, step through the verified graph node (both strips
        // include that node), never a shortcut across private ground.
        if(simd_distance(HVec(route.lastObject),start)>.025f) {append(points[last]);append(start);}
        if(w>=0) {
            NSArray *cross=[_city walkPoints:w];NSUInteger end=cross.count/2;
            BOOL forward=simd_distance(points[last],HVec(cross[0]))<simd_distance(points[last],HVec(cross[end]));
            id<HSignal> signal=[_city crossing:w];if(signal)gates[@(route.count)]=signal;
            for(NSUInteger j=1;j<=end;j++)append(HVec(cross[forward?j:end-j])+offset);
        }
        append(points[next]+offset);nodesAt[@(route.count-1)]=@(next);
        last=next;
    }
    append(points[goal]);nodesAt[@(route.count-1)]=@(goal);
    // The survey hulls approximate some authored prefabs. Verify the
    // selected lane against the actual collision reader once per journey,
    // at its actual 24 cm walking collision radius. A failed side lane
    // is retried on the surveyed centreline.
    // Avoid paying this cost for every active walker on every frame.
    for(NSUInteger i=1;i<route.count;i++){
        simd_float2 a=HVec(route[i-1]),b=HVec(route[i]);int count=MAX(1,(int)ceilf(simd_distance(a,b)/.22f));
        for(int j=0;j<=count;j++) {
            simd_float2 q=simd_mix(a,b,(float)j/count);
            if([_city blocks:q radius:.24f altitude:[_city surface:q from:nil] travelHeight:nil])return nil;
        }
    }
    return route;
}
// A persistent stopped obstruction may justify an alternate route, but
// never a shortcut or a crossing in the wrong direction. Retrace the
// already verified sidewalk strip to its previous graph node, then use
// the normal bounded path finder with that one edge excluded.
- (BOOL)trafficDetour:(HWalkAgenda *)a person:(HPerson *)person time:(float)time {
    HPatrol *path=person.patrol;
    if(time<_nextTrafficDetour || a.dwelling || a.retreat>=0 || path.waiting || path.crossing ||
       path.next<1 || path.next>=(NSInteger)path.route.count || a.lastNode==a.goal) return NO;
    NSInteger anchor=a.lastNode==a.current?0:-1, nextNode=-1;
    for(NSInteger i=1;i<(NSInteger)path.route.count;i++){
        NSNumber *node=a.nodesAt[@(i)];
        if(!node)continue;
        if(i<path.next && node.integerValue==a.lastNode)anchor=i;
        else if(i>=path.next && node.integerValue!=a.lastNode){nextNode=node.integerValue;break;}
    }
    if(anchor<0||nextNode<0)return NO;
    const uint32_t *offsets=_offsets.bytes;
    const HWalkEdge *edges=_edges.bytes;
    BOOL found=NO;
    for(uint32_t j=offsets[a.lastNode];j<offsets[a.lastNode+1];++j) {
        if(edges[j].to!=nextNode)continue;
        if(edges[j].crossing>=0)return NO; // never backtrack an occupied zebra
        found=YES;
    }
    if(!found)return NO;
    simd_float2 node=[self point:(int)a.lastNode];
    NSMutableArray<NSValue *> *combined=[NSMutableArray arrayWithObject:HBox(person.position)];
    for(NSInteger i=path.next-1;i>=anchor;--i) {
        simd_float2 q=HVec(path.route[i]);
        if(simd_distance(q,HVec(combined.lastObject))>.012f)[combined addObject:HBox(q)];
    }
    // A passing strip may finish 68cm off the graph centre. Check this
    // short connector using the same actual native collision reader.
    simd_float2 last=HVec(combined.lastObject);
    float gap=simd_distance(last,node);
    if(gap>.75f)return NO;
    int samples=MAX(1,(int)ceilf(gap/.22f));
    for(int i=1;i<=samples;++i) {
        simd_float2 q=simd_mix(last,node,(float)i/samples);
        if([_city blocks:q radius:.24f altitude:[_city surface:q from:nil] travelHeight:nil])return NO;
    }
    if(gap>.012f)[combined addObject:HBox(node)];

    // One bounded graph search per quarter second, not one search per
    // blocked pedestrian per frame. Each actor also has its own cooldown.
    _nextTrafficDetour=time+.25f;
    NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
    NSArray<NSValue *> *detour=[self path:(int)a.lastNode to:(int)a.goal gates:gates nodesAt:nodes
        avoid:(simd_int2){(int)a.lastNode,(int)nextNode}];
    if(!detour.count)return NO;
    NSUInteger seam=combined.count-1;
    for(NSUInteger i=1;i<detour.count;++i)[combined addObject:detour[i]];
    NSMutableDictionary *remappedGates=[NSMutableDictionary dictionary],*remappedNodes=[NSMutableDictionary dictionary];
    for(NSNumber *index in gates)remappedGates[@(seam+index.unsignedIntegerValue)]=gates[index];
    for(NSNumber *index in nodes)remappedNodes[@(seam+index.unsignedIntegerValue)]=nodes[index];
    remappedNodes[@(seam)]=@(a.lastNode);
    HPatrol *replacement=[HPatrol new];
    replacement.route=combined.copy;replacement.next=1;replacement.speed=path.speed;
    replacement.crossing=remappedGates[@1];replacement.waiting=replacement.crossing!=nil;
    a.gates=remappedGates.copy;a.nodesAt=remappedNodes.copy;
    a.retreat=-1;a.blockedAge=0;a.yieldTo=nil;
    person.patrol=replacement;
    return YES;
}


// Search only the small union of surveyed footway strips around the next
// few route nodes. The strips are cooked with .38m obstacle clearance.
// No free-space pathfinder may invent a shortcut over the road.
typedef struct {simd_float2 a,d;float length;uint8_t flags;} HLocalStrip;
static BOOL HInLocalStrips(simd_float2 p,const HLocalStrip *strips,int count) {
    for(int i=0;i<count;++i) {
        HLocalStrip s=strips[i];simd_float2 delta=p-s.a;
        float along=simd_dot(delta,s.d),side=simd_dot(delta,(simd_float2){-s.d.y,s.d.x});
        if(along>=-.09f&&along<=s.length+.09f&&side>=((s.flags&2)?-.77f:-.09f)&&
           side<=((s.flags&1)?.77f:.09f))return YES;
    }
    return NO;
}
- (BOOL)passBlockage:(HWalkAgenda *)a person:(HPerson *)p time:(float)time {
    HPatrol *path=p.patrol;
    if(time<_nextPedestrianBypass||time<a.pedestrianRetryAt||!path||path.waiting||path.crossing||a.dwelling||
       path.next<1||path.next>=(NSInteger)path.route.count)return NO;
    a.pedestrianRetryAt=time+2.5f+(Mix((uint32_t)a.seed)%100)*.01f;
    _nextPedestrianBypass=time+.07f;
    // Include each nearby route node and its adjacent non-zebra edges.
    // The local search cannot cross a signal or change the trip endpoint.
    const simd_float2 *points=_nodes.bytes;const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    NSUInteger nodeCount=_nodes.length/sizeof(*points);
    NSMutableIndexSet *nodes=[NSMutableIndexSet indexSet];
    if(a.lastNode>=0&&(NSUInteger)a.lastNode<nodeCount)[nodes addIndex:a.lastNode];
    int last=(int)MIN(path.next+10,(NSInteger)path.route.count-1);
    for(int i=(int)MAX(0,path.next-3);i<=last;++i) {
        if(i>=path.next&&a.gates[@(i)]){last=i-1;break;}
        NSNumber *node=a.nodesAt[@(i)];if(node&&node.unsignedIntegerValue<nodeCount)[nodes addIndex:node.unsignedIntegerValue];
    }
    HLocalStrip strips[96];int count=0;
    for(NSUInteger n=nodes.firstIndex;n!=NSNotFound&&count<96;n=[nodes indexGreaterThanIndex:n]) {
        for(uint32_t j=off[n];j<off[n+1]&&count<96;++j) {
            HWalkEdge e=edges[j];
            if(e.crossing>=0)continue;
            simd_float2 delta=points[e.to]-points[n];float length=simd_length(delta);
            if(length<.015f)continue;
            float t=HClamp(simd_dot(p.position-points[n],delta)/(length*length),0,1);
            if(simd_distance_squared(p.position,points[n]+delta*t)>16)continue;
            strips[count++]=(HLocalStrip){points[n],delta/length,length,e.lanes};
        }
    }
    if(!count)return NO;
    simd_float2 origin=p.position,people[140];int nearby=0;
    for(HPerson *other in _activePeople)if(other!=p&&other.activity==HActivityOnFoot&&
       simd_distance_squared(origin,other.position)<25&&nearby<140)people[nearby++]=other.position;
    const HLocalStrip *stripPtr=strips;const simd_float2 *peoplePtr=people;
    BOOL (^clear)(simd_float2)=^BOOL(simd_float2 q) {
        if(!HInLocalStrips(q,stripPtr,count))return NO;
        for(int i=0;i<nearby;++i)if(simd_distance_squared(peoplePtr[i],q)<.66f*.66f)return NO;
        return YES;
    };
    BOOL (^segment)(simd_float2,simd_float2)=^BOOL(simd_float2 from,simd_float2 to) {
        int n=MAX(1,(int)ceilf(simd_distance(from,to)/.12f));
        for(int k=1;k<=n;++k)if(!clear(simd_mix(from,to,(float)k/n)))return NO;
        return YES;
    };
    // Small fixed grid centered on the actor. Search only reachable cells,
    // use actual route points as the connection to the unchanged suffix.
    enum{side=27,middle=13,cells=side*side};const float spacing=.23f;
    uint8_t visited[cells]={0};int previous[cells],queue[cells],head=0,tail=0;
    int start=middle*side+middle,finish=-1,join=-1;BOOL partial=NO;simd_float2 rejoin=0;queue[tail++]=start;visited[start]=1;previous[start]=-1;
    simd_float2 (^point)(int)=^simd_float2(int i){return origin+(simd_float2){i%side-middle,i/side-middle}*spacing;};
    const int dx[]={1,1,0,-1,-1,-1,0,1},dy[]={0,1,1,1,0,-1,-1,-1};
    while(head<tail) {
        int i=queue[head++];simd_float2 q=point(i);
        // Prefer rejoining farther along the same route when possible.
        for(int j=last;j>=path.next;--j) {
            simd_float2 goal=HVec(path.route[j]);
            if(simd_distance_squared(origin,goal)<.35f*.35f||simd_distance_squared(q,goal)>.48f*.48f)continue;
            if(segment(q,goal)){finish=i;join=j;rejoin=goal;break;}
        }
        // Long straight graph edges may have no route vertex in the
        // small search window. Rejoin a point on the *existing* segment,
        // beyond the obstacle, without skipping its real endpoint.
        if(join<0) {
            simd_float2 delta=HVec(path.route[path.next])-origin;
            float length=simd_length(delta);
            for(float distance=2.7f;distance>=1.15f;distance-=.5f) {
                if(distance>=length-.1f)continue;
                simd_float2 target=origin+delta*(distance/length);
                if(simd_distance_squared(q,target)>.48f*.48f||!segment(q,target))continue;
                finish=i;join=(int)path.next;partial=YES;rejoin=target;break;
            }
        }
        if(join>=0)break;
        for(int k=0;k<8;++k) {
            int x=i%side+dx[k],y=i/side+dy[k];
            if(x<0||x>=side||y<0||y>=side)continue;
            int j=y*side+x;if(visited[j])continue;
            if(!segment(q,point(j)))continue;
            visited[j]=1;previous[j]=i;queue[tail++]=j;
        }
    }
    if(join<0||finish==start)return NO;
    NSMutableArray *back=[NSMutableArray array];
    for(int i=finish;i!=start;i=previous[i])[back addObject:HBox(point(i))];
    NSMutableArray *replacement=[NSMutableArray arrayWithObject:HBox(origin)];
    for(NSValue *v in back.reverseObjectEnumerator)[replacement addObject:v];
    simd_float2 goal=rejoin;
    if(simd_distance_squared(HVec(replacement.lastObject),goal)>.012f*.012f)[replacement addObject:HBox(goal)];
    // Smooth only where the actual verified envelope permits it. Avoid
    // many tiny turns and retain the same dynamic separation.
    for(NSUInteger k=0;k+2<replacement.count;) {
        if(segment(HVec(replacement[k]),HVec(replacement[k+2])))[replacement removeObjectAtIndex:k+1];else k++;
    }
    for(NSUInteger i=1;i<replacement.count;++i) {
        simd_float2 u=HVec(replacement[i-1]),v=HVec(replacement[i]);
        int n=MAX(1,(int)ceilf(simd_distance(u,v)/.16f));
        for(int k=1;k<=n;++k) {
            simd_float2 q=simd_mix(u,v,(float)k/n);
            if([_city blocks:q radius:.24f altitude:[_city surface:q from:nil] travelHeight:nil])return NO;
        }
    }
    NSUInteger seam=replacement.count-1;
    if(partial){[replacement addObject:path.route[join]];seam++;}
    for(NSInteger j=join+1;j<(NSInteger)path.route.count;++j)[replacement addObject:path.route[j]];
    NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodesAt=[NSMutableDictionary dictionary];
    for(NSNumber *k in a.gates)if(k.integerValue>join)gates[@(seam+k.integerValue-join)]=a.gates[k];
    for(NSNumber *k in a.nodesAt)if(k.integerValue>=join)nodesAt[@(seam+k.integerValue-join)]=a.nodesAt[k];
    HPatrol *revised=[HPatrol new];revised.route=replacement.copy;revised.next=1;revised.speed=path.speed;
    a.gates=gates.copy;a.nodesAt=nodesAt.copy;a.retreat=-1;a.blockedAge=0;a.yieldTo=nil;p.patrol=revised;
    return YES;
}

- (BOOL)route:(HWalkAgenda *)a person:(HPerson *)person time:(float)time {
    return [self route:a person:person time:time focus:NULL];
}
- (BOOL)route:(HWalkAgenda *)a person:(HPerson *)person time:(float)time focus:(const simd_float2 *)focus {
    // Compressed daytime circuits vary by person: workers, shoppers, and
    // leisure walkers. Stable home/work targets are assigned on first use.
    static const HWalkPlace jobs[][4]={{HWalkWork,HWalkShop,HWalkWork,HWalkHome},
        {HWalkShop,HWalkTransit,HWalkShop,HWalkHome},{HWalkPark,HWalkShop,HWalkPark,HWalkHome},
        {HWalkWork,HWalkTransit,HWalkHome,HWalkShop}};
    uint32_t seed=Mix((uint32_t)a.seed+a.completedTrips*7919+(uint32_t)(time/90));
    HWalkPlace want=jobs[Mix((uint32_t)a.seed)%4][(a.completedTrips+(Mix((uint32_t)a.seed)>>8))%4];
    NSInteger goal=-1;NSArray *route=nil;NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodesAt=[NSMutableDictionary dictionary];
    for(int attempt=0;attempt<5&&!route;attempt++){
        HWalkPlace kind=focus ? (HWalkPlace)((want+attempt)%5) : (attempt?(HWalkPlace)((seed+attempt)%5):want);
        goal=kind==HWalkHome?a.home:kind==HWalkWork?a.work:-1;
        float distance=goal>=0?simd_distance([self point:(int)goal],person.position):0;
        BOOL eligible=goal>=0&&distance>=24&&distance<=(focus?215:160)&&![self goalOccupied:goal except:a];
        // A known home/work remains its real address. If that particular trip
        // would move away from the neighborhood, another suitable resident can
        // be promoted instead; never rewrite the saved address to fill a quota.
        if(focus&&goal>=0&&(!eligible||WalkEntry(person.position,[self point:(int)goal],*focus,60)>100))continue;
        if(!eligible)goal=[self choose:kind from:a.current seed:seed+attempt focus:focus];
        if(goal<0)continue;
        [gates removeAllObjects];[nodesAt removeAllObjects];route=[self path:(int)a.current to:(int)goal gates:gates nodesAt:nodesAt];
        if(route&&focus&&!NeighborhoodTrip(route,1,person.position,*focus))route=nil;
        if(route){a.destination=kind;if(kind==HWalkHome&&a.home<0)a.home=goal;if(kind==HWalkWork&&a.work<0)a.work=goal;}
    }
    // Quiet blocks may lack commercial addresses. Choose a distant real
    // footway node instead, never a fabricated shop or repeated short patrol.
    if(!route&&focus){
        NSUInteger streets=0,active=0;
        for(HPerson *walker in _activePeople)if(walker.agenda){active++;streets+=walker.agenda.destination==HWalkStreet;}
        if(streets*5>active*2)return NO; // keep the majority on typed visits
    }
    if(!route) {
        const int *roots=_components.bytes; int n=(int)(_nodes.length/sizeof(simd_float2)); float best=INFINITY;
        for(int i=0;i<n;i++)if(roots[i]==roots[a.current]) {
            simd_float2 destination=[self point:i];
            float d=simd_distance(destination,person.position); if(d<30||d>125)continue;
            // A leisure/street journey still ends on the real interconnected
            // footway, not at a fictitious shop or arbitrary world position.
            if(focus&&simd_distance(destination,*focus)>43)continue;
            if([self goalOccupied:i except:a])continue;
            float rank=(Mix(seed^(uint32_t)i)%1000)/1000.f+fabsf(d-65)/65;
            if(focus)rank+=simd_distance(destination,*focus)/50.f;
            if(rank<best){best=rank;goal=i;}
        }
        if(best<INFINITY){[gates removeAllObjects];[nodesAt removeAllObjects];route=[self path:(int)a.current to:(int)goal gates:gates nodesAt:nodesAt];a.destination=HWalkStreet;}
        if(focus&&(!route||!NeighborhoodTrip(route,1,person.position,*focus)))return NO;
    }
    if(!route){a.dwelling=YES;a.dwellUntil=time+5+(seed%7);person.speed=0;return NO;}
    a.goal=goal;a.gates=gates.copy;a.nodesAt=nodesAt.copy;a.dwelling=NO;a.retreat=-1;a.blockedAge=0;a.yieldTo=nil;
    HPatrol *path=[HPatrol new];path.route=route;path.next=1;path.speed=1.28f+(Mix((uint32_t)a.seed)%7)*.09f;
    path.waiting=a.gates[@1]!=nil;path.crossing=a.gates[@1];person.patrol=path;
    return YES;
}
// A driver leaving a stationary car joins the same verified footway
// graph through a short surveyed connector. This rare operation does not
// add another permanent latent resident or teleport to a sidewalk node.
- (BOOL)routeDisplacedPerson:(HPerson *)person destination:(NSValue *)destination
                        time:(float)time clear:(BOOL (^)(simd_float2))clear {
    const simd_float2 *points=_nodes.bytes;
    const uint32_t *offsets=_offsets.bytes;
    const HWalkEdge *edges=_edges.bytes;
    const int *roots=_components.bytes;
    int count=(int)(_nodes.length/sizeof(*points));
    int bestNodes[3]={-1,-1,-1};
    float gaps[3]={81,81,81};
    for(int node=0;node<count;++node) {
        float gap=simd_distance_squared(person.position,points[node]);
        if(gap>=gaps[2]||offsets[node]==offsets[node+1])continue;
        BOOL zebra=NO;
        for(uint32_t j=offsets[node];j<offsets[node+1];++j)zebra|=edges[j].crossing>=0;
        if(zebra)continue; // do not enter at a crosswalk gate from mid-lane
        int k=2;while(k>0&&gap<gaps[k-1]){gaps[k]=gaps[k-1];bestNodes[k]=bestNodes[k-1];--k;}
        gaps[k]=gap;bestNodes[k]=node;
    }
    for(int option=0;option<3;++option) {
        int node=bestNodes[option];
        if(node<0)break;
        simd_float2 point=points[node];
        int samples=MAX(1,(int)ceilf(sqrtf(gaps[option])/.25f));
        BOOL reachable=YES;
        for(int i=1;i<=samples;++i) {
            simd_float2 q=simd_mix(person.position,point,(float)i/samples);
            if(!clear(q)||[_city blocks:q radius:.24f altitude:[_city surface:q from:nil] travelHeight:nil]){reachable=NO;break;}
        }
        if(!reachable)continue;
        HWalkAgenda *agenda=[HWalkAgenda new];
        agenda.network=self;agenda.seed=--_nextDisplacedSeed;agenda.transient=YES;
        agenda.current=agenda.lastNode=node;agenda.home=agenda.work=agenda.retreat=-1;

        // Prefer a real typed footway destination near the driver's
        // intended vehicle destination; otherwise pick an ordinary trip.
        NSArray *planned=nil;
        if(destination) {
            const HWalkStop *places=_places.bytes;
            int goal=-1;float best=25;HWalkPlace kind=HWalkStreet;
            simd_float2 desired=HVec(destination);
            for(NSUInteger i=0;i<_places.length/sizeof(*places);++i) {
                HWalkStop place=places[i];
                if(roots[place.node]!=roots[node]||[self goalOccupied:place.node except:agenda])continue;
                float to=simd_distance(point,points[place.node]),gap=simd_distance(desired,points[place.node]);
                if(to<12||to>160||gap>=best)continue;
                best=gap;goal=place.node;kind=place.kind;
            }
            if(goal>=0) {
                NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
                planned=[self path:node to:goal gates:gates nodesAt:nodes];
                if(planned) {
                    agenda.goal=goal;agenda.destination=kind;agenda.gates=gates.copy;agenda.nodesAt=nodes.copy;
                    HPatrol *path=[HPatrol new];path.route=planned;path.next=1;path.speed=1.35f;
                    path.crossing=agenda.gates[@1];path.waiting=path.crossing!=nil;person.patrol=path;
                }
            }
        }
        if(!planned && ![self route:agenda person:person time:time]) {person.patrol=nil;continue;}
        // Prepend the validated connector; shift graph/signal indices by
        // one without changing the route's actual goal or start location.
        HPatrol *path=person.patrol;
        if(simd_distance(person.position,point)>.012f) {
            path.route=[@[HBox(person.position)] arrayByAddingObjectsFromArray:path.route];
            NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
            for(NSNumber *index in agenda.gates)gates[@(index.unsignedIntegerValue+1)]=agenda.gates[index];
            for(NSNumber *index in agenda.nodesAt)nodes[@(index.unsignedIntegerValue+1)]=agenda.nodesAt[index];
            nodes[@1]=@(node);
            agenda.gates=gates.copy;agenda.nodesAt=nodes.copy;
            path.next=1;path.crossing=nil;path.waiting=NO;
        }
        person.agenda=agenda;
        return YES;
    }
    return NO;
}

// Cold walkers occupy no scene nodes or per-frame updates. Remember the
// last graph node, active destination, home/work and completion estimate;
// a trip can finish analytically while its owner is outside simulation.
- (void)retire:(HPerson *)person time:(float)time {
    HWalkAgenda *a=person.agenda;HPatrol *path=person.patrol;
    if(a.transient)return;
    float remaining=0;BOOL pending=!a.dwelling&&path!=nil;
    if(pending){
        simd_float2 last=person.position;
        for(NSInteger j=path.next;j<(NSInteger)path.route.count;j++){
            simd_float2 next=HVec(path.route[j]);remaining+=simd_distance(last,next);last=next;
        }
    }
    HRemoteWalker state={(int)a.lastNode,(int)a.goal,(int)a.home,(int)a.work,(int)a.destination,
         (uint32_t)a.completedTrips,pending?time+remaining/fmaxf(1,path.speed)+(path.waiting?8:0):fmaxf(time,a.dwellUntil),pending,a.dwelling};
    _remote[@(a.seed)]=[NSValue valueWithBytes:&state objCType:@encode(HRemoteWalker)];
}
- (HRemoteWalker)state:(NSNumber *)seed time:(float)time {
    HRemoteWalker state={seed.intValue,-1,-1,-1,HWalkStreet,0,0,NO,NO};
    NSValue *stored=_remote[seed];
    if(stored){[stored getValue:&state size:sizeof(state)];
        if(state.pending&&time>=state.arrival){state.node=state.goal;state.pending=NO;state.trips++;
            state.dwelling=YES;state.arrival+=14+(Mix(seed.intValue+state.trips)%12);}
        if(state.dwelling&&time>=state.arrival)state.dwelling=NO;
    }
    return state;
}
- (simd_float2)spawnPoint:(NSNumber *)seed time:(float)time {
    return [self point:[self state:seed time:time].node];
}
- (BOOL)goalOccupied:(NSInteger)goal except:(HWalkAgenda *)agenda {
    for(HPerson *person in _activePeople)if(person.agenda&&person.agenda!=agenda&&person.agenda.goal==goal)return YES;
    return NO;
}
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point {
    float best=.64f*.64f;HPerson *result=nil;
    for(HPerson *other in _activePeople) {
        if(other==person||other.activity!=HActivityOnFoot)continue;
        float d=simd_distance_squared(other.position,point);
        // Existing intrusion must allow a step that actually separates the
        // pair instead of freezing both in contact.
        if(d<best&&d<simd_distance_squared(other.position,person.position)+.0001f){best=d;result=other;}
    }
    return result;
}
// Shortest distances *along the connected footway graph* from the current
// neighborhood to the activation ring. A straight-line close seed on the
// wrong side of a wall need not have an inbound walk at all.
- (NSData *)distancesToNeighborhood:(simd_float2)focus {
    const simd_float2 *points=_nodes.bytes;const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    int n=(int)(_nodes.length/sizeof(*points));
    NSMutableData *data=[NSMutableData dataWithLength:n*sizeof(float)],*heap=[NSMutableData data];
    float *d=data.mutableBytes;
    for(int i=0;i<n;++i) {
        d[i]=INFINITY;
        if(simd_distance_squared(points[i],focus)<=52*52){d[i]=0;Push(heap,(HWalkQueue){i,0});}
    }
    while(heap.length) {
        HWalkQueue q=Pop(heap);if(q.score>d[q.node])continue;
        for(uint32_t j=off[q.node];j<off[q.node+1];++j) {
            HWalkEdge e=edges[j];float candidate=q.score+e.cost;
            if(candidate>=d[e.to]||candidate>115)continue;
            d[e.to]=candidate;Push(heap,(HWalkQueue){e.to,candidate});
        }
    }
    return data;
}
// More people around commercial, transit and public gathering points;
// quiet residential districts do not artificially look like a shopping mall.
static int Sector(simd_float2 delta) {
    return ((int)floorf((atan2f(delta.y,delta.x)+M_PI)*(4/M_PI)))&7;
}
- (void)populate:(NSMutableArray<HPerson *> *)people near:(simd_float2)point initial:(BOOL)initial time:(float)time {
    _activePeople=people;
    // Anticipate the upcoming neighborhood while driving. The actual eye
    // distance always governs promotion/retirement; only destination scoring
    // uses this bounded look-ahead. Ignore discontinuous test relocations.
    simd_float2 neighborhood=point;
    float elapsed=time-_populationTime;
    if(!initial&&_hasPopulationFocus&&elapsed>.1f&&elapsed<=4.f) {
        simd_float2 delta=point-_populationFocus;float movement=simd_length(delta);
        if(movement>1&&movement<=elapsed*19)neighborhood+=delta*fminf(2,55/movement);
    }
    _populationFocus=point;_populationTime=time;_hasPopulationFocus=YES;
    NSUInteger busy=0; const HWalkStop *stops=_places.bytes;
    for(NSUInteger i=0;i<_places.length/sizeof(*stops);i++)
        if(stops[i].kind!=HWalkHome&&simd_distance_squared([self point:stops[i].node],point)<85.f*85.f)busy++;
    const NSUInteger cap=busy>10?138:116;
    NSUInteger nearTarget=busy>10?76:49,midTarget=busy>10?38:40;
    NSMutableSet *active=[NSMutableSet set],*retired=[NSMutableSet set];
    NSMutableArray *far=[NSMutableArray array];
    NSUInteger bands[3]={},sectors[8]={};
    for(NSInteger j=(NSInteger)people.count-1;j>=0;j--){
        HPerson *p=people[j]; if(!p.agenda)continue;
        float d=simd_distance(p.position,point);
        if(d>154){[self retire:p time:time];[retired addObject:@(p.agenda.seed)];[people removeObjectAtIndex:j];}
        else {
            [active addObject:@(p.agenda.seed)];bands[d<64?0:d<106?1:2]++;sectors[Sector(p.position-point)]++;
            if(d>90&&(p.agenda.dwelling||!NeighborhoodTrip(p.patrol.route,p.patrol.next,p.position,neighborhood)))[far addObject:p];
        }
    }
    // A dense cluster must not follow the player hundreds of metres behind.
    // Trim only beyond the 64m render radius plus a large hysteresis margin.
    if(!initial&&active.count>cap-18&&bands[0]<nearTarget/2) {
        [far sortUsingComparator:^NSComparisonResult(HPerson *a,HPerson *b){
            float x=simd_distance_squared(a.position,point),y=simd_distance_squared(b.position,point);
            return x>y?NSOrderedAscending:x<y?NSOrderedDescending:NSOrderedSame;
        }];
        for(HPerson *p in far){
            if(active.count<=cap-22)break;
            float d=simd_distance(p.position,point);
            bands[d<106?1:2]--;sectors[Sector(p.position-point)]--;
            [self retire:p time:time];[active removeObject:@(p.agenda.seed)];
            [retired addObject:@(p.agenda.seed)];[people removeObjectIdenticalTo:p];
        }
    }
    if(active.count>=cap)return;
    NSData *reach=initial?nil:[self distancesToNeighborhood:neighborhood];const float *distanceAlong=reach.bytes;
    NSMutableArray *buckets=[NSMutableArray array];
    for(int i=0;i<24;i++)[buckets addObject:[NSMutableArray array]];
    for(NSNumber *seed in _seeds){
        if([active containsObject:seed]||[retired containsObject:seed])continue;
        HRemoteWalker state=[self state:seed time:time];
        simd_float2 here=[self point:state.node];float d=simd_distance(point,here);
        if(d>148 || d<(initial?2:76))continue;
        if(!initial&&state.dwelling&&simd_distance(here,neighborhood)>60)continue;
        if(!initial&&state.pending&&WalkEntry(here,[self point:state.goal],neighborhood,65)>100)continue;
        int band=d<64?0:d<106?1:2;[buckets[band*8+Sector(here-point)] addObject:seed];
    }
    for(NSMutableArray *candidates in buckets)
        [candidates sortUsingComparator:^NSComparisonResult(NSNumber *a,NSNumber *b){
            float x=simd_distance([self spawnPoint:a time:time],point),y=simd_distance([self spawnPoint:b time:time],point);
            // Avoid retrying the same impossible routes every population pass.
            if(!initial){uint32_t epoch=(uint32_t)(time/3);x=fminf(distanceAlong[[self state:a time:time].node],150+x*.1f)+(Mix(a.intValue^epoch)%100)*.09f;y=fminf(distanceAlong[[self state:b time:time].node],150+y*.1f)+(Mix(b.intValue^epoch)%100)*.09f;}
            return x<y?NSOrderedAscending:x>y?NSOrderedDescending:[a compare:b];
        }];
    NSArray *cast=HCivilianCast();
    NSUInteger budget=initial?cap*2:20,cursor[24]={};
    while(active.count<cap&&budget){
        NSInteger selected=-1;float rank=INFINITY;
        for(int i=0;i<24;i++){
            int band=i/8,sector=i%8;
            if(cursor[i]>=[buckets[i] count])continue;
            if(initial&&((band==0&&bands[0]>=nearTarget)||(band==1&&bands[1]>=midTarget)))continue;
            // Keep the near/mid bands full during initial loading and spread
            // subsequent activation around under-served compass sectors.
            float cost=sectors[sector]*2.f+band*14.f;
            if(!initial)cost=sectors[sector]*.6f+fminf(distanceAlong[[self state:buckets[i][cursor[i]] time:time].node],170)*.4f;
            if(cost<rank){rank=cost;selected=i;}
        }
        if(selected<0)break;
        NSNumber *seed=buckets[selected][cursor[selected]++];
        HRemoteWalker state=[self state:seed time:time];simd_float2 here=[self point:state.node];BOOL occupied=NO;
        BOOL inbound=!initial&&isfinite(distanceAlong[state.node]);
        if(!initial&&!inbound&&active.count>=cap-22)continue;
        if([_city blocks:here radius:.24f altitude:[_city surface:here from:nil] travelHeight:nil])continue;
        NSMutableSet *nearCast=[NSMutableSet set];
        for(HPerson *other in people)if(other.activity==HActivityOnFoot){
            float d=simd_distance_squared(other.position,here);
            if(d<2.1f*2.1f){occupied=YES;break;}
            if(d<9.f*9.f)[nearCast addObject:other.appearance];
        }
        if(occupied) continue;
        NSString *appearance=_appearances[seed];uint32_t mix=Mix(seed.intValue);
        if(!appearance) {
            for(NSUInteger i=0;i<cast.count;i++){
                NSString *candidate=cast[(mix+i)%cast.count];
                if(![nearCast containsObject:candidate]){appearance=candidate;break;}
            }
            if(!appearance)appearance=cast[mix%cast.count];
        }
        HWalkAgenda *agenda=[HWalkAgenda new];agenda.network=self;agenda.seed=seed.integerValue;
        agenda.retreat=-1;agenda.current=agenda.lastNode=state.node;agenda.goal=state.goal;
        agenda.home=state.home;agenda.work=state.work;agenda.completedTrips=state.trips;
        if(initial){
            if(agenda.home<0)agenda.home=[self choose:HWalkHome from:agenda.current seed:mix];
            if(agenda.work<0)agenda.work=[self choose:HWalkWork from:agenda.current seed:Mix(seed.intValue+41)];
        }
        HPerson *person=[[HPerson alloc]initWithID:[NSString stringWithFormat:@"resident-%@",seed]
            position:here yaw:0 appearance:appearance];
        person.agenda=agenda;budget--;
        BOOL continued=NO;
        if(state.pending&&state.goal!=state.node&&![self goalOccupied:state.goal except:agenda]) {
            NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
            NSArray *route=[self path:state.node to:state.goal gates:gates nodesAt:nodes];
            if(route&&(initial||NeighborhoodTrip(route,1,here,neighborhood))) {
                HPatrol *path=[HPatrol new];path.route=route;path.next=1;path.speed=1.28f+(mix%7)*.09f;
                path.crossing=gates[@1];path.waiting=path.crossing!=nil;person.patrol=path;
                agenda.destination=state.kind;agenda.gates=gates;agenda.nodesAt=nodes;continued=YES;
            }
        }
        if(state.pending&&!continued)continue; // do not replace a preserved journey
        if(state.dwelling&&!state.pending){
            agenda.dwelling=YES;agenda.dwellUntil=state.arrival;agenda.destination=state.kind;
        } else {
            if(!continued){
                BOOL planned=[self route:agenda person:person time:time focus:inbound?&neighborhood:NULL];
                // Keep some background journeys as well as arriving ones, but
                // reserve the last 22 slots for people actually approaching.
                if(!planned&&inbound&&active.count<cap-22)planned=[self route:agenda person:person time:time];
                if(!planned)continue;
            }
            if(!person.patrol)continue;
            person.yaw=HBearing(HVec(person.patrol.route[1])-here);
        }
        if(agenda.home<0)agenda.home=[self choose:HWalkHome from:agenda.current seed:mix];
        if(agenda.work<0)agenda.work=[self choose:HWalkWork from:agenda.current seed:Mix(seed.intValue+41)];
        _appearances[seed]=appearance;
        [people addObject:person];[active addObject:seed];bands[selected/8]++;sectors[selected%8]++;
    }
}

@end

@implementation HWalkAgenda
// Wait on the same surveyed route; release hysteresis prevents repeated
// head/body turns for a vehicle hovering near the contact envelope.
- (BOOL)yieldForTraffic:(HWalkTrafficCheck)traffic person:(HPerson *)p next:(simd_float2)next
           crossingStart:(BOOL)crossing dt:(float)dt time:(float)time {
    if (!traffic) return NO;
    simd_float2 hazard;
    if (traffic(p.position,next,crossing,&hazard)) {
        if(!self.trafficHolding||simd_distance(hazard,self.trafficPoint)>.4f){
            self.trafficSince=time;self.trafficPoint=hazard;
        }
        self.trafficHolding=YES;
        self.trafficYieldUntil=time+.30f;
        p.speed=0;
        if (simd_distance_squared(hazard,p.position)>.0001f) [p turnToward:HBearing(hazard-p.position) dt:dt];
        float patience=3.0f+(Mix((uint32_t)self.seed)%100)*.01f;
        if(!crossing && time-self.trafficSince>=patience && time>=self.trafficRetryAt){
            self.trafficRetryAt=time+10;
            if([self.network trafficDetour:self person:p time:time])self.trafficHolding=NO;
        }
        return YES;
    }
    if(time<self.trafficYieldUntil){p.speed=0;return YES;}
    self.trafficHolding=NO;
    return NO;
}

- (void)follow:(HPerson *)p dt:(float)dt time:(float)time {
    [self follow:p dt:dt time:time traffic:nil];
}

- (void)follow:(HPerson *)p dt:(float)dt time:(float)time traffic:(HWalkTrafficCheck)traffic {
    if(self.dwelling || !p.patrol) {
        p.speed=0; if(time<self.dwellUntil)return;
        [self.network route:self person:p time:time];return;
    }
    HPatrol *path=p.patrol;
    // A lower-priority traveller yields along the exact path already taken
    // on an isolated narrow segment. This never steps into an untested lane.
    if(self.retreat>=0) {
        HPerson *other=self.yieldTo;
        simd_float2 target=HVec(path.route[self.retreat]),delta=target-p.position;
        float remain=simd_length(delta);
        if(remain<.06f){
            if(!other||simd_distance(other.position,p.position)>2.35f) {
                path.next=MIN(self.retreat+1,(NSInteger)path.route.count-1);
                path.crossing=self.gates[@(path.next)];path.waiting=path.crossing!=nil;
                self.retreat=-1;self.blockedAge=0;self.yieldTo=nil;return;
            }
            if(self.retreat==0||self.gates[@(self.retreat)]!=nil){
                // No passing bay remains. Wait at this exact verified
                // point; it may be a mid-edge bypass origin, not a graph
                // node. Never mark an uncompleted trip complete or
                // synthesize a route from a stale graph anchor.
                p.speed=0;
                [self.network passBlockage:self person:p time:time];
                return;
            }
            self.retreat--;return;
        }
        float turn=HBearing(delta);
        float step=fminf(remain,.85f*dt);simd_float2 next=p.position+simd_normalize(delta)*step;
        if([self yieldForTraffic:traffic person:p next:next crossingStart:NO dt:dt time:time])return;
        [p turnToward:turn dt:dt];
        if(fabsf(HShortAngle(turn-p.yaw))>.25f || [self.network blocker:p at:next]){p.speed=0;if(self.blockedAge>1.5f)[self.network passBlockage:self person:p time:time];return;}
        p.speed=step/dt;p.position=next;return;
    }
    // Finish at each actual surveyed waypoint. Turn smoothly without
    // cutting a corner through a wall/fixture or sliding backward.
    simd_float2 delta=HVec(path.route[path.next])-p.position;float remain=simd_length(delta);
    if(remain<.035f) {
        NSNumber *node=self.nodesAt[@(path.next)];if(node)self.lastNode=node.integerValue;
        if(path.next+1>=(NSInteger)path.route.count) {
            self.current=self.lastNode=self.goal;self.completedTrips++;self.dwelling=YES;
            static const float pauses[]={16,12,22,18,14,7};
            self.dwellUntil=time+pauses[self.destination]+(Mix((uint32_t)self.seed+(uint32_t)self.completedTrips)%10);
            p.speed=0;return;
        }
        path.next++;path.crossing=self.gates[@(path.next)];path.waiting=path.crossing!=nil;
        delta=HVec(path.route[path.next])-p.position;remain=simd_length(delta);
    }
    if(remain<.001f){p.speed=0;return;}
    float bearing=HBearing(delta);
    float step=fminf(remain,path.speed*dt);simd_float2 next=p.position+simd_normalize(delta)*step;
    if([self yieldForTraffic:traffic person:p next:next crossingStart:path.waiting dt:dt time:time])return;
    [p turnToward:bearing dt:dt];
    if(path.waiting&&![path.crossing allowsWalkingAt:time]) {p.speed=0;return;}
    if(fabsf(HShortAngle(bearing-p.yaw))>.23f){p.speed=0;return;}
    HPerson *other=[self.network blocker:p at:next];
    if(other) {
        p.speed=0;self.blockedAge+=dt;
        if(self.blockedAge>.85f&&[self.network passBlockage:self person:p time:time])return;
        if(self.blockedAge>4 && time>=self.pedestrianRerouteAt) {
            simd_float2 back=HVec(path.route[path.next-1])-p.position;
            if(simd_length_squared(back)>.04f && ![self.network blocker:p at:p.position+simd_normalize(back)*.35f]) {
                self.pedestrianRerouteAt=time+7;
                if([self.network trafficDetour:self person:p time:time])return;
            }
        }
        BOOL opposing=simd_dot(HForward(other.yaw),HForward(p.yaw))<-.4f;
        // Stable priority, not two walkers dithering at random. If the
        // other traveller is a mission character, ambient walkers yield.
        BOOL lower=(!other.agenda || self.seed>other.agenda.seed);
        if(self.blockedAge>.85f && opposing && lower && !other.agenda.yieldTo && !path.crossing && !path.waiting) {
            self.retreat=path.next-1;self.yieldTo=other;
        }
        return;
    }
    path.waiting=NO;self.blockedAge=0;
    p.speed=step/dt;p.position=next;
}
@end
