#import "City.h"
#import "../../../games/harbor-district/tests/HarborStartupStages.h"

@interface LCWalkSignal : NSObject <HSignal>
@property(nonatomic) LCSignalCycle cycle;
@end
@implementation LCWalkSignal
- (BOOL)allowsWalkingAt:(float)time { return LCSignalAspectAt(_cycle,-1,time)==LCSignalWalk; }
- (float)nextWalkingTimeAt:(float)time {
    if([self allowsWalkingAt:time])return time;
    float period=LCSignalPeriod(_cycle),start=_cycle.stages*22.f;
    float t=fmodf(time+_cycle.offset,period);if(t<0)t+=period;
    float wait=t<start?start-t:period-t+start;
    // Return a representable interior value at the leading edge, never
    // authorize a crossing from a rounded time still in the preceding red.
    float result=time+wait;return [self allowsWalkingAt:result]?result:result+1.f/60.f;
}
@end

float LCSignalPeriod(LCSignalCycle cycle) { return cycle.stages*22+7+cycle.clearance; }
float LCSignalLimit(LCSignalCycle cycle, NSInteger stage, float stop, float front, float speed, float time) {
    float gap = stop-front;
    if (!(gap >= 0 && gap < 45)) return NAN;
    LCSignalAspect phase = LCSignalAspectAt(cycle,stage,time);
    if (phase == LCSignalGreen || phase == LCSignalWalk || (phase == LCSignalAmber && gap < speed*speed/7)) return NAN;
    return fmaxf(0,gap-0.4f);
}
LCSignalAspect LCSignalAspectAt(LCSignalCycle cycle, NSInteger stage, float time) {
    float walkStart = cycle.stages*22;
    float t = fmodf(time+cycle.offset,LCSignalPeriod(cycle));
    if (stage == -1) return t >= walkStart && t < walkStart+7 ? LCSignalWalk : LCSignalRed;
    float phase = t-stage*22;
    if (phase < 0 || phase >= 19) return LCSignalRed;
    return phase < 16 ? LCSignalGreen : LCSignalAmber;
}

id LCReadCityJSON(NSURL *directory, NSString *name, NSError **error) {
    NSData *data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:name]
                                       options:NSDataReadingMappedIfSafe error:error];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:error] : nil;
}
static float JSONFloat(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        ? [value floatValue] : NAN;
}
static NSInteger JSONIndex(id value) {
    double n = [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        ? [value doubleValue] : NAN;
    return n >= -1 && n <= INT32_MAX && trunc(n) == n ? (NSInteger)n : NSNotFound;
}
BOOL LCJSONPoint(id value, simd_float2 *point) {
    if (![value isKindOfClass:NSArray.class] || [value count]!=2) return NO;
    *point = (simd_float2){JSONFloat(value[0]),JSONFloat(value[1])};
    return isfinite(point->x) && isfinite(point->y);
}
static BOOL RoutePoint(id value, simd_float2 limit, simd_float2 *point) {
    return LCJSONPoint(value,point) && fabsf(point->x)<limit.x && fabsf(point->y)<limit.y;
}
// Flow ownership: HPatrol copies its route. Publish an immutable float2
// path so every vehicle on the same itinerary retains that one owner.
// Distances use the same validated float coordinates in the same order.
static HRoutePointPath *RoutePath(id input, simd_float2 limit, NSMutableData *stations) {
    if (![input isKindOfClass:NSArray.class] || [input count]<3 ||
        [input count]>NSUIntegerMax/sizeof(HRoutePoint)) return nil;
    NSUInteger count=[input count], i=0;
    HRoutePoint *points=malloc(count*sizeof(*points));
    if (!points) return nil;
    simd_float2 previous={0};
    float total=0;
    for (id value in input) {
        simd_float2 point;
        if (!RoutePoint(value,limit,&point)) { free(points); return nil; }
        if (stations) {
            float step=i ? simd_distance(previous,point) : 0;
            if (i && step<=.001f) { free(points); return nil; }
            total+=step;
            [stations appendBytes:&total length:sizeof(total)];
        }
        points[i++]=(HRoutePoint){point.x,point.y};
        previous=point;
    }
    NSData *storage=[NSData dataWithBytesNoCopy:points length:count*sizeof(*points) freeWhenDone:YES];
    return [[HRoutePointPath alloc] initWithPointData:storage];
}

// Walk paths have no per-point stations. Keep all validated source coordinates
// in one immutable native table, with a point range per surveyed path. Never
// allocate a coordinate object or a separate vertex buffer for each walk.
static NSArray<HRoutePointPath *> *PackedWalkPaths(NSArray *input, simd_float2 limit) {
    NSUInteger total=0;
    for (id walk in input) {
        if (![walk isKindOfClass:NSArray.class] || [walk count]<3 ||
            [walk count]>NSUIntegerMax/sizeof(HRoutePoint)-total) return nil;
        total+=[walk count];
    }
    if (!total) return nil;
    HRoutePoint *points=malloc(total*sizeof(*points));
    if (!points) return nil;
    NSUInteger offset=0;
    for (NSArray *walk in input) for (id value in walk) {
        simd_float2 p;
        if (!RoutePoint(value,limit,&p)) { free(points);return nil; }
        points[offset++]=(HRoutePoint){p.x,p.y};
    }
    NSData *storage=[NSData dataWithBytesNoCopy:points length:total*sizeof(*points) freeWhenDone:YES];
    NSMutableArray *paths=[NSMutableArray arrayWithCapacity:input.count];
    offset=0;
    for (NSArray *walk in input) {
        HRoutePointPath *path=[[HRoutePointPath alloc] initWithPointStorage:storage range:NSMakeRange(offset,walk.count)];
        if (!path) return nil;
        [paths addObject:path];offset+=walk.count;
    }
    return [paths copy];
}

// Only one original bounded private pilot, no seed or through-quota mutation.
static BOOL DeliveryRing(id input,simd_float2 limit,NSUInteger minimum,NSUInteger maximum) {
    if (![input isKindOfClass:NSArray.class] || [input count]<minimum || [input count]>maximum) return NO;
    simd_float2 p,first,previous;float area=0;
    for (NSUInteger i=0;i<[input count];++i) {
        if (!RoutePoint(input[i],limit,&p)) return NO;
        if (!i) first=p;
        else { if(simd_distance(previous,p)<.01f)return NO;simd_float2 a=previous-first,b=p-first;area+=a.x*b.y-a.y*b.x; }
        previous=p;
    }
    return simd_distance(previous,first)>.01f && fabsf(area)>.5f;
}
static NSDictionary *DeliveryRecord(id row,NSArray *raw,NSInteger through,simd_float2 limit) {
    if (![row isKindOfClass:NSDictionary.class] || ![row[@"id"] isKindOfClass:NSString.class] || ![row[@"id"] length] || [row[@"id"] length]>32 ||
        ![row[@"model"] isEqual:@"muelle"] || row[@"spawns"] || row[@"heights"] || row[@"speedZones"] || !(JSONFloat(row[@"speed"])>0 && JSONFloat(row[@"speed"])<=2) || !(JSONFloat(row[@"dwell"])>0 && JSONFloat(row[@"dwell"])<=30))return nil;
    NSInteger source=JSONIndex(row[@"sourceFlow"]),begin=JSONIndex(row[@"sourceBegin"]),end=JSONIndex(row[@"sourceRejoin"]),rejoin=JSONIndex(row[@"rejoin"]);
    if(source<0 || source>=through || begin<1 || end<=begin || begin==NSNotFound || end==NSNotFound || rejoin==NSNotFound)return nil;
    id original=raw[source];if(![original isKindOfClass:NSDictionary.class] || original[@"heights"])return nil;
    NSArray *path=original[@"points"],*points=row[@"points"],*checks=row[@"checkpoints"];
    if(![path isKindOfClass:NSArray.class] || ![points isKindOfClass:NSArray.class] || points.count>4000 || points.count<50 || end+3>=path.count || rejoin!=points.count-4 || ![checks isKindOfClass:NSArray.class] || checks.count!=7)return nil;
    int last=-1;for(id n in checks){NSInteger i=JSONIndex(n);if(i<=last || i>=rejoin)return nil;last=(int)i;}
    if(JSONIndex(checks[0])<1 || ![row[@"yieldZones"] isEqual:@[@[checks[4],@(rejoin)]]])return nil;
    simd_float2 half,center;if(!LCJSONPoint(row[@"halfSize"],&half)||half.x<.6f||half.x>1.3f||half.y<1.6f||half.y>3.f||!RoutePoint(row[@"clearTurnCenter"],limit,&center))return nil;
    if(!(JSONFloat(row[@"wheelbase"])>=2&&JSONFloat(row[@"wheelbase"])<=4&&JSONFloat(row[@"rearOffset"])>=.8f&&JSONFloat(row[@"rearOffset"])<=2&&JSONFloat(row[@"clearTurnRadius"])>=8&&JSONFloat(row[@"clearTurnRadius"])<=15))return nil;
    if(!DeliveryRing(row[@"yardRing"],limit,4,4))return nil;
    id crossings=row[@"crossingRings"];if(![crossings isKindOfClass:NSArray.class] || ![crossings count] || [crossings count]>4)return nil;
    for(id ring in crossings)if(!DeliveryRing(ring,limit,3,64))return nil;
    simd_float2 a,b,c,d;
    if(!RoutePoint(path[begin],limit,&a)||!RoutePoint(path[begin+1],limit,&b)||!RoutePoint(points[0],limit,&c)||!RoutePoint(points[1],limit,&d)||simd_distance(a,c)>.015f||simd_dot(simd_normalize(b-a),simd_normalize(d-c))<.995f)return nil;
    if(!RoutePoint(path[end],limit,&a)||!RoutePoint(path[end+1],limit,&b)||!RoutePoint(points[rejoin],limit,&c)||!RoutePoint(points[rejoin-1],limit,&d)||simd_distance(a,c)>.015f||simd_dot(simd_normalize(b-a),simd_normalize(c-d))<.995f)return nil;
    for(NSInteger j=1;j<=3;j++)if(![points[rejoin+j] isEqual:path[end+j]])return nil;
    NSMutableDictionary *meta=[row mutableCopy];[meta removeObjectForKey:@"points"];meta[@"flow"]=@(raw.count);return meta.copy;
}
typedef struct { float at; LCSignalCycle cycle; NSInteger stage; } LCRouteGate;
typedef struct { float speed,spacing; } LCFlowSettings;
@implementation LCCityRoutes {
    NSData *_flowSettings;
    NSArray *_flowSpawns;
    NSArray<NSData *> *_stations, *_gates;
    NSArray *_heights, *_speedProfiles, *_yieldSegments, *_yieldScopes;
    NSDictionary<NSNumber *, LCWalkSignal *> *_crossings;
    NSData *_cycles;
}
- (instancetype)initWithDirectory:(NSURL *)directory limit:(simd_float2)limit error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSDictionary *routeData = LCReadCityJSON(directory,@"routes.json",error);
    if (!routeData) return nil;
    HarborStartupStage("city.routes.json");
    NSDictionary *activity = LCReadCityJSON(directory,@"activity.json",error);
    if (!activity) return nil;
    HarborStartupStage("city.activity.json");
    if (![routeData isKindOfClass:NSDictionary.class] || ![activity isKindOfClass:NSDictionary.class]) {
        LCCityCorrupt(error);
        return nil;
    }
    if (routeData[@"navigation"]) {
        _navigation = [[LCCityNavigation alloc] initWithJSON:routeData[@"navigation"] limit:limit error:error];
        if (!_navigation) return nil;
    }
    NSArray<NSDictionary *> *flowData = routeData[@"flows"];
    HarborStartupStage("city.navigation");
    _signals = routeData[@"signals"];
    _pedestrianNetwork = routeData[@"pedestrians"];
    if (_pedestrianNetwork && ![_pedestrianNetwork isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
    NSArray *walkData = routeData[@"walks"], *parking = activity[@"parked"];
    _parkedModels = activity[@"parkedModels"] == NSNull.null ? nil : activity[@"parkedModels"];
    if (![flowData isKindOfClass:NSArray.class] || !flowData.count || ![walkData isKindOfClass:NSArray.class] ||
        !walkData.count || ![_signals isKindOfClass:NSArray.class] || ![parking isKindOfClass:NSArray.class] ||
        (_parkedModels && (![_parkedModels isKindOfClass:NSArray.class] || _parkedModels.count!=parking.count))) {
        LCCityCorrupt(error);
        return nil;
    }
    _throughCount=flowData.count;
    id trips=routeData[@"vehicleTrips"];
    if (trips) {
        if (![trips isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
        id stops=trips[@"destinations"], routes=trips[@"journeys"], models=trips[@"models"];
        NSInteger budget=JSONIndex(trips[@"budget"]);
        if (![stops isKindOfClass:NSArray.class] || [stops count]<4 || [stops count]>48 ||
            ![routes isKindOfClass:NSArray.class] || ![routes count] || [routes count]>144 ||
            ![models isKindOfClass:NSArray.class] || ![models count] || [models count]>10 ||
            budget<1 || budget>24 || budget>[stops count]/2) { LCCityCorrupt(error); return nil; }
        NSMutableArray *places=[NSMutableArray array],*metadata=[NSMutableArray array];
        NSMutableIndexSet *incoming=[NSMutableIndexSet indexSet],*outgoing=[NSMutableIndexSet indexSet];
        for (id model in models) if (![model isKindOfClass:NSString.class] || ![model length]) { LCCityCorrupt(error); return nil; }
        for (id stop in stops) {
            simd_float2 point;
            if (![stop isKindOfClass:NSDictionary.class] || !RoutePoint(stop[@"point"],limit,&point) ||
                ![@[@"home",@"delivery",@"shopping"] containsObject:stop[@"purpose"] ?: @""] ||
                ![stop[@"district"] isKindOfClass:NSString.class]) { LCCityCorrupt(error); return nil; }
            [places addObject:HBox(point)];
        }
        for (id row in routes) {
            if (![row isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
            NSInteger a=JSONIndex(row[@"origin"]), b=JSONIndex(row[@"destination"]);
            if (a<0 || b<0 || a==b || a>=[places count] || b>=[places count] ||
                ![row[@"points"] isKindOfClass:NSArray.class] || [row[@"points"] count]<12) { LCCityCorrupt(error); return nil; }
            simd_float2 from,to;
            if (!RoutePoint([row[@"points"] firstObject],limit,&from) || !RoutePoint([row[@"points"] lastObject],limit,&to) ||
                simd_distance(from,HVec(places[a]))>.015f || simd_distance(to,HVec(places[b]))>.015f) { LCCityCorrupt(error); return nil; }
            [outgoing addIndex:a]; [incoming addIndex:b];
            [metadata addObject:@{@"origin":@(a),@"destination":@(b),@"flow":@(_throughCount+metadata.count)}];
        }
        if (incoming.count!=places.count || outgoing.count!=places.count) { LCCityCorrupt(error); return nil; }
        _vehicleTrips=@{@"destinations":stops,@"journeys":metadata,@"models":models,@"budget":@(budget)};
        flowData=[flowData arrayByAddingObjectsFromArray:routes];
    }
    id services=routeData[@"busServices"];
    if (services) {
        if (![services isKindOfClass:NSArray.class] || ![services count] || [services count]>3) { LCCityCorrupt(error);return nil; }
        NSMutableArray *metadata=[NSMutableArray array];NSMutableSet *identities=[NSMutableSet set];NSUInteger vehicles=0;
        for (id row in services) {
            if (![row isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error);return nil; }
            id identifier=row[@"id"],name=row[@"name"],models=row[@"models"],starts=row[@"starts"],stops=row[@"stops"],points=row[@"points"];
            if (![identifier isKindOfClass:NSString.class] || ![identifier length] || [identifier length]>12 || [identities containsObject:identifier] ||
                ![name isKindOfClass:NSString.class] || ![name length] || [name length]>64 ||
                ![models isKindOfClass:NSArray.class] || ![models count] || [models count]>2 ||
                ![starts isKindOfClass:NSArray.class] || [starts count]!=[models count] ||
                ![stops isKindOfClass:NSArray.class] || [stops count]<3 || [stops count]>16 ||
                ![points isKindOfClass:NSArray.class] || [points count]<12 || [points count]>4000) { LCCityCorrupt(error);return nil; }
            simd_float2 a,b;
            if (!RoutePoint([points firstObject],limit,&a) || !RoutePoint([points lastObject],limit,&b) || simd_distance(a,b)>.015f) { LCCityCorrupt(error);return nil; }
            NSInteger previous=-1;
            for (NSUInteger i=0;i<[models count];++i) {
                NSInteger k=JSONIndex(starts[i]);
                if (![@[@"bus1",@"bus2"] containsObject:models[i]] || k<=previous || k>=[points count]-1) { LCCityCorrupt(error);return nil; }
                previous=k;
            }
            NSMutableSet *places=[NSMutableSet set];
            for (id sign in stops) {
                simd_float2 p;if (!RoutePoint(sign,limit,&p) || [places containsObject:HBox(p)]) { LCCityCorrupt(error);return nil; }
                [places addObject:HBox(p)];
            }
            // Rows are [actual stop ordinal, fitted shelter back-centre x/z].
            // Older packs have no pairing; never guess one from a nearby street.
            NSArray *canopies=row[@"stopShelters"] ?: @[];NSMutableIndexSet *paired=[NSMutableIndexSet indexSet];
            if (![canopies isKindOfClass:NSArray.class]||canopies.count>[stops count]) {LCCityCorrupt(error);return nil;}
            for(id entry in canopies) {
                if(![entry isKindOfClass:NSArray.class]||[entry count]!=3){LCCityCorrupt(error);return nil;}
                NSInteger k=JSONIndex(entry[0]);simd_float2 p,q;
                if(k<0||k>=(NSInteger)[stops count]||[paired containsIndex:k]||!RoutePoint(@[entry[1],entry[2]],limit,&p)||
                   !RoutePoint(stops[k],limit,&q)||simd_distance(p,q)>4.1f){LCCityCorrupt(error);return nil;}
                [paired addIndex:k];
            }
            [identities addObject:identifier];vehicles+=[models count];
            [metadata addObject:@{@"id":identifier,@"name":name,@"models":models,@"starts":starts,@"stops":stops,@"stopShelters":canopies,@"flow":@(flowData.count+metadata.count)}];
        }
        if (vehicles>6) { LCCityCorrupt(error);return nil; }
        _busServices=[metadata copy];flowData=[flowData arrayByAddingObjectsFromArray:services];
    }
    id yard=routeData[@"yardService"];
    if(yard){_yardService=DeliveryRecord(yard,flowData,_throughCount,limit);if(!_yardService){LCCityCorrupt(error);return nil;}flowData=[flowData arrayByAddingObject:yard];}
    NSMutableArray *flows = [NSMutableArray array], *parked = [NSMutableArray array];
    NSMutableArray<NSMutableData *> *gates = [NSMutableArray array], *stations = [NSMutableArray array];
    NSMutableArray *heights=[NSMutableArray arrayWithCapacity:flowData.count];
    NSMutableArray *speedProfiles=[NSMutableArray arrayWithCapacity:flowData.count];
    NSMutableArray *scopesPerFlow=[NSMutableArray arrayWithCapacity:flowData.count];
    NSMutableArray *yieldProfiles=[NSMutableArray arrayWithCapacity:flowData.count];
    // Runtime has native waypoints, station lengths and level profiles below.
    // Retaining the source JSON rows would also retain every raw point and
    // elevation as Foundation objects merely to read three metadata fields.
    NSMutableData *flowSettings=[NSMutableData dataWithCapacity:flowData.count*sizeof(LCFlowSettings)];
    NSMutableArray *flowSpawns=[NSMutableArray arrayWithCapacity:flowData.count];
    NSUInteger totalSpawns=0,withSpawns=0;
    for (NSDictionary *flow in flowData) {
        if (![flow isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
        float speed = JSONFloat(flow[@"speed"]), spacing = JSONFloat(flow[@"spacing"]);
        NSMutableData *station = [NSMutableData data];
        NSArray *path = RoutePath(flow[@"points"],limit,station);
        if (!path || !(speed >= 1 && speed <= 20 && spacing >= 12 && spacing <= 500)) {
            LCCityCorrupt(error);
            return nil;
        }
        id profile=flow[@"heights"];
        if (profile) {
            if (![profile isKindOfClass:NSArray.class] || [profile count]!=path.count) { LCCityCorrupt(error); return nil; }
            NSMutableData *levels=[NSMutableData dataWithLength:path.count*sizeof(float)];
            float *values=levels.mutableBytes;
            for (NSUInteger i=0;i<path.count;++i) {
                float y=JSONFloat(profile[i]);
                // No vertical steps or impassably steep roadway segments.
                if (!isfinite(y) || fabsf(y)>1000 || (i && fabsf(y-values[i-1]) > .20f*simd_distance(HRoutePointAt(path,i),HRoutePointAt(path,i-1))+.025f)) {
                    LCCityCorrupt(error);return nil;
                }
                values[i]=y;
            }
            [heights addObject:levels];_hasGradeTraffic=YES;
        } else [heights addObject:NSNull.null];
        // Change points [waypoint index, posted m/s] retain a compact cook
        // while drivers receive one immutable native value per station.
        id zones=flow[@"speedZones"];
        if (zones) {
            if (![zones isKindOfClass:NSArray.class] || ![zones count] || [zones count]>path.count) { LCCityCorrupt(error);return nil; }
            NSMutableData *profile=[NSMutableData dataWithLength:path.count*sizeof(float)];
            float *values=profile.mutableBytes,previousSpeed=0;NSInteger previous=-1;
            for (id z in zones) {
                if (![z isKindOfClass:NSArray.class] || [z count]!=2) { LCCityCorrupt(error);return nil; }
                NSInteger i=JSONIndex(z[0]);float v=JSONFloat(z[1]);
                if (i<=previous || i>=path.count || (previous<0 && i!=0) || !(v>=1 && v<=20)) { LCCityCorrupt(error);return nil; }
                for (NSInteger k=MAX(0,previous);k<i;++k)values[k]=previousSpeed;
                previous=i;previousSpeed=v;
            }
            for (NSInteger k=previous;k<path.count;++k)values[k]=previousSpeed;
            [speedProfiles addObject:profile];
        } else [speedProfiles addObject:NSNull.null];
        NSMutableData *scopes=[NSMutableData data];
        id yield=flow[@"yieldZones"];
        if (yield) {
            if (![yield isKindOfClass:NSArray.class] || ![yield count] || [yield count]>32) { LCCityCorrupt(error);return nil; }
            NSMutableIndexSet *segments=[NSMutableIndexSet indexSet];NSInteger last=0;
            for (id z in yield) {
                if (![z isKindOfClass:NSArray.class] || ([z count]!=2 && [z count]!=3)) { LCCityCorrupt(error);return nil; }
                NSInteger a=JSONIndex(z[0]),b=JSONIndex(z[1]);
                if (a<last || b<=a || b>=path.count) { LCCityCorrupt(error);return nil; }
                if ([z count]==3) {
                    id s=z[2]; LCYieldScope rule={.start=a,.end=b};
                    if(![s isKindOfClass:NSDictionary.class] || [s count]!=4 ||
                       !RoutePoint(s[@"point"],limit,&rule.point) || !LCJSONPoint(s[@"direction"],&rule.direction) ||
                       fabsf(simd_length(rule.direction)-1.f)>.002f) { LCCityCorrupt(error);return nil; }
                    rule.along=JSONFloat(s[@"along"]);rule.across=JSONFloat(s[@"across"]);
                    if(!(rule.along>0 && rule.along<=25 && rule.across>0 && rule.across<=8)) { LCCityCorrupt(error);return nil; }
                    [scopes appendBytes:&rule length:sizeof(rule)];
                }
                [segments addIndexesInRange:NSMakeRange(a,b-a)];last=b;
            }
            [yieldProfiles addObject:segments];
        } else [yieldProfiles addObject:NSNull.null];
        [scopesPerFlow addObject:scopes.length ? scopes.copy : NSNull.null];
        id spawn=flow[@"spawns"];
        if (spawn) {
            if (flows.count>=_throughCount || ![spawn isKindOfClass:NSArray.class] || [spawn count]>300) { LCCityCorrupt(error); return nil; }
            NSInteger previous=-1;
            for (id value in spawn) {
                NSInteger i=JSONIndex(value);
                if (i<=previous || i>=path.count-1) { LCCityCorrupt(error); return nil; }
                previous=i;
            }
            totalSpawns+=[spawn count]; ++withSpawns;
        }
        LCFlowSettings settings={speed,spacing};
        [flowSettings appendBytes:&settings length:sizeof(settings)];
        [flowSpawns addObject:spawn ?: NSNull.null];
        [flows addObject:path];
        [gates addObject:[NSMutableData data]];
        [stations addObject:station];
    }
    if (totalSpawns>300 || (withSpawns && withSpawns!=_throughCount)) { LCCityCorrupt(error); return nil; }
    id mappedBays=routeData[@"serviceBays"];
    if(mappedBays){
        if(![mappedBays isKindOfClass:NSArray.class]||![mappedBays count]||[mappedBays count]>32){LCCityCorrupt(error);return nil;}
        NSMutableArray *validated=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
        for(id row in mappedBays){
            if(![row isKindOfClass:NSDictionary.class]){LCCityCorrupt(error);return nil;}
            NSInteger flow=JSONIndex(row[@"flow"]),a=JSONIndex(row[@"enter"]),b=JSONIndex(row[@"rejoin"]);
            float yaw=JSONFloat(row[@"yaw"]);simd_float2 stop;
            if(flow<0||flow>=_throughCount||a<2||a>=b||b>=[flows[flow] count]-2||heights[flow]!=NSNull.null||
               !RoutePoint(row[@"stop"],limit,&stop)||!isfinite(yaw)||fabsf(yaw)>3.15f||
               ![row[@"arrive"] isKindOfClass:NSArray.class]||![row[@"depart"] isKindOfClass:NSArray.class]||
               [row[@"arrive"] count]>64||[row[@"depart"] count]>64){LCCityCorrupt(error);return nil;}
            NSArray *paths[2];NSMutableData *length[2];
            for(int j=0;j<2;j++){length[j]=[NSMutableData data];paths[j]=RoutePath(row[j?@"depart":@"arrive"],limit,length[j]);
               if(!paths[j]||((float*)length[j].bytes)[paths[j].count-1]>32){LCCityCorrupt(error);return nil;}}
            NSString *key=[NSString stringWithFormat:@"%ld/%ld",(long)flow,(long)a];
            if([seen containsObject:key]||simd_distance(HVec(paths[0].firstObject),HVec(flows[flow][a]))>.003f||
               simd_distance(HVec(paths[1].lastObject),HVec(flows[flow][b]))>.003f||
               simd_distance(HVec(paths[0].lastObject),HVec(paths[1].firstObject))>.003f||
               simd_distance(HVec(paths[0].lastObject),stop)>2.0f){LCCityCorrupt(error);return nil;}
            [seen addObject:key];[validated addObject:@{@"flow":@(flow),@"enter":@(a),@"rejoin":@(b),@"stop":HBox(stop),@"yaw":@(yaw),
                @"arrive":paths[0],@"depart":paths[1]}];
        }
        _serviceBays=[validated copy];
    }
    NSArray<HRoutePointPath *> *walks=PackedWalkPaths(walkData,limit);
    if (!walks) { LCCityCorrupt(error); return nil; }
    for (NSArray *pose in parking) {
        simd_float2 point;
        if (![pose isKindOfClass:NSArray.class] || pose.count!=3 ||
            !RoutePoint([pose subarrayWithRange:NSMakeRange(0,2)],limit,&point) || !isfinite(JSONFloat(pose[2]))) {
            LCCityCorrupt(error);
            return nil;
        }
        float values[] = {point.x,point.y,JSONFloat(pose[2])};
        [parked addObject:[NSValue valueWithBytes:values objCType:@encode(float[3])]];
    }
    for (id model in _parkedModels) if (![model isKindOfClass:NSString.class]) { LCCityCorrupt(error); return nil; }
    // A supplementary fitted site is separate metadata. Original public index/model
    // pairs remain byte-for-byte identical and optional surveys still load.
    id homes=activity[@"fittedParking"];
    if(homes){
        if(![homes isKindOfClass:NSArray.class]||[homes count]>4096||(parked.count&&!_parkedModels)){LCCityCorrupt(error);return nil;}
        NSMutableSet *addresses=[NSMutableSet set];NSMutableArray *names=[_parkedModels mutableCopy]?:[NSMutableArray array];
        NSMutableArray *validated=[NSMutableArray array];
        for(id row in homes){
            if(![row isKindOfClass:NSDictionary.class]){LCCityCorrupt(error);return nil;}
            NSInteger address=JSONIndex(row[@"address"]);id kind=row[@"kind"],pose=row[@"pose"],model=row[@"model"],away=row[@"away"];
            simd_float2 point;float yaw=NAN;
            if(address==NSNotFound||address<0||[addresses containsObject:@(address)]||
                !([kind isEqual:@"home"]||[kind isEqual:@"curb"])||
                ![pose isKindOfClass:NSArray.class]||[pose count]!=3||!RoutePoint([pose subarrayWithRange:NSMakeRange(0,2)],limit,&point)||
                !isfinite(yaw=JSONFloat(pose[2]))||fabsf(yaw)>(float)M_PI+.001f||
                ![model isKindOfClass:NSString.class]||![model length]||![away isKindOfClass:NSArray.class]||([away count]&&[away count]!=2)){
                LCCityCorrupt(error);return nil;
            }
            if([away count]){
                float lo=JSONFloat(away[0]),hi=JSONFloat(away[1]);
                if(!isfinite(lo)||!isfinite(hi)||lo<0||lo>=24||hi<0||hi>24||lo==hi){LCCityCorrupt(error);return nil;}
            }
            [addresses addObject:@(address)];
            float values[]={point.x,point.y,yaw};
            [parked addObject:[NSValue valueWithBytes:values objCType:@encode(float[3])]];
            [names addObject:model];[validated addObject:@{@"kind":kind,@"address":@(address),@"model":model,@"away":away}];
        }
        _parkedModels=names.copy;_fittedParking=validated.copy;
    }
    _flowSettings=[flowSettings copy];
    _flowSpawns=[flowSpawns copy];
    _flows = flows;
    _walks = walks;
    _parked = parked;
    _gates = gates;
    _stations = stations;
    _heights = [heights copy];
    _speedProfiles=[speedProfiles copy];
    _yieldSegments=[yieldProfiles copy];
    _yieldScopes=[scopesPerFlow copy];

    NSMutableDictionary *crossings = [NSMutableDictionary dictionary];
    NSMutableData *cycles = [NSMutableData data];
    for (NSDictionary *junction in _signals) {
        if (![junction isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
        NSArray *heads = junction[@"heads"], *stops = junction[@"stops"], *crosswalks = junction[@"walks"];
        if (![heads isKindOfClass:NSArray.class] || ![stops isKindOfClass:NSArray.class] ||
            ![crosswalks isKindOfClass:NSArray.class]) { LCCityCorrupt(error); return nil; }
        NSMutableIndexSet *stages = [NSMutableIndexSet indexSet];
        NSInteger last = 0;
        for (NSDictionary *head in heads) {
            if (![head isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
            simd_float2 point, travel;
            NSInteger stage = JSONIndex(head[@"stage"]);
            if (stage < -1 || stage > 15 || !RoutePoint(head[@"point"],limit,&point) ||
                !LCJSONPoint(head[@"travel"],&travel) || fabsf(simd_length(travel)-1)>=0.01f) {
                LCCityCorrupt(error);
                return nil;
            }
            if (stage >= 0) [stages addIndex:stage];
            last = MAX(last,stage);
        }
        float longest = 0;
        LCWalkSignal *controller = [LCWalkSignal new];
        for (id walk in crosswalks) {
            NSInteger index = JSONIndex(walk);
            if (index < 0 || (NSUInteger)index >= walks.count || crossings[@(index)]) { LCCityCorrupt(error); return nil; }
            HRoutePointPath *path = walks[index];
            if (path.count%2) { LCCityCorrupt(error); return nil; }
            float span = 0;
            for (NSUInteger i = 1; i <= path.count/2; ++i) span += simd_distance([path pointAtIndex:i-1],[path pointAtIndex:i]);
            longest = fmaxf(longest,span);
            crossings[@(index)] = controller;
        }
        LCSignalCycle cycle = {last+1,13*(float)(cycles.length/sizeof(cycle)),2+longest/1.25f};
        controller.cycle = cycle;
        [cycles appendBytes:&cycle length:sizeof(cycle)];
        for (NSDictionary *stop in stops) {
            if (![stop isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
            NSInteger flow = JSONIndex(stop[@"flow"]), stage = JSONIndex(stop[@"stage"]);
            if (flow < 0 || (NSUInteger)flow >= flows.count || stage < 0 || ![stages containsIndex:stage]) {
                LCCityCorrupt(error); return nil;
            }
            float at = JSONFloat(stop[@"at"]);
            const float *metres = stations[flow].bytes;
            if (!(at > 0 && at < metres[[flows[flow] count]-1])) { LCCityCorrupt(error); return nil; }
            LCRouteGate gate = {at,cycle,stage};
            [gates[flow] appendBytes:&gate length:sizeof(gate)];
        }
    }
    if(_yardService) {
        NSInteger source=[_yardService[@"sourceFlow"] integerValue],flow=[_yardService[@"flow"] integerValue];
        const float *original=[stations[source] bytes],*track=[stations[flow] bytes];
        NSInteger begin=[_yardService[@"sourceBegin"] integerValue],end=[_yardService[@"sourceRejoin"] integerValue];
        NSArray *k=_yardService[@"checkpoints"];
        if(gates[flow].length || track[[k[1] integerValue]]-track[[k[0] integerValue]]<=1.f || track[[k[5] integerValue]]-track[[k[4] integerValue]]<=1.f){LCCityCorrupt(error);return nil;}
        const LCRouteGate *gate=[gates[source] bytes];for(NSUInteger i=0;i<gates[source].length/sizeof(*gate);i++)if(gate[i].at>original[begin]-4&&gate[i].at<original[end]+4){LCCityCorrupt(error);return nil;}
    }
    _cycles = cycles;
    _crossings = crossings;
    HarborStartupStage("city.route-tables");
    return self;
}
- (LCFlowSettings)settingsForFlow:(NSInteger)flow {
    // As with the old NSArray access, an invalid identity must fail before
    // indexing the immutable native records, including release builds.
    if (flow<0 || (NSUInteger)flow>=_flowSpawns.count)
        [NSException raise:NSRangeException format:@"Invalid city flow %ld",(long)flow];
    return ((const LCFlowSettings *)_flowSettings.bytes)[flow];
}
- (float)speed:(NSInteger)flow { return [self settingsForFlow:flow].speed; }
- (float)spacing:(NSInteger)flow { return [self settingsForFlow:flow].spacing; }
- (NSArray<NSNumber *> *)spawns:(NSInteger)flow { id result=_flowSpawns[flow];return result==NSNull.null ? nil : result; }
- (NSData *)heights:(NSInteger)flow { id result=_heights[flow];return result==NSNull.null ? nil : result; }
- (NSData *)speedProfile:(NSInteger)flow { id result=_speedProfiles[flow];return result==NSNull.null ? nil : result; }
- (NSData *)yieldScopes:(NSInteger)flow { id result=_yieldScopes[flow];return result==NSNull.null ? nil : result; }
- (NSIndexSet *)yieldSegments:(NSInteger)flow { id result=_yieldSegments[flow];return result==NSNull.null ? nil : result; }
- (id<HSignal>)crossing:(NSInteger)walk { return _crossings[@(walk)]; }
- (LCSignalCycle)cycle:(NSInteger)signal { return ((const LCSignalCycle *)_cycles.bytes)[signal]; }
// Read-only forecast from the same immutable signal cycles as the actual
// controllers. Ignore neither a clear phase nor a red; never change a phase,
// run deadline, or vehicle velocity to make the prediction come true.
- (float)forecastTravelForFlow:(NSInteger)flow fromStation:(float)at distance:(float)distance frontLead:(float)lead cruise:(float)cruise time:(float)time {
    if(flow<0||(NSUInteger)flow>=_stations.count||!isfinite(at)||!isfinite(distance)||
       !isfinite(lead)||!isfinite(cruise)||!isfinite(time)||distance<0||cruise<=0)return NAN;
    NSData *s=_stations[flow],*data=_gates[flow];NSUInteger n=s.length/sizeof(float);
    if(n<2)return NAN;const float *stations=s.bytes;float lap=stations[n-1];
    if(lap<=0||distance>lap+.01f)return NAN;
    const LCRouteGate *gates=data.bytes;NSUInteger count=data.length/sizeof(*gates);
    float elapsed=0,previous=-1.f;
    // Gate rows follow map-junction order, not route order. A bus leg crosses
    // few gates, so scan the small immutable list instead of allocating/sorting
    // per offer. Route wrap is handled even when a bus stop is near a seam.
    for(NSUInteger k=0;k<count;k++){
        float best=INFINITY;NSInteger selected=-1;
        for(NSUInteger j=0;j<count;j++){
            float d=fmodf(gates[j].at-at-lead+2*lap,lap);
            if(d<=previous+.001f||d>distance||d>=best)continue;
            best=d;selected=(NSInteger)j;
        }
        if(selected<0)break;
        elapsed+=(best-fmaxf(0,previous))/cruise;LCRouteGate g=gates[selected];
        // At amber a cautious forecast does not assume the driver can clear
        // it. The physical controller still makes the real braking decision.
        if(LCSignalAspectAt(g.cycle,g.stage,time+elapsed)!=LCSignalGreen){
            float period=LCSignalPeriod(g.cycle);
            float phase=fmodf(time+elapsed+g.cycle.offset-g.stage*22.f,period);
            if(phase<0)phase+=period;
            elapsed+=period-phase;
        }
        previous=best;
    }
    return elapsed+(distance-fmaxf(0,previous))/cruise;
}
- (NSNumber *)limitForFlow:(NSInteger)flow segment:(NSInteger)segment frontOffset:(float)offset speed:(float)speed time:(float)time {
    const float *metres = _stations[flow].bytes;
    const LCRouteGate *gates = _gates[flow].bytes;
    float front = metres[segment]+offset, limit = INFINITY;
    for (NSUInteger i = 0; i < _gates[flow].length/sizeof(*gates); ++i) {
        LCRouteGate gate = gates[i];
        limit = fminf(limit,LCSignalLimit(gate.cycle,gate.stage,gate.at,front,speed,time));
    }
    return isfinite(limit) ? @(limit) : nil;
}
@end
