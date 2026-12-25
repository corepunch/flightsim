#import "Harbor.h"

// Immutable sparse graph. Pedestrian geometry is cooked from clear footways,
// not road centerlines. Whole zebra traversals own their signal controller.
typedef struct { uint32_t to; int32_t crossing; float cost; uint8_t lanes; } HWalkEdge;
typedef struct { int32_t node,kind; float facing; BOOL waiting; simd_float2 target; } HWalkStop;
typedef struct { int node; float score; } HWalkQueue;
enum { HWalkPlaceCellSize=128, HWalkPlaceGridMax=65536 };
static int HWalkPlaceCell(float value,float low,int limit) {
    float index=floorf((value-low)/HWalkPlaceCellSize);
    if(index<=0)return 0;
    if(index>=limit-1)return limit-1;
    return (int)index;
}


typedef struct {simd_float2 center;float radius;} HLandingRoom;
enum {HLandingRoomsPerNode=4,HLocalLandingRoomLimit=64};

typedef struct { simd_float2 from,to; uint8_t result; } HWalkProof;
enum {HWalkProofCount=32768};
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
// Packed node indices are transient graph addresses. Stable random draws
// depend on actual millimetre-quantized survey coordinates instead.
static uint32_t SpatialRandom(simd_float2 point) {
    uint32_t x=(uint32_t)(int64_t)llround((double)point.x*1000);
    uint32_t z=(uint32_t)(int64_t)llround((double)point.y*1000);
    return Mix(x^Mix(z^0x9e3779b9u));
}
static BOOL SpatialBefore(simd_float2 a,simd_float2 b) {
    return a.x<b.x||(a.x==b.x&&a.y<b.y);
}
// Sample only at the start of a new trip. The same role and random draw
// belong to a resident for that trip, not to the render frame or camera.
typedef struct {
    float legacy,weights[5];
} HWalkPreference;
typedef struct { HWalkPlace kinds[6]; int count; bool legacy; } HWalkPlan;

static float HWalkHour(double hour) {
    if(!isfinite(hour))return 12;
    hour=fmod(hour,24.);
    return (float)(hour<0?hour+24:hour);
}
static float HWalkSmooth(float x) { return x*x*(3-2*x); }

// Weights are a plausible local schedule, not claimed demographic data.
// Noon is EXACTLY the historical deterministic role circuit; around noon
// smooth interpolation gradually returns to commute/evening preferences.
static HWalkPreference HWalkPreferences(float hour,uint32_t role) {
    static const struct {float hour;HWalkPreference p;} keys[]={
        {0,  {0.0f,{.76f,.03f,.06f,.03f,.12f}}},
        {5,  {.05f,{.30f,.05f,.37f,.07f,.21f}}},
        {8,  {.10f,{.10f,.12f,.46f,.08f,.24f}}},
        {12, {1.0f,{.12f,.36f,.25f,.19f,.08f}}},
        {16, {.35f,{.22f,.25f,.20f,.14f,.19f}}},
        {19, {.10f,{.58f,.12f,.07f,.10f,.13f}}},
        {22, {0.0f,{.74f,.05f,.08f,.03f,.10f}}},
        {24, {0.0f,{.76f,.03f,.06f,.03f,.12f}}}
    };
    float h=HWalkHour(hour);
    int i=0;
    while(i+2<(int)(sizeof(keys)/sizeof(*keys)) && h>=keys[i+1].hour)++i;
    float t=HWalkSmooth((h-keys[i].hour)/(keys[i+1].hour-keys[i].hour));
    HWalkPreference result={0};
    result.legacy=keys[i].p.legacy+(keys[i+1].p.legacy-keys[i].p.legacy)*t;
    static const float roleBias[4][5]={
        {1.f,.85f,1.4f,.8f,1.15f}, // worker
        {1.f,1.65f,.7f,1.f,1.15f}, // shopper
        {1.f,1.f,.6f,1.8f,.85f}, // leisure
        {1.f,.9f,1.25f,.8f,1.3f} // commuter
    };
    for(int k=0;k<5;++k)
        result.weights[k]=(keys[i].p.weights[k]+(keys[i+1].p.weights[k]-keys[i].p.weights[k])*t)*roleBias[role%4][k];
    return result;
}

static float HWalkUnit(uint32_t hash) {
    // All values in [0,1); avoid rounding 0xffffffff to 1 in float.
    return (float)(hash>>8) * (1.f/16777216.f);
}

static HWalkPlan HWalkPlanKinds(uint32_t resident,uint32_t trips,uint32_t routeSeed,float hour,bool focused) {
    // Preserve the exact old role/phase circuit, including its initial
    // five attempt slots (and their seed increments) whenever selected.
    static const HWalkPlace jobs[][4]={{HWalkWork,HWalkShop,HWalkWork,HWalkHome},
        {HWalkShop,HWalkTransit,HWalkShop,HWalkHome},{HWalkPark,HWalkShop,HWalkPark,HWalkHome},
        {HWalkWork,HWalkTransit,HWalkHome,HWalkShop}};
    uint32_t identity=Mix(resident);
    uint32_t tripKey=Mix(resident ^ (trips*7919u) ^ 0x9e3779b9u);
    HWalkPreference p=HWalkPreferences(hour,identity%4);
    HWalkPlan plan={0};
    plan.legacy=HWalkUnit(Mix(tripKey^0x85ebca6bu))<p.legacy;
    uint32_t used=0;
    if(plan.legacy) {
        HWalkPlace want=jobs[identity%4][(trips+(identity>>8))%4];
        for(int i=0;i<5;++i){
            HWalkPlace k=focused?(HWalkPlace)((want+i)%5):(i?(HWalkPlace)((routeSeed+i)%5):want);
            plan.kinds[plan.count++]=k;used|=1u<<k;
        }
        // The historical non-focused fallback can repeat the preferred
        // kind and omit one real type. Retain all original attempts; try
        // the missing type only after those have genuinely failed,
        // except exact fixed noon which is a reproducible legacy baseline.
        if(HWalkHour(hour)!=12.f)
            for(int k=0;k<5;++k)if(!(used&(1u<<k)))plan.kinds[plan.count++]=(HWalkPlace)k;
        return plan;
    }
    // Weighted sampling without replacement. A district missing one
    // destination class still tries each of the other actual types, with
    // no fabricated address, route, or special off-hours spawn.
    for(int i=0;i<5;++i){
        float total=0;
        for(int k=0;k<5;++k)if(!(used&(1u<<k)))total+=p.weights[k];
        float draw=HWalkUnit(Mix(tripKey^((uint32_t)(i+1)*0xc2b2ae35u)))*total;
        int choice=-1;
        for(int k=0;k<5;++k)if(!(used&(1u<<k))){
            choice=k;
            if(draw<p.weights[k])break;
            draw-=p.weights[k];
        }
        plan.kinds[plan.count++]=(HWalkPlace)choice;used|=1u<<choice;
    }
    return plan;
}

static uint32_t Read32(const uint8_t **p) { uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v); }
static float ReadFloat(const uint8_t **p) {uint32_t bits=Read32(p);float v;memcpy(&v,&bits,4);return v;}
static BOOL Index(id value,int limit,int *out) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    double v=[value doubleValue];
    if (!isfinite(v) || v<0 || v>=limit || v!=floor(v)) return NO;
    *out=(int)v; return YES;
}
typedef struct { HWalkQueue *q; NSUInteger count,capacity; } HWalkHeap;
static void Push(HWalkHeap *heap,NSMutableData *storage,HWalkQueue item) {
    // Reuse high-water capacity. Ordinary queue operations touch only
    // the C array; growth is rare and retains the exact binary heap order.
    if(heap->count==heap->capacity) {
        heap->capacity*=2;
        storage.length=heap->capacity*sizeof(item);
        heap->q=storage.mutableBytes;
    }
    NSUInteger i=heap->count++;HWalkQueue *q=heap->q;
    while(i) { NSUInteger p=(i-1)/2; if(q[p].score<=item.score) break; q[i]=q[p]; i=p; }
    q[i]=item;
}
static HWalkQueue Pop(HWalkHeap *heap) {
    HWalkQueue *q=heap->q,out=q[0]; NSUInteger n=--heap->count;
    HWalkQueue last=q[n]; NSUInteger i=0;
    while(2*i+1<n) {NSUInteger j=2*i+1;if(j+1<n&&q[j+1].score<q[j].score) j++;
        if(q[j].score>=last.score) break;q[i]=q[j];i=j;}
    if(n) q[i]=last;
    return out;
}

@interface HBenchAnchor : NSObject
@property(nonatomic) NSUInteger fixture;
@property(nonatomic) simd_float3 center;
@property(nonatomic) float yaw;
@property(nonatomic) simd_float2 leaf;
- (simd_float2)point:(simd_float2)local;
@end
@implementation HBenchAnchor
- (simd_float2)point:(simd_float2)local {
    float c=cosf(self.yaw),s=sinf(self.yaw);
    return self.center.xz+(simd_float2){c*local.x+s*local.y,-s*local.x+c*local.y};
}
@end

typedef NS_ENUM(NSInteger,HBenchStage){HBenchApproach,HBenchAlign,HBenchRecorded,HBenchReturn};
@interface HBenchVisit : NSObject
@property(nonatomic,strong) HBenchAnchor *anchor;
@property(nonatomic,strong) HBenchMotion *motion;
@property(nonatomic) HBenchStage stage;
@property(nonatomic) float frame;
@property(nonatomic) BOOL leaving;
@end
@implementation HBenchVisit
@end

@implementation HWalkTransitOffer
- (float)datedRideSeconds {
    if(_rideForecast){_rideSeconds=_rideForecast();_rideForecast=nil;}return _rideSeconds;
}
- (instancetype)datedAt:(float)time {
    HWalkTransitOffer *copy=[HWalkTransitOffer new]; copy.vehicle=self.vehicle;copy.serviceNumber=self.serviceNumber;
    copy.origin=self.origin;copy.destination=self.destination;copy.alternateOrigin=self.alternateOrigin;
    copy.alightingIndex=self.alightingIndex;copy.rideSeconds=self.rideSeconds;copy.commuteOnly=self.commuteOnly;copy.arrival=time;return copy;
}
- (BOOL)servesSameLegAs:(HWalkTransitOffer *)other {
    if(!other||!self.origin||!self.destination||![self.origin isEqual:other.origin]||
       ![self.destination isEqual:other.destination])return NO;
    // A public service ticket is for this directed authored leg, not a
    // chassis. Never equate two missing service labels from unknown lines.
    if(self.serviceNumber.length||other.serviceNumber.length)
        return self.serviceNumber.length&&[self.serviceNumber isEqualToString:other.serviceNumber];
    return self.vehicle.length&&[self.vehicle isEqualToString:other.vehicle];
}
@end

typedef NS_ENUM(int, HCommutePhase) { HCommuteNone,HCommuteAccess,HCommutePlatform,HCommuteEgress };
@interface HWalkAgenda ()
@property(nonatomic) HCommutePhase commutePhase;
@property(nonatomic,copy) NSArray<NSValue *> *commuteEgressRoute;
@property(nonatomic,copy) NSDictionary *commuteEgressGates,*commuteEgressNodes;
@property(nonatomic,strong,nullable) NSNumber *farStation; // public access intent; never a curb reservation
@property(nonatomic,strong,nullable) NSNumber *commuteAddress; // final social goal, never a waiting place
@property(nonatomic) HWalkPlace commutePurpose;
@property(nonatomic) float commuteRetryAfter;
@property(nonatomic,readwrite) NSUInteger completedTrips;
@property(nonatomic,readwrite) HWalkPlace destination;
@property(nonatomic,readwrite) float dwellUntil;
@property(nonatomic,readwrite) NSInteger seed;
@property(nonatomic,weak) HWalkNetwork *network;
@property(nonatomic) NSInteger current,goal,home,work,lastNode;
@property(nonatomic) BOOL dwelling, transient, visiting;
@property(nonatomic) BOOL benchAttempted;
@property(nonatomic,strong) HBenchVisit *benchVisit;
@property(nonatomic,strong,nullable) HWalkTransitOffer *transitOffer,*intendedTransitLeg; // intent is not a forecast or a seat
@property(nonatomic) float visitStartedAt;
@property(nonatomic) BOOL hasVisitStart;
@property(nonatomic) float visitDuration,visitFacing;
@property(nonatomic) float pedestrianRetryAt, pedestrianRerouteAt, crossingRetryAt;
@property(nonatomic) float blockedAge, trafficYieldUntil, trafficSince, trafficRetryAt;
@property(nonatomic) BOOL trafficHolding;
@property(nonatomic) simd_float2 trafficPoint;
@property(nonatomic) NSInteger retreat;
@property(nonatomic,weak) HPerson *yieldTo;
@property(nonatomic) NSDictionary<NSNumber *,id<HSignal>> *gates;
@property(nonatomic) NSDictionary<NSNumber *,NSNumber *> *nodesAt;
- (uint32_t)randomIdentity;
@end

@interface HWalkNetwork ()
- (void)preparePlaceIndex;
- (uint32_t)randomIdentityForSeed:(NSInteger)seed;
- (BOOL)resident:(NSInteger)a orderedBefore:(NSInteger)b;
- (void)snapshotGoalsExcept:(HWalkAgenda *)excluded;
- (NSInteger)chooseStreetFrom:(NSInteger)current position:(simd_float2)position seed:(uint32_t)seed
                         focus:(const simd_float2 *)focus except:(HWalkAgenda *)excluded;
- (simd_float2)point:(int)i;
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed;
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed focus:(const simd_float2 *)focus;
- (BOOL)searchFrom:(int)from to:(int)goal avoid:(simd_int2)avoid;
- (NSArray<NSValue *> *)geometryFrom:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt lanes:(BOOL)lanes;
- (BOOL)route:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time;
- (BOOL)planCommute:(HWalkAgenda *)a person:(HPerson *)p address:(NSInteger)goal kind:(HWalkPlace)kind time:(float)t focus:(const simd_float2 *)focus;
- (BOOL)advanceCommuteAtNode:(HWalkAgenda *)a person:(HPerson *)p time:(float)t;
- (void)claimNearSignedCurb:(HWalkAgenda *)a person:(HPerson *)p time:(float)t;
- (BOOL)commuteWalk:(HWalkAgenda *)a person:(HPerson *)p to:(NSInteger)node preferred:(NSArray *)preferred gates:(NSDictionary *)gates nodes:(NSDictionary *)nodes;
- (float)dwellForNode:(NSInteger)node kind:(HWalkPlace)kind seed:(NSInteger)seed trips:(NSUInteger)trips facing:(float *)facing;
- (void)prepareVisit:(HWalkAgenda *)agenda;
- (void)prepareScheduledVisit:(HWalkAgenda *)agenda time:(float)time;
- (BOOL)trafficDetour:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time;
- (BOOL)passBlockage:(HWalkAgenda *)a person:(HPerson *)p time:(float)time dt:(float)dt;
- (BOOL)yieldRetreatFromQueuedGate:(HWalkAgenda *)a person:(HPerson *)p blocker:(HPerson *)other targetIndex:(NSInteger)targetIndex resume:(NSInteger)resume;
- (HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
- (BOOL)goalOccupied:(NSInteger)goal except:(HWalkAgenda *)agenda;
- (nullable HBenchVisit *)beginBench:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time;
- (BOOL)advanceBench:(HBenchVisit *)visit person:(HPerson *)person dt:(float)dt time:(float)time until:(float)until traffic:(HWalkTrafficCheck)traffic;
@end

// Decorative colorway metadata never determines admission, routes or base
// gender/appearance. A stale packet falls back to a stable per-origin dye.
static NSData *DecodeClothColors(id data, NSArray<NSNumber *> *seeds,
        const simd_float2 *xy, NSUInteger n) {
    if (![data isKindOfClass:NSDictionary.class] || ![data[@"version"] isEqual:@1] ||
        ![data[@"canonical"] isEqual:@"original-spatial-first-preference"] ||
        ![data[@"variantCount"] isEqual:@4] || ![data[@"count"] isEqual:@(seeds.count)] ||
        ![data[@"palette"] isEqual:HCivilianCast()]) return nil;
    NSString *encoded=data[@"packed"];
    if (![encoded isKindOfClass:NSString.class] || encoded.length>4*((seeds.count+11)/12)) return nil;
    uint32_t stamp=2166136261u;
    for(NSNumber *seed in seeds) {
        uint32_t node=seed.unsignedIntValue,x,z;
        float px=xy[node].x,pz=xy[node].y;memcpy(&x,&px,4);memcpy(&z,&pz,4);
        stamp=(stamp^node)*16777619u;stamp=(stamp^x)*16777619u;stamp=(stamp^z)*16777619u;
    }
    if(![data[@"seedLayout"] isEqual:@(stamp)])return nil;
    NSData *bytes=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if(!bytes||bytes.length!=(seeds.count+3)/4)return nil;
    const uint8_t *slots=bytes.bytes;
    if((seeds.count&3u)&&(slots[seeds.count/4]>>(2*(seeds.count&3u))))return nil;
    NSMutableData *byNode=[NSMutableData dataWithLength:n];uint8_t *out=byNode.mutableBytes;
    for(NSUInteger i=0;i<seeds.count;++i)
        out[seeds[i].unsignedIntegerValue]=1+((slots[i/4]>>(2*(i%4)))&3u);
    return byNode.copy;
}

// A stale, incomplete or malformed sidecar never changes the original PWN1
// route (including zebra direction and signal control). Validate the whole
// optional packet before using even one extra lane.
static uint32_t HWalkPacketStamp(NSData *graph) {
    uint32_t stamp=2166136261u;const uint8_t *raw=graph.bytes;
    for(NSUInteger i=0;i<graph.length;i++)stamp=(stamp^raw[i])*16777619u;
    return stamp;
}
static NSData *DecodeCompactWalks(id sidecar,NSData *graph,uint32_t stamp,uint32_t n,uint32_t linkCount,NSUInteger publicCount) {
    if(![sidecar isKindOfClass:NSDictionary.class]||![sidecar[@"version"] isEqual:@1]||
       ![sidecar[@"edgeCount"] isEqual:@(linkCount)])return nil;
    NSUInteger bytes=(linkCount+3u)/4u;NSString *text=sidecar[@"bits"];
    if(![text isKindOfClass:NSString.class]||text.length!=4*((bytes+2)/3))return nil;
    NSData *decoded=[[NSData alloc] initWithBase64EncodedString:text options:0];
    if(decoded.length!=bytes)return nil;
    const uint8_t *raw=graph.bytes,*flags=decoded.bytes;
    if((linkCount&3u)&&(flags[bytes-1]>>(2*(linkCount&3u))))return nil;
    if(![sidecar[@"sourceStamp"] isEqual:@(stamp)])return nil;
    const uint8_t *edge=raw+16+8*(NSUInteger)n;
    for(uint32_t i=0;i<linkCount;++i,edge+=13){
        uint8_t mask=(flags[i>>2]>>(2*(i&3)))&3u;
        uint32_t a,b,signal;memcpy(&a,edge,4);memcpy(&b,edge+4,4);memcpy(&signal,edge+8,4);
        if(mask&&(signal!=UINT32_MAX||(mask&edge[12])||CFSwapInt32LittleToHost(a)>=publicCount||CFSwapInt32LittleToHost(b)>=publicCount))return nil;
    }
    return decoded;
}

@implementation HWalkNetwork {
    id<HCity> _city;
    NSData *_nodes,*_edges,*_offsets,*_components,*_places,*_spatialRandomKeys;
    NSArray<HWalkTransitOffer *> *_transitOffers,*_publishedTransitLegs;
    NSUInteger _scheduledTransitTrips,_scheduledTransitArrivals;
    NSArray<HWalkTransitOffer *> *_commuterLines; // unique per physical itinerary, not per coach
    NSDictionary<NSNumber *,NSData *> *_commuteAccess; // bounded sparse-map distances; centimetres, 65535=unreachable
    NSDictionary<NSNumber *,NSArray<NSNumber *> *> *_jobsNearStop;
    NSData *_placeOffsets,*_placeIndices,*_nodeSpatialOffsets,*_nodeSpatialIndices;
    NSMutableData *_goalBits;
    simd_float2 _placeLow;
    simd_int2 _placeGrid;


    NSMutableData *_proofs;
    NSMutableData *_searchDistance,*_searchPrevious,*_searchVia,*_searchClosed,*_searchCongestion,*_searchHeap;
    NSDictionary<NSNumber *,NSNumber *> *_dwellFacings;
    NSDictionary<NSNumber *,NSNumber *> *_reservePadAtStop,*_canonicalStopAtPad;
    NSUInteger _ordinaryNodeCount;
    NSDictionary<NSNumber *,HBenchAnchor *> *_benches;
    NSDictionary<NSNumber *,NSData *> *_landingRooms; // actual dry-side local convex rooms
    BOOL _authoredDwell;
    NSArray<NSNumber *> *_seeds;
    NSMutableDictionary<NSNumber *,NSValue *> *_remote;
    NSMutableDictionary<NSNumber *,NSString *> *_appearances;
    NSData *_clothAtNode; // byte per walk node; zero = no authored resident colorway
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
    id ownPads=data[@"busQueuePads"];NSUInteger privateCount=[ownPads isKindOfClass:NSArray.class]?[ownPads count]:0;
    uint32_t packetStamp=(data[@"compactWalks"]||data[@"landingRooms"])?HWalkPacketStamp(graph):0;
    __attribute__((objc_precise_lifetime)) NSData *compactData=DecodeCompactWalks(data[@"compactWalks"],graph,packetStamp,n,linkCount,n-MIN((NSUInteger)n,privateCount));
    const uint8_t *compact=compactData.bytes;
    for(uint32_t i=0;i<linkCount;i++) {
        uint32_t a=Read32(&read),b=Read32(&read);int32_t w=(int32_t)Read32(&read);uint8_t lanes=*read++;
        if(a>=n||b>=n||a==b||w< -1||w>=city.walkCount||lanes>3)return nil;
        if(compact)lanes|=((compact[i>>2]>>(2*(i&3)))&3u)<<2;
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
        pairs[used++]=(HRelation){b,{a,w,cost,(uint8_t)(((lanes&5)<<1)|((lanes&10)>>1))}};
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
        HWalkStop stop={.node=(int)p,.kind=k};[stopData appendBytes:&stop length:sizeof(stop)];
    }
    // PWN1 remains compatible. New maps declare verified off-through
    // waiting anchors and a genuine surveyed object/entrance direction.
    // Unknown or malformed present metadata cannot silently authorize
    // a prolonged stationary pedestrian.
    id dwell=data[@"dwell"];
    HWalkStop *stops=stopData.mutableBytes;
    NSUInteger stopCount=stopData.length/sizeof(*stops);
    if(dwell) {
        if(![dwell isKindOfClass:NSDictionary.class] ||
           ![dwell[@"version"] isKindOfClass:NSNumber.class] || [dwell[@"version"] doubleValue]!=1 ||
           ![dwell[@"anchors"] isKindOfClass:NSArray.class] || [dwell[@"anchors"] count]>stopCount)return nil;
        NSMutableDictionary<NSNumber *,NSNumber *> *indices=[NSMutableDictionary dictionary];
        for(NSUInteger i=0;i<stopCount;i++)indices[@((uint64_t)stops[i].node*5+stops[i].kind)]=@(i);
        for(id row in dwell[@"anchors"]) {
            int node,kind;
            if(![row isKindOfClass:NSArray.class]||[row count]!=4||
               !Index(row[0],(int)n,&node)||!Index(row[1],5,&kind)||
               ![row[2] isKindOfClass:NSNumber.class]||![row[3] isKindOfClass:NSNumber.class])return nil;
            NSNumber *index=indices[@((uint64_t)node*5+kind)];
            if(!index||stops[index.unsignedIntegerValue].waiting||off[node+1]-off[node]!=1||
               e[off[node]].crossing>=0)return nil;
            simd_float2 target={ [row[2] floatValue], [row[3] floatValue] },delta=target-xy[node];
            float distance=simd_length(delta);
            if(!isfinite(distance)||distance<.20f||distance>15||![city contains:target margin:0])return nil;
            stops[index.unsignedIntegerValue].waiting=YES;
            stops[index.unsignedIntegerValue].facing=HBearing(delta);
            stops[index.unsignedIntegerValue].target=target;
        }
    } else {
        // Legacy maps lack the clearance/target proof. Leaf endpoints
        // that are well away from their single neighbour can briefly
        // visit; a through node never gets a prolonged idle.
        for(NSUInteger i=0;i<stopCount;i++) {
            HWalkStop *stop=&stops[i];int node=stop->node;
            if(off[node+1]-off[node]!=1)continue;
            HWalkEdge edge=e[off[node]];
            if(edge.crossing>=0||edge.cost<1.34f)continue;
            stop->waiting=YES;stop->facing=HBearing(xy[node]-xy[edge.to]);
        }
    }
    NSMutableDictionary *facings=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<stopCount;i++)if(stops[i].waiting)
        facings[@((uint64_t)stops[i].node*5+stops[i].kind)]=@(stops[i].facing);
    // These optional leaves are scheduling places only. Every one lies off
    // the through route and has its own verified connector and reservation.
    // They never become a latent person, an ordinary visit or a shortcut.
    _ordinaryNodeCount=n;
    NSArray *pads=data[@"busQueuePads"];
    if(pads) {
        if(!dwell||![pads isKindOfClass:NSArray.class]||pads.count>256||pads.count>=n)return nil;
        _ordinaryNodeCount=n-pads.count;
        NSMutableDictionary *byStop=[NSMutableDictionary dictionary],*byPad=[NSMutableDictionary dictionary];
        for(NSUInteger i=0;i<pads.count;i++){
            int stop,pad;id row=pads[i];
            if(![row isKindOfClass:NSArray.class]||[row count]!=2||!Index(row[0],(int)_ordinaryNodeCount,&stop)||
               !Index(row[1],(int)n,&pad)||pad!=(int)(_ordinaryNodeCount+i)||byStop[@(stop)]||byPad[@(pad)]||
               off[stop+1]-off[stop]!=1||off[pad+1]-off[pad]!=1)return nil;
            HWalkEdge sa=e[off[stop]],pa=e[off[pad]];
            if(roots[stop]!=roots[pad]||sa.crossing>=0||pa.crossing>=0||pa.to==sa.to||pa.to>=_ordinaryNodeCount||
               pa.cost>4.82f||pa.cost<=.05f||simd_distance(xy[stop],xy[pad])<1.10f||simd_distance(xy[stop],xy[pad])>2.05f)return nil;
            HWalkStop *original=NULL;
            for(NSUInteger j=0;j<stopCount;j++){if(stops[j].node==pad)return nil;
                if(stops[j].node==stop&&stops[j].kind==HWalkTransit&&stops[j].waiting)original=&stops[j];}
            if(!original||simd_distance(xy[pad],original->target)>3.11f)return nil;
            byStop[@(stop)]=@(pad);byPad[@(pad)]=@(stop);
            facings[@((uint64_t)pad*5+HWalkTransit)]=@(HBearing(original->target-xy[pad]));
        }
        _reservePadAtStop=byStop.copy;_canonicalStopAtPad=byPad.copy;
    }
    // Optional local recovery permissions are tied to the exact packed
    // graph. They neither add an edge nor change any route or seed.
    _dwellFacings=facings.copy;_authoredDwell=dwell!=nil;
    // Optional attachment data is independently fitted to the final packed
    // sidewalk, fixture and parked/through obstacles. Keep original places.
    NSDictionary *benchData=[data[@"benchSeating"] isKindOfClass:NSDictionary.class]?data[@"benchSeating"]:nil;
    if(HNumber(benchData[@"version"])&&[benchData[@"version"] intValue]==1&&
       [benchData[@"anchors"] isKindOfClass:NSArray.class]&&[benchData[@"anchors"] count]<=stopCount&&
       [city respondsToSelector:@selector(hasPublicBench:at:yaw:)]&&[city respondsToSelector:@selector(publicBench:clearAt:radius:floor:)]) {
        NSMutableDictionary *anchors=[NSMutableDictionary dictionary];NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];BOOL valid=YES;
        for(NSArray *row in benchData[@"anchors"]) {
            int node,fixture;
            if(![row isKindOfClass:NSArray.class]||row.count!=6||!Index(row[0],(int)n,&node)||!Index(row[1],200000,&fixture)||
               !HNumber(row[2])||!HNumber(row[3])||!HNumber(row[4])||!HNumber(row[5])||
               anchors[@(node)]||[seen containsIndex:fixture]||!_dwellFacings[@((uint64_t)node*5+HWalkPark)]){valid=NO;break;}
            HBenchAnchor *a=[HBenchAnchor new];a.fixture=fixture;a.center=(simd_float3){[row[2] floatValue],[row[3] floatValue],[row[4] floatValue]};a.yaw=[row[5] floatValue];a.leaf=xy[node];
            simd_float2 stand=[a point:(simd_float2){0,.68f}];
            if(simd_distance(stand,a.leaf)>2.401f||![city hasPublicBench:fixture at:a.center yaw:a.yaw]){valid=NO;break;}
            anchors[@(node)]=a;[seen addIndex:fixture];
        }
        if(valid)_benches=anchors.copy;
    }
    if(reserved && ![reserved isKindOfClass:NSArray.class])return nil;
    NSMutableIndexSet *mission=[NSMutableIndexSet indexSet];
    for(id value in reserved ?: @[]) {int i;if(!Index(value,(int)city.walkCount,&i)) return nil;[mission addIndex:i];}
    _reservedWalks=mission.copy;
    // Optional physical landing cover is tied to the exact original graph.
    // Malformed, stale, unsigned or reserved-gate sidecars fail closed.
    id landing=data[@"landingRooms"];
    if([landing isKindOfClass:NSDictionary.class]&&[landing[@"version"] isEqual:@1]&&
       [landing[@"sourceStamp"] isEqual:@(packetStamp)]&&
       [landing[@"rows"] isKindOfClass:NSArray.class]&&[landing[@"rows"] count]<=linkCount){
        NSMutableDictionary *byNode=[NSMutableDictionary dictionary];int prior=-1;BOOL valid=YES;
        for(id row in landing[@"rows"]){
            int node;
            if(![row isKindOfClass:NSArray.class]||[row count]!=2||!Index(row[0],(int)_ordinaryNodeCount,&node)||
               node<=prior||![row[1] isKindOfClass:NSArray.class]||[row[1] count]<1||[row[1] count]>HLandingRoomsPerNode){valid=NO;break;}
            BOOL signedGate=NO;
            for(uint32_t j=off[node];j<off[node+1];++j)if(e[j].crossing>=0&&![_reservedWalks containsIndex:e[j].crossing]&&[city crossing:e[j].crossing]){
                signedGate=YES;break;
            }
            if(!signedGate){valid=NO;break;}
            HLandingRoom accepted[HLandingRoomsPerNode];NSUInteger count=0;BOOL wide=NO;
            for(id disk in row[1]){
                if(![disk isKindOfClass:NSArray.class]||[disk count]!=3||!HNumber(disk[0])||!HNumber(disk[1])||!HNumber(disk[2])){valid=NO;break;}
                HLandingRoom room={(simd_float2){[disk[0] floatValue],[disk[1] floatValue]},[disk[2] floatValue]};
                if(!isfinite(room.center.x)||!isfinite(room.center.y)||!isfinite(room.radius)||
                   room.radius<.339f||room.radius>2.351f||simd_distance_squared(room.center,xy[node])>2.352f*2.352f||
                   ![city contains:room.center margin:room.radius]){valid=NO;break;}
                BOOL connected=!count&&simd_distance_squared(room.center,xy[node])<.003f*.003f;
                for(NSUInteger k=0;k<count;++k)
                    connected|=simd_distance(room.center,accepted[k].center)<=room.radius+accepted[k].radius-.118f;
                if(!connected){valid=NO;break;}
                accepted[count++]=room;wide|=room.radius>=1.339f;
            }
            if(!valid||!wide){valid=NO;break;}
            byNode[@(node)]=[NSData dataWithBytes:accepted length:count*sizeof(HLandingRoom)];prior=node;
        }
        if(valid)_landingRooms=byNode.copy;
    }
    // At most one logical person per 3.8m street cell. Nodes on zebra
    // endpoints are excluded; the actual crowd follows paths across them.
    NSMutableDictionary<NSNumber *,NSNumber *> *cells=[NSMutableDictionary dictionary];
    NSMutableArray *seeds=[NSMutableArray array];
    simd_float2 low=city.low;
    int width=(int)ceilf((city.high.x-low.x)/3.8f)+1;
    for(int i=0;i<(int)_ordinaryNodeCount;i++) {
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
    // Older packed leaves and small compatibility fixtures retain their
    // historical index draws; every newly cooked graph declares this rule.
    id randomIdentity=data[@"randomIdentity"];
    if(randomIdentity && ![randomIdentity isEqual:@"spatial-mm-v1"])return nil;
    if(randomIdentity) {
        NSMutableData *keys=[NSMutableData dataWithLength:n*sizeof(uint32_t)];
        uint32_t *values=keys.mutableBytes;
        for(uint32_t i=0;i<n;++i)values[i]=SpatialRandom(xy[i]);
        _spatialRandomKeys=keys;
    }
    [self preparePlaceIndex];
    if([city respondsToSelector:@selector(staticWalkCollision)]&&[city staticWalkCollision])
        _proofs=[NSMutableData dataWithLength:HWalkProofCount*sizeof(HWalkProof)];
    _searchDistance=[NSMutableData dataWithLength:n*sizeof(float)];
    _searchPrevious=[NSMutableData dataWithLength:n*sizeof(int)];
    _searchVia=[NSMutableData dataWithLength:n*sizeof(HWalkEdge)];
    _searchClosed=[NSMutableData dataWithLength:n];
    _searchCongestion=[NSMutableData dataWithLength:n*sizeof(float)];
    _searchHeap=[NSMutableData dataWithLength:128*sizeof(HWalkQueue)];
    _seeds=seeds;_remote=[NSMutableDictionary dictionary];_appearances=[NSMutableDictionary dictionary];
    if(data[@"clothColors"]){
        _clothAtNode=DecodeClothColors(data[@"clothColors"],seeds,xy,n);
        if(!_clothAtNode)NSLog(@"Harbor: ignoring stale optional cloth colorways; using stable origin rule.");
    }
    return self;
}
- (NSUInteger)logicalCount {return _seeds.count;}
- (NSNumber *)transitAnchorAtSign:(simd_float2)sign {
    if(!_authoredDwell)return nil;
    const HWalkStop *stops=_places.bytes;NSNumber *match=nil;
    for(NSUInteger i=0;i<_places.length/sizeof(*stops);++i) {
        HWalkStop s=stops[i];
        if(s.kind!=HWalkTransit||!s.waiting||simd_distance_squared(s.target,sign)>.15f*.15f)continue;
        if(match)return nil; // ambiguous target cannot authorize boarding
        match=@(s.node);
    }
    return match;
}
- (NSNumber *)reservePadAtStop:(NSNumber *)stop {return _reservePadAtStop[stop];}
- (NSNumber *)availableLandingForStop:(NSNumber *)stop except:(HPerson *)rider {
    NSNumber *pad=_reservePadAtStop[stop];
    return pad&&![self goalOccupied:pad.integerValue except:rider.agenda] ? pad : nil;
}
- (NSNumber *)waitingTransitPerson:(HPerson *)person sign:(simd_float2)sign time:(float)time {
    HWalkAgenda *a=person.agenda;NSNumber *node=[self transitAnchorAtSign:sign];
    if(!node||!a||a.network!=self||a.transient||person.transitPilot||person.activity!=HActivityOnFoot||
       person.reaction!=HReactionNone||a.destination!=HWalkTransit||!a.dwelling||!a.visiting||time>=a.dwellUntil||
       ![(_canonicalStopAtPad[@(a.goal)]?:@(a.goal)) isEqual:node]||a.current!=a.goal||a.lastNode!=a.goal||
       simd_distance(person.position,[self point:(int)a.goal])>.06f)return nil;
    return @(a.goal); // real physical waiting node for the approach and any retreat
}
- (HWalkTransitOffer *)transitOfferForVisit:(HWalkAgenda *)a time:(float)time {
    if(a.farStation||!a.hasVisitStart||a.destination!=HWalkTransit||time>=a.visitStartedAt+90.f)return nil;
    NSNumber *origin=_canonicalStopAtPad[@(a.goal)]?:@(a.goal);
    for(HWalkTransitOffer *offer in _transitOffers)if([offer.origin isEqual:origin]&&
        (a.commuteAddress!=nil)==offer.commuteOnly&&
        (!a.transitOffer||[offer servesSameLegAs:a.transitOffer])&&
        (!a.intendedTransitLeg||[offer servesSameLegAs:a.intendedTransitLeg])&&
        offer.arrival>=time-.75f&&offer.arrival<=a.visitStartedAt+75.f)return offer;
    return nil;
}
- (void)publishTransitLegs:(NSArray<HWalkTransitOffer *> *)legs {
    // Public, dated-independent service topology. Two physical coaches can
    // use the same sign; tie breaks must not depend on dictionary hash order.
    _publishedTransitLegs=[legs sortedArrayUsingComparator:^NSComparisonResult(HWalkTransitOffer *a,HWalkTransitOffer *b) {
        NSComparisonResult c=[a.origin compare:b.origin];if(c)return c;
        c=[a.destination compare:b.destination];if(c)return c;
        c=[(a.serviceNumber?:@"") compare:b.serviceNumber?:@""];if(c)return c;
        return [a.vehicle compare:b.vehicle];
    }];
}
- (void)publishCommuterLegs:(NSArray<HWalkTransitOffer *> *)legs {
    if(_commuterLines)return;
    NSMutableDictionary *distinct=[NSMutableDictionary dictionary];
    NSMutableSet *served=[NSMutableSet set];
    for(HWalkTransitOffer *l in legs){
        if(!l.commuteOnly||!l.serviceNumber.length||!l.origin||!l.destination||l.rideSeconds<=0||!isfinite(l.rideSeconds))continue;
        NSString *k=[NSString stringWithFormat:@"%@/%@/%@",l.serviceNumber,l.origin,l.destination];HWalkTransitOffer *old=distinct[k];
        if(!old||l.rideSeconds<old.rideSeconds||(l.rideSeconds==old.rideSeconds&&[l.vehicle compare:old.vehicle]==NSOrderedAscending))distinct[k]=l;
        [served addObject:l.origin];[served addObject:l.destination];
    }
    NSMutableArray *ordered=[NSMutableArray array];
    for(NSString *k in [distinct.allKeys sortedArrayUsingSelector:@selector(compare:)])[ordered addObject:distinct[k]];
    _commuterLines=ordered.copy;
    NSUInteger n=_ordinaryNodeCount;const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    NSMutableDictionary *maps=[NSMutableDictionary dictionary],*jobs=[NSMutableDictionary dictionary];
    NSMutableData *tmp=[NSMutableData dataWithLength:n*sizeof(float)],*heapStorage=[NSMutableData dataWithLength:256*sizeof(HWalkQueue)];
    const HWalkStop *places=_places.bytes;
    for(NSNumber *stop in served){
        NSInteger origin=stop.integerValue;if(origin<0||(NSUInteger)origin>=n||off[origin+1]-off[origin]!=1||edges[off[origin]].crossing>=0||edges[off[origin]].cost>8.f)continue;
        float *d=tmp.mutableBytes;for(NSUInteger i=0;i<n;++i)d[i]=INFINITY;d[origin]=0;
        HWalkHeap heap={heapStorage.mutableBytes,0,heapStorage.length/sizeof(HWalkQueue)};Push(&heap,heapStorage,(HWalkQueue){(int)origin,0});
        while(heap.count){HWalkQueue q=Pop(&heap);if(q.score>d[q.node])continue;
            for(uint32_t j=off[q.node];j<off[q.node+1];++j){HWalkEdge e=edges[j];
                if(e.to>=n)continue;float v=q.score+e.cost;
                if(v>215||v>=d[e.to])continue;d[e.to]=v;Push(&heap,heapStorage,(HWalkQueue){(int)e.to,v});
            }
        }
        NSMutableData *packed=[NSMutableData dataWithLength:n*sizeof(uint16_t)];uint16_t *cm=packed.mutableBytes;
        for(NSUInteger i=0;i<n;++i)cm[i]=isfinite(d[i])?(uint16_t)ceilf(d[i]*100.f):UINT16_MAX;
        NSMutableArray *entrances=[NSMutableArray array];
        for(NSUInteger i=0;i<_places.length/sizeof(*places);++i){int u=places[i].node;
            if(places[i].kind==HWalkWork&&places[i].waiting&&u>=0&&(NSUInteger)u<n&&cm[u]!=UINT16_MAX)[entrances addObject:@(u)];
        }
        maps[stop]=packed;jobs[stop]=entrances.copy;
    }
    _commuteAccess=maps.copy;_jobsNearStop=jobs.copy;
}
- (float)accessCost:(NSInteger)node station:(NSNumber *)station {
    NSData *m=_commuteAccess[station];if(!m||node<0||(NSUInteger)node>=m.length/sizeof(uint16_t))return INFINITY;
    uint16_t c=((const uint16_t *)m.bytes)[node];return c==UINT16_MAX?INFINITY:(float)c*.01f;
}
- (NSInteger)newWorkFor:(HWalkAgenda *)a identity:(uint32_t)identity {
    // Same location-derived resident and role as the ordinary agenda. Only a
    // previously unassigned employed resident can acquire a different address.
    uint32_t role=Mix(identity)%4;
    if(_authoredDwell&&a.home>=0&&(role==0||role==3)&&Mix(identity^0x5de4a9u)%3==0&&
       _dwellFacings[@((uint64_t)a.home*5+HWalkHome)]){
        float best=INFINITY;NSInteger selected=-1;simd_float2 h=[self point:(int)a.home];
        for(HWalkTransitOffer *out in _commuterLines){
            float access=[self accessCost:a.home station:out.origin],from=[self accessCost:a.current station:out.origin];
            if(access>215||from>215)continue;
            float back=INFINITY;
            for(HWalkTransitOffer *l in _commuterLines)if([l.origin isEqual:out.destination]&&[l.destination isEqual:out.origin])back=fminf(back,l.rideSeconds);
            if(!isfinite(back))continue;
            for(NSNumber *door in _jobsNearStop[out.destination]){
                NSInteger job=door.integerValue;simd_float2 j=[self point:(int)job];float direct=simd_distance(h,j);
                // Both directions must be worthwhile even against a straight
                // walk at our fastest adult pace. Cost actual stop station
                // metres, intervening dwells and both verified footway legs.
                float ends=(access+[self accessCost:job station:out.destination])/1.5f;
                if(direct<=215||simd_distance([self point:(int)a.current],j)<=215||
                   ends+fmaxf(out.rideSeconds,back)+58.f>=direct/1.82f)continue;
                float rank=ends*.5f+.25f*(out.rideSeconds+back)+55.f*(Mix(identity^SpatialRandom(j))%10000)/10000.f;
                if(rank<best){best=rank;selected=job;}
            }
        }
        if(selected>=0)return selected;
    }
    return [self choose:HWalkWork from:a.current seed:Mix(identity+41)];
}
- (NSNumber *)commuteAddressFor:(HPerson *)p {return p.agenda.commuteAddress;}
- (HWalkTransitOffer *)commuterLegFor:(HPerson *)p from:(NSArray<HWalkTransitOffer *> *)legs {
    HWalkAgenda *a=p.agenda;if(!a.commuteAddress||a.commutePhase!=HCommutePlatform||!a.intendedTransitLeg)return nil;
    for(HWalkTransitOffer *l in legs)if([l servesSameLegAs:a.intendedTransitLeg])return l;return nil;
}
- (void)updateTransitOffers:(NSArray<HWalkTransitOffer *> *)offers time:(float)time {
    _transitOffers=offers.copy;
    if(!offers.count)return;
    // Native diagnostic found independently selected real transit waiters,
    // but no overlap with the brief coach window. Their ordinary agenda
    // must not be discarded. A current genuine visit may adopt a real
    // upcoming service without changing its already-completed walk.
    for(HPerson *person in _activePeople){
        HWalkAgenda *a=person.agenda;
        if(!a||a.network!=self||a.transient||!a.hasVisitStart||person.transitPilot||
           person.activity!=HActivityOnFoot||person.reaction!=HReactionNone||!a.dwelling||!a.visiting||time>=a.dwellUntil||
           a.destination!=HWalkTransit||a.current!=a.goal||a.lastNode!=a.goal||simd_distance(person.position,[self point:(int)a.goal])>.06f)continue;
        HWalkTransitOffer *offer=[self transitOfferForVisit:a time:time];if(!offer)continue;
        // A live public forecast can change. Refresh only the *same* signed
        // physical leg at the original bay, before the existing visit ends.
        // transitOfferForVisit rejects arrivals after the original 75s horizon;
        // the total actually elapsed wait is still bounded by exactly 90s.
        a.transitOffer=offer;
        a.dwellUntil=fminf(a.visitStartedAt+90.f,fmaxf(a.dwellUntil,offer.arrival+20.f));
        a.visitDuration=a.dwellUntil-a.visitStartedAt;
    }
}
- (NSUInteger)scheduledTransitTrips { return _scheduledTransitTrips; }
- (NSUInteger)scheduledTransitArrivals { return _scheduledTransitArrivals; }
- (BOOL)transitPerson:(HPerson *)person acceptsLeg:(HWalkTransitOffer *)leg {
    HWalkAgenda *a=person.agenda;
    return (!a.transitOffer||[a.transitOffer servesSameLegAs:leg])&&(!a.intendedTransitLeg||[a.intendedTransitLeg servesSameLegAs:leg]);
}
- (simd_float2)transitAnchorPosition:(NSNumber *)node {
    return [self point:node.intValue];
}
- (BOOL)resumeTransitPerson:(HPerson *)person node:(NSNumber *)node time:(float)time {
    HWalkAgenda *a=person.agenda;int i=node.intValue;
    if(!a||a.network!=self||a.transient||i<0||i>=_nodes.length/sizeof(simd_float2)||
       simd_distance(person.position,[self point:i])>.065f)return NO;
    // Same agenda, real graph node reached physically; no new resident,
    // no missed trip credit and no reset of seed/home/work/trip counter.
    NSNumber *signedStop=_canonicalStopAtPad[node]?:node;
    BOOL completedBus=a.commuteAddress&&[a.intendedTransitLeg.destination isEqual:signedStop];
    if(a.commuteAddress&&!completedBus){a.commutePhase=HCommuteNone;a.commuteAddress=nil;a.commuteRetryAfter=time+30.f;}
    a.current=a.lastNode=a.goal=i;a.dwelling=NO;a.visiting=NO;a.retreat=-1;a.transitOffer=nil;a.intendedTransitLeg=nil;a.hasVisitStart=NO;
    a.blockedAge=0;a.yieldTo=nil;a.trafficHolding=NO;a.trafficYieldUntil=0;
    person.patrol=nil;
    if(completedBus){
        a.commutePhase=HCommuteEgress;a.destination=a.commutePurpose;
        BOOL routed=[self commuteWalk:a person:person to:a.commuteAddress.integerValue preferred:nil gates:nil nodes:nil];
        // An original lane can be busy now. The previously certified full
        // geometry remains a valid alternate; every actual step still yields
        // to the current signal/vehicle/pedestrian exactly as on an ordinary trip.
        if(!routed&&a.commuteEgressRoute.count>=2&&simd_distance(HVec(a.commuteEgressRoute.firstObject),person.position)<.09f)
            routed=[self commuteWalk:a person:person to:a.commuteAddress.integerValue preferred:a.commuteEgressRoute gates:a.commuteEgressGates nodes:a.commuteEgressNodes];
        a.commuteEgressRoute=nil;a.commuteEgressGates=nil;a.commuteEgressNodes=nil;
        if(!routed){
            a.dwelling=YES;a.dwellUntil=time+1.f; // wait at the real signed leaf; never credit an unvisited entrance
        }
        return YES;
    }
    [self route:a person:person time:time]; // failed route gets ordinary retry
    return YES;
}
- (simd_float2)point:(int)i {return ((const simd_float2 *)_nodes.bytes)[i];}
- (uint32_t)randomIdentityForSeed:(NSInteger)seed {
    // Negative transient driver IDs and compatibility fixture seeds keep
    // their original draw. This is never a replacement for the real ID.
    if(_spatialRandomKeys&&seed>=0&&(NSUInteger)seed<_spatialRandomKeys.length/sizeof(uint32_t))
        return ((const uint32_t *)_spatialRandomKeys.bytes)[seed];
    return (uint32_t)seed;
}
- (BOOL)isLogicalResident:(NSNumber *)seed {
    if(!seed||seed.integerValue<0)return NO;
    return [_seeds indexOfObject:seed inSortedRange:NSMakeRange(0,_seeds.count)
                             options:0 usingComparator:^NSComparisonResult(NSNumber *a,NSNumber *b){return [a compare:b];}]!=NSNotFound;
}
- (NSString *)appearanceForSeed:(NSNumber *)seed {
    if(![self isLogicalResident:seed])return nil;
    // Keep an established in-memory appearance. Current campaign checkpoints
    // persist authored mission contacts (replayed from their authored cast),
    // not ambient residents. The unassigned ambient base is the *original
    // first source preference*, never dependent on admission/viewpoint order.
    NSString *existing=_appearances[seed];if(existing)return existing;
    NSArray *cast=HCivilianCast();
    return cast.count?cast[Mix([self randomIdentityForSeed:seed.integerValue])%cast.count]:nil;
}
- (NSUInteger)clothVariantForSeed:(NSNumber *)seed {
    if(![self isLogicalResident:seed])return 0;
    NSUInteger i=seed.unsignedIntegerValue;
    if(i<_clothAtNode.length) {
        unsigned slot=((const uint8_t *)_clothAtNode.bytes)[i];
        if(slot)return slot-1;
    }
    // Same independently defined spatial fallback as the source cooker for
    // a newly surveyed address or an optional stale/missing colorway packet.
    return Mix([self randomIdentityForSeed:seed.integerValue]^0xc6ef3720u)&3u;
}
- (BOOL)resident:(NSInteger)a orderedBefore:(NSInteger)b {
    if(_spatialRandomKeys&&a>=0&&b>=0&&(NSUInteger)a<_nodes.length/sizeof(simd_float2)&&
       (NSUInteger)b<_nodes.length/sizeof(simd_float2)) {
        simd_float2 x=[self point:(int)a],y=[self point:(int)b];
        if(!simd_equal(x,y))return SpatialBefore(x,y);
    }
    return a<b;
}
- (float)dwellForNode:(NSInteger)node kind:(HWalkPlace)kind seed:(NSInteger)seed trips:(NSUInteger)trips facing:(float *)facing {
    if(node<0||kind<0||kind>=HWalkStreet)return 0;
    NSNumber *angle=_dwellFacings[@((uint64_t)node*5+kind)];
    if(!angle)return 0; // through paths never authorize a stationary visit
    if(facing)*facing=angle.floatValue;
    // Compressed time, but the activity is meaningful: going to an
    // entrance is shorter than browsing, relaxing or waiting for transit.
    static const float base[]={8,14,10,20,18},variation[]={6,11,7,13,11};
    uint32_t hash=Mix([self randomIdentityForSeed:seed]+(uint32_t)trips*7919+(uint32_t)kind*31u);
    if(!_authoredDwell)return 5+(hash%5); // old leaf, no surveyed target proof
    return base[kind]+variation[kind]*(hash%1000)/999.f;
}
- (void)prepareVisit:(HWalkAgenda *)agenda {
    float facing=0;
    agenda.visitDuration=[self dwellForNode:agenda.goal kind:agenda.destination seed:agenda.seed
                                     trips:agenda.completedTrips facing:&facing];
    agenda.visitFacing=facing;agenda.benchAttempted=NO;
}

// A real visit may wait for its chosen coach, within a hard actual-arrival
// cap. If the estimate vanished (departed/changed route), ordinary visit
// length remains and the next agenda proceeds; never hold a bus or actor forever.
- (void)prepareScheduledVisit:(HWalkAgenda *)a time:(float)time {
    if(a.destination!=HWalkTransit||!a.hasVisitStart)return;
    HWalkTransitOffer *offer=[self transitOfferForVisit:a time:time];
    if(offer){
        
        a.transitOffer=offer;++_scheduledTransitArrivals;
        a.visitDuration=fminf(90.f,fmaxf(a.visitDuration,offer.arrival-time+20.f));return;
    }
    a.transitOffer=nil;
}

// Immutable compact prefix offsets: [place kind][128m z][128m x].
// Records retain their original index, because old strict-rank ties
// selected the first original packed place, not a particular cell.
- (void)preparePlaceIndex {
    NSUInteger n=_nodes.length/sizeof(simd_float2);
    _goalBits=[NSMutableData dataWithLength:(n+7)/8];
    simd_float2 low=_city.low,high=_city.high;
    double width=floor((double)(high.x-low.x)/HWalkPlaceCellSize)+1;
    double height=floor((double)(high.y-low.y)/HWalkPlaceCellSize)+1;
    // Unusually large/invalid frame: choose retains the old full scan.
    if(!isfinite(width)||!isfinite(height)||width<1||height<1||
       width*height>HWalkPlaceGridMax)return;
    _placeLow=low;_placeGrid=(simd_int2){(int)width,(int)height};
    NSUInteger tiles=(NSUInteger)_placeGrid.x*_placeGrid.y,count=5*tiles;
    const HWalkStop *places=_places.bytes;
    NSUInteger placeCount=_places.length/sizeof(*places);
    const simd_float2 *points=_nodes.bytes;
    NSMutableData *offsets=[NSMutableData dataWithLength:(count+1)*sizeof(uint32_t)];
    NSMutableData *indices=[NSMutableData dataWithLength:placeCount*sizeof(uint32_t)];
    uint32_t *off=offsets.mutableBytes,*order=indices.mutableBytes;
    for(NSUInteger i=0;i<placeCount;++i) {
        HWalkStop p=places[i];simd_float2 v=points[p.node];
        NSUInteger k=p.kind*tiles+HWalkPlaceCell(v.y,low.y,_placeGrid.y)*_placeGrid.x+
                                 HWalkPlaceCell(v.x,low.x,_placeGrid.x);
        off[k+1]++;
    }
    for(NSUInteger i=1;i<=count;++i)off[i]+=off[i-1];
    NSMutableData *cursor=[NSMutableData dataWithBytes:off length:count*sizeof(uint32_t)];
    uint32_t *next=cursor.mutableBytes;
    for(NSUInteger i=0;i<placeCount;++i) {
        HWalkStop p=places[i];simd_float2 v=points[p.node];
        NSUInteger k=p.kind*tiles+HWalkPlaceCell(v.y,low.y,_placeGrid.y)*_placeGrid.x+
                                 HWalkPlaceCell(v.x,low.x,_placeGrid.x);
        order[next[k]++]=(uint32_t)i;
    }
    _placeOffsets=offsets;_placeIndices=indices;

    // Ordinary street fallback uses the same cells, but indexes all
    // verified graph vertices rather than the five typed subsets.
    NSMutableData *nodeOffsets=[NSMutableData dataWithLength:(tiles+1)*sizeof(uint32_t)];
    NSMutableData *nodeIndices=[NSMutableData dataWithLength:n*sizeof(uint32_t)];
    uint32_t *nodeOff=nodeOffsets.mutableBytes,*nodeOrder=nodeIndices.mutableBytes;
    for(NSUInteger i=0;i<n;++i) {
        simd_float2 v=points[i];
        NSUInteger k=HWalkPlaceCell(v.y,low.y,_placeGrid.y)*_placeGrid.x+
                     HWalkPlaceCell(v.x,low.x,_placeGrid.x);
        nodeOff[k+1]++;
    }
    for(NSUInteger i=1;i<=tiles;++i)nodeOff[i]+=nodeOff[i-1];
    // The existing cursor is larger than one grid; reuse its prefix.
    memcpy(next,nodeOff,tiles*sizeof(uint32_t));
    for(NSUInteger i=0;i<n;++i) {
        simd_float2 v=points[i];
        NSUInteger k=HWalkPlaceCell(v.y,low.y,_placeGrid.y)*_placeGrid.x+
                     HWalkPlaceCell(v.x,low.x,_placeGrid.x);
        nodeOrder[next[k]++]=(uint32_t)i;
    }
    _nodeSpatialOffsets=nodeOffsets;_nodeSpatialIndices=nodeIndices;
}

- (void)snapshotGoalsExcept:(HWalkAgenda *)excluded {
    uint8_t *goals=_goalBits.mutableBytes;
    NSUInteger nodeCount=_nodes.length/sizeof(simd_float2);
    memset(goals,0,_goalBits.length);
    for(HPerson *person in _activePeople) {
        HWalkAgenda *agenda=person.agenda;
        if(person.transitLanding&&agenda!=excluded){
            NSUInteger n=person.transitLanding.unsignedIntegerValue;
            if(n<nodeCount)goals[n>>3]|=(uint8_t)(1u<<(n&7));
        }
        if(!agenda||agenda==excluded||agenda.commutePhase==HCommuteAccess||agenda.farStation)continue;
        NSInteger goal=agenda.goal;
        if(goal>=0&&(NSUInteger)goal<nodeCount)goals[goal>>3]|=(uint8_t)(1u<<(goal&7));
    }
}

- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed {
    return [self choose:kind from:from seed:seed focus:NULL];
}
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed focus:(const simd_float2 *)focus {
    if(kind<0||kind>=HWalkStreet)return -1;
    const HWalkStop *p=_places.bytes;const int *roots=_components.bytes;
    const simd_float2 *points=_nodes.bytes;const uint32_t *randomKeys=_spatialRandomKeys.bytes;
    NSUInteger nodeCount=_nodes.length/sizeof(*points),placeCount=_places.length/sizeof(*p);
    if(from<0||(NSUInteger)from>=nodeCount)return -1;
    const uint32_t *off=_placeOffsets.bytes,*indices=_placeIndices.bytes;
    simd_float2 here=points[from];
    float radius=focus?215.f:155.f;
    float best=INFINITY;NSInteger found=-1;NSUInteger bestIndex=NSNotFound;
    int xmin=0,xmax=0,zmin=0,zmax=0;
    NSUInteger tiles=(NSUInteger)_placeGrid.x*_placeGrid.y;
    if(off) {
        // Conservative bound only; use the exact legacy distance test
        // below, including 24/155/215m comparisons and focus entry.
        float extent=radius+.01f;
        xmin=HWalkPlaceCell(here.x-extent,_placeLow.x,_placeGrid.x);
        xmax=HWalkPlaceCell(here.x+extent,_placeLow.x,_placeGrid.x);
        zmin=HWalkPlaceCell(here.y-extent,_placeLow.y,_placeGrid.y);
        zmax=HWalkPlaceCell(here.y+extent,_placeLow.y,_placeGrid.y);
    }
    uint8_t *goals=_goalBits.mutableBytes;BOOL ready=NO;
    for(int z=zmin;z<=zmax;++z)for(int x=xmin;x<=xmax;++x) {
        NSUInteger cell=kind*tiles+z*_placeGrid.x+x;
        NSUInteger begin=off?off[cell]:0,end=off?off[cell+1]:placeCount;
        for(NSUInteger j=begin;j<end;++j) {
            NSUInteger i=indices?indices[j]:j;
            if(p[i].kind!=kind||roots[p[i].node]!=roots[from])continue;
            simd_float2 target=points[p[i].node];
            float d=simd_distance(target,here);if(d<24||d>radius)continue;
            float entry=focus ? WalkEntry(here,target,*focus,60) : 0;
            if(entry>100)continue;
            // A choice is synchronous: the active agenda goals cannot
            // mutate in this loop. Snapshot lazily once, including the
            // choosing actor (old goalOccupied:except:nil semantics).
            if(!ready){
                [self snapshotGoalsExcept:nil];
                // Social destination competition belongs to the ordinary agenda.
                // A walker already heading for a stop counts for choosing the next
                // visit, but holds no physical queue pad, seat or platform slot.
                if(kind==HWalkTransit)for(HPerson *other in _activePeople){
                    NSNumber *address=other.agenda.farStation;if(!address)continue;
                    NSUInteger n=address.unsignedIntegerValue;
                    if(n<nodeCount)goals[n>>3]|=(uint8_t)(1u<<(n&7));
                }
                ready=YES;
            }
            if(goals[p[i].node>>3]&(1u<<(p[i].node&7)))continue;
            float rank=(Mix(seed^(randomKeys?randomKeys[p[i].node]:(uint32_t)p[i].node))%10000)/10000.f+fabsf(d-76)/105+entry/48;
            if(rank<best||(found>=0&&rank==best&&(randomKeys?SpatialBefore(target,points[found]):i<bestIndex))){best=rank;found=p[i].node;bestIndex=i;}
        }
    }
    return found;
}

// Compute the same ordinary footway goal selected by the old full
// node scan. Only the candidate enumeration and goal-occupancy lookup
// change; the caller still runs the original A*, validates its route,
// and applies the same population/typed-visit policy.
- (NSInteger)chooseStreetFrom:(NSInteger)current position:(simd_float2)position seed:(uint32_t)seed
                         focus:(const simd_float2 *)focus except:(HWalkAgenda *)excluded {
    const simd_float2 *points=_nodes.bytes;const int *roots=_components.bytes;const uint32_t *randomKeys=_spatialRandomKeys.bytes;
    NSUInteger count=_nodes.length/sizeof(*points);
    if(current<0||(NSUInteger)current>=count||!isfinite(position.x)||!isfinite(position.y)||
       (focus&&(!isfinite((*focus).x)||!isfinite((*focus).y))))return -1;
    const uint32_t *off=_nodeSpatialOffsets.bytes,*indices=_nodeSpatialIndices.bytes;
    int xmin=0,xmax=0,zmin=0,zmax=0;
    if(off) {
        // Bounding boxes are only a conservative index. Keep the actual
        // 30/125m person-position and 43m focus distance tests below.
        simd_float2 low=position-125.01f,high=position+125.01f;
        if(focus){low=simd_max(low,*focus-43.01f);high=simd_min(high,*focus+43.01f);}
        if(low.x>high.x||low.y>high.y)return -1;
        xmin=HWalkPlaceCell(low.x,_placeLow.x,_placeGrid.x);
        xmax=HWalkPlaceCell(high.x,_placeLow.x,_placeGrid.x);
        zmin=HWalkPlaceCell(low.y,_placeLow.y,_placeGrid.y);
        zmax=HWalkPlaceCell(high.y,_placeLow.y,_placeGrid.y);
    }
    float best=INFINITY;NSInteger found=-1;
    uint8_t *goals=_goalBits.mutableBytes;BOOL ready=NO;
    for(int z=zmin;z<=zmax;++z)for(int x=xmin;x<=xmax;++x) {
        NSUInteger cell=z*_placeGrid.x+x;
        NSUInteger begin=off?off[cell]:0,end=off?off[cell+1]:count;
        for(NSUInteger j=begin;j<end;++j) {
            NSUInteger i=indices?indices[j]:j;
            if(i>=_ordinaryNodeCount||roots[i]!=roots[current])continue;
            simd_float2 target=points[i];
            float d=simd_distance(target,position);if(d<30||d>125)continue;
            float focusDistance=focus?simd_distance(target,*focus):0;
            if(focus&&focusDistance>43)continue;
            if(!ready){[self snapshotGoalsExcept:excluded];ready=YES;}
            if(goals[i>>3]&(1u<<(i&7)))continue;
            float rank=(Mix(seed^(randomKeys?randomKeys[i]:(uint32_t)i))%1000)/1000.f+fabsf(d-65)/65;
            if(focus)rank+=focusDistance/50.f;
            if(rank<best||(found>=0&&rank==best&&(randomKeys?SpatialBefore(target,points[found]):i<(NSUInteger)found))){best=rank;found=(NSInteger)i;}
        }
    }
    return found;
}

// Only immutable survey geometry is memoized. Keep ordered, exact
// float endpoints (even reversal can change the sample rounding).
- (BOOL)verifiedWalkFrom:(simd_float2)a to:(simd_float2)b {
    HWalkProof *proof=nil;
    if(_proofs) {
        uint32_t bits[4];memcpy(bits,&a,8);memcpy(bits+2,&b,8);
        uint32_t hash=Mix(bits[0]^Mix(bits[1])^Mix(bits[2]+0x9e3779b9u)^Mix(bits[3]+0x85ebca6bu));
        proof=&((HWalkProof *)_proofs.mutableBytes)[hash&(HWalkProofCount-1)];
        if(proof->result&&memcmp(&proof->from,&a,8)==0&&memcmp(&proof->to,&b,8)==0)
            return proof->result==1;
    }
    BOOL clear=YES;
    int count=MAX(1,(int)ceilf(simd_distance(a,b)/.22f));
    for(int j=0;j<=count;++j) {
        simd_float2 q=simd_mix(a,b,(float)j/count);
        if([_city blocks:q radius:.24f altitude:[_city surface:q from:nil] travelHeight:nil]){clear=NO;break;}
    }
    if(proof)*proof=(HWalkProof){a,b,clear?1:2};
    return clear;
}

// Additional certified shoulder permissions require actual ground
// support, not just absence of collision: a rendered grade-level ramp
// may hide the old surveyed pavement. Existing route proofs stay intact.
- (BOOL)verifiedDryLandingFrom:(simd_float2)a to:(simd_float2)b {
    if(![_city respondsToSelector:@selector(groundSurfaceAt:)])return NO;
    int count=MAX(1,(int)ceilf(simd_distance(a,b)/.16f));
    for(int k=0;k<=count;++k)if(![_city groundSurfaceAt:simd_mix(a,b,(float)k/count)])return NO;
    return [self verifiedWalkFrom:a to:b];
}

- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt {
    return [self path:from to:goal gates:gates nodesAt:nodesAt avoid:(simd_int2){-1,-1}];
}
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt avoid:(simd_int2)avoid {
    // Lane selection affects only route geometry, never A* graph costs.
    // Reuse the exact same synchronous search for the verified centreline
    // fallback, and do not repeat a bounded graph search that already failed.
    if(![self searchFrom:from to:goal avoid:avoid]) {
        [gates removeAllObjects];[nodesAt removeAllObjects];
        return nil;
    }
    NSArray *path=[self geometryFrom:from to:goal gates:gates nodesAt:nodesAt lanes:YES];
    if(!path) {
        [gates removeAllObjects];[nodesAt removeAllObjects];
        path=[self geometryFrom:from to:goal gates:gates nodesAt:nodesAt lanes:NO];
    }
    return path;
}
- (BOOL)searchFrom:(int)from to:(int)goal avoid:(simd_int2)avoid {
    int n=(int)(_nodes.length/sizeof(simd_float2));
    const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    const simd_float2 *points=_nodes.bytes; const int *roots=_components.bytes;
    if(from==goal||roots[from]!=roots[goal]) return NO;
    // Route searches are synchronous on this network's simulation thread.
    // Reuse immutable-sized workspaces rather than allocate ~0.9MB per A*.
    float *d=_searchDistance.mutableBytes;int *prev=_searchPrevious.mutableBytes;
    HWalkEdge *via=_searchVia.mutableBytes;uint8_t *closed=_searchClosed.mutableBytes;
    memset(closed,0,n);
    // Plan through less occupied sidewalk junctions rather than feed the
    // same narrow corner. These are penalties, never a new/blocked edge.
    float *congestion=_searchCongestion.mutableBytes;
    memset(congestion,0,n*sizeof(float));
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
    HWalkHeap heap={_searchHeap.mutableBytes,0,_searchHeap.length/sizeof(HWalkQueue)};
    Push(&heap,_searchHeap,(HWalkQueue){from,simd_distance(points[from],points[goal])});
    NSUInteger expansions=0;
    while(heap.count&&expansions<3500) {
        int a=Pop(&heap).node; if(closed[a]) continue;closed[a]=1;expansions++;
        if(a==goal)break;
        for(uint32_t j=off[a];j<off[a+1];j++) {
            HWalkEdge e=edges[j];int b=e.to;if((NSUInteger)b>=_ordinaryNodeCount&&b!=goal)continue;
            float cost=d[a]+e.cost+fminf(20,congestion[b]);
            if(e.crossing<0)cost+=e.cost*((e.lanes&3)==0?.45f:(e.lanes&3)==3?0:.15f);
            if((a==avoid.x&&b==avoid.y)||(a==avoid.y&&b==avoid.x))continue;
            if(cost>=d[b]||cost>440)continue;
            d[b]=cost;prev[b]=a;via[b]=e;
            Push(&heap,_searchHeap,(HWalkQueue){b,cost+simd_distance(points[b],points[goal])});
        }
    }
    if(!closed[goal])return NO;
    float routeCost=0;for(int i=goal;i!=from;i=prev[i])routeCost+=via[i].cost;
    return !(routeCost>310);
}
- (NSArray<NSValue *> *)geometryFrom:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt lanes:(BOOL)lanes {
    const simd_float2 *points=_nodes.bytes;const int *prev=_searchPrevious.bytes;
    const HWalkEdge *via=_searchVia.bytes;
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
        if(lanes&&w<0&&!(via[next].lanes&1)&&(via[next].lanes&4))offset=.60f*side;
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
    for(NSUInteger i=1;i<route.count;i++) {
        if(![self verifiedWalkFrom:HVec(route[i-1]) to:HVec(route[i])])return nil;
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
        if(along>=-.09f&&along<=s.length+.09f&&side>=((s.flags&2)?-.77f:((s.flags&8)?-.60f:-.09f))&&
           side<=((s.flags&1)?.77f:((s.flags&4)?.60f:.09f)))return YES;
    }
    return NO;
}
// A reciprocal body blockage at the same signed-lane entrance is not
// a red-light wait. A surveyed wide curb can provide a physically clear
// shoulder; a narrow curb must continue its existing recovery policy.
typedef struct {
    simd_float2 start,direction;
    float distance;
    NSInteger gate;
    __unsafe_unretained id<HSignal> signal;
    BOOL valid;
} HLandingApproach;
static HLandingApproach HLandingNext(HPerson *person,HWalkAgenda *agenda) {
    HLandingApproach result={0};HPatrol *path=person.patrol;
    if(!agenda||!path||agenda.dwelling||agenda.retreat>=0||path.waiting||path.crossing||
       path.next<1||path.next>=(NSInteger)path.route.count)return result;
    NSInteger gate=path.route.count;
    for(NSNumber *k in agenda.gates)if(k.integerValue>=path.next&&k.integerValue<gate)gate=k.integerValue;
    if(gate<1||gate>=(NSInteger)path.route.count)return result;
    simd_float2 previous=person.position;float distance=0;
    for(NSInteger j=path.next;j<gate;++j){
        simd_float2 q=HVec(path.route[j]);distance+=simd_distance(previous,q);previous=q;
        if(distance>2.35f)return result;
    }
    simd_float2 start=HVec(path.route[gate-1]),into=HVec(path.route[gate])-start;
    float length=simd_length(into);if(length<.1f)return result;
    result=(HLandingApproach){start,into/length,distance,gate,agenda.gates[@(gate)],YES};
    return result;
}
static float HLandingSegmentDistanceSquared(simd_float2 q,simd_float2 a,simd_float2 b){
    simd_float2 d=b-a;float l=simd_length_squared(d);
    float t=l>.000001f?HClamp(simd_dot(q-a,d)/l,0,1):0;
    return simd_distance_squared(q,a+t*d);
}
// Native local search can cover a short connector by several actual
// overlapping inscribed rooms. Compute its continuous parameter intervals,
// not just a sparse test of the two ends of a possibly disconnected gap.
static int HLandingRead(NSData *value,HLandingRoom *rooms,int cap) {
    // SIMD fields lack a complete Objective-C type encoding on Apple
    // platforms. This fixed native struct array is internal, immutable
    // and copied into aligned local storage rather than boxed as NSValue.
    int count=(int)MIN(value.length/sizeof(HLandingRoom),(NSUInteger)cap);
    if(count)memcpy(rooms,value.bytes,count*sizeof(HLandingRoom));
    return count;
}
static BOOL HLandingContains(simd_float2 p,const HLandingRoom *rooms,int count){
    for(int i=0;i<count;++i)if(simd_distance_squared(p,rooms[i].center)<=rooms[i].radius*rooms[i].radius)return YES;
    return NO;
}
static BOOL HLandingConnector(simd_float2 from,simd_float2 to,const HLandingRoom *rooms,int count){
    if(!count)return NO;
    for(int i=0;i<count;++i){float r2=rooms[i].radius*rooms[i].radius;
        if(simd_distance_squared(from,rooms[i].center)<=r2&&simd_distance_squared(to,rooms[i].center)<=r2)return YES;
    }
    if(count==1||!HLandingContains(from,rooms,count)||!HLandingContains(to,rooms,count))return NO;
    simd_float2 delta=to-from;float length2=simd_length_squared(delta);if(length2<.000001f)return NO;
    simd_float2 intervals[HLocalLandingRoomLimit];int n=0;
    for(int i=0;i<count;++i){
        simd_float2 d=rooms[i].center-from;float at=simd_dot(d,delta)/length2;
        float reach=rooms[i].radius*rooms[i].radius-simd_length_squared(d-at*delta);
        if(reach<0)continue;float half=sqrtf(reach/length2);
        float lo=fmaxf(0,at-half),hi=fminf(1,at+half);if(lo<=hi)intervals[n++]=(simd_float2){lo,hi};
    }
    float covered=0;
    for(int i=0;i<n;++i){
        float next=covered;for(int j=0;j<n;++j)if(intervals[j].x<=covered+.00001f)next=fmaxf(next,intervals[j].y);
        if(next>=1-.00001f)return YES;if(next<=covered+.00001f)return NO;covered=next;
    }
    return NO;
}
- (NSData *)certifiedLandingFor:(HWalkAgenda *)a person:(HPerson *)p mouth:(HLandingApproach)mouth {
    if(!_landingRooms.count||!mouth.valid)return nil;
    HPatrol *path=p.patrol;simd_float2 origin=p.position;
    // Find the actual signed node, never an arbitrary nearby sidewalk.
    const simd_float2 *points=_nodes.bytes;const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    NSMutableIndexSet *anchors=[NSMutableIndexSet indexSet];
    if(a.lastNode>=0)[anchors addIndex:a.lastNode];
    for(NSNumber *k in a.nodesAt)if(k.integerValue>=path.next-1&&k.integerValue<mouth.gate)[anchors addIndex:[a.nodesAt[k] unsignedIntegerValue]];
    for(NSUInteger i=anchors.firstIndex;i!=NSNotFound;i=[anchors indexGreaterThanIndex:i]){
        NSData *values=_landingRooms[@(i)];if(!values.length)continue;
        HLandingRoom rooms[HLandingRoomsPerNode];int count=HLandingRead(values,rooms,HLandingRoomsPerNode);
        if(!HLandingContains(origin,rooms,count)||simd_distance_squared(mouth.start,points[i])>.78f*.78f)continue;
        for(uint32_t j=off[i];j<off[i+1];++j){
            HWalkEdge e=edges[j];
            if(e.crossing<0||[_reservedWalks containsIndex:e.crossing]||[_city crossing:e.crossing]!=mouth.signal)continue;
            simd_float2 axis=simd_normalize(points[e.to]-points[i]);
            if(simd_dot(axis,mouth.direction)<.98f)continue;
            simd_float2 offset=mouth.start-points[i],side={-axis.y,axis.x};
            float lateral=simd_dot(offset,side);
            // The original centerline fallback is as lawful as the
            // original fitted directional lane. Never invent a new one.
            if(fabsf(simd_dot(offset,axis))>.08f||
               (fabsf(lateral)>.08f&&(!(e.lanes&1)||fabsf(lateral-.68f)>.08f)))continue;
            return values;
        }
    }
    return nil;
}
typedef struct {simd_float2 from,to;} HLandingProtectedSegment;
- (BOOL)chooseLandingShoulder:(HPerson *)p leader:(HPerson *)other room:(NSData *)values
                     segments:(const HLandingProtectedSegment *)segments count:(int)segmentCount
                       result:(simd_float2 *)result {
    simd_float2 origin=p.position;
    HLandingRoom rooms[HLandingRoomsPerNode];int count=HLandingRead(values,rooms,HLandingRoomsPerNode);
    simd_float2 center=rooms[0].center,chosen=0;float best=INFINITY;
    // Same physical local-search grid as passBlockage. The straight
    // segment stays wholly inside a convex disk, then is rechecked by
    // the actual native collision reader. No signal triangle is skipped.
    for(int x=-10;x<=10;++x)for(int z=-10;z<=10;++z){
        simd_float2 q=origin+.23f*(simd_float2){x,z};
        float length=simd_distance_squared(origin,q);
        if(length<.66f*.66f||length>=best||length>2.35f*2.35f||
           !HLandingConnector(origin,q,rooms,count))continue;
        BOOL clear=YES;
        for(int i=0;i<segmentCount;++i)if(HLandingSegmentDistanceSquared(q,segments[i].from,segments[i].to)<.66f*.66f){clear=NO;break;}
        if(!clear)continue;
        for(HPerson *walker in _activePeople)if(walker!=p&&walker.activity==HActivityOnFoot){
            if(simd_distance_squared(walker.position,q)<.66f*.66f){clear=NO;break;}
            float before=simd_distance_squared(walker.position,origin),closest=HLandingSegmentDistanceSquared(walker.position,origin,q);
            if(closest<.64f*.64f&&closest<before-.0001f){clear=NO;break;}
            // The chosen shoulder must not become the next immediate
            // physical obstruction for a third nearby moving traveller.
            HPatrol *r=walker.patrol;
            if(walker!=other&&r&&r.next>=1&&r.next<(NSInteger)r.route.count&&!walker.agenda.dwelling&&
               simd_distance_squared(walker.position,center)<16){
                simd_float2 target=HVec(r.route[r.next]),d=target-walker.position;
                float l=simd_length(d);if(l>.05f&&HLandingSegmentDistanceSquared(q,walker.position,walker.position+d*fminf(1,1.34f/l))<.66f*.66f){clear=NO;break;}
            }
        }
        if(!clear||![self verifiedDryLandingFrom:origin to:q])continue;
        chosen=q;best=length;
    }
    if(!isfinite(best))return NO;*result=chosen;return YES;
}
- (BOOL)beginLandingRetreat:(HWalkAgenda *)a person:(HPerson *)p leader:(HPerson *)other target:(simd_float2)chosen resume:(NSInteger)next {
    HPatrol *path=p.patrol;simd_float2 origin=p.position;
    // Use the ordinary retreat state, preserving the original unvisited
    // suffix and every signed gate. When the leader really moves clear,
    // the walker returns over this same physical connector before its trip.
    if(next<1||next>=(NSInteger)path.route.count)return NO;
    NSMutableArray *route=[NSMutableArray arrayWithObjects:HBox(chosen),HBox(origin),nil];
    [route addObjectsFromArray:[path.route subarrayWithRange:NSMakeRange(next,path.route.count-next)]];
    NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
    for(NSNumber *k in a.gates)if(k.integerValue>=next)gates[@(k.integerValue-next+2)]=a.gates[k];
    for(NSNumber *k in a.nodesAt)if(k.integerValue>=next)nodes[@(k.integerValue-next+2)]=a.nodesAt[k];
    HPatrol *revised=[HPatrol new];revised.route=route.copy;revised.next=2;revised.speed=path.speed;
    a.gates=gates.copy;a.nodesAt=nodes.copy;a.retreat=0;a.yieldTo=other;a.blockedAge=0;p.patrol=revised;
    return YES;
}
- (BOOL)yieldAtCertifiedLanding:(HWalkAgenda *)a person:(HPerson *)p dt:(float)dt {
    if(!_landingRooms.count||a.retreat>=0)return NO;
    HPatrol *path=p.patrol;HLandingApproach mouth=HLandingNext(p,a);
    if(!mouth.valid)return NO;
    simd_float2 origin=p.position,forward=HVec(path.route[path.next])-origin;
    float remain=simd_length(forward);if(remain<.035f)return NO;
    HPerson *other=[self blocker:p at:origin+forward/remain*fminf(remain,path.speed*dt)];
    if(!other.agenda||other.agenda.blockedAge<=.85f||a.blockedAge<=.85f)return NO;
    HLandingApproach lead=HLandingNext(other,other.agenda);HPatrol *otherPath=other.patrol;
    if(!lead.valid||mouth.signal!=lead.signal||simd_dot(mouth.direction,lead.direction)<.98f||
       simd_distance_squared(mouth.start,lead.start)>.08f*.08f)return NO;
    simd_float2 otherDelta=HVec(otherPath.route[otherPath.next])-other.position;
    float otherRemain=simd_length(otherDelta);if(otherRemain<.035f)return NO;
    if([self blocker:other at:other.position+otherDelta/otherRemain*fminf(otherRemain,otherPath.speed*dt)]!=p)return NO;
    // The farther traveller yields. Equal-distance ties retain the existing
    // stable spatial resident priority rather than alternating every tick.
    if(mouth.distance<lead.distance-.025f||
       (fabsf(mouth.distance-lead.distance)<=.025f&&[self resident:a.seed orderedBefore:other.agenda.seed]))return NO;
    NSData *values=[self certifiedLandingFor:a person:p mouth:mouth];if(!values.length)return NO;
    HLandingProtectedSegment protect[]={{other.position,lead.start},{lead.start,HVec(otherPath.route[lead.gate])}};
    simd_float2 chosen;
    return [self chooseLandingShoulder:p leader:other room:values segments:protect count:2 result:&chosen]&&
           [self beginLandingRetreat:a person:p leader:other target:chosen resume:path.next];
}
// A verified route waypoint is not necessarily a safe place to stand.
// Once an existing opposing-walker yield is selected, keep that ordinary
// retreat unchanged unless its physical target would block an actual
// waiting signed crossing's already-verified first segment. Only the
// existing signed dry-side room may supply a separate refuge; no crossing
// authority, gate timing, trip goal or actor pose is changed.
- (BOOL)yieldRetreatFromQueuedGate:(HWalkAgenda *)a person:(HPerson *)p blocker:(HPerson *)other targetIndex:(NSInteger)targetIndex resume:(NSInteger)resume {
    HPatrol *path=p.patrol;
    if(!_landingRooms.count||!other||!path||a.dwelling||path.waiting||path.crossing||
       path.next<1||path.next>=(NSInteger)path.route.count||targetIndex<0||targetIndex>=path.next||
       resume<=targetIndex||resume>path.next||
       (targetIndex!=0&&!a.gates[@(targetIndex)]))return NO;
    // Intermediate verified retrace points are never waiting bays. The
    // existing retreat logic walks straight through them. Only intercept
    // its actual final hold selection, before walking into a known ingress.
    if(a.retreat>=0){
        if(targetIndex!=a.retreat-1||resume!=a.retreat+1||a.yieldTo!=other)return NO;
    }else if(targetIndex!=path.next-1||resume!=path.next)return NO;
    simd_float2 origin=p.position,old=HVec(path.route[targetIndex]);
    if(simd_distance_squared(origin,old)>2.35f*2.35f)return NO;
    enum{HLandingMaxProtected=141};HLandingProtectedSegment protect[HLandingMaxProtected];int n=0;
    NSData *selected=nil;float nearest=INFINITY;
    // The blocker still owns the original stable yield priority, but
    // the selected refuge must also leave every real waiting gate clear.
    for(HPerson *walker in _activePeople){
        HWalkAgenda *agenda=walker.agenda;HPatrol *r=walker.patrol;
        if(walker==p||walker.activity!=HActivityOnFoot||!agenda||agenda.dwelling||!r||!r.waiting||!r.crossing||
           r.next<1||r.next>=(NSInteger)r.route.count||agenda.gates[@(r.next)]!=r.crossing||
           simd_distance_squared(walker.position,origin)>25)continue;
        simd_float2 start=HVec(r.route[r.next-1]),end=HVec(r.route[r.next]),axis=end-start;float length=simd_length(axis);
        if(length<.1f||simd_distance_squared(walker.position,start)>.12f*.12f)continue;
        HLandingApproach mouth={start,axis/length,0,r.next,r.crossing,YES};
        NSData *room=[self certifiedLandingFor:agenda person:walker mouth:mouth];
        if(n==HLandingMaxProtected)return NO;protect[n++]=(HLandingProtectedSegment){start,end};
        if(!room.length||HLandingSegmentDistanceSquared(old,start,end)>=.64f*.64f)continue;
        HLandingRoom rooms[HLandingRoomsPerNode];int count=HLandingRead(room,rooms,HLandingRoomsPerNode);
        if(!HLandingContains(origin,rooms,count)||!HLandingContains(old,rooms,count))continue;
        float cost=simd_distance_squared(origin,start);
        if(cost<nearest){selected=room;nearest=cost;}
    }
    if(!selected)return NO;
    HPatrol *r=other.patrol;
    if(r&&r.next>=1&&r.next<(NSInteger)r.route.count){
        simd_float2 target=HVec(r.route[r.next]),d=target-other.position;float length=simd_length(d);
        if(n==HLandingMaxProtected)return NO;
        if(length>.05f)protect[n++]=(HLandingProtectedSegment){other.position,other.position+d*fminf(1,1.34f/length)};
    }
    simd_float2 chosen;
    if(![self chooseLandingShoulder:p leader:other room:selected segments:protect count:n result:&chosen])return NO;
    // On an existing retreat, resume from the next original traveled
    // waypoint ahead of this exact position, not the former route cursor.
    return [self beginLandingRetreat:a person:p leader:other target:chosen resume:resume];
}
static BOOL HLandingAttemptedStep(HPerson *p,HWalkAgenda *a,float dt,simd_float2 *result) {
    HPatrol *path=p.patrol;
    // This is read-only conflict observation. A signed walker that has already
    // admitted its first step (waiting==NO) may physically be blocked by a
    // dry-side retreat, even while the crossing controller remains on the
    // current segment. Never use this as authority to alter the signed
    // actor's path: passBlockage and yieldAtCertifiedLanding still reject it.
    if(!a||!path||p.activity!=HActivityOnFoot||a.dwelling||path.waiting||
       path.next<1||path.next>=(NSInteger)path.route.count)return NO;
    NSInteger index=a.retreat>=0?a.retreat:path.next;
    if(index<0||index>=(NSInteger)path.route.count)return NO;
    simd_float2 d=HVec(path.route[index])-p.position;float remain=simd_length(d);
    if(remain<(a.retreat>=0?.06f:.035f))return NO;
    float speed=a.retreat>=0?.85f:path.speed;
    *result=p.position+d*(fminf(remain,speed*dt)/remain);return YES;
}
static BOOL HLandingWaitingFor(HPerson *p,HWalkAgenda *a,HPerson *other) {
    // At an existing retreat waypoint the normal logic already waits for
    // this actual leader to leave the 2.35m neighbourhood. This is a
    // genuine reciprocal dependency when that leader cannot get past us.
    HPatrol *path=p.patrol;
    return a&&path&&other&&p.activity==HActivityOnFoot&&!a.dwelling&&!path.waiting&&!path.crossing&&
        a.retreat>=0&&a.retreat<(NSInteger)path.route.count&&a.yieldTo==other&&
        simd_distance_squared(p.position,HVec(path.route[a.retreat]))<.06f*.06f&&
        simd_distance_squared(p.position,other.position)<=2.35f*2.35f;
}
- (BOOL)mutualLandingBlock:(HWalkAgenda *)a person:(HPerson *)p dt:(float)dt {
    simd_float2 next;
    HPerson *other=nil;
    if(a.blockedAge>.85f&&HLandingAttemptedStep(p,a,dt,&next))other=[self blocker:p at:next];
    if(!other&&HLandingWaitingFor(p,a,a.yieldTo))other=a.yieldTo;
    if(!other.agenda)return NO;
    if(HLandingWaitingFor(other,other.agenda,p))return YES;
    return other.agenda.blockedAge>.85f&&HLandingAttemptedStep(other,other.agenda,dt,&next)&&
           [self blocker:other at:next]==p;
}

// Keep the original route-first strip search exactly. Its successful
// detours must never be replaced by a wider, cosmetically different route.
- (BOOL)findPassingPath:(HWalkAgenda *)a person:(HPerson *)p landingRooms:(BOOL)allowLanding {
    HPatrol *path=p.patrol;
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
    // Real approach AND exit may need the elbow around an existing signed
    // landing, including an already-blocked retreat. Only graph anchors
    // on this original local route can supply the certified room cover.
    // The existing 'last' bound still stops strictly before any next gate.
    simd_float2 origin=p.position,people[140];int nearby=0;
    HLandingRoom rooms[HLocalLandingRoomLimit];int roomCount=0;
    if(allowLanding)for(NSUInteger n=nodes.firstIndex;n!=NSNotFound&&roomCount<HLocalLandingRoomLimit;n=[nodes indexGreaterThanIndex:n]){
        if(simd_distance_squared(origin,points[n])>25)continue;
        roomCount+=HLandingRead(_landingRooms[@(n)],rooms+roomCount,HLocalLandingRoomLimit-roomCount);
    }
    if((!count&&!roomCount)||(allowLanding&&!roomCount))return NO;
    for(HPerson *other in _activePeople)if(other!=p&&other.activity==HActivityOnFoot&&
       simd_distance_squared(origin,other.position)<25&&nearby<140)people[nearby++]=other.position;
    const HLocalStrip *stripPtr=strips;const simd_float2 *peoplePtr=people;const HLandingRoom *roomPtr=rooms;
    BOOL (^segment)(simd_float2,simd_float2)=^BOOL(simd_float2 from,simd_float2 to) {
        BOOL inRoom=HLandingConnector(from,to,roomPtr,roomCount);
        int n=MAX(1,(int)ceilf(simd_distance(from,to)/.12f));
        for(int k=1;k<=n;++k){
            simd_float2 q=simd_mix(from,to,(float)k/n);
            if(!inRoom&&!HInLocalStrips(q,stripPtr,count))return NO;
            for(int i=0;i<nearby;++i)if(simd_distance_squared(peoplePtr[i],q)<.66f*.66f)return NO;
        }
        return YES;
    };
    // Small fixed grid centered on the actor. Search only reachable cells,
    // use actual route points as the connection to the unchanged suffix.
    enum{side=27,middle=13,cells=side*side};const float spacing=.23f;
    uint8_t visited[cells]={0};int previous[cells],queue[cells],head=0,tail=0;
    int start=middle*side+middle,finish=-1,join=-1;BOOL partial=NO;simd_float2 rejoin=0;queue[tail++]=start;visited[start]=1;previous[start]=-1;
    simd_float2 (^point)(int)=^simd_float2(int i){return origin+(simd_float2){i%side-middle,i/side-middle}*spacing;};
    const int dx[]={1,1,0,-1,-1,-1,0,1},dy[]={0,1,1,1,0,-1,-1,-1};
    // Scope the new fallback to a person physically occupying this particular
    // intermediate graph point, not other stops, unrelated queues or open roads.
    BOOL occupiedMid=NO;
    if(last>path.next)for(int k=0;k<nearby;k++)
        if(simd_distance_squared(people[k],HVec(path.route[path.next]))<.66f*.66f){occupiedMid=YES;break;}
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
        // A candidate less than one cell away still needs a genuine first
        // step. Do not abort the entire local search on a zero-length prefix.
        if(join>=0&&(i!=start||!occupiedMid))break;
        if(i==start&&join>=0){join=finish=-1;partial=NO;}
        for(int k=0;k<8;++k) {
            int x=i%side+dx[k],y=i/side+dy[k];
            if(x<0||x>=side||y<0||y>=side)continue;
            int j=y*side+x;if(visited[j])continue;
            if(!segment(q,point(j)))continue;
            visited[j]=1;previous[j]=i;queue[tail++]=j;
        }
    }
    // A walker can stand ON the next original subdivision. If the following
    // straight runs farther than this search window, none of its *vertices*
    // is reachable, even with ample certified pavement on both sides. Only
    // after the normal search failed, rejoin the verified interior of a
    // later, non-gated segment. Never bypass a crossing start, use a through
    // node as a waiting bay, replace the endpoint or advance an agenda here.
    if(join<0&&occupiedMid){
        float best=INFINITY;
        for(int k=1;k<tail;++k){
            int i=queue[k];simd_float2 q=point(i);
            { int j=(int)path.next+1; // immediate verified continuation only
                simd_float2 u=HVec(path.route[j-1]),v=HVec(path.route[j]),d=v-u;
                float d2=simd_length_squared(d);if(d2<.75f*.75f)continue;
                float t=simd_dot(q-u,d)/d2;if(t<=0||t>=1)continue;
                float l=sqrtf(d2);if(t*l<.36f||(1-t)*l<.36f)continue;
                simd_float2 h=u+t*d;
                float a=simd_distance_squared(q,h),b=simd_distance_squared(origin,h);
                if(a>.34f*.34f||b<1.15f*1.15f||!segment(q,h))continue;
                // Prefer the shortest legitimate detour before the unchanged
                // suffix, not an arbitrary jump to the last nearby segment.
                float score=simd_distance(origin,q)+sqrtf(a)+.03f*(j-path.next);
                if(score<best){best=score;join=j;finish=i;partial=YES;rejoin=h;}
            }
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
        if(allowLanding&&HLandingConnector(u,v,roomPtr,roomCount)&&![self verifiedDryLandingFrom:u to:v])return NO;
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

- (BOOL)passBlockage:(HWalkAgenda *)a person:(HPerson *)p time:(float)time dt:(float)dt {
    HPatrol *path=p.patrol;
    if(time<_nextPedestrianBypass||time<a.pedestrianRetryAt||!path||path.waiting||path.crossing||a.dwelling||
       path.next<1||path.next>=(NSInteger)path.route.count)return NO;
    a.pedestrianRetryAt=time+2.5f+(Mix(a.randomIdentity)%100)*.01f;
    _nextPedestrianBypass=time+.07f;
    if([self findPassingPath:a person:p landingRooms:NO])return YES;
    // The wider certified room is not an alternative normal route policy.
    // Consult it only after the actual route solver failed and two actual
    // walkers prevent each other's movement (or an existing yield wait).
    if(!_landingRooms.count||![self mutualLandingBlock:a person:p dt:dt])return NO;
    if([self findPassingPath:a person:p landingRooms:YES]){
        printf("ROOMPASS\t%.3f\t%s\t%.3f\t%.3f\n",time,p.identifier.UTF8String,p.position.x,p.position.y);return YES;
    }
    BOOL shoulder=[self yieldAtCertifiedLanding:a person:p dt:dt];
    if(shoulder)printf("ROOMSHOULDER\t%.3f\t%s\t%.3f\t%.3f\n",time,p.identifier.UTF8String,p.position.x,p.position.y);
    return shoulder;
}

// No eight-second constant per crossing: the original walk window is seven
// seconds in a complete vehicle/clearance cycle. Estimate only from the same
// legal signal, paths, turn rate and speed as the real walker, never its future.
static float TransitFootAccessFrom(NSArray<NSValue *> *route,NSDictionary *gates,simd_float2 prev,float bearing,float speed,float time,float horizon) {
    if(route.count<2||!(speed>0))return INFINITY;
    float now=time;
    for(NSUInteger i=1;i<route.count;i++){
        simd_float2 end=HVec(route[i]),delta=end-prev;float length=simd_length(delta);
        if(length<.001f){prev=end;continue;}
        float face=HBearing(delta),ready=now+fmaxf(0,fabsf(HShortAngle(face-bearing))-.23f)/5.f;
        id<HSignal> gate=gates[@(i)];
        if(gate&&![gate allowsWalkingAt:ready]){
            if([gate respondsToSelector:@selector(nextWalkingTimeAt:)])ready=[gate nextWalkingTimeAt:ready];
            else while(ready<=time+horizon&&![gate allowsWalkingAt:ready])ready+=.25f;
        }
        now=ready+length/speed;if(!isfinite(now)||now>time+horizon)return INFINITY;
        prev=end;bearing=face;
    }
    return now-time;
}
static float TransitFootAccess(NSArray<NSValue *> *route,NSDictionary *gates,HPerson *p,float speed,float time,float horizon) {
    return TransitFootAccessFrom(route,gates,p.position,p.yaw,speed,time,horizon);
}
- (BOOL)commuteWalk:(HWalkAgenda *)a person:(HPerson *)p to:(NSInteger)node preferred:(NSArray *)preferred gates:(NSDictionary *)gates nodes:(NSDictionary *)nodes {
    if(node<0||a.current<0||a.current==node)return NO;
    NSMutableDictionary *g=[NSMutableDictionary dictionary],*n=[NSMutableDictionary dictionary];
    NSArray *route=preferred?:[self path:(int)a.current to:(int)node gates:g nodesAt:n];
    if(route.count<2)return NO;if(preferred){[g addEntriesFromDictionary:gates];[n addEntriesFromDictionary:nodes];}
    a.goal=node;a.gates=g.copy;a.nodesAt=n.copy;a.dwelling=NO;a.hasVisitStart=NO;a.visiting=NO;a.retreat=-1;a.blockedAge=0;a.yieldTo=nil;
    HPatrol *path=[HPatrol new];path.route=route;path.next=1;path.speed=1.28f+(Mix(a.randomIdentity)%7)*.09f;
    path.waiting=a.gates[@1]!=nil;path.crossing=a.gates[@1];p.patrol=path;return YES;
}
- (BOOL)planCommute:(HWalkAgenda *)a person:(HPerson *)p address:(NSInteger)address kind:(HWalkPlace)kind time:(float)time focus:(const simd_float2 *)focus {
    if(a.commuteAddress||address<0||!_dwellFacings[@((uint64_t)address*5+kind)])return NO;
    if(kind!=HWalkWork&&kind!=HWalkHome)return NO;
    float speed=1.28f+(Mix(a.randomIdentity)%7)*.09f,direct=simd_distance(p.position,[self point:(int)address])/speed;
    HWalkTransitOffer *best=nil;float bestTime=direct-8.f;NSArray *bestRoute=nil,*bestTail=nil;
    NSDictionary *bestG=nil,*bestN=nil,*tailG=nil,*tailN=nil;NSInteger stem=-1;
    const uint32_t *off=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
    for(HWalkTransitOffer *l in _transitOffers){
        if(!l.commuteOnly||!_commuteAccess[l.origin]||!_commuteAccess[l.destination])continue;
        float first=[self accessCost:a.current station:l.origin],last=[self accessCost:address station:l.destination],eta=l.arrival-time;
        if(first>215||last>215||eta<0||eta+l.rideSeconds+last/speed>=bestTime)continue;
        NSInteger head=edges[off[l.origin.intValue]].to;
        NSMutableDictionary *g=[NSMutableDictionary dictionary],*n=[NSMutableDictionary dictionary];
        NSArray *r=head==a.current?nil:[self path:(int)a.current to:(int)head gates:g nodesAt:n];
        if(head!=a.current&&(!r||(focus&&!NeighborhoodTrip(r,1,p.position,*focus))))continue;
        if(head==a.current&&focus&&simd_distance(p.position,*focus)>60)continue;
        float approach=(r?TransitFootAccess(r,g,p,speed,time,eta):0)+edges[off[l.origin.intValue]].cost/speed+2.f;
        if(!isfinite(approach)||eta<approach||eta>approach+65.f)continue;
        float ride=l.datedRideSeconds;if(!isfinite(ride)||eta+ride+last/speed>=bestTime)continue;
        NSMutableDictionary *endG=[NSMutableDictionary dictionary],*endN=[NSMutableDictionary dictionary];
        NSArray *tail=[self path:l.destination.intValue to:(int)address gates:endG nodesAt:endN];if(tail.count<2)continue;
        simd_float2 lastOrigin=HVec(tail.firstObject),next=HVec(tail[1]);float bearing=HBearing(next-lastOrigin);
        // Real path to this resident's actual entrance, at the forecast
        // destination time. Allow a full half-turn upon stepping off.
        float egress=TransitFootAccessFrom(tail,endG,lastOrigin,bearing,speed,time+eta+ride,360.f)+.63f;
        float total=eta+ride+egress;if(!isfinite(total)||total>=bestTime)continue;
        bestTime=total;best=l;bestRoute=r;bestG=g;bestN=n;bestTail=tail;tailG=endG;tailN=endN;stem=head;
    }
    if(!best)return NO;
    a.commuteEgressRoute=bestTail;a.commuteEgressGates=tailG;a.commuteEgressNodes=tailN;
    a.commuteAddress=@(address);a.commutePurpose=kind;a.commutePhase=HCommuteAccess;a.destination=kind;a.intendedTransitLeg=best;a.transitOffer=nil;
    if(stem==a.current) {if([self advanceCommuteAtNode:a person:p time:time])return YES;}
    else if([self commuteWalk:a person:p to:stem preferred:bestRoute gates:bestG nodes:bestN])return YES;
    a.commuteAddress=nil;a.commutePhase=HCommuteNone;a.intendedTransitLeg=nil;return NO;
}
- (BOOL)advanceCommuteAtNode:(HWalkAgenda *)a person:(HPerson *)p time:(float)time {
    HWalkTransitOffer *intent=a.intendedTransitLeg;float speed=1.28f+(Mix(a.randomIdentity)%7)*.09f;
    for(HWalkTransitOffer *now in _transitOffers){
        if(!now.commuteOnly||![now servesSameLegAs:intent]||now.arrival<time||now.arrival>time+75.f)continue;
        float remaining=(now.arrival-time)+now.datedRideSeconds+[self accessCost:a.commuteAddress.integerValue station:now.destination]/speed;
        if(!isfinite(remaining)||remaining+8.f>=simd_distance(p.position,[self point:a.commuteAddress.intValue])/speed)continue;
        // Reserve only now, independently at each original physical pad. Both
        // the access stem and the final boarder already fit in an 8m curb bay.
        for(NSNumber *pad in now.alternateOrigin?@[now.origin,now.alternateOrigin]:@[now.origin]){
            if(simd_distance([self point:pad.intValue],p.position)>8.f||[self goalOccupied:pad.integerValue except:a])continue;
            NSMutableDictionary *g=[NSMutableDictionary dictionary],*n=[NSMutableDictionary dictionary];
            NSArray *r=[self path:(int)a.current to:pad.intValue gates:g nodesAt:n];if(!r)continue;
            float d=0;for(NSUInteger k=1;k<r.count;k++)d+=simd_distance(HVec(r[k-1]),HVec(r[k]));
            if(d>10.f||TransitFootAccess(r,g,p,speed,time,75)>now.arrival-time+2.f)continue;
            if(![self commuteWalk:a person:p to:pad.integerValue preferred:r gates:g nodes:n])continue;
            a.commutePhase=HCommutePlatform;a.destination=HWalkTransit;a.intendedTransitLeg=now;a.transitOffer=now;++_scheduledTransitTrips;return YES;
        }
    }
    // A missed bus or full physical place is not an arrival. Move on from the
    // same actual node; don't park a body on a through walk or steal a pad.
    a.commuteAddress=nil;a.commutePhase=HCommuteNone;a.intendedTransitLeg=nil;a.transitOffer=nil;a.commuteRetryAfter=time+30.f;
    a.dwelling=NO;a.visiting=NO;p.patrol=nil;[self route:a person:p time:time];return YES;
}
- (void)claimNearSignedCurb:(HWalkAgenda *)a person:(HPerson *)p time:(float)time {
    NSNumber *origin=a.farStation;a.farStation=nil;
    HWalkTransitOffer *intent=a.intendedTransitLeg?:a.transitOffer;
    float speed=1.28f+(Mix(a.randomIdentity)%7)*.09f;
    // A public-place visitor may still make an ordinary short stop with no
    // bus. Someone who specifically set out for a coach needs a live forecast.
    HWalkTransitOffer *pickup=nil;
    for(HWalkTransitOffer *offer in _transitOffers)if(!offer.commuteOnly&&[offer.origin isEqual:origin]&&
        (!intent||[offer servesSameLegAs:intent])&&offer.arrival>=time&&offer.arrival<=time+75.f){pickup=offer;break;}
    if(pickup||!intent){
        NSNumber *alt=pickup.alternateOrigin;NSArray *places=alt?@[origin,alt]:@[origin];
        for(NSNumber *pnode in places){
            NSInteger n=pnode.integerValue;
            if(simd_distance([self point:(int)n],p.position)>8.f||[self goalOccupied:n except:a])continue;
            NSMutableDictionary *g=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
            NSArray *path=[self path:(int)a.current to:(int)n gates:g nodesAt:nodes];if(!path)continue;
            float m=0;for(NSUInteger i=1;i<path.count;++i)m+=simd_distance(HVec(path[i-1]),HVec(path[i]));
            if(m>10.f||(pickup&&TransitFootAccess(path,g,p,speed,time,75)>pickup.arrival-time+2.f))continue;
            if(![self commuteWalk:a person:p to:n preferred:path gates:g nodes:nodes])continue;
            a.destination=HWalkTransit;a.intendedTransitLeg=intent;a.transitOffer=pickup;return;
        }
    }
    // Same physical street node. No completed trip or synthetic wait.
    a.intendedTransitLeg=nil;a.transitOffer=nil;a.dwelling=NO;a.visiting=NO;p.patrol=nil;
    [self route:a person:p time:time];
}
- (BOOL)route:(HWalkAgenda *)a person:(HPerson *)person time:(float)time {
    return [self route:a person:person time:time focus:NULL];
}
- (BOOL)route:(HWalkAgenda *)a person:(HPerson *)person time:(float)time focus:(const simd_float2 *)focus {
    // Sample the city clock only when selecting a new objective. Resumed
    // pending journeys and active walkers never consult it.
    float hour=[_city respondsToSelector:@selector(hourAtSimulationTime:)] ? [_city hourAtSimulationTime:time] : 12;
    uint32_t identity=a.randomIdentity;
    uint32_t seed=Mix(identity+a.completedTrips*7919+(uint32_t)(time/90));
    HWalkPlan plan=HWalkPlanKinds(identity,(uint32_t)a.completedTrips,seed,hour,focus!=NULL);
    NSInteger goal=-1;NSArray *route=nil;NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodesAt=[NSMutableDictionary dictionary];
    HWalkTransitOffer *nextOffer=nil,*intendedLeg=nil;
    for(int attempt=0;attempt<plan.count&&!route;attempt++){
        HWalkPlace kind=plan.kinds[attempt];
        // Only a genuine agenda transit preference may take a scheduled
        // offer. Use the same graph search, occupied-goal and focus rules;
        // otherwise fall through to ordinary transit/other destination.
        if(kind==HWalkTransit&&!a.transient){
            // Select the resident's normal destination first, using the same
            // street graph, stable identity, activity, radius and competition
            // as any other visit. A bus offer can serve that trip; its arrival
            // must not divert a whole district to one otherwise unrelated stop.
            NSInteger intendedVisit=[self choose:kind from:a.current seed:seed+attempt focus:focus];
            NSNumber *served=intendedVisit>=0?(_canonicalStopAtPad[@(intendedVisit)]?:@(intendedVisit)):nil;
            for(HWalkTransitOffer *offer in _transitOffers) {
                if(offer.commuteOnly)continue;
                NSInteger candidate=offer.origin.integerValue,alight=offer.destination.integerValue;
                NSUInteger count=_nodes.length/sizeof(simd_float2);
                if(!offer.origin||!offer.destination||candidate<0||alight<0||(NSUInteger)candidate>=count||(NSUInteger)alight>=count||candidate==alight||candidate==a.current){continue;}
                // Reserve the main place first. A faraway traveller does not
                // also own the separate off-through place at the same stop.
                // The independent platform is at most 2.05 m from the main
                // place. Reject far-away offers without inspecting a crowd.
                if(simd_distance([self point:(int)candidate],person.position)>(focus?215.f:155.f)+2.05f)continue;
                if(simd_distance([self point:(int)candidate],person.position)<=8.f&&[self goalOccupied:candidate except:a]){
                    NSNumber *next=offer.alternateOrigin;
                    if(!next||![_reservePadAtStop[@(candidate)] isEqual:next]||[self goalOccupied:next.integerValue except:a])continue;
                    candidate=next.integerValue;
                }
                if(candidate==a.current)continue;
                simd_float2 stop=[self point:(int)candidate];
                float straight=simd_distance(stop,person.position),ride=simd_distance(stop,[self point:(int)alight]);
                // A short approach plus a genuine useful ride is not a short
                // patrol. Keep the 24m minimum on the entire trip and retain
                // graph, occupancy, focus, real departure and timing gates.
                if(!isfinite(straight)||!isfinite(ride)||straight+ride<24.f||straight>(focus?215:155)){continue;}
                if(straight<=8.f&&[self goalOccupied:candidate except:a]){continue;}
                [gates removeAllObjects];[nodesAt removeAllObjects];
                NSArray *candidateRoute=[self path:(int)a.current to:(int)candidate gates:gates nodesAt:nodesAt];
                if(!candidateRoute)continue;
                // Existing public destination (or a real journey to work) may
                // legitimately require a crossing. Do not divert unrelated
                // optional foot traffic across a signal to chase an arriving
                // coach; somebody on its own pavement may take it normally.
                if(![offer.origin isEqual:served]&&gates.count)continue;
                if(focus&&!NeighborhoodTrip(candidateRoute,1,person.position,*focus)){continue;}
                float speed=1.28f+(Mix(a.randomIdentity)%7)*.09f,eta=offer.arrival-time;
                float walk=TransitFootAccess(candidateRoute,gates,person,speed,time,eta)+3.f;
                if(eta<walk+2.f){continue;}
                if(eta>walk+65.f){continue;}
                goal=candidate;route=candidateRoute;a.destination=HWalkTransit;nextOffer=offer;++_scheduledTransitTrips;break;
            }
            if(route)break;
            // A local resident can intend to use a real line before a live
            // arrival comes into forecast range. This is a distinction between
            // published service and a dated bus: no seat, door, time or dwell
            // is granted. Only one third of pre-existing transit preferences
            // consider this short catchment. No other activity is converted.
            if(_publishedTransitLegs.count&&Mix(identity+(uint32_t)a.completedTrips*7919u+0xd12c41u)%3u==0) {
                float best=60.f+1e-4f;
                for(HWalkTransitOffer *line in _publishedTransitLegs) {
                    int n=line.origin.intValue;simd_float2 anchor=[self point:n];
                    if(simd_distance_squared(anchor,person.position)>52.05f*52.05f)continue;
                    if(simd_distance(anchor,person.position)<=8.f&&[self goalOccupied:n except:a]){
                        if(!line.alternateOrigin||![_reservePadAtStop[line.origin] isEqual:line.alternateOrigin])continue;
                        n=line.alternateOrigin.intValue;if([self goalOccupied:n except:a])continue;
                    }
                    if(n==a.current)continue;
                    anchor=[self point:n];float d=simd_distance(anchor,person.position);
                    if(d<.75f||d>50.f||d+simd_distance(anchor,[self point:line.destination.intValue])<24.f)continue;
                    if(intendedLeg&&[intendedLeg servesSameLegAs:line]&&n==goal)continue;
                    NSMutableDictionary *cg=[NSMutableDictionary dictionary],*cn=[NSMutableDictionary dictionary];
                    NSArray *cr=[self path:(int)a.current to:n gates:cg nodesAt:cn];
                    if(!cr||(focus&&!NeighborhoodTrip(cr,1,person.position,*focus)))continue;
                    if(![line.origin isEqual:served]&&cg.count)continue;
                    float speed=1.28f+(Mix(a.randomIdentity)%7)*.09f;
                    float access=TransitFootAccess(cr,cg,person,speed,time,best)+3.f;
                    if(access>=best)continue;
                    goal=n;route=cr;gates=cg;nodesAt=cn;best=access;intendedLeg=line;
                }
                if(route){a.destination=HWalkTransit;break;}
            }
        }
        goal=kind==HWalkHome?a.home:kind==HWalkWork?a.work:-1;
        if(!a.transient&&goal>=0&&simd_distance([self point:(int)goal],person.position)>215.f){
            // Preserve a known long-distance destination. Do not silently use a
            // different workplace as a vanilla noon-circuit fallback.
            if(time>=a.commuteRetryAfter&&[self planCommute:a person:person address:goal kind:kind time:time focus:focus])return YES;
            continue;
        }
        float distance=goal>=0?simd_distance([self point:(int)goal],person.position):0;
        BOOL eligible=goal>=0&&distance>=24&&distance<=(focus?215:160)&&![self goalOccupied:goal except:a];
        // A known home/work remains its real address. If that particular trip
        // would move away from the neighborhood, another suitable resident can
        // be promoted instead; never rewrite the saved address to fill a quota.
        if(focus&&goal>=0&&(!eligible||WalkEntry(person.position,[self point:(int)goal],*focus,60)>100))continue;
        // Outside the old noon circuit, a resident already near its own
        // home/work (or whose address is inaccessible) tries another
        // activity instead of repeatedly selecting somebody else's home.
        if(!plan.legacy&&goal>=0&&!eligible)continue;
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
        NSInteger street=[self chooseStreetFrom:a.current position:person.position seed:seed focus:focus except:a];
        if(street>=0){goal=street;[gates removeAllObjects];[nodesAt removeAllObjects];route=[self path:(int)a.current to:(int)goal gates:gates nodesAt:nodesAt];}
        if(focus&&(!route||!NeighborhoodTrip(route,1,person.position,*focus)))return NO;
        if(route)a.destination=HWalkStreet;
    }
    if(!route){a.dwelling=YES;a.visiting=NO;a.dwellUntil=time+.7f+(seed%9)*.1f;person.speed=0;return NO;}
    a.farStation=nil;
    if(a.destination==HWalkTransit&&goal>=0){
        NSNumber *canonical=_canonicalStopAtPad[@(goal)]?:@(goal);
        if(_commuteAccess[canonical]&&simd_distance(person.position,[self point:canonical.intValue])>8.f){
            const uint32_t *offsets=_offsets.bytes;const HWalkEdge *edges=_edges.bytes;
            NSInteger stem=edges[offsets[canonical.intValue]].to;
            NSMutableDictionary *cg=[NSMutableDictionary dictionary],*cn=[NSMutableDictionary dictionary];
            NSArray *access=[self path:(int)a.current to:(int)stem gates:cg nodesAt:cn];
            if(!access||(focus&&!NeighborhoodTrip(access,1,person.position,*focus))){
                a.dwelling=YES;a.visiting=NO;a.dwellUntil=time+.85f;person.speed=0;return NO;
            }
            goal=stem;route=access;gates=cg;nodesAt=cn;a.farStation=canonical;
        }
    }
    a.transitOffer=nextOffer;a.intendedTransitLeg=intendedLeg;a.hasVisitStart=NO;
    a.goal=goal;a.gates=gates.copy;a.nodesAt=nodesAt.copy;a.dwelling=NO;a.visiting=NO;a.retreat=-1;a.blockedAge=0;a.yieldTo=nil;
    HPatrol *path=[HPatrol new];path.route=route;path.next=1;path.speed=1.28f+(Mix(a.randomIdentity)%7)*.09f;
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
         (uint32_t)a.completedTrips,pending?time+remaining/fmaxf(1,path.speed)+(path.waiting?8:0):fmaxf(time,a.dwellUntil),pending,a.dwelling,a.visiting};
    if(a.farStation) {
        state.node=(int)a.lastNode;state.goal=-1;state.pending=NO;state.dwelling=NO;state.visiting=NO;state.arrival=time;
    }
    if(a.commuteAddress){
        state.commuteAddressPlusOne=(int)a.commuteAddress.integerValue+1;state.commutePurpose=(int)a.commutePurpose;
        state.commuteEgress=a.commutePhase==HCommuteEgress;
        state.node=(int)a.lastNode;state.goal=-1;state.pending=NO;state.dwelling=NO;state.visiting=NO;state.arrival=time;
    }
    _remote[@(a.seed)]=[NSValue valueWithBytes:&state objCType:@encode(HRemoteWalker)];
}
- (HRemoteWalker)state:(NSNumber *)seed time:(float)time {
    HRemoteWalker state={seed.intValue,-1,-1,-1,HWalkStreet,0,0,NO,NO,NO};
    NSValue *stored=_remote[seed];
    if(stored){[stored getValue:&state size:sizeof(state)];
        if(state.pending&&time>=state.arrival){state.node=state.goal;state.pending=NO;state.trips++;
            state.dwelling=YES;state.visiting=YES;
            state.arrival+=[self dwellForNode:state.goal kind:state.kind seed:seed.integerValue trips:state.trips facing:NULL];}
        if(state.dwelling&&time>=state.arrival){state.dwelling=NO;state.visiting=NO;}
    }
    return state;
}
- (simd_float2)spawnPoint:(NSNumber *)seed time:(float)time {
    return [self point:[self state:seed time:time].node];
}
- (BOOL)goalOccupied:(NSInteger)goal except:(HWalkAgenda *)agenda {
    for(HPerson *person in _activePeople)if(person.agenda&&person.agenda!=agenda){
        if(person.transitLanding&&person.transitLanding.integerValue==goal)return YES;
        if(person.agenda.commutePhase!=HCommuteAccess&&!person.agenda.farStation&&person.agenda.goal==goal)return YES;
    }
    return NO;
}
static BOOL BenchPlayerBlocks(HPerson *person,simd_float2 point,BOOL reserve) {
    HPerson *player=person.benchObserver;
    if(!player||player.activity!=HActivityOnFoot)return NO;
    float d=simd_distance(player.position,point);
    // During an established action a step away remains possible; never walk
    // into the actual player's body, even when the ordinary crowd can bump.
    return d<.70f&&(reserve||d<simd_distance(player.position,person.position)+.001f);
}
- (HBenchVisit *)beginBench:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time {
    HBenchAnchor *a=_benches[@(agenda.goal)];if(!a||agenda.destination!=HWalkPark||agenda.dwellUntil-time<9||simd_distance(person.position,a.leaf)>.045f)return nil;
    HBenchMotion *motion=HBenchMotionForAppearance(person.appearance);if(!motion)return nil;
    for(HPerson *other in _activePeople)if(other!=person&&other.agenda.benchVisit.anchor.fixture==a.fixture&&other.agenda.benchVisit)return nil;
    simd_float2 entry=[a point:[motion rootAtFrame:0]],exit=[a point:[motion rootAtFrame:motion.frames-1]];
    // Actual packed support and collision, not just a map plan height. The
    // two soles stay on the same flat pavement as the physical HPR5 board.
    for(float side=-.36f;side<=.361f;side+=.18f)for(float z=.46f;z<=.961f;z+=.10f){
        NSNumber *floor=[_city groundSurfaceAt:[a point:(simd_float2){side,z}]];
        if(!floor||fabsf(floor.floatValue-a.center.y)>.025f)return nil;
    }
    for(int dir=0;dir<2;++dir){simd_float2 q=dir?exit:entry;float length=simd_distance(q,a.leaf);int n=MAX(1,(int)ceilf(length/.1f));
        for(int i=0;i<=n;++i){float t=(float)i/n;simd_float2 p=a.leaf+t*(q-a.leaf);NSNumber *floor=[_city groundSurfaceAt:p];
            if(!floor||[_city blocks:p radius:.24f altitude:floor.floatValue travelHeight:nil]||[self blocker:person at:p]||BenchPlayerBlocks(person,p,YES))return nil;}}
    for(int i=0;i<motion.frames;++i){simd_float2 p=[a point:[motion rootAtFrame:i]];
        if(![_city publicBench:a.fixture clearAt:p radius:.34f floor:a.center.y]||[self blocker:person at:p]||BenchPlayerBlocks(person,p,YES))return nil;}
    HBenchVisit *visit=[HBenchVisit new];visit.anchor=a;visit.motion=motion;person.benchInterrupted=NO;return visit;
}

- (BOOL)advanceBench:(HBenchVisit *)visit person:(HPerson *)person dt:(float)dt time:(float)time until:(float)until traffic:(HWalkTrafficCheck)traffic {
    HBenchAnchor *a=visit.anchor;HBenchMotion *clip=visit.motion;
    simd_float2 entry=[a point:[clip rootAtFrame:0]];
    // Normal grounded walking to and from the real measured old leisure leaf.
    if(visit.stage==HBenchApproach||visit.stage==HBenchReturn) {
        if(visit.stage==HBenchApproach&&time+6>=until)visit.stage=HBenchReturn;
        simd_float2 target=visit.stage==HBenchReturn?a.leaf:entry,delta=target-person.position;float remain=simd_length(delta);
        if(remain<.002f){person.speed=0;
            if(visit.stage==HBenchReturn){person.benchInterrupted=NO;return YES;}
            visit.stage=HBenchAlign;return NO;}
        float turn=HBearing(delta);[person turnToward:turn dt:dt];if(fabsf(HShortAngle(turn-person.yaw))>.23f){person.speed=0;return NO;}
        float step=fminf(remain,1.05f*dt);simd_float2 next=person.position+delta*(step/remain),hazard;
        NSNumber *floor=[_city groundSurfaceAt:next];
        if(!floor||[_city blocks:next radius:.24f altitude:floor.floatValue travelHeight:nil]||[self blocker:person at:next]||BenchPlayerBlocks(person,next,NO)||
           (traffic&&traffic(person.position,next,NO,&hazard))){person.speed=0;return NO;}
        person.position=next;person.speed=step/dt;return NO;
    }
    if(visit.stage==HBenchAlign){person.speed=0;
        if(time+6>=until||person.benchInterrupted){visit.stage=HBenchReturn;return NO;}
        float facing=HShortAngle(M_PI-a.yaw);[person turnToward:facing dt:dt];
        if(fabsf(HShortAngle(facing-person.yaw))>.018f)return NO;
        if([self blocker:person at:entry]||BenchPlayerBlocks(person,entry,YES))return NO;
        visit.stage=HBenchRecorded;person.benchFloor=@(a.center.y);person.benchFixture=@(a.fixture);person.benchProgress=@0;return NO;
    }
    // One captured sit, repeated quiet captured subrange, and the original
    // recorded stand-up. Root and pose are advanced together; no teleport,
    // reverse car entry, synthetic pose or stand-up cut is possible.
    person.speed=0;
    float next=fminf(visit.frame+30*dt,clip.frames-1);
    if(visit.frame<=clip.idleEnd&&next>clip.idleEnd&&!visit.leaving){
        if(person.benchInterrupted||time+(clip.frames-clip.idleEnd)/30.f+simd_distance(person.position,a.leaf)/1.05f+1.5f>=until)visit.leaving=YES;
        else next=clip.idleStart+(next-clip.idleEnd);
    }
    simd_float2 pos=[a point:[clip rootAtFrame:next]],hazard;
    if(![_city publicBench:a.fixture clearAt:pos radius:.34f floor:a.center.y]||[self blocker:person at:pos]||BenchPlayerBlocks(person,pos,NO)||
       (traffic&&traffic(person.position,pos,NO,&hazard)))return NO;
    visit.frame=next;person.position=pos;person.benchProgress=@(next/(clip.frames-1));
    // Keep the validated bench facing during its captured action; normal
    // gait/turn resumes only once the final standing frame has been reached.
    if(next>=clip.frames-1){person.benchProgress=nil;person.benchFloor=nil;person.benchFixture=nil;visit.stage=HBenchReturn;}
    return NO;
}

// A retreat on the interior of a legal zebra can itself meet a follower.
// Recover only this three-person knot, on an original *certified* right-hand
// strip of a straight crossing. No fresh road entry, signal, journey goal or
// actor moves on replanning; ordinary contact and car tests govern each step.
- (BOOL)clearBlockedCrossingRetreat:(HWalkAgenda *)a person:(HPerson *)p time:(float)time {
    HPatrol *rp=p.patrol;NSInteger h=rp.next;
    if(time<a.crossingRetryAt||a.retreat<0||!a.yieldTo||a.lastNode<0||!rp||rp.waiting||rp.crossing||h<1||h>=(NSInteger)rp.route.count)return NO;
    a.crossingRetryAt=time+2.5f; // independent of pavement fixes; bound even rejected probes
    NSInteger end=h;while(end<(NSInteger)rp.route.count&&!a.nodesAt[@(end)])++end;
    if(end>=(NSInteger)rp.route.count)return NO;
    int start=(int)a.lastNode,finish=[a.nodesAt[@(end)] intValue];const uint32_t *off=_offsets.bytes;const HWalkEdge *links=_edges.bytes;
    int zebra=-1;for(uint32_t i=off[start];i<off[start+1];i++)if(links[i].to==finish&&(links[i].lanes&1)&&links[i].crossing>=0){zebra=links[i].crossing;break;}
    if(zebra<0)return NO;
    simd_float2 left=[self point:start],right=[self point:finish],axis=right-left;
    float length=simd_length(axis);if(length<3)return NO;axis/=length;simd_float2 side={-axis.y,axis.x};
    float progress=simd_dot(p.position-left,axis),lateral=simd_dot(p.position-left,side);
    if(progress<.7f||progress>length-1.6f||fabsf(lateral)>.16f)return NO;
    NSArray *marked=[_city walkPoints:zebra];for(NSUInteger i=0;i<=marked.count/2;++i)if(fabsf(simd_dot(HVec(marked[i])-left,side))>.05f)return NO;
    // Do not infer curb width from its texture. Both the packed permission
    // above and the final exact city's swept 24 cm body must be clear.
    simd_float2 origin=p.position,edge=left+axis*progress+side*.68f;
    BOOL (^clear)(simd_float2,simd_float2)=^BOOL(simd_float2 a0,simd_float2 b){
        if(![self verifiedWalkFrom:a0 to:b])return NO;
        simd_float2 d=b-a0;float m=simd_length_squared(d);
        for(HPerson *o in self->_activePeople)if(o!=p&&o.activity==HActivityOnFoot){
            float f=m>.00001f?HClamp(simd_dot(o.position-a0,d)/m,0,1):0;
            if(simd_distance_squared(o.position,a0+f*d)<.64f*.64f)return NO;
        }
        return YES;
    };
    if(!clear(origin,edge))return NO;
    for(NSInteger j=h;j<end;++j){
        if(a.gates[@(j)]||a.nodesAt[@(j)])return NO;
        simd_float2 q=HVec(rp.route[j]);float t=simd_dot(q-left,axis);
        if(t-progress<1.6f)continue;
        if(t-progress>6.5f||length-t<.45f||fabsf(simd_dot(q-left,side))>.16f)break;
        simd_float2 parallel=left+axis*t+side*.68f;
        if(!clear(edge,parallel)||!clear(parallel,q))continue;
        NSMutableArray *route=[[rp.route subarrayWithRange:NSMakeRange(0,h)] mutableCopy];
        [route addObject:HBox(origin)];NSInteger next=route.count;
        [route addObject:HBox(edge)];[route addObject:HBox(parallel)];NSInteger knot=route.count;
        [route addObjectsFromArray:[rp.route subarrayWithRange:NSMakeRange(j,rp.route.count-j)]];
        NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
        for(NSNumber *k in a.gates){NSInteger v=k.integerValue;if(v<h||v>=j)gates[@(v<h?v:knot+v-j)]=a.gates[k];}
        for(NSNumber *k in a.nodesAt){NSInteger v=k.integerValue;if(v<h||v>=j)nodes[@(v<h?v:knot+v-j)]=a.nodesAt[k];}
        rp.route=route;rp.next=next;a.gates=gates.copy;a.nodesAt=nodes.copy;a.retreat=-1;a.yieldTo=nil;a.blockedAge=0;return YES;
    }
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
    NSMutableData *data=[NSMutableData dataWithLength:n*sizeof(float)],*storage=[NSMutableData dataWithLength:128*sizeof(HWalkQueue)];
    HWalkHeap heap={storage.mutableBytes,0,storage.length/sizeof(HWalkQueue)};
    float *d=data.mutableBytes;
    for(int i=0;i<n;++i) {
        d[i]=INFINITY;
        if(i<_ordinaryNodeCount&&simd_distance_squared(points[i],focus)<=52*52){d[i]=0;Push(&heap,storage,(HWalkQueue){i,0});}
    }
    while(heap.count) {
        HWalkQueue q=Pop(&heap);if(q.score>d[q.node])continue;
        for(uint32_t j=off[q.node];j<off[q.node+1];++j) {
            HWalkEdge e=edges[j];float candidate=q.score+e.cost;
            if(candidate>=d[e.to]||candidate>115)continue;
            d[e.to]=candidate;Push(&heap,storage,(HWalkQueue){e.to,candidate});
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
    NSMutableSet *claimed=nil; // mission actors may own a resident identity without an ambient agenda
    NSMutableArray *far=[NSMutableArray array];
    NSUInteger bands[3]={},sectors[8]={};
    for(NSInteger j=(NSInteger)people.count-1;j>=0;j--){
        HPerson *p=people[j];
        if(!p.agenda){
            // A cold mission checkpoint restores named contacts directly.
            // Never promote the same logical resident while it is a named
            // contact/rider (no per-seed string creation in the hot scan).
            if([p.identifier hasPrefix:@"resident-"]){
                NSString *part=[p.identifier substringFromIndex:9];long long seed=part.longLongValue;
                if([part isEqual:[NSString stringWithFormat:@"%lld",seed]]){
                    if(!claimed)claimed=[NSMutableSet set];[claimed addObject:@(seed)];
                }
            }
            continue;
        }
        float d=simd_distance(p.position,point);
        if(p.transitPilot){[active addObject:@(p.agenda.seed)];continue;} // one pinned existing resident, counts against cap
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
        if([active containsObject:seed]||[retired containsObject:seed]||[claimed containsObject:seed])continue;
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
            if(!initial){uint32_t epoch=(uint32_t)(time/3);x=fminf(distanceAlong[[self state:a time:time].node],150+x*.1f)+(Mix([self randomIdentityForSeed:a.integerValue]^epoch)%100)*.09f;y=fminf(distanceAlong[[self state:b time:time].node],150+y*.1f)+(Mix([self randomIdentityForSeed:b.integerValue]^epoch)%100)*.09f;}
            return x<y?NSOrderedAscending:x>y?NSOrderedDescending:
                ([self resident:a.integerValue orderedBefore:b.integerValue]?NSOrderedAscending:
                 [self resident:b.integerValue orderedBefore:a.integerValue]?NSOrderedDescending:NSOrderedSame);
        }];
    // Moving into a depleted neighborhood needs a modestly larger inbound
    // tranche: visits occupy real pedestrians for longer now, and the old
    // 20-attempt tranche can leave the available population underfilled.
    // Stationary and discontinuous-focus refreshes keep the old budget.
    // The existing cap, promotion radius, route and collision checks remain.
    BOOL approaching=simd_distance_squared(neighborhood,point)>1&&bands[0]<nearTarget;
    NSUInteger budget=initial?cap*2:(approaching?32:20),cursor[24]={};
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
        for(HPerson *other in people)if(other.activity==HActivityOnFoot){
            float d=simd_distance_squared(other.position,here);
            if(d<2.1f*2.1f){occupied=YES;break;}
        }
        if(occupied) continue;
        NSString *appearance=[self appearanceForSeed:seed];
        uint32_t identity=[self randomIdentityForSeed:seed.integerValue],mix=Mix(identity);
        if(!appearance)continue;
        HWalkAgenda *agenda=[HWalkAgenda new];agenda.network=self;agenda.seed=seed.integerValue;
        agenda.retreat=-1;agenda.current=agenda.lastNode=state.node;agenda.goal=state.goal;
        agenda.home=state.home;agenda.work=state.work;agenda.completedTrips=state.trips;
        if(initial){
            if(agenda.home<0)agenda.home=[self choose:HWalkHome from:agenda.current seed:mix];
            if(agenda.work<0)agenda.work=[self newWorkFor:agenda identity:identity];
        }
        HPerson *person=[[HPerson alloc]initWithID:[NSString stringWithFormat:@"resident-%@",seed]
            position:here yaw:0 appearance:appearance];
        person.agenda=agenda;
        person.clothVariant=[self clothVariantForSeed:seed];
        budget--;
        BOOL continued=NO;
        if(state.commuteAddressPlusOne){
            NSInteger target=state.commuteAddressPlusOne-1;
            if(state.commuteEgress) {
                agenda.commuteAddress=@(target);agenda.commutePhase=HCommuteEgress;agenda.commutePurpose=agenda.destination=state.commutePurpose;
                continued=[self commuteWalk:agenda person:person to:target preferred:nil gates:nil nodes:nil];
                if(continued&&!initial&&!NeighborhoodTrip(person.patrol.route,1,here,neighborhood))continued=NO;
            }else{
                continued=[self planCommute:agenda person:person address:target kind:state.commutePurpose time:time focus:inbound?&neighborhood:NULL];
            }
            if(!continued)continue; // keep the existing ticket/address when its resident is cold
        }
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
            agenda.visiting=state.visiting;if(agenda.visiting){[self prepareVisit:agenda];person.yaw=agenda.visitFacing;}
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
        if(agenda.work<0)agenda.work=[self newWorkFor:agenda identity:identity];
        _appearances[seed]=appearance;
        [people addObject:person];[active addObject:seed];bands[selected/8]++;sectors[selected%8]++;
    }
}

@end

@implementation HWalkAgenda
- (uint32_t)randomIdentity {return self.network?[self.network randomIdentityForSeed:self.seed]:(uint32_t)self.seed;}
- (BOOL)plannedTransit {return _transitOffer!=nil;}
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
        float patience=3.0f+(Mix(self.randomIdentity)%100)*.01f;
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
    if(self.benchVisit){
        if(![self.network advanceBench:self.benchVisit person:p dt:dt time:time until:self.dwellUntil traffic:traffic])return;
        self.benchVisit=nil;return; // exact old leaf before the next ordinary trip
    }
    if(self.dwelling || !p.patrol) {
        p.speed=0;
        if(self.visiting&&self.destination==HWalkPark&&!self.benchAttempted){self.benchAttempted=YES;
            self.benchVisit=[self.network beginBench:self person:p time:time];if(self.benchVisit)return;}

        if(time<self.dwellUntil) {
            if(self.visiting&&self.visitDuration>0) {
                float phase=HClamp(1-(self.dwellUntil-time)/self.visitDuration,0,1);
                uint32_t seed=Mix(self.randomIdentity+(uint32_t)self.completedTrips*7919);
                float direction=(seed&1)?1:-1;
                // Face the real destination; one glance is appropriate for
                // window shopping, public space, and the next transit arrival.
                // Ordinary gaze fallback; a fitted visit owns its captured
                // bench action above, never a seated imitation.
                float look=self.visitFacing;
                if(self.destination==HWalkShop && phase>.34f&&phase<.66f)look+=direction*.38f;
                else if(self.destination==HWalkPark && phase>.36f&&phase<.67f)look+=direction*.72f;
                else if(self.destination==HWalkTransit && phase>.45f&&phase<.82f)look+=direction*.95f;
                [p turnToward:look dt:dt*.24f];
            }
            return;
        }
        if(self.commuteAddress&&self.commutePhase==HCommuteEgress){
            if(![self.network commuteWalk:self person:p to:self.commuteAddress.integerValue preferred:nil gates:nil nodes:nil])self.dwellUntil=time+1.f;
            return;
        }
        if(self.commuteAddress){
            self.commuteAddress=nil;self.commutePhase=HCommuteNone;self.intendedTransitLeg=nil;self.transitOffer=nil;self.commuteRetryAfter=time+30.f;
        }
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
                [self.network passBlockage:self person:p time:time dt:dt];
                return;
            }
            NSInteger nextRetreat=self.retreat-1;
            NSInteger priorHold=self.retreat;
            if((nextRetreat==0||self.gates[@(nextRetreat)])&&
               [self.network yieldRetreatFromQueuedGate:self person:p blocker:other targetIndex:nextRetreat resume:self.retreat+1]){
                simd_float2 old=HVec(path.route[nextRetreat]),chosen=HVec(p.patrol.route[0]);
                printf("FINALREFUGE\t%.3f\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%s\t%ld\t%ld\n",time,p.identifier.UTF8String,p.position.x,p.position.y,old.x,old.y,chosen.x,chosen.y,other.identifier.UTF8String,(long)priorHold,(long)nextRetreat);return;
            }
            self.retreat=nextRetreat;return;
        }
        float turn=HBearing(delta);
        float step=fminf(remain,.85f*dt);simd_float2 next=p.position+simd_normalize(delta)*step;
        if([self yieldForTraffic:traffic person:p next:next crossingStart:NO dt:dt time:time])return;
        [p turnToward:turn dt:dt];
        if(fabsf(HShortAngle(turn-p.yaw))>.25f){p.speed=0;return;}
        if([self.network blocker:p at:next]) {
            // The retreat may itself encounter a following walker. Age
            // that real body blockage; previously the initial .85s timer
            // froze forever and the existing 1.5s bypass retry never ran.
            p.speed=0;self.blockedAge+=dt;
            if(self.blockedAge>1.5f&&![self.network passBlockage:self person:p time:time dt:dt])
                [self.network clearBlockedCrossingRetreat:self person:p time:time];
            return;
        }
        self.blockedAge=0;p.speed=step/dt;p.position=next;return;
    }
    // Finish at each actual surveyed waypoint. Turn smoothly without
    // cutting a corner through a wall/fixture or sliding backward.
    simd_float2 delta=HVec(path.route[path.next])-p.position;float remain=simd_length(delta);
    if(remain<.035f) {
        NSNumber *node=self.nodesAt[@(path.next)];if(node)self.lastNode=node.integerValue;
        if(path.next+1>=(NSInteger)path.route.count) {
            self.current=self.lastNode=self.goal;
            if(self.farStation){[self.network claimNearSignedCurb:self person:p time:time];return;}
            if(self.commutePhase==HCommuteAccess&&[self.network advanceCommuteAtNode:self person:p time:time])return;
            if(self.commutePhase!=HCommutePlatform)self.completedTrips++; // platform is not the resident's social destination
            if(self.commutePhase==HCommuteEgress){self.commutePhase=HCommuteNone;self.commuteAddress=nil;}
            self.dwelling=YES;
            self.visiting=YES;self.hasVisitStart=YES;self.visitStartedAt=time;[self.network prepareVisit:self];
            [self.network prepareScheduledVisit:self time:time];
            self.dwellUntil=time+self.visitDuration;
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
        if(self.blockedAge>.85f&&[self.network passBlockage:self person:p time:time dt:dt])return;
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
        BOOL lower=(!other.agenda || (self.network?[self.network resident:other.agenda.seed orderedBefore:self.seed]:self.seed>other.agenda.seed));
        if(self.blockedAge>.85f && opposing && lower && !other.agenda.yieldTo && !path.crossing && !path.waiting) {
            NSInteger target=path.next-1;
            if((target==0||self.gates[@(target)])&&
               [self.network yieldRetreatFromQueuedGate:self person:p blocker:other targetIndex:target resume:path.next]){
                simd_float2 old=HVec(path.route[target]),chosen=HVec(p.patrol.route[0]);
                printf("FINALREFUGE\t%.3f\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%s\t-1\t%ld\n",time,p.identifier.UTF8String,p.position.x,p.position.y,old.x,old.y,chosen.x,chosen.y,other.identifier.UTF8String,(long)target);return;
            }
            self.retreat=target;self.yieldTo=other;
        }
        return;
    }
    path.waiting=NO;self.blockedAge=0;
    p.speed=step/dt;p.position=next;
}
@end

