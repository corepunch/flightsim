#import "Checks.h"


@interface HWorld (TrafficLifecycleTest)
- (void)advanceTraffic;
@end

// A through vehicle may return only via its real entry gate, never across
// the map in view of the player. A blocked entry remains queued under the
// same identifier rather than adding another car on every update.
static void CheckPortalReentry(void) {
    HWorld *world=HTestWorld();
    HCar *car=nil;
    for (HCar *c in world.cars) if (c.flow) { car=c; break; }
    HCheck(car && car.patrol.route.count>2);
    world.cars=@[car];
    simd_float2 spawn=world.player.position, entry=HVec(car.patrol.route.firstObject);
    NSInteger oldFlow=car.flow.integerValue;
    BOOL living=[world.city respondsToSelector:@selector(vehicleTrips)] && world.city.vehicleTrips!=nil;
    world.player.position=entry;
    car.patrol.next=car.patrol.route.count-1;
    car.position=HVec(car.patrol.route.lastObject);
    [world advanceTraffic];
    HCheck(world.cars.count==0);
    [world advanceTraffic];
    HCheck(world.cars.count==0);
    if (living) {
        HCheck(car.flow.integerValue!=oldFlow && car.flow.integerValue<world.city.throughFlowCount);
        HCheck(car.patrol.dwellUntil>world.elapsed);
        entry=HVec(car.patrol.route.firstObject);
        world.player.position=entry;
        [world setValue:@(car.patrol.dwellUntil+1) forKey:@"elapsed"];
        [world advanceTraffic]; HCheck(world.cars.count==0);
    }
    world.player.position=spawn;
    HCheck(simd_distance(entry,spawn)>14);
    [world advanceTraffic];
    HCheck(world.cars.count==1 && [world.cars[0].identifier isEqual:car.identifier]);
    HCheck(simd_distance(world.cars[0].position,entry)<.01f);
    [world advanceTraffic];
    HCheck(world.cars.count==1);
}

static HCar *TrafficCar(NSString *identifier, simd_float2 position, float yaw,
                        NSInteger style, HCarModel *model) {
    return [[HCar alloc] initWithID:identifier position:position yaw:yaw style:style model:model];
}

static HPatrol *TrafficPatrol(NSArray<NSValue *> *route, float speed) {
    HPatrol *path = [HPatrol new];
    path.route = route;
    path.speed = speed;
    path.next = 1;
    return path;
}

static void TrafficStep(HCarPhysics *physics, HCar *car, float dt, simd_float2 player) {
    [physics step:@[car] dt:dt driver:nil street:nil gates:@[] controls:^BOOL(HCar *vehicle, HCarControls *controls) {
        *controls = [vehicle trafficControls:dt player:player traffic:(HTrafficSnapshot){0} approach:nil];
        return YES;
    }];
}

// Supplemental stream agents are latent outside the driving area's view.
// Exercise activation at a real directed segment, loss of local relevance,
// delayed reactivation, and object/appearance identity without changing the map.
static void CheckTrafficStreaming(void) {
    HWorld *world=HTestWorld();
    if (!world.city.vehicleTrips || ![world.city flowSpawns:0].count) return;
    NSMutableSet *base=[NSMutableSet set];
    for (HCar *car in world.cars) [base addObject:car.identifier];
    simd_float2 origin=world.player.position;
    [world advanceTraffic];
    HCar *agent=nil;NSUInteger count=0;
    for (HCar *car in world.cars) {
        if (car.flow && !car.patrol.journeyDestination) ++count;
        if (![base containsObject:car.identifier] && car.flow) {HCheck(!agent);agent=car;}
    }
    HCheck(agent && count<=320);
    HCheck(simd_distance(agent.position,origin)>240 && agent.flow.integerValue<world.city.throughFlowCount);
    HCheck(simd_distance(agent.position,HVec(agent.patrol.route[agent.patrol.next-1]))<.01f);
    for (HCar *other in world.cars) if (agent!=other) HCheck(![agent overlaps:other margin:.1f]);
    NSString *identifier=agent.identifier;NSInteger flow=agent.flow.integerValue,style=agent.style;HCarModel *model=agent.model;
    agent.damage=1;
    // Place the observer just inside the retirement ring, behind the actual
    // vehicle heading and away from its upcoming route. The car must then
    // *physically drive* beyond the ring before the stream may abstract it.
    simd_float2 remote={0,0};BOOL found=NO;
    for (int angle=-3;angle<=3 && !found;++angle) {
        simd_float2 ahead=HForward(agent.yaw+angle*.22f);
        simd_float2 at=agent.position-ahead*476;
        if (![world.city contains:at margin:.4f]) continue;
        float metres=0;BOOL near=NO;simd_float2 last=agent.position;
        for (NSInteger i=agent.patrol.next;i<agent.patrol.route.count;++i) {
            simd_float2 point=HVec(agent.patrol.route[i]);metres+=simd_distance(last,point);last=point;
            if (metres>=800) break;
            if (simd_distance(at,point)<425) {near=YES;break;}
        }
        if (!near) {remote=at;found=YES;}
    }
    HCheck(found);
    world.player.position=remote;
    HCarPhysics *physics=[HCarPhysics new];
    const float dt=1.f/30;
    for (int tick=0;tick<600 && [world.cars containsObject:agent];++tick) {
        simd_float2 old=agent.position;
        TrafficStep(physics,agent,dt,remote);
        HCheck(simd_distance(old,agent.position)<.6f);
        [world setValue:@(world.elapsed+dt) forKey:@"elapsed"];
        [world advanceTraffic];
    }
    HCheck(![world.cars containsObject:agent] && simd_distance(agent.position,remote)>=480);
    world.player.position=origin;
    [world setValue:@(world.elapsed+2) forKey:@"elapsed"];
    [world advanceTraffic];
    HCheck(![world.cars containsObject:agent]); // remaining trip and off-map stay
    [world setValue:@(world.elapsed+2500) forKey:@"elapsed"];
    [world advanceTraffic];
    HCheck([world.cars containsObject:agent] && agent.model==model && agent.style==style && agent.damage==1);
    HCheck([agent.identifier isEqual:identifier] && agent.flow.integerValue!=flow && agent.flow.integerValue<world.city.throughFlowCount);
    HCheck(simd_distance(agent.position,origin)>240 && simd_distance(agent.position,HVec(agent.patrol.route[agent.patrol.next-1]))<.01f);
    NSMutableSet *ids=[NSMutableSet set];count=0;
    for (HCar *car in world.cars) {
        HCheck(![ids containsObject:car.identifier]);[ids addObject:car.identifier];
        if (car.flow && !car.patrol.journeyDestination) ++count;
    }
    HCheck(count<=320);
    printf("PASS: latent through traffic activates on a distant fitted lane, physically drives beyond the retirement ring and reuses the same model, damage and ID on another real itinerary after travel and dwell.\n");
}

static void CheckBus(HCar *car, float dt) {
    HCarPhysics *physics = [HCarPhysics new];
    HBusRun *run = car.bus;
    NSArray<HBusStop *> *stops = run.stops;
    HCheck(stops.count == 3);
    for (HBusStop *stop in stops) HCheck([stop reserves:(simd_float3){stop.sign.x,stop.sign.y,HBearing(stop.direction)}]);
    NSUInteger arrivals = 0;
    int paused = 0;
    BOOL opened = NO;
    for (int tick = 0; tick < 3800; tick++) {
        simd_float2 previous = car.position;
        TrafficStep(physics,car,dt,(simd_float2){100,100});
        if (run.dwell > 0) {
            HCheck(car.speed == 0 && simd_equal(car.position,previous));
            if (paused == 0) {
                HCheck(run.next == arrivals % stops.count);
                simd_float2 delta = stops[run.next].sign - [car worldPoint:car.model.hinge + (simd_float2){0,0.5}];
                HCheck(fabsf(simd_dot(delta,HForward(car.yaw))) < 0.2 && simd_length(delta) < 4);
                arrivals++;
            }
            paused++;
            opened |= run.opening == 1;
        } else {
            HCheck(run.opening == 0);
            if (paused > 0) {
                HCheck(opened && fabsf(paused * dt - HBusRun.duration) < 2 * dt);
                paused = 0;
                opened = NO;
            }
            if (arrivals > stops.count && car.speed > 0) return;
        }
    }
    NSCAssert(NO, @"Incomplete bus circuit %@, %lu stops", car.identifier, (unsigned long)arrivals);
}

static void CheckTrafficBroadphase(void) {
    HCar *car=TrafficCar(@"grid",(simd_float2){-15,37},0,0,[HCarModel sedan]);
    car.patrol=TrafficPatrol(@[HBox(car.position),HBox(car.position+(simd_float2){0,-150})],20);
    car.speed=18;
    HCarObstacle fleet[128],nearFleet[128];simd_float2 walkers[192],nearWalkers[192];int carLinks[128],walkLinks[192];
    for (int i=0;i<128;++i) {
        simd_float2 p={(float)((i*271)%800-400),(float)((i*151)%800-400)};
        fleet[i]=(HCarObstacle){p,{.96,2.4},nil};
    }
    fleet[0]=(HCarObstacle){car.position+(simd_float2){0,-21},{.93,2.3},nil};
    for (int i=0;i<192;++i) walkers[i]=(simd_float2){(i*31)%1200-600,(i*67)%1200-600};
    walkers[0]=car.position+(simd_float2){.4,-12};
    HTrafficSnapshot all={.cars=fleet,.walkers=walkers,.carCount=128,.walkerCount=192};
    HTrafficIndex grid;HIndexTraffic(&grid,all,carLinks,walkLinks);
    HTrafficSnapshot nearby=HNearbyTraffic(&grid,all,car,nearFleet,nearWalkers);
    HCheck(nearby.carCount<128 && nearby.walkerCount<192);
    HCar *other=[car copy];
    HCarControls a=[car trafficControls:1.f/60 player:(simd_float2){500,500} traffic:all approach:nil];
    HCarControls b=[other trafficControls:1.f/60 player:(simd_float2){500,500} traffic:nearby approach:nil];
    HCheck(a.steering==b.steering && a.drive==b.drive && a.brake==b.brake && a.clearance==b.clearance);
}

static void CheckJourneyEndpoints(id<HCity> city) {
    NSArray *journeys=city.vehicleTrips[@"journeys"],*names=city.vehicleTrips[@"models"];
    NSArray<HCarModel *> *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:NULL];
    const float dt=1.f/30;
    NSUInteger passes=0;
    for (NSDictionary *row in journeys) @autoreleasepool {
        NSInteger index=[row[@"flow"] integerValue];NSArray *route=[city flowPoints:index];
        for (HCarModel *model in models) if ([names containsObject:model.identifier]) {
            HCar *car=TrafficCar(@"test-route",HVec(route.firstObject),HBearing(HVec(route[1])-HVec(route[0])),0,model);
            car.patrol=TrafficPatrol(route,[city flowSpeed:index]);car.patrol.flow=@(index);car.patrol.journeyDestination=row[@"destination"];
            HCarPhysics *physics=[HCarPhysics new];
            // Start 30m before the actual terminal parking pose, then drive
            // the fitted approach on the game's bicycle/suspension model.
            NSInteger start=route.count-2;float remaining=0;
            while (start>1 && remaining<30) { remaining+=simd_distance(HVec(route[start]),HVec(route[start-1])); --start; }
            car.position=HVec(route[start]);car.yaw=HBearing(HVec(route[start+1])-car.position);car.patrol.next=start+1;
            BOOL reached=NO;
            for (int n=0;n<1000;++n) {
                TrafficStep(physics,car,dt,(simd_float2){10000,10000});
                if (car.patrol.next>=route.count-6 && simd_distance(car.position,HVec(route.lastObject))<.85f && car.speed<.35f) {reached=YES;break;}
            }
            NSCAssert(reached,@"Dock arc %ld %@ failed: target gap %.2fm speed %.2f",(long)index,model.identifier,simd_distance(car.position,HVec(route.lastObject)),car.speed);
            ++passes;
        }
    }
    printf("PASS: %lu compact-model dock approaches physically stop at their fitted destinations.\n",(unsigned long)passes);
}

static void CheckTrafficConflict(void) {
    const simd_float2 a[] = {{0, 0}, {2, 0}};
    const simd_float2 b[] = {{2, 0}, {0, 0}};
    LCTrafficConflict conflict;
    HCheck(LCTrafficFindConflict(a, 2, b, 2, 2, 0.4f, YES, &conflict));
    HCheck(conflict.first == 0 && conflict.second == 1);
    HCheck(LCTrafficFindConflict(a, 2, b, 2, 2, 0.4f, NO, &conflict));
    HCheck(conflict.first == 1 && conflict.second == 0);
    HCheck(!LCTrafficFindConflict(a, 1, b, 1, 2, 0.4f, YES, &conflict));
    HCheck(LCTrafficFindConflict(a, 2, b, 2, 3, 0.1f, YES, &conflict));
    HCheck(conflict.first == 0 && conflict.second == 0);
}

void HCheckTraffic(int shard, int count) {
    if (shard == 0) { CheckTrafficConflict();CheckTrafficBroadphase(); }
    HCarModel *sedan = [HCarModel sedan];
    if (shard == 0) {
        HCar *parked = TrafficCar(@"curb",0,0,2,sedan);
        HCar *moving = TrafficCar(@"passing",(simd_float2){2.25,0},0,3,sedan);
        HCheck(![moving overlaps:parked margin:0]);
        moving.position = (simd_float2){0,4.6};
        HCheck([moving overlaps:parked margin:0]);
        moving.position = (simd_float2){2.5,0};
        moving.yaw = M_PI_2;
        HCheck([moving overlaps:parked margin:0] && [parked overlaps:moving margin:0]);
        moving.position = (simd_float2){sedan.halfSize.x + sedan.halfSize.y + 0.15,0};
        HCheck(![moving overlaps:parked margin:0]);
    }

    HWorld *world = HTestWorld();
    int moving = 0,local=0;
    for (HCar *car in world.cars) {
        if (!car.flow) continue;
        if (car.patrol.journeyDestination) ++local; else ++moving;
        HCheck(car.patrol.flow && [car.patrol.route isEqualToArray:[world.city flowPoints:car.patrol.flow.integerValue]]);
        HCheck([world.city contains:car.position margin:0]);
    }
    HCheck(moving > 0);
    if (shard==0) {
        CheckPortalReentry();
        CheckTrafficStreaming();
        if (world.city.high.x-world.city.low.x>1000) {
            NSUInteger maximum=0;
            NSInteger through=[world.city respondsToSelector:@selector(throughFlowCount)] ? world.city.throughFlowCount : world.city.flowCount;
            for (NSInteger i=0;i<through;++i) {
                NSArray *spawns=[world.city respondsToSelector:@selector(flowSpawns:)] ? [world.city flowSpawns:i] : nil;
                if (spawns) {maximum+=spawns.count;continue;}
                NSArray *points=[world.city flowPoints:i];
                double length=0;
                for (NSUInteger j=1;j<points.count;++j) length+=simd_distance(HVec(points[j]),HVec(points[j-1]));
                maximum+=(NSUInteger)ceil(length/[world.city flowSpacing:i]);
            }
            HCheck(maximum<=300 && moving<=maximum); // multi-district through-car budget
            printf("PASS: %d regional cars across %ld through-routes, bounded by %lu; blocked portal waits and re-enters once.\n",
                   moving,(long)through,(unsigned long)maximum);
        }
    }
    if (shard==0 && [world.city respondsToSelector:@selector(vehicleTrips)] && world.city.vehicleTrips) {
        CheckJourneyEndpoints(world.city);
        NSInteger budget=[world.city.vehicleTrips[@"budget"] integerValue];
        HCheck(local>0 && local<=budget && budget<=24);
        NSMutableSet *reserved=[NSMutableSet set];
        HCar *chosen=nil;
        for (HCar *car in world.cars) if (car.patrol.journeyDestination) {
            HCheck(![reserved containsObject:car.patrol.journeyDestination]);
            [reserved addObject:car.patrol.journeyDestination];
            if (!chosen && simd_distance(HVec(car.patrol.route.lastObject),world.player.position)>75) chosen=[car copy];
        }
        HCheck(chosen);
        NSString *identifier=chosen.identifier;
        HPatrol *path=chosen.patrol; NSArray *route=path.route;
        NSInteger from=route.count-2; float distance=0;
        while (from>1 && distance<30) { distance+=simd_distance(HVec(route[from]),HVec(route[from-1])); --from; }
        chosen.position=HVec(route[from]); chosen.yaw=HBearing(HVec(route[from+1])-chosen.position);
        path.next=from+1; chosen.speed=0;
        world.cars=@[chosen];world.npcs=@[];
        BOOL docked=NO;
        for (int i=0;i<1200;++i) {
            simd_float2 previous=chosen.position;
            [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
            HCheck(simd_distance(previous,chosen.position)<.6f);
            if (chosen.patrol.dwellUntil) { docked=YES;break; }
        }
        NSCAssert(docked,@"Local route failed physical docking: remaining %.3f speed %.3f",simd_distance(chosen.position,HVec(route.lastObject)),chosen.speed);
        HCheck(chosen.speed<.36f && simd_distance(chosen.position,HVec(route.lastObject))<.85f);
        float release=path.dwellUntil;simd_float2 parked=chosen.position;
        for (int i=0;i<60;++i) [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        HCheck(chosen.patrol==path && simd_distance(parked,chosen.position)<.055f);
        [world setValue:@(release+1) forKey:@"elapsed"];
        [world advanceTraffic];
        HCheck(chosen.patrol!=path && [chosen.patrol.journeyOrigin isEqual:path.journeyDestination] &&
               [chosen.identifier isEqual:identifier] && simd_distance(parked,chosen.position)<.055f);
        HCheck(simd_distance(HVec(chosen.patrol.route.firstObject),parked)<.9f);
        for (int i=0;i<120;++i) [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        HCheck(simd_distance(parked,chosen.position)>7 && [chosen.identifier isEqual:identifier]);
        printf("PASS: %d local drivers/%ld resident budget; shared bay reserves one car. Real curb approach, timed dwell and physical departure on another journey preserve ID.\n",local,(long)budget);
    }
    const float dt = 1.f/30;
    HCarPhysics *physics = [HCarPhysics new];
    // Use a closed route to test a complete lap and repeated bus stops.
    NSMutableArray<NSValue *> *route = [NSMutableArray arrayWithCapacity:64];
    for (int i = 0; i < 64; i++) [route addObject:HBox(HForward(i * (float)M_PI / 32) * 32)];
    simd_float2 nose = simd_normalize(HVec(route[1])-HVec(route[0]));
    NSError *error = nil;
    NSArray<HCarModel *> *models = [HCarModel busesIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:&error];
    NSCAssert(models, @"%@",error);
    for (NSUInteger i = shard; i < models.count; i += count) {
        HCarModel *model = models[i];
        HCar *bus = TrafficCar(model.identifier,HVec(route[0])+nose*model.rearOffset,HBearing(nose),i,model);
        bus.patrol = TrafficPatrol(route,8.5);
        bus.bus = [[HBusRun alloc] initWithRoute:route signs:@[HBox(HVec(route[8])*0.92f),
                    HBox(HVec(route[28])*0.92f),HBox(HVec(route[48])*0.92f)] model:model error:&error];
        NSCAssert(bus.bus, @"%@", error);
        CheckBus(bus,dt);
    }

    HCar *start = TrafficCar(@"lap",HVec(route[0])+nose*sedan.rearOffset,HBearing(nose),shard,sedan);
    start.patrol = TrafficPatrol(route,8+shard);
    float metres = 0;
    for (NSUInteger i = 1; i < route.count; i++) metres += simd_distance(HVec(route[i-1]),HVec(route[i]));
    int remaining = (int)(metres*10);
    float heading = 0, peak = 0;
    HCar *car = [start copy];
    BOOL completed = NO;
    while (remaining-- > 0) {
        float previousYaw = car.yaw, previousSpeed = car.speed, previousSteering = car.steering;
        TrafficStep(physics,car,dt,(simd_float2){100,100});
        float turn = HShortAngle(car.yaw-previousYaw);
        heading += turn;
        peak = fmaxf(peak,car.speed);
        HCheck(car.speed > 0 && fabsf(car.speed-previousSpeed) < 4*dt);
        HCheck(fabsf(car.steering-previousSteering) <= 1.51*dt);
        HCheck(fabsf(turn) < 1.2*dt && fabsf(turn)*car.speed < 5*dt);
        HCheck(fabsf(simd_length(car.position)-32) < 1.04);
        if (fabsf(heading) >= 2*M_PI-0.01 && simd_distance(car.position,start.position) < 3) {
            HCheck(peak > 7);
            completed = YES;
            break;
        }
    }
    HCheck(completed);

    HCar *straight = [start copy];
    straight.patrol = TrafficPatrol(@[HBox(start.position),HBox(start.position+HForward(start.yaw)*70)],start.patrol.speed);
    car = [straight copy];
    simd_float2 crossing = car.position + HForward(car.yaw)*24;
    BOOL braking = NO;
    for (int i = 0; i < 240; i++) {
        float previous = car.speed;
        TrafficStep(physics,car,dt,crossing);
        braking |= car.speed < previous;
        HCheck(fabsf(car.speed-previous) <= 7.51*dt && car.speed >= 0);
    }
    float clearance = simd_distance(crossing,car.position)-fmaxf(2.4,car.model.halfSize.y);
    HCheck(braking && car.speed == 0 && clearance >= 1.5 && clearance <= 1.7);
    simd_float2 stoppedPosition = car.position;
    float stoppedYaw = car.yaw;
    TrafficStep(physics,car,dt,crossing);
    HCheck(simd_equal(car.position,stoppedPosition) && car.yaw == stoppedYaw);
    TrafficStep(physics,car,dt,start.position);
    HCheck(car.speed > 0 && car.speed < 3*dt && !simd_equal(car.position,stoppedPosition));
    car = [straight copy];
    car.speed = 8;
    simd_float2 cutIn = car.position + HForward(car.yaw)*4;
    TrafficStep(physics,car,dt,cutIn);
    HCheck(car.speed > 7 && car.speed < 8);
    for (int i = 0; i < 12; i++) TrafficStep(physics,car,dt,cutIn);
    HCheck(car.speed == 0 && simd_distance(car.position,cutIn) > 2.6);
    printf("PASS: traffic group %d steers through full laps, brakes to a standstill and pulls away.\n",shard+1);
}
