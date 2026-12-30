#import "Harbor.h"
#import "HServiceDock.h"

enum { HTrafficLookAhead = 22, HTrafficSampleStep = 2 };

static simd_int2 TrafficCell(simd_float2 p) { return (simd_int2){floorf(p.x/32),floorf(p.y/32)}; }
static unsigned TrafficHash(simd_int2 c) { return ((uint32_t)c.x*73856093u ^ (uint32_t)c.y*19349663u)&(HTrafficBuckets-1); }
static float ExpectedLevel(id<HCity> city,HCar *car,simd_float2 point) {
    if (car.patrol.heights) {
        float expected=[car.patrol routeHeightNear:point];
        if (isfinite(expected)) return expected;
    }
    return [city trafficGround:point];
}
void HIndexTraffic(HTrafficIndex *index,HTrafficSnapshot traffic,int *carLinks,int *walkerLinks) {
    memset(index->carHeads,-1,sizeof(index->carHeads));
    memset(index->walkerHeads,-1,sizeof(index->walkerHeads));
    index->carLinks=carLinks;index->walkerLinks=walkerLinks;
    for (NSUInteger i=0;i<traffic.carCount;++i) {
        unsigned b=TrafficHash(TrafficCell(traffic.cars[i].position));
        carLinks[i]=index->carHeads[b];index->carHeads[b]=(int)i;
    }
    for (NSUInteger i=0;i<traffic.walkerCount;++i) {
        unsigned b=TrafficHash(TrafficCell(traffic.walkers[i]));
        walkerLinks[i]=index->walkerHeads[b];index->walkerHeads[b]=(int)i;
    }
}
HTrafficSnapshot HNearbyTraffic(const HTrafficIndex *index,HTrafficSnapshot traffic,HCar *car,
                               HCarObstacle *cars,simd_float2 *walkers) {
    // No object outside stopping distance plus the largest contact gap can
    // affect this step. The driver contact impulse is handled separately by
    // real physics. Keep 48m as the minimum even when currently stopped.
    float speed=fmaxf(car.patrol.postedSpeed,fabsf(car.speed));
    float radius=fmaxf(48.f,speed*speed/4.5f+14.f);
    simd_float2 p=car.position;
    simd_int2 lo=TrafficCell(p-radius),hi=TrafficCell(p+radius);
    HTrafficSnapshot out={.cars=cars,.walkers=walkers,.driver=traffic.driver,.gradeCity=traffic.gradeCity,
                          .playerLevel=traffic.playerLevel};
    for (int x=lo.x;x<=hi.x;++x) for (int z=lo.y;z<=hi.y;++z) {
        simd_int2 cell={x,z}; unsigned b=TrafficHash(cell);
        for (int i=index->carHeads[b];i>=0;i=index->carLinks[i]) {
            HCarObstacle other=traffic.cars[i];
            if (!simd_equal(TrafficCell(other.position),cell) || simd_distance_squared(other.position,p)>radius*radius) continue;
            if (traffic.gradeCity && (car.patrol.heights || isfinite(other.level))) {
                float level=isfinite(other.level) ? other.level : [traffic.gradeCity trafficGround:other.position];
                if (fabsf(level-ExpectedLevel(traffic.gradeCity,car,other.position))>2.25f) continue;
            }
            cars[out.carCount++]=other;
        }
        for (int i=index->walkerHeads[b];i>=0;i=index->walkerLinks[i]) {
            simd_float2 other=traffic.walkers[i];
            if (!simd_equal(TrafficCell(other),cell) || simd_distance_squared(other,p)>radius*radius) continue;
            if (traffic.gradeCity && (car.patrol.heights || traffic.walkerLevels)) {
                float level=traffic.walkerLevels ? traffic.walkerLevels[i] : [traffic.gradeCity trafficGround:other];
                if (fabsf(level-ExpectedLevel(traffic.gradeCity,car,other))>2.25f) continue;
            }
            walkers[out.walkerCount++]=other;
        }
    }
    return out;
}


// Signed distance to a car's real oriented footprint, extended only along
// its present forward/reverse velocity for the short prediction interval.
static float WalkCarDistance(HCarObstacle obstacle, simd_float2 point, float horizon) {
    simd_float2 forward=HForward(obstacle.car.yaw);
    simd_float2 across={-forward.y,forward.x};
    float shift=HClamp(obstacle.car.speed*horizon,-18,18)*.5f;
    simd_float2 delta=point-obstacle.position;
    simd_float2 q=simd_abs((simd_float2){simd_dot(delta,across),simd_dot(delta,forward)-shift})-
        (obstacle.halfSize+(simd_float2){0,fabsf(shift)});
    return simd_length(simd_max(q,(simd_float2){0}))+fminf(fmaxf(q.x,q.y),0);
}

BOOL HWalkTrafficHazard(const HTrafficIndex *index, HTrafficSnapshot traffic, simd_float2 from,
                        simd_float2 next, float level, BOOL crossingStart, simd_float2 *hazard) {
    // Even the longest vehicle plus a capped 18m predicted sweep fits
    // inside this query. The 32m buckets avoid scanning distant traffic.
    const float radius=32, margin=.38f;
    simd_int2 lo=TrafficCell(from-radius),hi=TrafficCell(from+radius);
    simd_float2 direction=next-from;
    float length=simd_length(direction);
    if(length>.0001f)direction/=length;
    float best=INFINITY;
    BOOL blocked=NO;
    for(int x=lo.x;x<=hi.x;++x)for(int z=lo.y;z<=hi.y;++z){
        simd_int2 cell={x,z};
        for(int i=index->carHeads[TrafficHash(cell)];i>=0;i=index->carLinks[i]){
            HCarObstacle car=traffic.cars[i];
            if(!simd_equal(TrafficCell(car.position),cell))continue;
            float sq=simd_distance_squared(from,car.position);
            if(sq>=radius*radius || sq>=best)continue;
            // Ambient paths are ground-level. Resolve a height only for an
            // actual nearby grade car (ordinary car rows use NAN).
            if(traffic.gradeCity && isfinite(car.level)) {
                if(!isfinite(level))level=[traffic.gradeCity trafficGround:from];
                if(fabsf(car.level-level)>2.25f)continue;
            }
            float before=WalkCarDistance(car,from,0),after=WalkCarDistance(car,next,0);
            // The currently occupied body is always solid. An already overlapping
            // walker is allowed to move outward, not trapped inside the car.
            BOOL risk=after<margin && after<before;
            if(!risk && fabsf(car.car.speed)>.8f && length>.0001f) {
                float old=WalkCarDistance(car,from,.8f);
                // Don't freeze someone already in a crossing's swept lane:
                // the car's own pedestrian-yield controller sees that walker.
                if(old>.5f || crossingStart) {
                    const float probe=crossingStart?1.25f:.75f;
                    for(int j=1;j<=3&&!risk;++j) {
                        simd_float2 p=from+direction*fmaxf(length,probe*j/3);
                        float ahead=WalkCarDistance(car,p,.8f);
                        risk=ahead<.48f && ahead<old;
                    }
                }
            }
            if(risk){blocked=YES;best=sq;*hazard=car.position;}
        }
    }
    return blocked;
}

typedef struct {
    NSUInteger carIndex;
    NSUInteger count;
    BOOL graded,levelsReady;
    simd_float2 points[1 + HTrafficLookAhead / HTrafficSampleStep];
    float levels[1 + HTrafficLookAhead / HTrafficSampleStep];
} HTrafficLane;

// Predict each path at most once, only for pairs that can actually meet.
static void FillLanePoints(HTrafficLane *lane, HCar *car, NSDictionary<NSString *, NSNumber *> *signals) {
    if (lane->count) return;
    NSNumber *signal = signals[car.identifier];
    float reach = signal ? fminf(HTrafficLookAhead, signal.floatValue) : HTrafficLookAhead;
    NSUInteger samples = (NSUInteger)(fmaxf(0,reach) / HTrafficSampleStep);
    lane->count = 1 + samples;
    if (!samples) return;
    float distances[HTrafficLookAhead / HTrafficSampleStep];
    for (NSUInteger i=0;i<samples;i++) distances[i]=(i+1)*HTrafficSampleStep;
    [car.patrol previewFrom:lane->points[0] distances:distances count:samples points:lane->points+1];
}

static simd_float2 ConflictHeading(const HTrafficLane *lane,NSUInteger sample,HCar *car){
    NSUInteger a=sample?sample-1:0,b=MIN(sample+1,lane->count-1);
    simd_float2 d=lane->points[b]-lane->points[a];
    return simd_length_squared(d)>.0001f ? simd_normalize(d) : HForward(car.yaw);
}
static void FillLaneLevels(HTrafficLane *lane,HCar *car,id<HCity> city) {
    if (lane->levelsReady) return;
    for (NSUInteger i=0;i<lane->count;++i)
        lane->levels[i]=i==0 && car.travelHeight ? car.travelHeight.floatValue : ExpectedLevel(city,car,lane->points[i]);
    lane->levelsReady=YES;
}

// Test both axes of each car's oriented footprint.
static BOOL HIntersects(simd_float2 delta, simd_float2 axis, simd_float2 own, simd_float2 other,
                        float cosine, float sine, float margin) {
    float along = own.y + other.y * cosine + other.x * sine;
    float across = own.x + other.x * cosine + other.y * sine;
    return fabsf(simd_dot(delta, axis)) < along + margin &&
           fabsf(simd_dot(delta, (simd_float2){-axis.y, axis.x})) < across + margin;
}

BOOL HFootprintsOverlap(simd_float2 first,float firstYaw,simd_float2 own,
                        simd_float2 second,float secondYaw,simd_float2 theirs,float margin) {
    simd_float2 delta=second-first;
    if (!HFootprintsInReach(delta,own,theirs,margin)) return NO;
    simd_float2 a=HForward(firstYaw),b=HForward(secondYaw);
    float cosine = fabsf(simd_dot(a, b)), sine = fabsf(simd_dot((simd_float2){-a.y, a.x}, b));
    return HIntersects(delta, a, own, theirs, cosine, sine, margin) &&
           HIntersects(delta, b, theirs, own, cosine, sine, margin);
}

// A private route can coincide with its source lane before the atomic handback.
// Establish that its whole real body and upcoming private rear-axle path are
// already on the following car's public lane. Sharing a source ID or having
// a negative dot product alone is not a completed lateral merge.
static BOOL PrivateLeadEstablished(HCar *lead,HCar *follower) {
    simd_float2 u=HForward(lead.yaw),v=HForward(follower.yaw);
    if(simd_dot(u,v)<.995f)return NO;
    simd_float2 delta=lead.position-follower.position;
    if(simd_dot(delta,v)<=lead.model.halfSize.y+follower.model.halfSize.y+.15f)return NO;
    simd_float2 rear=follower.position-v*follower.model.rearOffset;
    HPatrol *public=follower.patrol,*private=lead.patrol;
    NSInteger leadCursor=private.next,followCursor=public.next;
    simd_float2 leadRear=lead.position-u*lead.model.rearOffset;
    // Do not sample beyond the signed original-source handback of a finite leg.
    float remaining=[private remainingFrom:leadRear maximum:6];
    simd_float2 witness[]={lead.position-u*lead.model.halfSize.y,lead.position+u*lead.model.halfSize.y,
        [private lookAheadFrom:leadRear metres:fminf(6,fmaxf(0,remaining)) cursor:&leadCursor]};
    for(unsigned i=0;i<sizeof(witness)/sizeof(witness[0]);i++){
        float forward=simd_dot(witness[i]-rear,v);
        if(forward<0 || simd_distance([public lookAheadFrom:rear metres:forward cursor:&followCursor],witness[i])>.4f)return NO;
    }
    return YES;
}

// Widest separation on the actual rectangles' four unit separating axes:
// always a lower bound on Euclidean body clearance.
static float HCarHullGap(simd_float2 a,simd_float2 u,simd_float2 ah,simd_float2 b,simd_float2 v,simd_float2 bh) {
    simd_float2 across={-u.y,u.x},side={-v.y,v.x},d=b-a;
    simd_float2 axes[]={u,across,v,side};float result=-INFINITY;
    for(int k=0;k<4;k++){simd_float2 q=axes[k];
        float width=ah.y*fabsf(simd_dot(q,u))+ah.x*fabsf(simd_dot(q,across))
                  +bh.y*fabsf(simd_dot(q,v))+bh.x*fabsf(simd_dot(q,side));
        result=fmaxf(result,fabsf(simd_dot(q,d))-width);
    }return result;
}
// At a bend exit the current nose cone can project onto a parallel curb
// car while the planned rear axle is straightening. Keep the normal rule
// for moving traffic, oblique bays, same-lane obstacles or uncertain fits.
static float HBusParkedPassingRoom(HCar *bus,HCarObstacle other,simd_float2 nose,simd_float2 rear) {
    HCar *park=other.car;
    if(!bus.bus||!bus.patrol.circuit||fabsf(bus.speed)>1.1f||!park||park.patrol||park.bus||
       park.civilianDriver||park.civilianPassenger||park.damage||fabsf(park.speed)>.005f)return 0;
    simd_float2 v=HForward(park.yaw),side={-v.y,v.x},delta=other.position-bus.position,h=bus.model.halfSize;
    if(simd_dot(v,nose)<.96f||fabsf(simd_dot(side,delta))<h.x+other.halfSize.x+.20f)return 0;
    float first=HCarHullGap(bus.position,nose,h,other.position,v,other.halfSize);
    const float skin=.20f,ds=.080f,lock=.76f;
    if(first<=skin+.055f)return 0;
    float wheel=bus.model.wheelbase,offset=bus.model.rearOffset;
    if(!isfinite(wheel)||wheel<=0||offset<0)return 0;
    float radius=hypotf(h.x,h.y+offset),maxCurve=tanf(lock)/wheel;
    float length=simd_length(delta)+h.y+other.halfSize.y+offset+1.f;
    if(!isfinite(length)||length>21.f)return 0;
    HPatrol *preview=bus.patrol;
    NSInteger cursor=preview.next;
    float yaw=bus.yaw,last=first;
    // The real 3m look-ahead controller, not an imaginary straight chord.
    // A footprint point travels at most ds + radius*abs(angle). Deduct half
    // that bound from endpoint gaps to include the middle of every interval.
    for(float s=0;s<length;s+=ds) {
        simd_float2 right={-nose.y,nose.x},aim=[preview lookAheadFrom:rear metres:3 cursor:&cursor]-rear;
        float curve=HClamp(2*simd_dot(aim,right)/fmaxf(.01f,simd_length_squared(aim)),-maxCurve,maxCurve);
        float angle=curve*ds;rear+=HForward(yaw+.5f*angle)*ds;yaw+=angle;nose=HForward(yaw);
        float gap=HCarHullGap(rear+nose*offset,nose,h,other.position,v,other.halfSize);
        if(fminf(gap,last)-.5f*(ds+radius*fabsf(angle))<skin)return 0;
        last=gap;
    }
    // Recheck the real pose every physics tick. Even at full lock this
    // much travel cannot consume the present body clearance.
    return (first-skin)/(1.f+radius*maxCurve);
}

@implementation HCar (Physics)
- (BOOL)overlaps:(HCar *)other margin:(float)margin {
    return HFootprintsOverlap(self.position,self.yaw,self.model.halfSize,
                              other.position,other.yaw,other.model.halfSize,margin);
}

- (HCarControls)drive:(HarborInput)input dt:(float)dt {
    float speed = self.speed;
    float lock = 0.60f / (1 + speed * speed * 0.0035f);
    float target = HClamp(input.move.x, -1, 1) * lock;
    self.steering += HClamp(target - self.steering, -3.6f * dt, 3.6f * dt);
    float gas = HClamp(input.gas, 0, 1), pedal = HClamp(input.brake, 0, 1);
    float brake = speed > 0.35f ? pedal : (speed < -0.35f ? gas : 0);
    // Ease off power as the wheels approach full lock.
    float corner = HClamp((fabsf(self.steering) / lock - 0.4f) / 0.6f, 0, 1);
    float drive = brake > 0 ? 0 : gas * 12.5f * HClamp((22 - 9 * corner - speed) / 4, 0, 1)
                                 - pedal * 6 * HClamp((7 + speed) / 2, 0, 1);
    return HControls(self.steering, drive, gas + pedal > 0 ? brake * 15 : fminf(2.9f, fabsf(speed) / dt));
}

- (NSNumber *)signalLimitIn:(id<HCity>)city time:(float)time {
    HPatrol *path = self.patrol;
    if (!path.flow) return nil;
    NSInteger segment = path.next - 1;
    NSArray *line=path.route;
    if(path.serviceDock){segment=[path.serviceDock sourceSegment:segment];line=path.serviceDock.original.route;}
    simd_float2 a=HVec(line[segment]),delta=HVec(line[segment+1])-a;
    float offset = simd_dot(self.position - a, delta) / simd_length(delta) + self.model.halfSize.y;
    return [city signalLimitForFlow:path.flow.integerValue segment:segment frontOffset:offset speed:self.speed time:time];
}

+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals {
    return [self approachLimits:cars signals:signals gradeCity:nil];
}
+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals gradeCity:(id<HCity>)city {
    return [self approachLimits:cars signals:signals gradeCity:city laneStorage:[NSMutableData data]];
}
+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals
                                                gradeCity:(id<HCity>)city laneStorage:(NSMutableData *)storage {
    // One world owns this scratch space. Only moving lanes need samples.
    NSUInteger capacity=storage.length/sizeof(HTrafficLane);
    HTrafficLane *lanes=storage.mutableBytes;
    NSUInteger laneCount = 0;
    for (NSUInteger i = 0; i < cars.count; ++i) {
        HCar *car = cars[i];
        if (!car.patrol.flow || car.patrol.dwellUntil>0) continue;
        if(laneCount==capacity) {
            capacity=MIN(cars.count,MAX((NSUInteger)8,capacity*2));
            storage.length=capacity*sizeof(HTrafficLane);
            lanes=storage.mutableBytes;
        }
        HTrafficLane *lane = &lanes[laneCount++];
        lane->levelsReady=NO;
        lane->carIndex = i;
        lane->points[0] = car.position;
        lane->graded=city && (car.patrol.heights || car.travelHeight);
        lane->count = 0;
    }
    NSMutableDictionary<NSString *, NSNumber *> *limits = [signals mutableCopy];
    for (NSUInteger i = 0; i < laneCount; ++i) {
        HTrafficLane *a = &lanes[i];
        NSString *aID = cars[a->carIndex].identifier;
        for (NSUInteger l = i + 1; l < laneCount; ++l) {
            HTrafficLane *b = &lanes[l];
            if (simd_distance_squared(a->points[0], b->points[0]) >= 4 * HTrafficLookAhead * HTrafficLookAhead) continue;
            NSString *bID = cars[b->carIndex].identifier;
            NSComparisonResult order = [aID compare:bID options:NSLiteralSearch];
            HCar *firstCar=cars[a->carIndex],*secondCar=cars[b->carIndex];
            FillLanePoints(a, firstCar, signals);
            FillLanePoints(b, secondCar, signals);
            float separation=(firstCar.bus || secondCar.bus) ? fmaxf(2.35f,firstCar.model.halfSize.x+secondCar.model.halfSize.x+.25f) : 2.35f;
            LCTrafficConflict conflict;
            if (!LCTrafficFindConflict(a->points,a->count,b->points,b->count,separation,0.4f,order==NSOrderedAscending,&conflict)) continue;
            // The common case is two ordinary ground routes. Only compute
            // sampled elevations for an actual projected conflict with a
            // layered participant, once per lane for this immutable step.
            if (city && (a->graded || b->graded)) {
                FillLaneLevels(a,cars[a->carIndex],city);FillLaneLevels(b,cars[b->carIndex],city);
                if (!LCTrafficFindConflictAtGrade(a->points,a->levels,a->count,b->points,b->levels,b->count,
                                                  separation,0.4f,order==NSOrderedAscending,&conflict)) continue;
            }
            NSUInteger first = conflict.first, second = conflict.second;
            BOOL aYields=firstCar.patrol.yielding,bYields=secondCar.patrol.yielding;
            if(aYields && firstCar.patrol.yieldScopes)
                aYields=[firstCar.patrol yieldsAt:b->points[second] toHeading:ConflictHeading(b,second,secondCar)];
            if(bYields && secondCar.patrol.yieldScopes)
                bYields=[secondCar.patrol yieldsAt:a->points[first] toHeading:ConflictHeading(a,first,firstCar)];
            // Departing a public lane into a private driveway doesn't give a
            // trailing car priority over the leading physical vehicle. The
            // sidewalk has its own real reserve, while the outbound merge
            // yields to the through flow. Preserve generic collision/signal
            // limits and all other crossing arbitration.
            BOOL followerB=firstCar.patrol.serviceSourceFlow &&
                [firstCar.patrol.serviceSourceFlow isEqual:secondCar.flow] &&
                simd_dot(secondCar.position-firstCar.position,HForward(secondCar.yaw))<0 &&
                (!firstCar.patrol.serviceReturning || PrivateLeadEstablished(firstCar,secondCar));
            BOOL followerA=secondCar.patrol.serviceSourceFlow &&
                [secondCar.patrol.serviceSourceFlow isEqual:firstCar.flow] &&
                simd_dot(firstCar.position-secondCar.position,HForward(firstCar.yaw))<0 &&
                (!secondCar.patrol.serviceReturning || PrivateLeadEstablished(secondCar,firstCar));
            if(followerB){aYields=NO;bYields=YES;}
            if(followerA){aYields=YES;bYields=NO;}

            // A signed entry ramp must defer to the established main lane.
            // Its yielding zone ends where the car actually joins that lane.
            NSString *identifier=aYields!=bYields ? (aYields?aID:bID) :
                (first>second || (first==second && order==NSOrderedDescending) ? aID : bID);
            NSUInteger stopIndex=aYields!=bYields ? (aYields?first:second) : MAX(first,second);
            HCar *yielding=[identifier isEqual:aID] ? firstCar : secondCar,*passing=yielding==firstCar ? secondCar : firstCar;
            float margin=(yielding.bus || passing.bus) ? fmaxf(5,yielding.model.halfSize.y+passing.model.halfSize.x+.6f) : 5;
            NSNumber *limit = limits[identifier];
            limits[identifier] = @(fminf(limit ? limit.floatValue : INFINITY, fmaxf(0, stopIndex * (float)HTrafficSampleStep - margin)));
        }
    }
    return limits;
}

- (HCarControls)trafficControls:(float)dt player:(simd_float2)player traffic:(HTrafficSnapshot)traffic
                       approach:(NSNumber *)approach {
    HPatrol *path = self.patrol;
    NSParameterAssert(path);
    if (path.dwellUntil>0) return HControls(0,0,7.5f);
    simd_float2 nose = HForward(self.yaw), right = {-nose.y, nose.x};
    simd_float2 position = self.position, rear = position - nose * self.model.rearOffset;
    simd_float2 aim = [path lookAheadFrom:rear metres:3] - rear;
    float curvature = 2 * simd_dot(aim, right) / fmaxf(0.01f, simd_length_squared(aim));
    float limit = self.bus ? 0.76f : 0.54f;
    float lock = HClamp(atanf(self.model.wheelbase * curvature), -limit, limit);
    self.steering += HClamp(lock - self.steering, -1.5f * dt, 1.5f * dt);

    const float brake = 2.25f;
    float steeringLimit = sqrtf(3.25f * self.model.wheelbase / fmaxf(0.001f, fabsf(tanf(self.steering))));
    __block float goal = fmaxf(self.speed - brake * dt, fminf(steeringLimit, [path safeSpeedFrom:rear brake:brake]));
    if(path.serviceDock)goal=fminf(goal,[path.serviceDock speedLimit:path car:self dt:dt]);
    if (self.bus) goal = fminf(goal, [self.bus speedLimitFor:path rear:rear nose:nose speed:self.speed dt:dt]);
    if (path.journeyDestination && simd_distance(position,HVec(path.route.lastObject))<60) {
        float metres=[path remainingFrom:rear maximum:60]-self.model.rearOffset;
        goal=fminf(goal,sqrtf(2*brake*fmaxf(0,metres-.24f)));
    }
    __block float clearance = approach ? approach.floatValue : INFINITY;
    if (approach) goal = fminf(goal, sqrtf(2 * brake * approach.floatValue));
    void (^yieldTo)(simd_float2, float, float, float, BOOL) =
        ^(simd_float2 point, float width, float gap, float contact, BOOL pedestrian) {
        simd_float2 offset = point - position;
        float forward=simd_dot(offset,nose);
        if (forward <= 0 || fabsf(simd_dot(offset, right)) >= width) return;
        // A walker must be able to pass the entire flat front of the car.
        // Radial distance gives extra travel at a bumper corner and can trap
        // a walker inside the 38 cm occupied-body margin during a hard stop.
        float separation = pedestrian ? forward : simd_length(offset);
        goal = fminf(goal, sqrtf(2 * brake * fmaxf(0, separation - gap)));
        if (isfinite(contact)) clearance = fminf(clearance, fmaxf(0, separation - contact));
    };
    simd_float2 half = self.model.halfSize;
    float front = fmaxf(2.4f, half.y);
    float lane = half.x + (path.flow ? 0.2f : 0.7f);
    if (!traffic.driver && (!traffic.gradeCity || fabsf(traffic.playerLevel-ExpectedLevel(traffic.gradeCity,self,player))<=2.25f))
        yieldTo(player, 2, front + 1.6f, front + 0.3f, YES);
    for (NSUInteger i = 0; i < traffic.walkerCount; ++i) {
        yieldTo(traffic.walkers[i], half.x + 0.65f, front + 1.4f, front + 0.55f, YES);
    }
    for (NSUInteger i = 0; i < traffic.carCount; ++i) {
        const HCarObstacle *other = &traffic.cars[i];
        if (other->car == self) continue;
        float contact = half.y + other->halfSize.y;
        // Only reconsider the low-speed near stop in the current forward
        // cone; preserve the inexpensive normal controller everywhere else.
        simd_float2 to=other->position-position;
        if(self.bus&&other->car!=traffic.driver&&simd_dot(to,nose)>0&&
           simd_length_squared(to)<(contact+1.6f)*(contact+1.6f)&&
           fabsf(simd_dot(to,right))<lane+other->halfSize.x) {
            float room=HBusParkedPassingRoom(self,*other,nose,rear);
            if(room>0){goal=fminf(goal,fminf(.75f,sqrtf(2*brake*room)));
                clearance=fminf(clearance,room);continue;}
        }
        // Preserve the established parallel/centre-lane controller. Ordinary
        // AI also has the route-conflict approach solver; the driven car
        // has no authored upcoming route, so its body is the only witness.
        yieldTo(other->position, lane + other->halfSize.x, contact + 0.9f,
                other->car == traffic.driver ? INFINITY : contact, NO);
        if(traffic.driver && other->car==traffic.driver){
            float along=simd_dot(to,nose),side=fabsf(simd_dot(to,right));
            // The old lateral cone uses vehicle WIDTH even for a car
            // emerging broadside from a real driveway. If that cone misses
            // the center, test the actual oriented body's transverse extent
            // against our physical lane, not a larger fixed player bubble.
            simd_float2 otherNose=HForward(other->car.yaw),otherRight={-otherNose.y,otherNose.x};
            float transverse=fabsf(simd_dot(otherNose,right))*other->halfSize.y+
                             fabsf(simd_dot(otherRight,right))*other->halfSize.x;
            if(along>0&&side>=lane+other->halfSize.x&&side<half.x+transverse){
                float ahead=fabsf(simd_dot(otherNose,nose))*other->halfSize.y+
                            fabsf(simd_dot(otherRight,nose))*other->halfSize.x;
                float gap=along-half.y-ahead;
                goal=fminf(goal,sqrtf(2*brake*fmaxf(0,gap-.9f)));
            }
        }
    }
    float effort = HClamp((goal - self.speed) / dt, -7.5f, 2.6f);
    return (HCarControls){self.steering, fmaxf(0, effort), fmaxf(0, -effort), clearance};
}
@end
