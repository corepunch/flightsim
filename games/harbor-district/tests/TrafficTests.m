#import "Checks.h"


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
        *controls = [vehicle trafficControls:dt player:player cars:@[] playerCar:nil walkers:@[] approach:nil];
        return YES;
    }];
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
    if (shard == 0) CheckTrafficConflict();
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
    int moving = 0;
    for (HCar *car in world.cars) {
        if (!car.flow) continue;
        moving++;
        HCheck(car.patrol.flow && [car.patrol.route isEqualToArray:[world.city flowPoints:car.patrol.flow.integerValue]]);
        HCheck([world.city contains:car.position margin:0]);
    }
    HCheck(moving > 0);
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
