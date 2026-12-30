#import "Checks.h"

// Pure story-log tests model confirmed ordinary ground contact; HWorld
// movement fixtures still exercise the real physical floor query.
static BOOL (^const GroundContact)(NSDictionary *)=^BOOL(NSDictionary *zone){
    HQuestSurface surface;return HQuestSurfaceDecode(zone,&surface)&&surface.layer==HQuestGround;
};

static const float dt = 1.f/60;

static HCar *Car(NSString *identifier, simd_float2 position, float yaw, float speed, int style) {
    HCar *car = [[HCar alloc] initWithID:identifier position:position yaw:yaw style:style model:[HCarModel sedan]];
    car.speed = speed;
    return car;
}

static void Steps(HWorld *world, HarborInput input, int ticks) {
    for (int i = 0; i < ticks; i++) [world tick:input dt:dt aspect:16.f/9];
}

static void PhysicsStep(HCarPhysics *physics, HCar *car, HPhysicsDriver *driver, HarborInput input) {
    [physics step:@[car] dt:dt driver:driver street:nil gates:@[] controls:^BOOL(HCar *current, HCarControls *controls) {
        *controls = [current drive:input dt:dt];
        return YES;
    }];
}

static void CheckCorner(void) {
    HCarPhysics *physics = [HCarPhysics new];
    HPhysicsDriver *driver = [HPhysicsDriver new];
    driver.carID = @"sedan";
    driver.seat = [HCarModel sedan].seat;
    HCar *car = Car(@"sedan",0,0,21,0);
    float slide = 0;
    for (int i = 0; i < 90 && car.yaw < M_PI_2; i++) {
        simd_float2 before = car.position-HForward(car.yaw)*car.model.rearOffset;
        PhysicsStep(physics,car,driver,(HarborInput){.move={1,0},.gas=1});
        simd_float2 nose = HForward(car.yaw);
        slide = fmaxf(slide,simd_dot(car.position-nose*car.model.rearOffset-before,(simd_float2){nose.y,-nose.x})/dt);
    }
    float yaw = car.yaw;
    HCheck(yaw >= M_PI_2 && car.position.x > 5 && -car.position.y < 16);
    HCheck(slide > 0.6 && car.speed > 10);
    for (int i = 0; i < 30; i++) PhysicsStep(physics,car,driver,(HarborInput){.gas=1});
    HCheck(car.steering == 0 && fabsf(car.yaw-yaw) < 0.35);
}

static simd_float4x4 Suspension(HCarPhysics *physics, HCar *car, HarborInput input, int ticks) {
    for (int i = 0; i < ticks; i++) PhysicsStep(physics,car,nil,input);
    HCarRide *ride = [physics rideFor:car.identifier];
    HCheck(ride);
    for (int i = 0; i < 4; i++) HCheck(fabsf([ride wheel:i].columns[3].y-car.model.radius) < 0.01);
    return ride.body;
}

static void CheckSuspension(void) {
    HCarPhysics *physics = [HCarPhysics new];
    HCar *car = Car(@"sedan",0,0,0,0);
    simd_float4x4 launch = Suspension(physics,car,(HarborInput){.gas=1},40);
    HCheck(car.speed > 6 && launch.columns[2].y < -0.02);
    simd_float4x4 turn = Suspension(physics,car,(HarborInput){.move={1,0},.gas=1},24);
    HCheck(car.yaw > 0 && turn.columns[0].y > 0.003);
    simd_float4x4 brake = Suspension(physics,car,(HarborInput){.brake=1},24);
    HCheck(car.speed > 0 && brake.columns[2].y > 0.02);
    simd_float4x4 parked = Suspension(physics,car,(HarborInput){0},240);
    HCheck(car.speed == 0 && fabsf(parked.columns[2].y) < 0.004 && fabsf(parked.columns[0].y) < 0.004);
    simd_float4x4 reverse = Suspension(physics,car,(HarborInput){.brake=1},30);
    HCheck(car.speed < -2 && reverse.columns[2].y > 0.005);
}

static void SelectCars(HCarPhysics *physics, HPhysicsStreet *street, NSArray<HCar *> *cars, HCar *parked) {
    HCarObstacle fleet[cars.count];
    for (NSUInteger i=0;i<cars.count;i++) {
        HCar *car=cars[i];
        fleet[i]=(HCarObstacle){car.position,car.model.halfSize,car,NAN};
    }
    street.obstacles=fleet;
    [physics step:cars dt:dt driver:nil street:street gates:@[] controls:^BOOL(HCar *car,HCarControls *out) {
        *out=HControls(0,0,0);
        return car!=parked;
    }];
    street.obstacles=NULL;
}

static void CheckBodySelection(void) {
    HPhysicsStreet *street=[HPhysicsStreet new];
    street.city=HTestSurvey().city;
    street.playerPosition=(simd_float2){-120,62};
    street.maxChassis=12;
    NSMutableArray<HCar *> *cars=[NSMutableArray array];
    // Two equidistant cars compete for the last slot. The seat transition
    // must keep its slot even outside the ordinary activation range.
    for (int i=0;i<12;i++) {
        float x=i==11 ? -30.f : 3.f*i;
        [cars addObject:Car([NSString stringWithFormat:@"car-%d",i],
                            street.playerPosition+(simd_float2){x,0},0,0,0)];
    }
    HCar *seat=Car(@"seat",street.playerPosition+(simd_float2){110,0},0,0,0);
    [cars addObject:seat];
    street.suspensionVehicle=seat.identifier;
    HCarPhysics *physics=[HCarPhysics new];
    SelectCars(physics,street,cars,nil);
    for (int i=0;i<=10;i++) HCheck([physics rideFor:cars[i].identifier]);
    HCheck(![physics rideFor:cars[11].identifier] && [physics rideFor:seat.identifier]);

    // A parked car just beyond the bumper has no controller. It outranks
    // ordinary traffic even if the controlled car is closer to the player.
    HCar *driver=Car(@"driver",street.playerPosition,0,4,0);
    float gap=2*driver.model.halfSize.y+.1f;
    HCar *parked=Car(@"parked",driver.position+(simd_float2){0,-gap},0,0,0);
    HCar *passing=Car(@"passing",driver.position+(simd_float2){4,0},0,0,0);
    street.suspensionVehicle=nil;
    street.driving=driver.identifier;
    street.maxChassis=2;
    SelectCars(physics,street,@[passing,driver,parked],parked);
    HCheck([physics rideFor:driver.identifier] && [physics rideFor:parked.identifier]);
    HCheck(![physics rideFor:passing.identifier] && ![physics rideFor:seat.identifier]);
}

static NSData *DamageJSON(uint32_t damage) {
    return [NSJSONSerialization dataWithJSONObject:@(damage) options:NSJSONWritingFragmentsAllowed error:nil];
}

static void CheckDamage(void) {
    HCarModel *sedan = [HCarModel sedan];
    simd_float2 nose = {0,-2.4}, head = {0,1};
    uint32_t hood = HDamageStrike(0,(simd_float2){-0.8,-2.4},head,22,sedan);
    HCheck(HDamageAt(hood,HDamageLeftFront) == 7 && HDamageHood(hood) == 6);
    hood = HDamageStrike(hood,nose,head,22,sedan);
    HCheck(HDamageAt(hood,HDamageNose) == 6 && HDamageHood(hood) == 6);
    hood = HDamageStrike(hood,nose,head,5,sedan);
    HCheck(HDamageHood(hood) == 6);
    hood = HDamageStrike(hood,nose,head,12,sedan);
    HCheck(HDamageHood(hood) == 7);

    uint32_t damage = 0;
    const simd_float2 points[] = {{0,-2.4},{-0.8,-2.4},{0.8,-2.4},{0,2.4},{-0.8,2.4},{0.8,2.4},
                                  {-1,-0.4},{1,-0.4},{-1,0.6},{1,0.6}};
    const HDamageZone zones[] = {HDamageNose,HDamageLeftFront,HDamageRightFront,HDamageTail,HDamageLeftRear,
                                  HDamageRightRear,HDamageFrontLeftDoor,HDamageFrontRightDoor,HDamageRearLeftDoor,HDamageRearRightDoor};
    for (int i = 0; i < 10; i++) {
        simd_float2 normal = fabsf(points[i].y) > 2 ? head : (simd_float2){1,0};
        damage = HDamageStrike(damage,points[i],normal,4.5,sedan);
        HCheck(HDamageAt(damage,zones[i]) == 2 && zones[i] == i*3);
        for (int hit = 0; hit < 2; hit++) damage = HDamageStrike(damage,points[i],normal,13,sedan);
        HCheck(HDamageAt(damage,zones[i]) == 7);
    }
    HCheck(HDamageAt(damage,HDamageFrontLeftDoor) == 7 && HDamageHood(damage) == 7 && sizeof(damage) == 4);
    NSData *bytes = DamageJSON(damage);
    HCheck([[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] isEqualToString:@"1073741823"]);
    NSNumber *restored = [NSJSONSerialization JSONObjectWithData:bytes options:NSJSONReadingFragmentsAllowed error:nil];
    HCheck(restored.unsignedIntValue == damage && HDamageRoof(restored.unsignedIntValue) == 0);
    damage = HDamageStrikeRoof(damage,2);
    HCheck(damage == restored.unsignedIntValue);
    damage = HDamageStrikeRoof(damage,3);
    HCheck(HDamageRoof(damage) == 1 && HDamageAt(damage,HDamageRearRightDoor) == 7);
    for (int i = 0; i < 2; i++) damage = HDamageStrikeRoof(damage,10);
    HCheck(damage == UINT32_MAX);
    NSNumber *total = [NSJSONSerialization JSONObjectWithData:DamageJSON(damage) options:NSJSONReadingFragmentsAllowed error:nil];
    HCheck(total.unsignedIntValue == damage);
}

static void CheckImpacts(void) {
    CheckDamage();
    HWorld *world = HTestWorld();
    simd_float2 start = {-120,62};
    world.player.position = start;
    Steps(world,(HarborInput){0},1);
    world.npcs = @[];
    HCar *parked = Car(@"sedan",start,0,0,1);
    simd_float2 lane = HForward(parked.yaw);
    simd_float2 approach = start-lane*7;
    HCar *driver = Car(@"kuruma",approach,parked.yaw,0,0);
    world.cars = @[driver,parked];
    [world.player enter:HActivityDriving vehicle:driver.identifier at:approach];
    Steps(world,(HarborInput){.gas=1},72);
    HCheck(simd_dot(parked.position-start,lane) > 1 && driver.speed > 1 && parked.speed > 1);

    float span = 2*parked.model.halfSize.y;
    void (^drive)(float,simd_float2) = ^(float yaw, simd_float2 offset) {
        world.cars = @[Car(@"kuruma",start,yaw,14,0),Car(@"sedan",start+offset,0,0,1)];
        [world.player enter:HActivityDriving vehicle:@"kuruma" at:start];
    };
    drive(0,(simd_float2){0,-span-0.1});
    driver = world.cars[0];
    parked = world.cars[1];
    for (int i = 0; i < 4 && parked.speed <= 0; i++) Steps(world,(HarborInput){0},1);
    uint32_t front = driver.damage, rear = parked.damage;
    HCheck(HDamageAt(front,HDamageNose) >= 4 && HDamageAt(rear,HDamageTail) >= 4 && HDamageHood(rear) == 0);
    HCheck(driver.speed > 5 && parked.speed > driver.speed);
    HCheck(fabsf(1570*driver.speed+1450*parked.speed-1570*14) < 200);
    float lift = 0;
    for (int i = 0; i < 18; i++) {
        Steps(world,(HarborInput){0},1);
        HCarRide *ride = [world.physics rideFor:@"kuruma"];
        HCheck(ride);
        lift = fmaxf(lift,simd_mul(ride.body,(simd_float4){0,0,[HCarModel sedan].rearOffset,1}).y);
    }
    HCheck(lift > 0.025 && start.y-parked.position.y > 6.5);
    Steps(world,(HarborInput){0},150);
    HCheck(fabsf(driver.position.x-start.x) < 0.1 && driver.damage == front && parked.damage == rear);
    HCheck(parked.speed == 0 && ![world.physics rideFor:@"sedan"]);

    drive(0,(simd_float2){0,-span-0.02});
    world.cars[0].speed = 2;
    Steps(world,(HarborInput){0},8);
    HCheck(world.cars[0].damage == 0 && world.cars[1].damage == 0);
    HCheck(world.cars[0].speed > 0.3 && start.y-world.cars[1].position.y > span+0.06);
    drive(0,(simd_float2){0,-span-0.1});
    HCar *third = Car(@"third",start-(simd_float2){0,2*span+0.4},0,0,2);
    world.cars = [world.cars arrayByAddingObject:third];
    Steps(world,(HarborInput){0},6);
    HCheck(third.speed > 2 && start.y-third.position.y > 2*span+0.4);

    drive(0.06,(simd_float2){2.04,-1.8});
    Steps(world,(HarborInput){0},16);
    HCheck(world.cars[0].speed > 12 && start.y-world.cars[0].position.y > 3.2);
    HCheck(![world.cars[0] overlaps:world.cars[1] margin:0]);
    HCheck(world.cars[1].position.x > start.x+2.05);

    drive(M_PI_2,(simd_float2){span/2+parked.model.halfSize.x+0.1,0.4});
    world.cars[0].speed = 22;
    Steps(world,(HarborInput){0},4);
    HCheck(HDamageHood(world.cars[0].damage) == 6 && HDamageAt(world.cars[1].damage,HDamageFrontLeftDoor) == 7);
    HCheck(HDamageAt(world.cars[1].damage,HDamageFrontRightDoor) == 0);

    drive(0,(simd_float2){0,span+0.1});
    HPatrol *route = [HPatrol new];
    route.route = @[HBox(start+(simd_float2){0,20}),HBox(start-(simd_float2){0,40}),HBox(start+(simd_float2){40,0})];
    route.speed = 12;
    route.next = 1;
    world.cars[0].speed = 3;
    world.cars[1].speed = 12;
    world.cars[1].patrol = route;
    Steps(world,(HarborInput){0},4);
    HCheck(world.cars[0].speed > 6 && world.cars[1].speed > 5);

    simd_float2 crossing = start+(simd_float2){-0.65,-span-0.35};
    float heading = 0.4-M_PI;
    simd_float2 travel = HForward(heading);
    HPatrol *path = [HPatrol new];
    path.route = @[HBox(crossing-travel*10),HBox(crossing+travel*30),HBox(start+(simd_float2){20,0})];
    path.speed = 6;
    path.next = 1;
    HCar *oncoming = Car(@"crossing",crossing,heading,3,1);
    oncoming.patrol = path;
    driver = Car(@"kuruma",start,0,5,0);
    world.cars = @[driver,oncoming];
    [world.player enter:HActivityDriving vehicle:driver.identifier at:start];
    Steps(world,(HarborInput){0},90);
    HCheck(fabsf(driver.speed) < 0.35 && [driver overlaps:oncoming margin:0.15]);
    simd_float2 stopped = driver.position, forward = HForward(driver.yaw);
    Steps(world,(HarborInput){.brake=1},60);
    HCheck(simd_dot(stopped-driver.position,forward) > 1.5 && driver.speed < -2 && ![driver overlaps:oncoming margin:0]);
    puts("PASS: parked car push, suspension lift, chain impacts, sideswipes and reversing clear of traffic.");
}

static void EnterCar(HWorld *world) {
    Steps(world,(HarborInput){.interact=true},1);
    HCheck(world.carTransition && !world.occupiedCar);
    for (int i = 0; i < 420 && world.carTransition; i++) Steps(world,(HarborInput){0},1);
    HCheck(!world.carTransition && world.occupiedCar);
}

static void ExitCar(HWorld *world) {
    Steps(world,(HarborInput){.interact=true},1);
    HCheck(world.carTransition && world.carTransition.direction == HCarExit);
    for (int i = 0; i < 150 && world.carTransition; i++) Steps(world,(HarborInput){0},1);
    HCheck(!world.occupiedCar && !world.carTransition);
}

static void DriveTo(HWorld *world, simd_float2 goal) {
    for (int i = 0; i < 2400; i++) {
        HCar *car = world.currentCar;
        HCheck(car);
        simd_float2 v = goal-car.position;
        float distance = simd_length(v);
        if (distance < 0.95 && fabsf(car.speed) < 1) return;
        float error = HShortAngle(HBearing(v)-car.yaw);
        BOOL reverse = fabsf(error) > 1.65;
        float turn = reverse ? HShortAngle(error-M_PI) : error;
        float speed = fminf(reverse ? 7 : 11,fmaxf(0.65,distance*1.6))*fmaxf(0.44,1-fabsf(turn)*0.45);
        float steer = HClamp(turn*1.8,-1,1)*(reverse ? -1 : 1);
        HarborInput input = {.move={steer,0}};
        if (distance < 0.8) input.brake = car.speed > 1.05 ? 0.45 : 0;
        else if (reverse) input.brake = HClamp((speed+car.speed)*0.65,0,1);
        else {
            input.gas = HClamp((speed-car.speed)*0.72,0,1);
            input.brake = car.speed > speed+0.9 ? 0.28 : 0;
        }
        Steps(world,input,1);
    }
    NSCAssert(NO, @"Drive stalled near %g, %g",goal.x,goal.y);
}

static BOOL Arrival(HMissionLog *log, simd_float2 point, BOOL driving, float speed, BOOL rider, float time) {
    NSSet *actors = rider ? [NSSet setWithObject:@"rider"] : [NSSet set];
    return [log record:@"arrive" actor:nil position:point driving:driving speed:speed actors:actors time:time permitsZone:GroundContact];
}

static HWorld *FreeRoam(void) {
    HWorld *world = [[HWorld alloc] initWithDirectory:HTestMapDirectory() content:[@"[]" dataUsingEncoding:NSUTF8StringEncoding] error:nil];
    HCheck(world && !world.missions.mission);
    return world;
}

static void CheckTimedRoute(void) {
    HWorld *world = FreeRoam();
    NSString *route = @"[{\"id\":\"sprint\",\"title\":\"Sprint\",\"timeLimit\":0.05,\"steps\":["
        "{\"kind\":\"arrive\",\"objective\":\"Start\",\"zone\":[-120,62]},"
        "{\"kind\":\"arrive\",\"objective\":\"Finish\",\"zone\":[-120,45]}]}]";
    for (NSString *invalid in @[@"true", @"0", @"-1"]) {
        NSString *bad = [route stringByReplacingOccurrencesOfString:@"0.05" withString:invalid];
        HCheck(![world installQuestPack:[bad dataUsingEncoding:NSUTF8StringEncoding] error:nil]);
    }
    NSString *transfer = [route stringByReplacingOccurrencesOfString:@"\"zone\":[-120,62]"
        withString:@"\"zone\":[-120,62],\"boardOnComplete\":\"walker-125\""];
    HCheck(![world installQuestPack:[transfer dataUsingEncoding:NSUTF8StringEncoding] error:nil]);
    HCheck([world installQuestPack:[route dataUsingEncoding:NSUTF8StringEncoding] error:nil]);
    world.player.position = HVec(world.target);
    Steps(world,(HarborInput){0},1);
    HCheck(world.missions.stepIndex == 1);
    world.player.position = (simd_float2){-120,54};
    Steps(world,(HarborInput){0},5);
    HCheck(world.missions.stepIndex == 0 && [world.toast isEqual:@"harbor.notice.time_up"]);
    for (int i = 0; i < 2; i++) {
        world.player.position = HVec(world.target);
        Steps(world,(HarborInput){0},1);
    }
    HCheck(!world.missions.mission && !world.target);
}

static void TalkAt(HWorld *world, NSValue *target) {
    HCheck(target);
    [world.player enter:HActivityOnFoot vehicle:nil at:HVec(target)+(simd_float2){0,1.8f}];
    Steps(world,(HarborInput){.interact=true},1);
}

static void StopAt(HWorld *world, HCar *car, simd_float2 point) {
    car.position = point;
    car.speed = 0;
    [world.player enter:HActivityDriving vehicle:car.identifier at:point];
    Steps(world,(HarborInput){0},1);
}

static void CheckEdition(HWorld *world, HCar *car, BOOL anonymous) {
    HCheck([world.missions.mission[@"id"] isEqual:@"in-print"]);
    car.position = (simd_float2){77,-5};
    TalkAt(world,world.target);
    HCheck([world.missions.step[@"kind"] isEqual:@"board"]);
    StopAt(world,car,car.position);
    HCheck(world.currentCar == car);
    HCheck([world.ridersInCurrentCar containsObject:@"walker-125"]);
    HCheck(world.targets.count == 2);
    simd_float2 press = anonymous ? (simd_float2){-413,207} : (simd_float2){-59,-117};
    StopAt(world,car,press);
    HCheck(!world.ridersInCurrentCar.count && [world.missions.step[@"kind"] isEqual:@"load"]);
    HCheck([world.missionPrompt containsString:anonymous ? @"UNION" : @"I KEPT"] && world.targets.count == 3);
    Steps(world,(HarborInput){.shutter=true},1);
    HCheck([world.missions.loadedCar isEqual:car.identifier]);
    simd_float2 stops[] = {{-340,4},{78,-117},{180,304}};
    float expiry = world.elapsed + [world.missions.mission[@"timeLimit"] floatValue];
    // Each permutation uses the same three stops and the same clock.
    for (int first = 0; first < 3; first++) for (int second = 0; second < 3; second++) {
        if (first == second) continue;
        HMissionLog *log = [world.missions copy];
        HCheck(!Arrival(log,stops[first],YES,0,NO,world.elapsed));
        for (int i = 0; i < 3; i++) {
            int index = i == 0 ? first : i == 1 ? second : 3-first-second;
            HCheck([log record:@"arrive" actor:car.identifier position:stops[index] driving:YES speed:0 actors:nil time:world.elapsed+i permitsZone:GroundContact]);
            HMissionLog *timeout = [log copy];
            if (i < 2) HCheck([timeout retryIfExpiredAt:expiry]);
            if (i == 0) HCheck(!timeout.loadedCar && !timeout.stepIndex && timeout.press == log.press);
            if (i == 1) HCheck(log.canFinish && !timeout.mission && [timeout promptAt:expiry]);
        }
        HCheck(!log.mission && [[log promptAt:world.elapsed+3] containsString:@"empty yard"]);
    }
    StopAt(world,car,stops[0]);
    Steps(world,(HarborInput){0},2);
    HCheck(world.targets.count == 2 && !world.missions.canFinish);
    StopAt(world,car,stops[1]);
    HCheck(world.missions.canFinish && world.targets.count == 1);
    if (anonymous) StopAt(world,car,stops[2]);
    else Steps(world,(HarborInput){.shutter=true},1);
    HCheck(!world.missions.mission && !world.target && [world.toast isEqual:@"harbor.notice.mission_passed_free_roam"]);
    HCheck(world.missions.fullDelivery == anonymous && [world.missionPrompt containsString:@"empty yard"] == anonymous);
}

static void CheckSecondEdition(HWorld *world, HCar *car, HCar *cayo) {
    HCheck([world.missions.mission[@"id"] isEqual:@"street-price"]);
    TalkAt(world,world.target);
    HCheck(world.targets.count == 2);
    TalkAt(world,world.targets.lastObject);
    HCheck(world.targets.count == 1);
    Steps(world,(HarborInput){.interact=true},1);
    HCheck(world.targets.count == 1);
    TalkAt(world,world.target);
    HCheck(world.carClue && !world.target);
    simd_float2 home = cayo.position;
    cayo.position = home + (simd_float2){12,0};
    HCheck(world.target && [world.missionPrompt containsString:@"moved"]);
    cayo.position = home;
    world.cars = @[car,cayo];
    car.position = (simd_float2){-79,-117};
    for (int i = 0; i < 2; i++) {
        [world.player enter:HActivityOnFoot vehicle:nil at:car.position+(simd_float2){-2,0}];
        EnterCar(world);
        HCheck(world.carClue && (world.target != nil) == (i == 1));
    }
    [world.player enter:HActivityOnFoot vehicle:nil at:world.player.position];
    world.player.position = cayo.position+(simd_float2){0,-2};
    EnterCar(world);
    HCheck([world.occupiedCar isEqual:cayo.identifier] && [world.missions.mission[@"id"] isEqual:@"wrong-door"]);
    StopAt(world,car,(simd_float2){-309,3});
    HCheck(!world.missions.stepIndex && simd_equal(HVec(world.target),cayo.position));
    StopAt(world,cayo,(simd_float2){-309,3});
    StopAt(world,cayo,(simd_float2){-303,9});
    HCheck([world.toast isEqual:@"harbor.notice.wrong_bay"] && !world.target);
    Steps(world,(HarborInput){.togglePhoto=true},1);
    HCheck(world.missions.stepIndex == 0 && simd_distance(cayo.position,home) < 41);
    StopAt(world,cayo,(simd_float2){-309,3});
    StopAt(world,cayo,(simd_float2){-314,9});
    HCheck(world.missions.stepIndex == 2);
    [world.player enter:HActivityOnFoot vehicle:nil at:HVec(world.target)];
    Steps(world,(HarborInput){0},1);
    HCheck([world.missions.step[@"kind"] isEqual:@"exchange"]);
    world.player.position = (simd_float2){-303,4};
    world.cameraYaw = M_PI;
    Steps(world,(HarborInput){.togglePhoto=true},1);
    Steps(world,(HarborInput){.shutter=true},1);
    HCheck(![world shotReady:16.f/9] && [world.toast isEqual:@"harbor.notice.wait_for_exchange"]);
    Steps(world,(HarborInput){0},125);
    world.cameraYaw = 0;
    Steps(world,(HarborInput){.shutter=true},1);
    HCheck(![world shotReady:16.f/9]);
    world.cameraYaw = HBearing((simd_float2){-.7f,7});
    HCheck(![world shotReady:.4f]);
    world.player.position = (simd_float2){-322,10};
    world.cameraYaw = M_PI_2;
    HCheck(![world shotReady:16.f/9]);
    world.player.position = (simd_float2){-303,4};
    world.cameraYaw = M_PI;
    HCheck([world shotReady:16.f/9]);
    Steps(world,(HarborInput){.shutter=true},1);
    Steps(world,(HarborInput){.togglePhoto=true},1);
    Steps(world,(HarborInput){0},16);
    HCheck(world.exchangePhase < 0 && ![[world.npcs valueForKey:@"identifier"] containsObject:@"ward"]);
    CheckEdition(world,cayo,NO);

    NSArray *rows = [world.missions.definitions subarrayWithRange:NSMakeRange(6,2)];
    NSData *missingChoice = [NSJSONSerialization dataWithJSONObject:@[rows.lastObject] options:0 error:nil];
    HCheck(!HDecodeMissions(missingChoice,[NSSet set],[NSSet set],NO,nil));
    NSData *data = [NSJSONSerialization dataWithJSONObject:rows options:0 error:nil];
    HWorld *unionRun = [[HWorld alloc] initWithDirectory:HTestMapDirectory() content:data error:nil];
    unionRun.cars = @[car];
    CheckEdition(unionRun,car,YES);
    puts("PASS: interviews, returns car, handoff photo, both presses and all delivery orders.");
}

static void CheckCampaign(void) {
    HWorld *world = HTestWorld();
    HCheck([world.missions.mission[@"id"] isEqual:@"market-tip"] && world.target);
    HCheck([world.missions promptAt:0] && ![world.missions promptAt:5]);
    world.player.position = HVec(world.target) + (simd_float2){0,-2};
    Steps(world,(HarborInput){.interact=true},1);
    HCheck([world.missions.step[@"kind"] isEqual:@"photo"] && [world.missions promptAt:10]);
    world.player.position = HVec(world.target) + (simd_float2){0,8};
    world.cameraYaw = HBearing(HVec(world.target)-world.player.position);
    Steps(world,(HarborInput){.togglePhoto=true},1);
    Steps(world,(HarborInput){.shutter=true},1);
    HCheck(world.missions.stepIndex == 2);
    Steps(world,(HarborInput){.togglePhoto=true},1);
    world.player.position = HVec(world.target) + (simd_float2){0,-2};
    Steps(world,(HarborInput){.interact=true},1);
    HCheck([world.missions.mission[@"id"] isEqual:@"union-express"]);

    // Sample the route at its checkpoints. DriveTo below exercises continuous driving.
    HCar *car = Car(@"parked-0",HVec(world.target)+(simd_float2){0,6},0,0,1);
    HCar *cayo = world.cars[[[world.cars valueForKey:@"identifier"] indexOfObject:@"parked-192"]];
    world.cars = @[car,cayo];
    [world.player enter:HActivityDriving vehicle:car.identifier at:car.position];
    Steps(world,(HarborInput){0},1);
    HCheck([world.ridersInCurrentCar containsObject:@"walker-125"]);
    [world.player enter:HActivityOnFoot vehicle:nil at:car.position+(simd_float2){2,0}];
    HCheck(simd_equal(HVec(world.target),car.position));
    [world.player enter:HActivityDriving vehicle:car.identifier at:car.position];
    for (int i = 1; i <= 2; i++) {
        HCheck(world.missions.stepIndex == i && world.targetZone);
        car.position = HVec(world.targetZone);
        Steps(world,(HarborInput){0},1);
    }
    HCheck(!world.ridersInCurrentCar.count && [world.missions.mission[@"id"] isEqual:@"press-run"]);
    HCheck([world.toast isEqual:@"harbor.notice.mission_passed"]);
    HMissionLog *run = [world.missions copy];
    simd_float2 start = HVec(world.targetZone), turn = {-117,-3}, market = {-117,-117}, finish = {-59,-117};
    HCheck(![run retryIfExpiredAt:500] && !Arrival(run,start,YES,12,NO,500));
    HCheck(Arrival(run,start,YES,0,NO,501) && [[run promptAt:501] containsString:@"01:00"]);
    HCheck(!Arrival(run,finish,YES,0,NO,502) && Arrival(run,turn,YES,12,NO,520));
    HCheck([[run promptAt:530] containsString:@"00:31"] && ![run retryIfExpiredAt:560.9]);
    HCheck(!Arrival(run,market,YES,0,NO,561) && [run retryIfExpiredAt:561]);
    HCheck(run.stepIndex == 0 && run.missionIndex == 2 && ![run retryIfExpiredAt:600]);
    HCheck(Arrival(run,start,YES,0,NO,605) && Arrival(run,turn,YES,10,NO,620));
    HCheck(Arrival(run,market,YES,8,NO,640) && !Arrival(run,finish,YES,5,NO,650));
    HCheck(Arrival(run,finish,YES,0,NO,660) && [run.mission[@"id"] isEqual:@"street-price"] && ![run retryIfExpiredAt:670]);
    for (int i = 0; i < 4; i++) {
        HCheck(world.missions.stepIndex == i && world.targetZone);
        car.position = HVec(world.targetZone);
        Steps(world,(HarborInput){0},1);
    }
    CheckSecondEdition(world,car,cayo);
    puts("PASS: Market witness, passenger transfer, timed checkpoints, retry and free roam.");
}

void HCheckPlaythrough(void) {
    CheckCorner();
    CheckSuspension();
    CheckBodySelection();
    CheckImpacts();
    CheckTimedRoute();
    CheckCampaign();
    HWorld *world = FreeRoam();
    simd_float2 start = {-120,62}, stop = {-120,52}, drop = {-120,45};
    world.cars = @[Car(@"parked-0",start,0,0,1)];
    world.player.position = start+(simd_float2){-2,0};
    HPerson *rider = [[HPerson alloc] initWithID:@"rider" position:start+(simd_float2){-3,0} yaw:0 appearance:@"local"];
    world.npcs = @[rider];
    NSData *trip = [@"[{\"id\":\"trip\",\"title\":\"Trip\",\"steps\":["
        "{\"kind\":\"drive\",\"target\":\"parked-0\",\"objective\":\"Get in\",\"boardOnComplete\":\"rider\"},"
        "{\"kind\":\"arrive\",\"objective\":\"Stop\",\"zone\":[-120.0,52],\"radius\":2,\"requireVehicle\":true,\"requirePassenger\":\"rider\",\"stop\":true},"
        "{\"kind\":\"arrive\",\"objective\":\"Drop off\",\"showPrompt\":true,\"zone\":[-120.0,45],\"radius\":2,\"requireVehicle\":true,\"requirePassenger\":\"rider\",\"dropOnComplete\":\"rider\",\"stop\":true}]}]"
        dataUsingEncoding:NSUTF8StringEncoding];
    HCheck([world installQuestPack:trip error:nil]);
    EnterCar(world);
    HCheck([world.occupiedCar isEqual:@"parked-0"] && [world.ridersInCurrentCar isEqualToSet:[NSSet setWithObject:@"rider"]]);
    HCheck(world.player.gait == HGaitIdle);
    DriveTo(world,stop);
    HCheck(simd_equal(rider.position,world.player.position) && rider.gait == HGaitIdle);
    HCheck(world.missions.stepIndex == 2);
    DriveTo(world,drop);
    HCheck(!world.missions.mission && rider.activity == HActivityOnFoot);
    ExitCar(world);
    HCheck(![world.physics rideFor:@"parked-0"]);
    Steps(world,(HarborInput){.togglePhoto=true},1);
    HCheck(world.photoMode);
    HCheck([world tick:(HarborInput){.shutter=true} dt:dt aspect:16.f/9].photoTaken);
    Steps(world,(HarborInput){.togglePhoto=true},1);
    EnterCar(world);
    HCheck([world.occupiedCar isEqual:@"parked-0"]);
    ExitCar(world);

    NSArray *definitions = HDecodeMissions(trip,[NSSet setWithObject:@"rider"],[NSSet setWithObject:@"parked-0"],NO,nil);
    HCheck(definitions);
    HMissionLog *log = [[HMissionLog alloc] initWithDefinitions:definitions];
    HCheck(![log promptAt:0]);
    HCheck(![log record:@"drive" actor:@"sedan" position:0 driving:YES speed:0 actors:nil time:1 permitsZone:GroundContact]);
    HCheck([log record:@"drive" actor:@"parked-0" position:0 driving:YES speed:0 actors:nil time:2 permitsZone:GroundContact]);
    HCheck(!Arrival(log,stop,YES,14,YES,3));
    HCheck(!Arrival(log,stop,YES,0,NO,4));
    HCheck(!Arrival(log,stop,NO,0,YES,5));
    HCheck(![log promptAt:5]);
    HCheck(Arrival(log,stop,YES,0,YES,6));
    HCheck([[log promptAt:6] isEqual:log.step[@"objective"]] && [log promptAt:9.9]);
    HCheck(![log promptAt:10] && log.stepIndex == 2);
    HCheck(Arrival(log,drop,YES,0,YES,9));
    HCheck(![log promptAt:9]);

    HWorld *photoWorld = FreeRoam();
    simd_float2 target = {-120,55};
    HPerson *misty = [[HPerson alloc] initWithID:@"misty" position:target yaw:0 appearance:@"woman"];
    photoWorld.npcs = @[misty];
    NSData *photo = [@"[{\"id\":\"photo\",\"title\":\"Photo\",\"steps\":[{\"kind\":\"photo\",\"target\":\"misty\",\"objective\":\"Frame Misty\"}]}]" dataUsingEncoding:NSUTF8StringEncoding];
    HCheck([photoWorld installQuestPack:photo error:nil]);
    HCheck(![photoWorld installQuestPack:photo error:nil]);
    HCheck([photoWorld.missions.mission[@"id"] isEqual:@"photo"]);
    photoWorld.player.position = 0;
    Steps(photoWorld,(HarborInput){0},1);
    HCheck(photoWorld.target && simd_equal(HVec(photoWorld.target),target));
    photoWorld.player.position = start;
    photoWorld.photoMode = YES;
    photoWorld.cameraYaw = HBearing(misty.position-photoWorld.player.position);
    HCheck([[photoWorld photoTargets:16.f/9] containsObject:@"misty"]);
    photoWorld.cameraYaw += M_PI;
    HCheck(![[photoWorld photoTargets:16.f/9] containsObject:@"misty"]);
    Steps(photoWorld,(HarborInput){.shutter=true},1);
    HCheck(photoWorld.missions.mission);
    photoWorld.cameraYaw -= M_PI;
    Steps(photoWorld,(HarborInput){.shutter=true},1);
    HCheck(!photoWorld.missions.mission);
    puts("PASS: free roam, passenger stops, re-entry and photo quest.");
}
