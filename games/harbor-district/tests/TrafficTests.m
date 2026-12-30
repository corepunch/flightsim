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
        if (car.flow && !car.bus && !car.patrol.journeyDestination) ++count;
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
        if (car.flow && !car.bus && !car.patrol.journeyDestination) ++count;
    }
    HCheck(count<=320);
    printf("PASS: latent through traffic activates on a distant fitted lane, physically drives beyond the retirement ring and reuses the same model, damage and ID on another real itinerary after travel and dwell.\n");
}

static void CheckBoundedChassis(void) {
    HWorld *world = HTestWorld();
    HCar *template = world.cars.firstObject;
    HCheck(template && world.city);
    const NSUInteger total = 24, limit = 12;
    NSMutableArray<HCar *> *cars = [NSMutableArray arrayWithCapacity:total];
    for (NSUInteger i = 0; i < total; ++i) {
        HCar *car = [[HCar alloc] initWithID:[NSString stringWithFormat:@"physics-budget-%02lu", (unsigned long)i]
                                    position:world.player.position yaw:0 style:i model:template.model];
        [cars addObject:car];
    }
    HPhysicsStreet *street = [HPhysicsStreet new];
    street.city = world.city;
    street.playerPosition = world.player.position;
    street.maxChassis = limit;
    HCarPhysics *physics = [HCarPhysics new];
    street.playerPosition=world.player.position+(simd_float2){120,0};
    [physics step:cars dt:1.f/60 driver:nil street:street gates:@[] controls:^BOOL(HCar *car,HCarControls *out) {
        *out=HControls(0,0,0); return YES;
    }];
    HCheck(![physics valueForKey:@"scene"]);
    street.playerPosition=world.player.position;
    __block NSUInteger callbacks = 0;
    [physics step:cars dt:1.f/30 driver:nil street:street gates:@[] controls:^BOOL(HCar *car, HCarControls *out) {
        ++callbacks;
        *out = HControls(0, 1.5f, 0);
        return YES;
    }];
    NSUInteger physical = 0, logicalMoving = 0;
    for (HCar *car in cars) {
        if ([physics rideFor:car.identifier]) ++physical;
        else if (car.speed > 0) ++logicalMoving;
    }
    HCheck(callbacks == total && physical == limit && logicalMoving == total-limit);
    HCar *lead=cars.firstObject;
    BOOL (^cruise)(HCar *,HCarControls *)=^BOOL(HCar *car,HCarControls *out) {
        *out=HControls(.1f,1.5f,0); return YES;
    };
    // Warm resident stays active just outside the entry radius, then
    // leaves through the wider exit radius. The remote car never teleports.
    street.playerPosition=lead.position+(simd_float2){50,0};
    [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:cruise];
    HCheck([physics rideFor:lead.identifier]);
    street.playerPosition=lead.position+(simd_float2){120,0};
    lead.speed=6;
    simd_float2 position=lead.position;
    [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:cruise];
    HCheck(![physics rideFor:lead.identifier] && simd_distance(position,lead.position)>.09f &&
           simd_distance(position,lead.position)<.11f);
    [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:^BOOL(HCar *car,HCarControls *out){
        *out=(HCarControls){0,0,7.5f,0}; return YES;
    }];
    HCheck(lead.speed==0);
    position=lead.position;
    [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:^BOOL(HCar *car,HCarControls *out){
        *out=HControls(0,0,7.5f); return YES;
    }];
    HCheck(lead.speed==0 && simd_equal(position,lead.position));
    street.playerPosition=lead.position;
    [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:cruise];
    HCheck([physics rideFor:lead.identifier] && simd_distance(position,lead.position)<.1f);

    // At speed a turning car must carry heading and velocity across the
    // boundary, including the first tick before the suspension settles.
    lead.patrol = TrafficPatrol(@[HBox(position), HBox(position + (simd_float2){0,-30})], 8);
    lead.speed = 8;
    lead.yaw = 0;
    BOOL (^turn)(HCar *,HCarControls *)=^BOOL(HCar *car,HCarControls *out) {
        *out=HControls(.12f,0,0); return YES;
    };
    for (int i=0; i<4; i++) {
        street.playerPosition = lead.position + (simd_float2){i==0 || i==3 ? 120 : 35,0};
        position = lead.position;
        float yaw = lead.yaw;
        [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:turn];
        HCheck(([physics rideFor:lead.identifier] != nil) == (i==1 || i==2));
        float distance = simd_distance(position, lead.position);
        HCheck(distance > .11f && distance < .15f && fabsf(lead.speed - 8) < .3f);
        HCheck(lead.yaw > yaw && lead.yaw - yaw < .02f);
    }
    float stoppedYaw = lead.yaw;
    position = lead.position;
    [physics step:@[lead] dt:1.f/60 driver:nil street:street gates:@[] controls:^BOOL(HCar *car,HCarControls *out) {
        *out=(HCarControls){.12f,0,7.5f,0}; return YES;
    }];
    HCheck(lead.speed == 0 && lead.yaw == stoppedYaw && simd_equal(lead.position, position));
    printf("PASS: bounded vehicle physics keeps %lu/%lu chassis near the player; remote traffic advances logically.\n",
           (unsigned long)physical, (unsigned long)total);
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
    // Crossing at a bumper corner permits exactly the same longitudinal
    // travel as crossing at its centre. Outside the swept lane it is clear.
    float front=fmaxf(2.4f,car.model.halfSize.y);
    for(int side=-2;side<=2;++side){
        simd_float2 person=car.position+(simd_float2){side*(car.model.halfSize.x+.1f),-front-1};
        HCarControls stop=[car trafficControls:1.f/60 player:(simd_float2){500,500}
            traffic:(HTrafficSnapshot){.walkers=&person,.walkerCount=1} approach:nil];
        if(abs(side)<=1)HCheck(fabsf(stop.clearance-.45f)<.001f);
        else HCheck(isinf(stop.clearance));
    }
}

// Only these two city queries are used by grade-aware broadphase fixtures.
@interface HGradeFixture : NSObject
@property(nonatomic) NSUInteger contactQueries;
@end
@implementation HGradeFixture
- (float)bed:(simd_float2)p { ++_contactQueries;return 0; }
- (float)trafficGround:(simd_float2)p { return 0; }
- (float)surface:(simd_float2)p from:(NSNumber *)height { ++_contactQueries;return height ? height.floatValue : 0; }
@end

static void CheckGradeProfileLoader(void) {
    NSURL *directory=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;HCheck([fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSArray *points=@[@[@0,@0],@[@10,@0],@[@20,@0]];
    NSData *activity=[NSJSONSerialization dataWithJSONObject:@{@"parked":@[]} options:0 error:NULL];
    HCheck([activity writeToURL:[directory URLByAppendingPathComponent:@"activity.json"] atomically:YES]);
    NSArray *profiles=@[NSNull.null,@[@1,@2,@3],@[@1,@2],@[@1,@YES,@3],@[@0,@8,@0]];
    for (NSUInteger i=0;i<profiles.count;++i) {
        NSMutableDictionary *flow=[@{@"points":points,@"speed":@10,@"spacing":@30} mutableCopy];
        if (profiles[i]!=NSNull.null) flow[@"heights"]=profiles[i];
        NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"flows":@[flow],@"walks":@[points],@"signals":@[]} options:0 error:NULL];
        HCheck([data writeToURL:[directory URLByAppendingPathComponent:@"routes.json"] atomically:YES]);
        LCCityRoutes *routes=[[LCCityRoutes alloc]initWithDirectory:directory limit:(simd_float2){500,500} error:NULL];
        HCheck((routes!=nil)==(i<2));
        if (i<2) HCheck(routes.hasGradeTraffic==(i==1) && [routes heights:0].length==(i==1?3*sizeof(float):0));
    }
    HCheck([fm removeItemAtURL:directory error:NULL]);
}

static void CheckPrivateParkingLoader(void) {
    NSURL *directory=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;HCheck([fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil]);
    NSArray *points=@[@[@0,@0],@[@10,@0],@[@20,@0]];
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"flows":@[@{@"points":points,@"speed":@10,@"spacing":@30}],@"walks":@[points],@"signals":@[]} options:0 error:nil];
    HCheck([data writeToURL:[directory URLByAppendingPathComponent:@"routes.json"] atomically:YES]);
    NSDictionary *home=@{@"kind":@"home",@"address":@1789327061,@"pose":@[@20,@30,@0],@"model":@"cayo",@"away":@[@7.5,@18.5]};
    NSArray *alternatives=@[NSNull.null,@[home],@[home,home],@[ @{@"kind":@"home",@"address":@YES,@"pose":home[@"pose"],@"model":@"cayo",@"away":@[]} ],
        @[ @{@"kind":@"home",@"address":@99,@"pose":home[@"pose"],@"model":@"cayo",@"away":@[@7,@7]} ],
        @[ @{@"kind":@"home",@"address":@99,@"pose":home[@"pose"],@"model":@1,@"away":@[]} ],
        @[ @{@"kind":@"home",@"address":@99,@"pose":@[@501,@30,@0],@"model":@"cayo",@"away":@[]} ],
        @[ @{@"kind":@"home",@"address":@99,@"pose":home[@"pose"],@"model":@"cayo",@"away":@[@YES,@18]} ]];
    for(NSUInteger i=0;i<alternatives.count;++i){
        NSMutableDictionary *activity=[@{@"parked":@[@[@3,@12,@1]],@"parkedModels":@[@"pico"]} mutableCopy];
        if(i)activity[@"fittedParking"]=alternatives[i];
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:activity options:0 error:nil];
        HCheck([bytes writeToURL:[directory URLByAppendingPathComponent:@"activity.json"] atomically:YES]);
        LCCityRoutes *routes=[[LCCityRoutes alloc]initWithDirectory:directory limit:(simd_float2){500,500} error:nil];
        HCheck((routes!=nil)==(i<2));
        if(i<2){
            HCheck(routes.parked.count==i+1&&[routes.parkedModels[0] isEqual:@"pico"]&&routes.fittedParking.count==i);
            float pose[3];[routes.parked[0] getValue:pose size:sizeof pose];HCheck(pose[0]==3&&pose[1]==12&&pose[2]==1);
            if(i){[routes.parked[1] getValue:pose size:sizeof pose];HCheck(pose[0]==20&&pose[1]==30&&[routes.parkedModels[1] isEqual:@"cayo"]&&[routes.fittedParking[0][@"address"] isEqual:home[@"address"]]);}
        }
    }
    HCheck([fm removeItemAtURL:directory error:nil]);
    puts("PASS: optional private parking validates stable addresses/availability and preserves original public slots.");
}

static void CheckSpeedAndYieldLoader(void) {
    NSURL *directory=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    HCheck([fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSArray *points=@[@[@0,@0],@[@10,@0],@[@20,@0]];
    NSData *activity=[NSJSONSerialization dataWithJSONObject:@{@"parked":@[]} options:0 error:NULL];
    HCheck([activity writeToURL:[directory URLByAppendingPathComponent:@"activity.json"] atomically:YES]);
    NSArray *zones=@[@[@[@0,@10],@[@2,@18]],@[@[@1,@10]],@[@[@0,@10],@[@0,@18]],@[@[@0,@21]],@[@[@0,@YES]]];
    NSArray *yields=@[@[@[@0,@1]],@[@[@0,@3]],@[@[@1,@1]],@[@[@0,@2],@[@1,@2]],@[@[@YES,@2]]];
    for (NSArray *speeds in zones) for (NSArray *yield in yields) {
        NSDictionary *flow=@{@"points":points,@"speed":@10,@"spacing":@30,@"speedZones":speeds,@"yieldZones":yield};
        NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"flows":@[flow],@"walks":@[points],@"signals":@[]} options:0 error:NULL];
        HCheck([data writeToURL:[directory URLByAppendingPathComponent:@"routes.json"] atomically:YES]);
        LCCityRoutes *routes=[[LCCityRoutes alloc]initWithDirectory:directory limit:(simd_float2){500,500} error:NULL];
        HCheck((routes!=nil)==(speeds==zones.firstObject && yield==yields.firstObject));
        if (routes) {
            NSData *profile=[routes speedProfile:0];const float *v=profile.bytes;
            HCheck(profile.length==3*sizeof(float) && v[0]==10 && v[1]==10 && v[2]==18);
            HCheck([[routes yieldSegments:0] containsIndex:0] && ![[routes yieldSegments:0] containsIndex:1]);
        }
    }
    NSDictionary *scope=@{@"point":@[@8,@0],@"direction":@[@1,@0],@"along":@6,@"across":@3};
    NSArray *cases=@[scope,@{@"point":@[@8,@0],@"direction":@[@4,@0],@"along":@6,@"across":@3},
                   @{@"point":@[@8,@0],@"direction":@[@1,@0],@"along":@0,@"across":@3},
                   @{@"point":@[@8,@0],@"direction":@[@1,@0],@"along":@6,@"across":@YES}];
    for(NSDictionary *candidate in cases){
        NSDictionary *flow=@{@"points":points,@"speed":@10,@"spacing":@30,@"yieldZones":@[@[@0,@1,candidate]]};
        NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"flows":@[flow],@"walks":@[points],@"signals":@[]} options:0 error:NULL];
        HCheck([data writeToURL:[directory URLByAppendingPathComponent:@"routes.json"] atomically:YES]);
        LCCityRoutes *routes=[[LCCityRoutes alloc]initWithDirectory:directory limit:(simd_float2){500,500} error:NULL];
        HCheck((routes!=nil)==(candidate==scope));
        if(routes)HCheck([routes yieldScopes:0].length==sizeof(LCYieldScope) && [[routes yieldSegments:0] containsIndex:0]);
    }
    HCheck([fm removeItemAtURL:directory error:NULL]);
}

static void CheckSpeedAndYield(void) {
    CheckSpeedAndYieldLoader();
    CheckPrivateParkingLoader();
    // Project past a waypoint, then sample a turn, an exact endpoint and
    // distances beyond it. Only a circuit may continue through the seam.
    HPatrol *preview=TrafficPatrol(@[HBox((simd_float2){0,0}),HBox((simd_float2){4,0}),
                                    HBox((simd_float2){4,3}),HBox((simd_float2){0,0})],10);
    preview.flow=@0;
    for (int loop=0;loop<2;loop++) {
        preview.circuit=loop;
        simd_float2 start={5,1}, samples[5];
        float distances[]={1,2,4,7,9};
        [preview previewFrom:start distances:distances count:5 points:samples];
        NSInteger cursor=1;
        float metres[]={1,2,4,7,9};
        for (int j=0;j<5;j++) {
            simd_float2 expected=[preview lookAheadFrom:start metres:metres[j] cursor:&cursor];
            HCheck(simd_equal(samples[j],expected));
        }
        HCheck(preview.next==1 && simd_equal(samples[4],((simd_float2){loop?2:0,0})));
    }
    NSMutableArray *points=[NSMutableArray array];
    for (int i=0;i<11;++i) [points addObject:HBox((simd_float2){10*i,0})];
    HPatrol *path=TrafficPatrol(points,10);path.flow=@0;
    float limits[]={20,20,20,20,10,10,18,18,18,18,18};
    path.speedProfile=[NSData dataWithBytes:limits length:sizeof limits];
    HCheck(path.postedSpeed==20);
    float v=[path safeSpeedFrom:(simd_float2){0,0} brake:2.25];
    HCheck(v>14 && v<18 && [path remainingTripTimeFrom:(simd_float2){0,0}]>6);
    path.next=4;
    HCheck(path.postedSpeed==10 && [path safeSpeedFrom:(simd_float2){30,0} brake:2.25]<=10.01);
    path.next=7;
    HCheck(path.postedSpeed==18 && fabsf([path safeSpeedFrom:(simd_float2){60,0} brake:2.25]-18)<.01);
    HCheck(((HPatrol *)[path copy]).postedSpeed==18);
    path.speedProfile=nil;HCheck(path.postedSpeed==10);
    // A faster car must compare the height of a stopped leader beyond the
    // old 45m lookahead, even if the road slowly climbs between them.
    float heights[11],high[11];
    for (int i=0;i<11;++i) {heights[i]=i*.7f;high[i]=20;}
    path.next=1;path.heights=[NSData dataWithBytes:heights length:sizeof heights];
    path.speedProfile=[NSData dataWithBytes:high length:sizeof high];
    HCheck(fabsf([path routeHeightNear:(simd_float2){80,0}]-5.6f)<.01f);

    HCar *main=TrafficCar(@"main",(simd_float2){-10,0},M_PI_2,0,[HCarModel sedan]);
    HCar *ramp=TrafficCar(@"ramp",(simd_float2){0,-4},M_PI,0,[HCarModel sedan]);
    main.patrol=TrafficPatrol(@[HBox(main.position),HBox((simd_float2){0,0}),HBox((simd_float2){30,0})],10);main.patrol.flow=@0;
    ramp.patrol=TrafficPatrol(@[HBox(ramp.position),HBox((simd_float2){0,0}),HBox((simd_float2){0,30})],10);ramp.patrol.flow=@1;
    NSDictionary *priority=[HCar approachLimits:@[main,ramp] signals:@{}];
    HCheck(priority[@"main"]!=nil && priority[@"ramp"]==nil);
    ramp.patrol.yieldSegments=[NSIndexSet indexSetWithIndex:0];HCheck(ramp.patrol.yielding);
    priority=[HCar approachLimits:@[main,ramp] signals:@{}];
    HCheck(priority[@"ramp"]!=nil && priority[@"main"]==nil && [priority[@"ramp"] floatValue]==0);
    // A turn yields to the surveyed direction inside the actual crossing, not
    // the same-direction physical queue at its back, nor a different junction.
    LCYieldScope scope={.start=0,.end=1,.point={0,0},.direction={1,0},.along=7,.across=3};
    ramp.patrol.yieldScopes=[NSData dataWithBytes:&scope length:sizeof(scope)];
    HCheck([ramp.patrol yieldsAt:(simd_float2){0,0} toHeading:(simd_float2){1,0}]);
    HCheck(![ramp.patrol yieldsAt:(simd_float2){0,0} toHeading:(simd_float2){-1,0}]);
    HCheck(![ramp.patrol yieldsAt:(simd_float2){0,0} toHeading:(simd_float2){0,1}]);
    HCheck(![ramp.patrol yieldsAt:(simd_float2){8,0} toHeading:(simd_float2){1,0}]);
    HCheck(![ramp.patrol yieldsAt:(simd_float2){0,4} toHeading:(simd_float2){1,0}]);
    HCheck([ramp.patrol.copy yieldsAt:(simd_float2){0,0} toHeading:(simd_float2){1,0}]);
    priority=[HCar approachLimits:@[main,ramp] signals:@{}];
    HCheck(priority[@"ramp"]!=nil && priority[@"main"]==nil);
    HCar *behind=TrafficCar(@"following",(simd_float2){0,-12},M_PI,0,[HCarModel sedan]);
    behind.patrol=TrafficPatrol(@[HBox(behind.position),HBox((simd_float2){0,0}),HBox((simd_float2){0,30})],10);
    behind.patrol.flow=@2; // deliberately a different trip that uses the same physical lane
    priority=[HCar approachLimits:@[ramp,behind] signals:@{}];
    HCheck(priority[@"ramp"]==nil && priority[@"following"]!=nil);
    ramp.patrol.next=2;HCheck(!ramp.patrol.yielding);

    // Two named roads at identical x/z have different legal limits.
    NSMutableData *data=[NSMutableData data];uint32_t header[]={0x33465254,2,2};
    [data appendBytes:header length:sizeof header];
    for (int i=0;i<2;++i) {
        float fields[]={0,0,1,0,3},y=i?10:0;uint8_t flags[]={0,i?70:35,i?4:2,0};uint16_t name=i;
        [data appendBytes:fields length:sizeof fields];[data appendBytes:flags length:sizeof flags];
        [data appendBytes:&name length:sizeof name];[data appendBytes:&y length:sizeof y];
    }
    for (NSString *name in @[@"Street",@"Bridge"]) {
        NSData *bytes=[name dataUsingEncoding:NSUTF8StringEncoding];uint16_t length=(uint16_t)bytes.length;
        [data appendBytes:&length length:2];[data appendData:bytes];
    }
    LCTrafficRules *rules=[[LCTrafficRules alloc]initWithData:data error:NULL];HCheck(rules);
    LCTrafficSample sample;
    HCheck([rules roadAt:(simd_float2){0,0} heading:(simd_float2){1,0} level:0 sample:&sample] && sample.limit==35 && [[rules nameForSample:sample] isEqual:@"Street"]);
    HCheck([rules roadAt:(simd_float2){0,0} heading:(simd_float2){1,0} level:10 sample:&sample] && sample.limit==70 && [[rules nameForSample:sample] isEqual:@"Bridge"]);
    HCheck(![rules roadAt:(simd_float2){0,0} heading:(simd_float2){1,0} level:5 sample:&sample]);
    printf("PASS: sparse station speed anticipates braking, ramp traffic yields before joining, and road rules distinguish stacked named roads.\n");
}

static void CheckGradeTraffic(void) {
    CheckGradeProfileLoader();
    CheckSpeedAndYield();
    HCar *car=TrafficCar(@"ramp",(simd_float2){0,0},M_PI,0,[HCarModel sedan]);
    car.patrol=TrafficPatrol(@[HBox((simd_float2){0,0}),HBox((simd_float2){0,20}),HBox((simd_float2){0,40})],10);
    float profile[]={0,3,6};car.patrol.heights=[NSData dataWithBytes:profile length:sizeof(profile)];
    HCheck(fabsf([car.patrol routeHeightNear:(simd_float2){0,10}]-1.5f)<.001f);
    HCheck(fabsf([[car.patrol copy] routeHeightNear:(simd_float2){0,30}]-4.5f)<.001f);
    HGradeFixture *fixture=[HGradeFixture new]; id<HCity> city=(id<HCity>)fixture;
    HCarObstacle fleet[]={{{0,20},{1,2},nil,3},{{0,20},{1,2},nil,0}};
    simd_float2 people[]={{0,20},{0,20}};float level[]={3,0};
    HCarObstacle found[2];simd_float2 walkers[2];int carLinks[2],walkerLinks[2];
    HTrafficSnapshot all={.cars=fleet,.walkers=people,.carCount=2,.walkerCount=2,.gradeCity=city,.walkerLevels=level};
    HTrafficIndex index;HIndexTraffic(&index,all,carLinks,walkerLinks);
    HTrafficSnapshot nearby=HNearbyTraffic(&index,all,car,found,walkers);
    HCheck(nearby.carCount==1 && nearby.cars[0].level==3 && nearby.walkerCount==1);
    // The following car still yields on an incline, despite the lead car's
    // higher current elevation. Crossings below that ramp cannot stop it.
    simd_float2 a[]={{0,-5},{0,0},{0,5}}, b[]={{-5,0},{0,0},{5,0}};
    float low[]={0,0,0},high[]={6,6,6},merge[]={6,0,6};LCTrafficConflict hit;
    HCheck(!LCTrafficFindConflictAtGrade(a,low,3,b,high,3,2.35,.4,YES,&hit));
    HCheck(LCTrafficFindConflictAtGrade(a,low,3,b,merge,3,2.35,.4,YES,&hit)&&hit.first==1&&hit.second==1);
    HCheck(LCTrafficFindConflict(a,3,b,3,2.35,.4,YES,&hit));
    car.position=(simd_float2){0,15};car.patrol.flow=@0;
    HCar *other=TrafficCar(@"ground",(simd_float2){-10,25},M_PI_2,0,[HCarModel sedan]);
    other.patrol=TrafficPatrol(@[HBox((simd_float2){-10,25}),HBox((simd_float2){0,25}),HBox((simd_float2){20,25})],10);other.patrol.flow=@1;
    NSMutableData *laneStorage=[NSMutableData data];
    HCheck([HCar approachLimits:@[car,other] signals:@{} gradeCity:city laneStorage:laneStorage].count==0);
    NSUInteger laneBytes=laneStorage.length;
    HCheck(laneBytes>0);
    NSInteger first=car.patrol.next,second=other.patrol.next;
    // The positions below cross a waypoint and then reach the end of a
    // finite route. Only the private cursor may advance during prediction.
    HPatrol *preview=[car.patrol copy];
    NSInteger cursor=first;
    for(int z=15;z<=45;z+=5) {
        simd_float2 p={0,z};
        simd_float2 a=[preview lookAheadFrom:p metres:7];
        simd_float2 b=[car.patrol lookAheadFrom:p metres:7 cursor:&cursor];
        HCheck(simd_equal(a,b) && cursor==preview.next && car.patrol.next==first);
    }
    HCheck(cursor==2);
    // Change the height profile while reusing the slots. Stale levels
    // would keep the crossing clear even though both cars now meet.
    car.patrol.heights=[NSData dataWithBytes:low length:sizeof(low)];
    HCheck([HCar approachLimits:@[car,other] signals:@{} gradeCity:city laneStorage:laneStorage].count==1);
    HCheck(laneStorage.length==laneBytes && car.patrol.next==first && other.patrol.next==second);
    car.patrol.heights=nil;
    HCheck([HCar approachLimits:@[car,other] signals:@{} gradeCity:city].count==1);
    HCheck(fixture.contactQueries==0); // never triangulate a terrain tile for traffic separation
    printf("PASS: graded lanes distinguish stacked cars, people and projected intersections; incline followers still yield without contact-mesh queries.\n");
}

// Cooked profile coordinates must resolve to the actual registered deck
// (rather than the terrain above a bore or the water below a bridge).
static void CheckCookedGradeRoutes(void) {
    HWorld *world=HTestWorld();
    if (![world.city respondsToSelector:@selector(hasGradeTraffic)] || !world.city.hasGradeTraffic) return;
    NSInteger gradeRoutes=0,tunnelFlow=-1,bridgeFlow=-1,tunnelStart=0,bridgeStart=0;
    NSUInteger samples=0,regulated=0,merges=0;float worst=0;
    for (NSInteger flow=0;flow<world.city.throughFlowCount;++flow) {
        NSData *profile=[world.city flowHeights:flow];if (!profile) continue;
        ++gradeRoutes;NSArray *route=[world.city flowPoints:flow];const float *ys=profile.bytes;
        HCheck(profile.length==route.count*sizeof(float));
        NSData *speedProfile=[world.city flowSpeedProfile:flow];const float *speeds=speedProfile.bytes;
        if(speedProfile) {
            HCheck(speedProfile.length==route.count*sizeof(float));++regulated;
            if ([world.city flowYieldSegments:flow].count)++merges;
        }
        for (NSInteger i=0;i<route.count;++i) {
            simd_float2 point=HVec(route[i]);float ground=[world.city bed:point],actual=[world.city surface:point from:@(ys[i])];
            worst=fmaxf(worst,fabsf(actual-ys[i]));++samples;
            HCheck(fabsf(actual-ys[i])<.45f);
            if (i<route.count-25) {
                float d=ys[i]-ground;simd_float2 next=HVec(route[i+24]);
                float later=ys[i+24]-[world.city bed:next];
                BOOL legalRun=YES;
                if (speeds) for(NSInteger j=i;j<=i+24;++j) if(speeds[j]<15){legalRun=NO;break;}
                if (d< -3 && later< -3 && tunnelFlow<0 && legalRun) {tunnelFlow=flow;tunnelStart=i;}
                if (d>3 && later>3 && bridgeFlow<0 && legalRun) {bridgeFlow=flow;bridgeStart=i;}
            }
        }
    }
    HCheck(gradeRoutes>=2 && tunnelFlow>=0 && bridgeFlow>=0);
    if (regulated) HCheck(regulated==gradeRoutes && merges>0);
    // Drive an actual NPC along each grade using the production world tick.
    // Other actors are deliberately removed to isolate surface following,
    // not to simulate traffic throughput (the normal fleet holds both grades).
    for (int kind=0;kind<2;++kind) {
        NSInteger flow=kind?bridgeFlow:tunnelFlow,start=kind?bridgeStart:tunnelStart;
        NSArray *route=[world.city flowPoints:flow];NSData *profile=[world.city flowHeights:flow];const float *levels=profile.bytes;
        simd_float2 at=HVec(route[start]);
        HCar *car=TrafficCar(@"graded-agent",at,HBearing(HVec(route[start+1])-at),0,[HCarModel sedan]);
        car.patrol=TrafficPatrol(route,[world.city flowSpeed:flow]);car.patrol.flow=@(flow);car.patrol.next=start+1;car.patrol.heights=profile;
        car.patrol.speedProfile=[world.city flowSpeedProfile:flow];car.patrol.yieldSegments=[world.city flowYieldSegments:flow];
        car.travelHeight=@(levels[start]);world.cars=@[car];world.npcs=@[];
        float metres=0,peakSpeed=0;NSUInteger separated=0;
        if (car.patrol.speedProfile) {
            NSDictionary *rule=[world.city roadInfoAt:at heading:HForward(car.yaw) level:levels[start]];
            HCheck([rule[@"limitKph"] integerValue]>=60 && [rule[@"name"] length]>0);
        }
        for (int n=0;n<360;++n) @autoreleasepool {
            simd_float2 old=car.position;[world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
            float step=simd_distance(car.position,old),reference=[car.patrol routeHeightNear:car.position];metres+=step;
            HCheck(step<.75f && car.travelHeight && isfinite(reference));
            HCheck(fabsf(car.travelHeight.floatValue-reference)<.6f);
            peakSpeed=fmaxf(peakSpeed,car.speed);
            if ((car.travelHeight.floatValue-[world.city bed:car.position])*(kind?1:-1)>2.25f) ++separated;
        }
        NSCAssert(metres>35&&separated>45,@"Graded NPC %@ followed %.1fm, %lu separated ticks",kind?@"bridge":@"tunnel",metres,(unsigned long)separated);
        if (car.patrol.speedProfile) {
            HCheck(peakSpeed>12 && peakSpeed<=20.05f);
            printf("PASS: regulated NPC %s speed peaked %.1f km/h over %.1fm.\n",kind?"bridge":"tunnel",peakSpeed*3.6,metres);
        }
    }
    printf("PASS: %ld grade trips, %lu deck samples (max error %.3fm), native NPC tunnel and bridge traversal.\n",(long)gradeRoutes,(unsigned long)samples,worst);
}

// Verify the shipping outer lanes against native static collision as well
// as the cook's ground-pavement sweep. A bridge shoulder can cross an
// ordinary lane even though its x/z rectangle lies entirely on asphalt.
static void CheckCookedOuterRoutes(HWorld *world) {
    NSURL *directory=HTestMapDirectory() ?: [HDataDirectory() URLByAppendingPathComponent:@"maps/smena" isDirectory:YES];
    NSData *data=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"routes.json"]];
    NSDictionary *routes=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *rows=routes[@"flows"];
    HCheck(rows.count==world.city.throughFlowCount);
    simd_float2 half={0,0};
    for (HCarModel *model in [HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:NULL])
        half=simd_max(half,model.halfSize);
    HCheck(half.x>0 && half.y>0);
    NSUInteger paths=0,samples=0,starts=0;
    for (NSInteger i=0;i<rows.count;++i) {
        if (![rows[i][@"name"] hasPrefix:@"Outer lanes:"]) continue;
        ++paths;starts+=[world.city flowSpawns:i].count;
        HCheck(![world.city flowHeights:i]);
        NSArray *points=[world.city flowPoints:i];
        for (NSInteger k=0;k<points.count;++k) @autoreleasepool {
            simd_float2 p=HVec(points[k]),u=simd_normalize(HVec(points[MIN(points.count-1,k+1)])-HVec(points[MAX(0,k-1)]));
            simd_float2 right={-u.y,u.x};
            HCheck(![world.city blocks:p radius:half.x altitude:-INFINITY travelHeight:nil]);
            for (int x=-1;x<=1;x+=2) for (int z=-1;z<=1;++z) {
                simd_float2 corner=p+x*(half.x+.055f)*right+z*(half.y+.035f)*u;
                NSCAssert(![world.city blocks:corner radius:.04f altitude:-INFINITY travelHeight:nil],@"Outer lane %ld waypoint %ld body overlaps static collision at %.2f,%.2f",(long)i,(long)k,corner.x,corner.y);
            }
            ++samples;
        }
    }
    if (paths) {
        HCheck(paths<=10 && starts>0 && starts<=40);
        printf("PASS: %lu cooked outer routes, %lu physical seed stations, %lu native static center/body samples (no bridge-shoulder overlap).\n",(unsigned long)paths,(unsigned long)starts,(unsigned long)samples);
    }
}

static void CheckBusServiceLoader(void) {
    NSURL *directory=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    HCheck([fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSData *activity=[NSJSONSerialization dataWithJSONObject:@{@"parked":@[]} options:0 error:NULL];
    HCheck([activity writeToURL:[directory URLByAppendingPathComponent:@"activity.json"] atomically:YES]);
    NSArray *ordinary=@[@[@-100,@0],@[@0,@0],@[@100,@0]];
    NSArray *loop=@[@[@0,@0],@[@20,@0],@[@40,@0],@[@60,@0],@[@60,@20],@[@60,@40],@[@60,@60],@[@40,@60],@[@20,@60],@[@0,@60],@[@0,@40],@[@0,@20],@[@0,@0]];
    NSDictionary *valid=@{@"id":@"1",@"name":@"City loop",@"points":loop,@"speed":@9,@"spacing":@80,
                          @"models":@[@"bus1",@"bus2"],@"starts":@[@0,@6],@"stops":@[@[@20,@5],@[@55,@20],@[@20,@55]]};
    NSArray *bad=@[@{@"models":@[@"sedan",@"bus2"]},@{@"starts":@[@0,@12]},@{@"starts":@[@0,@0]},
                   @{@"points":[loop subarrayWithRange:NSMakeRange(0,loop.count-1)]},
                   @{@"stops":@[@[@20,@5],@[@20,@5],@[@20,@55]]}];
    for (NSUInteger i=0;i<=bad.count;++i) {
        NSMutableDictionary *row=[valid mutableCopy];if(i)[row addEntriesFromDictionary:bad[i-1]];
        NSDictionary *raw=@{@"flows":@[@{@"points":ordinary,@"speed":@10,@"spacing":@30}],@"walks":@[ordinary],@"signals":@[],@"busServices":@[row]};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:raw options:0 error:NULL];
        HCheck([bytes writeToURL:[directory URLByAppendingPathComponent:@"routes.json"] atomically:YES]);
        LCCityRoutes *routes=[[LCCityRoutes alloc]initWithDirectory:directory limit:(simd_float2){500,500} error:NULL];
        HCheck((routes!=nil)==(i==0));
        if(routes)HCheck(routes.throughCount==1 && routes.flows.count==2 && [routes.busServices[0][@"flow"] integerValue]==1);
    }
    HCheck([fm removeItemAtURL:directory error:NULL]);
}

static void CheckPublicBusServices(HWorld *world) {
    CheckBusServiceLoader();
    if (!world.city.busServices.count) return;
    LCCityMap *city=(LCCityMap *)world.city;
    NSMutableArray *fleet=[NSMutableArray array];NSMutableSet *identities=[NSMutableSet set];
    NSUInteger scheduled=0,stops=0;
    NSURL *directory=HTestMapDirectory() ?: [HDataDirectory() URLByAppendingPathComponent:@"maps/smena" isDirectory:YES];
    NSDictionary *routes=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"routes.json"]] options:0 error:NULL];
    for (NSDictionary *row in city.busServices) {
        scheduled+=[row[@"models"] count];stops+=[row[@"stops"] count];NSInteger flow=[row[@"flow"] integerValue];
        HCheck(flow>=city.throughFlowCount);
        NSUInteger gates=0;for(NSDictionary *signal in routes[@"signals"]) for(NSDictionary *stop in signal[@"stops"]) if([stop[@"flow"] integerValue]==flow)++gates;
        HCheck(gates>0); // public coaches obey the same physical stop heads
        for (NSArray *sign in row[@"stops"]) {
            simd_float2 p;HCheck(HPoint(sign,&p));BOOL found=NO;
            for (LCFixture *fixture in city.fixtures) if(fixture.kind==LCFixtureStop && simd_distance(LCXZ(fixture.position),p)<.02f){found=YES;break;}
            HCheck(found); // every scheduled stop has a real shipped sign
        }
    }
    for (HCar *car in world.cars) if (car.bus) {
        HCheck(car.civilianDriver && car.patrol.circuit && !car.patrol.lastLeg && ![identities containsObject:car.identifier]);
        [identities addObject:car.identifier];[fleet addObject:[car copy]];
    }
    HCheck(fleet.count==scheduled && scheduled<=6);
    const float dt=1.f/30;float totalDistance=0,worstGap=0;
    // Each actual seeded service vehicle completes its full circuit plus one
    // repeated stop using ordinary steering/physics and the real stop poses.
    for (HCar *bus in fleet) @autoreleasepool {
        HCarPhysics *physics=[HCarPhysics new];NSUInteger arrivals=0;int paused=0;BOOL opened=NO;float distance=0;
        HBusRun *run=bus.bus;NSUInteger required=run.stops.count+1;
        for (int tick=0;tick<30000 && arrivals<required;++tick) @autoreleasepool {
            simd_float2 before=bus.position;TrafficStep(physics,bus,dt,(simd_float2){10000,10000});
            distance+=simd_distance(before,bus.position);HCheck(simd_distance(before,bus.position)<.5f);
            if (tick%8==0) {
                simd_float2 u=HForward(bus.yaw),r={-u.y,u.x},half=bus.model.halfSize;
                for(int x=-1;x<=1;x+=2)for(int z=-1;z<=1;z+=2)
                    NSCAssert(![city blocks:bus.position+x*half.x*r+z*half.y*u radius:.04 altitude:-INFINITY travelHeight:nil],@"Service bus %@ body intersects city geometry",bus.identifier);
            }
            if (run.dwell>0) {
                HCheck(bus.speed==0 && simd_equal(before,bus.position));
                if (!paused) {
                    HBusStop *stop=run.stops[run.next];simd_float2 delta=stop.sign-[bus worldPoint:bus.model.hinge+(simd_float2){0,.5}];
                    HCheck(fabsf(simd_dot(delta,HForward(bus.yaw)))<.25f && simd_length(delta)<4);
                    worstGap=fmaxf(worstGap,simd_length(delta));++arrivals;
                }
                ++paused;opened|=run.opening>.99f;
            } else if (paused) {
                HCheck(opened && fabsf(paused*dt-HBusRun.duration)<2*dt);paused=0;opened=NO;
            }
        }
        NSCAssert(arrivals==required && distance>600,@"Incomplete real bus circuit %@: %lu/%lu stops",bus.identifier,(unsigned long)arrivals,(unsigned long)required);
        totalDistance+=distance;
    }
    printf("PASS: %lu real buses, %lu signed service stops, %.1fkm physical circuit/dwell checks, max door gap %.2fm; ordinary through budget separate.\n",(unsigned long)scheduled,(unsigned long)stops,totalDistance/1000,worstGap);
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

// A driver's perpendicular body can occupy a lane even while its center
// lies outside the old width-only cone. The ordinary parallel case and
// an equally oblique car clear of the actual lane remain unchanged.
static void CheckDrivenBodyProjection(void) {
    HCarModel *m=[HCarModel sedan];HCar *npc=TrafficCar(@"through-actual-lane",0,0,1,m);
    npc.patrol=TrafficPatrol(@[HBox(0),HBox(LC2(0,-80))],9);npc.patrol.flow=@0;npc.speed=2.25f;
    float side=2*m.halfSize.x+.45f,along=m.halfSize.y+m.halfSize.x+.15f;
    HCheck(side>2*m.halfSize.x+.2f&&side<m.halfSize.x+m.halfSize.y);
    HCar *driver=TrafficCar(@"ordinary-driven-car",LC2(side,-along),0,2,m);
    for(int mode=0;mode<4;++mode){
        driver.yaw=mode==0?0:-M_PI_2;
        driver.position=mode==2?LC2(m.halfSize.x+m.halfSize.y+.25f,-along):
                        mode==3?LC2(side,along):LC2(side,-along);
        HCarObstacle obstacle={.position=driver.position,.halfSize=m.halfSize,.car=driver,.level=NAN};
        HTrafficSnapshot traffic={.cars=&obstacle,.carCount=1,.driver=driver};
        HCarControls c=[npc trafficControls:1.f/60 player:driver.position traffic:traffic approach:nil];
        HCheck(isinf(c.clearance));
        if(mode==1)HCheck(c.brake>0&&c.drive==0);
        else HCheck(c.drive>0&&c.brake==0);
    }
    puts("PASS: actual oriented driven-car body entering the physical lane is anticipated; old parallel/clear/behind cases remain unchanged.");
}

void HCheckTraffic(int shard, int count) {
    if (shard == 0) { CheckTrafficConflict();CheckTrafficBroadphase();CheckDrivenBodyProjection(); }
    if (shard == 0) CheckBoundedChassis();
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
        if (car.patrol.journeyDestination) ++local; else if (!car.bus) ++moving;
        HCheck(car.patrol.flow && [car.patrol.route isEqualToArray:[world.city flowPoints:car.patrol.flow.integerValue]]);
        HCheck([world.city contains:car.position margin:0]);
    }
    HCheck(moving > 0);
    if (shard==0) {
        CheckPortalReentry();
        CheckTrafficStreaming();
        CheckGradeTraffic();
        CheckCookedGradeRoutes();
        CheckCookedOuterRoutes(world);
        CheckPublicBusServices(world);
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
