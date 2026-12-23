#import "Checks.h"

static const float dt = 1.f/60;

@interface HCheckCrossing : NSObject <HSignal>
@property(nonatomic) LCSignalCycle cycle;
@end
@implementation HCheckCrossing
- (BOOL)allowsWalkingAt:(float)time { return LCSignalAspectAt(self.cycle,-1,time) == LCSignalWalk; }
@end

static HPerson *Person(NSString *name, simd_float2 point, float yaw, NSString *appearance) {
    return [[HPerson alloc] initWithID:name position:point yaw:yaw appearance:appearance];
}

static HCar *Car(NSString *name, simd_float2 point, float yaw, int style) {
    return [[HCar alloc] initWithID:name position:point yaw:yaw style:style model:[HCarModel sedan]];
}

static HPatrol *Patrol(NSArray<NSValue *> *route, float speed, int next) {
    HPatrol *path = [HPatrol new];
    path.route = route;
    path.speed = speed;
    path.next = next;
    return path;
}

static HEffects Tick(HWorld *world, HarborInput input) {
    return [world tick:input dt:dt aspect:16.f/9];
}

static void CheckSignals(void) {
    LCSignalCycle clock = {2,0,10};
    HCheck(isnan(LCSignalLimit(clock,0,20,12,5,0)));
    HCheck(LCSignalAspectAt(clock,0,16) == LCSignalAmber);
    HCheck(isfinite(LCSignalLimit(clock,0,20,12,5,17)));
    HCheck(isnan(LCSignalLimit(clock,0,20,19,5,17)));
    HCheck(LCSignalLimit(clock,0,20,19.8,0,20) == 0);
    HCheck(isnan(LCSignalLimit(clock,0,20,21,3,20)));
    HCheck(LCSignalAspectAt(clock,1,20) == LCSignalRed);
    HCheck(LCSignalAspectAt(clock,1,22) == LCSignalGreen);
    float period = LCSignalPeriod(clock);
    HCheck(LCSignalAspectAt(clock,0,period) == LCSignalGreen);
    HPerson *person = Person(@"crossing",0,0,@"local");
    HPatrol *path = Patrol(@[HBox(0),HBox((simd_float2){0,-3}),HBox((simd_float2){0,-6}),HBox((simd_float2){0,-3})],1.5,1);
    HCheckCrossing *crossing = [HCheckCrossing new];
    crossing.cycle = clock;
    path.crossing = crossing;
    path.waiting = YES;
    [person startPatrol:path];
    [person followObjective:0.1 time:25];
    HCheck(simd_equal(person.position,(simd_float2){0}) && person.speed == 0);
    // The last permitted entry must clear even after the walk light goes out.
    for (int i = 0; i < 55; i++) [person followObjective:0.1 time:50.9+i*0.1];
    HCheck(person.position.y < -5.6 && person.speed == 0);
    HCheck(LCSignalAspectAt(clock,0,56) == LCSignalRed && LCSignalAspectAt(clock,-1,56) == LCSignalRed);
    simd_float2 curb = person.position;
    [person followObjective:0.1 time:period+1];
    HCheck(simd_equal(person.position,curb));
    [person followObjective:0.1 time:period+45];
    HCheck(person.position.y > curb.y);
}

static void CheckThroughTraffic(void) {
    HPatrol *path = Patrol(@[HBox((simd_float2){-10,0}),HBox(0),HBox((simd_float2){10,0})],8,1);
    path.flow = @0;
    HCheck(simd_equal([path lookAheadFrom:(simd_float2){9,0} metres:4],(simd_float2){10,0}) && path.lastLeg);
    path.next = 1;
    HCar *car = Car(@"a",(simd_float2){-8,0},M_PI_2,0);
    car.patrol = path;
    HCar *other = Car(@"b",(simd_float2){0,-6},M_PI,1);
    other.patrol = Patrol(@[HBox((simd_float2){0,-10}),HBox(0),HBox((simd_float2){0,10})],8,1);
    other.patrol.flow = @1;
    NSDictionary *limits = [HCar approachLimits:@[car,other] signals:@{}];
    HCheck(limits[@"a"] && !limits[@"b"]);
    HCheck([limits isEqualToDictionary:[HCar approachLimits:@[other,car] signals:@{}]]);
    other.speed = 6;
    simd_float2 away = {50,50}, walker = {0,-2};
    HTrafficSnapshot traffic = {.walkers=&walker, .walkerCount=1};
    HCarControls controls = [other trafficControls:dt player:away traffic:traffic approach:nil];
    HCheck(controls.brake > 0 && isfinite(controls.clearance));
    HCarObstacle cars[] = {{other.position,other.model.halfSize,other}, {{0,-1},car.model.halfSize,car}};
    traffic = (HTrafficSnapshot){.cars=cars, .carCount=2};
    controls = [other trafficControls:dt player:away traffic:traffic approach:nil];
    HCheck(controls.brake > 0 && isfinite(controls.clearance));
    traffic.driver = car;
    controls = [other trafficControls:dt player:away traffic:traffic approach:nil];
    HCheck(controls.brake > 0 && isinf(controls.clearance));
    cars[1].position = away;
    controls = [other trafficControls:dt player:away traffic:traffic approach:nil];
    HCheck(controls.brake == 0 && isinf(controls.clearance));
}

static void CheckVisibility(void) {
    HPerson *walker = Person(@"walker",(simd_float2){4,7},0,@"local");
    float (^unexpected)(void) = ^float { HCheck(NO); return 0; };
    float (^height)(void) = ^float { return 2; };
    simd_float3 point;
    HCheck(![walker visibleFrom:(simd_float3){4,2,71} height:unexpected position:&point]);
    HCheck(![walker visibleFrom:(simd_float3){4,66,7} height:height position:&point]);
    HCheck([walker visibleFrom:(simd_float3){4,2,70} height:height position:&point] && simd_equal(point,(simd_float3){4,2,7}));
    [walker enter:HActivityRiding vehicle:@"parked-0" at:0];
    HCheck(![walker visibleFrom:0 height:unexpected position:&point]);
}

static void CheckTurns(void) {
    HPerson *walker = Person(@"walker",0,0,@"local");
    [walker startPatrol:Patrol(@[HBox((simd_float2){0,-1}),HBox((simd_float2){3,-1}),
                                HBox((simd_float2){3,2}),HBox((simd_float2){0,2})],1.5,0)];
    for (int i = 0; i < 80; i++) {
        float yaw = walker.yaw;
        simd_float2 position = walker.position;
        [walker followObjective:dt time:0];
        HCheck(fabsf(HShortAngle(walker.yaw-yaw)) <= 5.01*dt);
        HCheck(fabsf(simd_dot(walker.position-position,HForward(walker.yaw))-walker.speed*dt) < 0.0001);
    }
    HCheck(walker.position.x > 0.8 && fabsf(walker.yaw-(float)M_PI_2) < 0.1);
    HPerson *contact = Person(@"contact",0,3,@"local");
    HPerson *player = Person(@"player",HForward(-1.5)*2,0,@"player");
    [contact react:HReactionTalking];
    HCheck(contact.yaw == 3);
    for (int i = 0; i < 120; i++) {
        float before = contact.yaw;
        [contact update:dt near:player time:0];
        float turn = HShortAngle(contact.yaw-before);
        HCheck(fabsf(turn) <= 5.01*dt && simd_equal(contact.position,(simd_float2){0}));
        if (i == 0) HCheck(turn > 0);
        if (i == 40) HCheck(fabsf(contact.yaw+1.5f) < 0.001);
    }
    HCheck(contact.reaction == HReactionNone && fabsf(contact.yaw-3) < 0.001);
}

static void CheckCarCamera(HCarTracks *tracks) {
    HarborFollowCamera camera = HarborFollowCameraMake();
    float yaw = 0;
    simd_float3 forward = {1,0,0};
    simd_float3 start = {tracks.stance.x,0,tracks.stance.y};
    HarborCameraFrame walking = HarborFollowCameraFrame(camera,start,forward,0);
    for (NSUInteger i = 0; i < 2*tracks.frameCount; i++) {
        HCarSample sample = [tracks frame:i < tracks.frameCount ? i : 2*tracks.frameCount-1-i];
        simd_float3 player = {sample.offset.x,i*0.01,sample.offset.y};
        float previous = yaw;
        if (i < tracks.frameCount) HarborFollowCameraEnter(&camera,player,0,i >= 21,&yaw,true,M_PI_2,1.f/15);
        else HarborFollowCameraFollowCar(&camera,0);
        HarborCameraFrame frame = HarborFollowCameraFrame(camera,player,forward,0);
        float pullback = (-frame.boom.x-5.2)/3.5;
        HCheck(yaw >= previous && fabsf(yaw-pullback*(float)M_PI_2) < 0.0001);
        if (i < 21) {
            HCheck(simd_equal(frame.focus,walking.focus) && simd_equal(frame.boom,walking.boom) && yaw == 0);
        } else if (i < 27) {
            HCheck(yaw > previous && frame.boom.x < walking.boom.x);
        } else {
            simd_float3 eye = frame.focus+frame.boom;
            HCheck(frame.focus.x == 0 && frame.focus.z == 0 && eye.x < -8.6 && fabsf(eye.y-4.7f) < 0.0001);
        }
    }
    HarborFollowCameraWalk(&camera,0.5);
    walking = HarborFollowCameraFrame(camera,0,forward,0);
    HCheck(walking.boom.x == -5.2f && fabsf(yaw-(float)M_PI_2) < 0.0001);
}

static void CheckApproach(NSArray<HCarTracks *> *tracks) {
    simd_float2 stance = tracks[HCarSideLeft].stance, right = tracks[HCarSideRight].stance;
    HCar *car = Car(@"sedan",(simd_float2){17,-24},1.9,1);
    simd_float2 start = [car worldPoint:(simd_float2){2,0}], door = [car worldPoint:stance];
    HCarClear clear = ^BOOL(simd_float2 point) { return YES; };
    NSArray *route = [car approachFrom:start to:stance clear:clear];
    HCheck(route.count == 3 && simd_equal(HVec(route.lastObject),door));
    NSArray *alternate = [car approachFrom:start to:stance clear:^BOOL(simd_float2 point) {
        return simd_distance(point,HVec(route[0])) > 0.6;
    }];
    HCheck(alternate && simd_equal(HVec(alternate.lastObject),door) && !simd_equal(HVec(alternate.firstObject),HVec(route.firstObject)));
    HCheck(![car approachFrom:start to:stance clear:^BOOL(simd_float2 point) { return simd_distance(point,door)>0.2; }]);
    HCheck([[car approachFrom:door to:stance clear:clear] isEqualToArray:@[HBox(door)]]);
    simd_float2 rightDoor = [car worldPoint:right];
    HCheck([[car approachFrom:start to:right clear:clear] isEqualToArray:@[HBox(rightDoor)]]);
    NSArray *around = [car approachFrom:door to:right clear:clear];
    HCheck(around.count == 3 && simd_equal(HVec(around.lastObject),rightDoor));
}

static void CheckJump(NSArray<HCarTracks *> *tracks) {
    HWorld *world = HTestWorld();
    simd_float2 start = {-120,58};
    world.player.position = start;
    Tick(world,(HarborInput){0});
    world.cameraYaw = 0;
    HCar *car = Car(@"parked-0",(simd_float2){-120,64},0,1);
    HCar *other = Car(@"other",(simd_float2){-120,76},0,2);
    world.cars = @[car,other];
    HarborInput space = {.shutter=true,.jump=true};
    HarborInput tap = HarborConsumeInput(&space);
    HCheck(!HarborConsumeInput(&space).jump && !space.shutter);
    HCheck(!Tick(world,tap).photoTaken && world.player.jumpElapsed && [world.player jumpHeight] == 0);
    for (int i = 1; i < 25; i++) Tick(world,(HarborInput){0});
    HCheck(simd_equal(world.player.position,start) && fabsf([world.player jumpHeight]-0.4f) < 0.001);
    Tick(world,tap);
    HCheck(world.player.jumpElapsed.floatValue > 0.4);
    for (int i = 0; i < 33; i++) Tick(world,(HarborInput){0});
    HCheck(!world.player.jumpElapsed && world.player.gait == HGaitIdle);

    HarborInput run = {.move={0,1},.jump=true};
    for (int i = 0; i < 30; i++) Tick(world,HarborConsumeInput(&run));
    HCheck([world.player jumpHeight] > 0 && simd_distance(start,world.player.position) > 3);
    Tick(world,(HarborInput){.interact=true,.togglePhoto=true});
    HCheck(!world.occupiedCar && !world.photoMode);
    for (int i = 0; i < 30; i++) Tick(world,run);
    HCheck(!world.player.jumpElapsed && simd_distance(world.player.position,car.position) >= 1.6);
    Tick(world,(HarborInput){.togglePhoto=true});
    HCheck(Tick(world,tap).photoTaken && !world.player.jumpElapsed);
    Tick(world,(HarborInput){.togglePhoto=true});

    HCarTracks *leftTrack = [tracks[HCarSideLeft] fittedTo:car.model];
    HCarTracks *rightTrack = [tracks[HCarSideRight] fittedTo:car.model];
    simd_float2 stance = [car worldPoint:leftTrack.stance], rightStance = [car worldPoint:rightTrack.stance];
    simd_float2 parkedPosition = car.position;
    world.player.position = stance;
    Tick(world,(HarborInput){.interact=true});
    HCheck([world.carTransition.identifier isEqual:car.identifier] && !world.occupiedCar);
    world.cars = @[other,car];
    BOOL opened = NO, closed = NO;
    float deepest = 0;
    HarborInput disruptive = {.move={1,1},.gas=1,.interact=true,.togglePhoto=true,.shutter=true,.jump=true};
    for (int i = 0; i < 420 && world.carTransition; i++) {
        HCarTransition *entry = world.carTransition;
        HCheck(!world.player.jumpElapsed && !world.photoMode && !world.occupiedCar);
        HCheck(world.missions.stepIndex == 0 && world.ridersInCurrentCar.count == 0);
        HCarRide *ride = [world.physics rideFor:car.identifier];
        if (ride) {
            HCheck(entry.progress.floatValue >= 0.6);
            float left = simd_mul(ride.body,(simd_float4){-0.8,0,0,1}).y;
            float right = simd_mul(ride.body,(simd_float4){0.8,0,0,1}).y;
            if (left < deepest) {
                deepest = left;
                HCheck(left < right);
            }
            for (int j = 0; j < 4; j++) {
                simd_float3 center = [car.model center:j];
                HCheck(simd_distance([ride wheel:j].columns[3],(simd_float4){center.x,center.y,center.z,1}) < 0.01);
            }
        } else {
            HCheck(entry.progress.floatValue < 0.6);
        }
        if (entry.progress) {
            HCarSample sample = entry.sample;
            HCheck(simd_distance(world.player.position,[car worldPoint:sample.offset]) < 0.001);
            HCheck(fabsf(HShortAngle(world.player.yaw-car.yaw-M_PI_2)) < 0.001);
            opened |= sample.opening == 1;
            closed |= opened && sample.opening == 0;
        }
        Tick(world,disruptive);
    }
    HCheck(opened && closed && world.currentCar && simd_equal(world.currentCar.position,parkedPosition));
    HCheck(world.driverPose.progress == 1 && world.driverPose.sample.opening == 0);
    Tick(world,tap);
    HCarRide *ride = [world.physics rideFor:car.identifier];
    HCheck(ride);
    simd_float4x4 settled = ride.body;
    float left = simd_mul(settled,(simd_float4){-0.8,0,0,1}).y;
    float right = simd_mul(settled,(simd_float4){0.8,0,0,1}).y;
    HCheck(deepest < left-0.005 && left < right-0.003 && right < 0);
    // 120 kg on four 46.4 kN/m springs gives 6.34 mm mean compression.
    HCheck(fabsf(settled.columns[3].y+0.00634f) < 0.002);
    HCheck([world.occupiedCar isEqual:car.identifier] && !world.player.jumpElapsed);

    HCar *leftBlocker = Car(@"left-blocker",stance,0,1);
    HCar *rightBlocker = Car(@"right-blocker",rightStance,0,1);
    world.cars = @[other,car,leftBlocker,rightBlocker];
    Tick(world,(HarborInput){.interact=true});
    HCheck(!world.carTransition && [world.occupiedCar isEqual:car.identifier]);
    HCheck([world.toast isEqual:@"harbor.notice.no_room_to_exit"]);
    world.cars = @[other,car];

    float elapsed = 0, highest = -INFINITY;
    opened = closed = NO;
    disruptive.shutter = false;
    for (int i = 0; i < 150; i++) {
        Tick(world,disruptive);
        HCarTransition *move = world.carTransition;
        if (!move) break;
        HCarPose *pose = world.driverPose;
        HCheck(pose && pose.direction == HCarExit && pose.progress > elapsed);
        elapsed = pose.progress;
        HCheck(world.currentCar && simd_equal(world.currentCar.position,parkedPosition) && world.currentCar.speed == 0);
        HCheck(!world.photoMode && !world.player.jumpElapsed);
        HCheck(simd_distance(world.player.position,[car worldPoint:pose.sample.offset]) < 0.001);
        HCarRide *unloading = [world.physics rideFor:car.identifier];
        HCheck(unloading);
        float y = unloading.body.columns[3].y;
        if (move.onSeat) {
            HCheck(fabsf(y-settled.columns[3].y) < 0.002);
        } else {
            if (highest == -INFINITY) HCheck(y < -0.003);
            highest = fmaxf(highest,y);
            if (elapsed > 0.95) HCheck(fabsf(y) < 0.001);
        }
        opened |= pose.sample.opening == 1;
        closed |= opened && pose.sample.opening == 0;
    }
    HCheck(elapsed > 0.98 && opened && closed && highest > 0);
    HCheck(world.player.activity == HActivityOnFoot && !world.driverPose);
    HCheck(simd_distance(world.player.position,stance) < 0.001 && ![world.physics rideFor:car.identifier]);
    world.player.position = rightStance;
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && world.carTransition.side == HCarSideRight && !world.occupiedCar);
    BOOL passengerOpened = NO;
    for (int i = 0; i < 240 && world.carTransition; i++) {
        HCarPose *pose = world.driverPose;
        if (pose) {
            HCheck(pose.side == HCarSideRight && pose.direction == HCarEntry);
            HCheck(fabsf(HShortAngle(world.player.yaw-car.yaw+M_PI_2)) < 0.001);
            passengerOpened |= pose.sample.opening == 1;
        }
        Tick(world,(HarborInput){0});
    }
    HCheck(passengerOpened && [world.occupiedCar isEqual:car.identifier]);
    HCheck(world.driverPose);
    HCarSample seat = world.driverPose.sample, expected = leftTrack.seat;
    HCheck(simd_equal(seat.offset,expected.offset) && seat.opening == expected.opening && seat.lift == expected.lift);
    world.cars = @[other,car,leftBlocker];
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && world.carTransition.side == HCarSideRight && world.carTransition.direction == HCarExit);
    for (int i = 0; i < 210 && world.carTransition; i++) Tick(world,(HarborInput){0});
    HCheck(world.player.activity == HActivityOnFoot && !world.driverPose);
    HCheck(simd_distance(world.player.position,rightStance) < 0.001);
    puts("PASS: Passenger-side entry reaches the driver's seat and provides an exit when the left door is blocked.");
    puts("PASS: Driver exits through the hinged door and the unloaded suspension settles.");
    puts("PASS: stationary and moving jumps land once, retain collision and preserve the photo shutter.");
}

static SCNAnimationPlayer *Motion(HSkinnedPerson *actor, NSString *slot) {
    NSString *key = [@"Harbor:locomotion:" stringByAppendingString:slot];
    SCNAnimationPlayer *player = [actor.skeleton animationPlayerForKey:key];
    HCheck(player);
    return player;
}

static void CheckCharacterPlayback(void) {
    HSkinnedPerson *actor = [HSkinnedPerson make:@"woman"];
    HPerson *person = Person(@"test", (simd_float2){0,0}, 0, @"woman");
    SCNAnimationPlayer *idle = Motion(actor, @"idle");
    HCheck(idle.speed == 1 && idle.blendFactor == 1);
    person.speed = 1.2;
    [actor apply:person driverTake:nil progress:0 dt:.07];
    SCNAnimationPlayer *walk = Motion(actor, @"walk");
    double walkOffset = walk.animation.timeOffset;
    HCheck(fabs(walk.blendFactor - .5) < .001);
    HSkinnedPerson *other = [HSkinnedPerson make:@"woman"];
    HPerson *walker = Person(@"other", (simd_float2){0,0}, 0, @"woman");
    walker.speed = person.speed;
    [other apply:walker driverTake:nil progress:0 dt:.07];
    HCheck(fabs(Motion(other, @"walk").animation.timeOffset - walkOffset) > .001);
    person.speed = 4;
    [actor apply:person driverTake:nil progress:0 dt:.07];
    SCNAnimationPlayer *run = Motion(actor, @"run");
    HCheck(fabs(idle.blendFactor - .25) < .001 && fabs(walk.blendFactor - .25) < .001);
    HCheck(fabs(run.blendFactor - .5) < .001 && walk.animation.timeOffset != walkOffset);
    [actor setVisible:NO];
    double runOffset = run.animation.timeOffset;
    [actor apply:person driverTake:nil progress:0 dt:.2];
    HCheck(run.paused && run.animation.timeOffset == runOffset && actor.skeleton.animationKeys.count == 1);
    [actor setVisible:YES];
    [actor apply:person driverTake:nil progress:0 dt:dt];
    HCheck(!run.paused && run.animation.timeOffset != runOffset);

    walker.swingAge = @(HSwingContact);
    [other apply:walker driverTake:nil progress:0 dt:.2];
    HCheck(Motion(other, @"punch").blendFactor == 1);

    actor = [HSkinnedPerson make:@"player"];
    person = Person(@"test", (simd_float2){0,0}, 0, @"player");
    person.jumpElapsed = @.45f;
    [actor apply:person driverTake:nil progress:0 dt:.2];
    SCNAnimation *jump = Motion(actor, @"jump").animation;
    HCheck(fabs(jump.timeOffset - jump.duration * .5) < .001);
    [actor apply:nil driverTake:HCarEntryTake(HCarSideLeft) progress:1 dt:.2];
    SCNAnimation *seat = Motion(actor, HCarEntryTake(HCarSideLeft)).animation;
    HCheck(fabs(seat.timeOffset - seat.duration) < .001);
    [actor apply:nil driverTake:HCarExitTake(HCarSideRight) progress:.25 dt:0];
    SCNAnimation *exit = Motion(actor, HCarExitTake(HCarSideRight)).animation;
    HCheck(actor.skeleton.animationKeys.count == 1 && fabs(exit.timeOffset - exit.duration * .25) < .001);
    person.jumpElapsed = nil;
    person.swingAge = @(HSwingDuration * .25f);
    [actor apply:person driverTake:nil progress:0 dt:.2];
    SCNAnimation *punch = Motion(actor, @"punch").animation;
    HCheck(fabs(punch.timeOffset - punch.duration * .25) < .001);
    person.swingAge = @(HSwingDuration * .75f);
    [actor apply:person driverTake:nil progress:0 dt:dt];
    HCheck(fabs(punch.timeOffset - punch.duration * .75) < .001);
    person.swingAge = nil;
    [actor apply:person driverTake:nil progress:0 dt:.2];
    HCheck(Motion(actor, @"idle").blendFactor == 1);
}

static void CheckCharacterModels(void) {
    for (NSString *appearance in @[@"player", @"rico", @"street", @"woman", @"local", @"hoodie", @"cruz", @"drew", @"hank", @"vera"]) {
        HSkinnedPerson *actor = [HSkinnedPerson make:appearance];
        HCheck(actor && !actor.node.hidden);
        simd_float3 scale = actor.node.simdScale;
        HCheck(scale.x > 0 && fabsf(scale.y-scale.x) < .0001f && fabsf(scale.z-scale.x) < .0001f);
        SCNSkinner *skin = [actor.node childNodeWithName:@"Body" recursively:YES].skinner;
        HCheck(skin.skeleton == actor.skeleton && skin.bones.count == 38);
        for (SCNNode *bone in skin.bones)
            HCheck(bone == [actor.skeleton childNodeWithName:bone.name recursively:YES]);
    }
    puts("PASS: player and pedestrian models have uniform scale and their own bones.");
}

static void CheckPurposefulCrowd(void) {
    LCCityMap *map=HTestCity();
    if(!map.pedestrianNetwork)return; // Older compatibility maps have no network.
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:map.pedestrianNetwork city:map];
    HCheck(network&&network.logicalCount>200);
    simd_float2 spawn=HTestSurvey().spawn;
    NSMutableArray<HPerson *> *people=[NSMutableArray array];
    [network populate:people near:spawn initial:YES time:0];
    NSUInteger initial=people.count,starts=0;
    for(HPerson *p in people)starts+=simd_distance(p.position,spawn)<50;
    HCheck(initial>=60&&initial<=138&&starts>=20);
    HPerson *focus=Person(@"crowd-review",spawn,0,@"local");
    NSUInteger completed=0,steps=0,closePairs=0,blocked=0,typed=0,newVisible=0,cap=0;
    float minimum=INFINITY,travelled=0;NSUInteger recent=0,samples=0;
    NSMutableSet *known=[NSMutableSet set];
    for(HPerson *p in people)[known addObject:p.identifier];
    // Walk an ordinary 160 m trajectory rather than teleporting the camera
    // and mistaking a cold population for absent city life.
    for(int tick=0;tick<1500;tick++){
        float time=tick*.1f;
        focus.position=spawn+(simd_float2){fminf(time*1.35f,160),0};
        if(tick%30==0){
            [network populate:people near:focus.position initial:NO time:time];
            cap=MAX(cap,people.count);
            for(HPerson *p in people)if(![known containsObject:p.identifier]){
                newVisible+=simd_distance(p.position,focus.position)<75.9f;[known addObject:p.identifier];
            }
        }
        for(HPerson *p in people){
            simd_float2 before=p.position;NSUInteger trips=p.agenda.completedTrips;
            [p followObjective:.1f time:time];
            float d=simd_distance(p.position,before);HCheck(d<=.185f);
            travelled+=d;completed+=p.agenda.completedTrips-trips;
        }
        if(tick%10)continue;
        NSUInteger near=0;
        for(NSUInteger i=0;i<people.count;i++){
            HPerson *p=people[i];near+=simd_distance(p.position,focus.position)<50;typed+=p.agenda.destination!=HWalkStreet;steps++;
            blocked+=[map blocks:p.position radius:.24f altitude:[map surface:p.position from:nil] travelHeight:nil];
            for(NSUInteger j=0;j<i;j++){
                float gap=simd_distance(p.position,people[j].position);minimum=fminf(gap,minimum);
                closePairs+=gap<.47f;
            }
        }
        if(time>105){recent+=near;samples++;}
    }
    printf("Purposeful crowd: %lu logical / %lu initial, peak %lu, within 50m start %lu / moved %.1f, %lu typed of %lu, %lu completed trips; %.1fm total travel; min gap %.3fm, overlaps %lu, blocked %lu, visible activations %lu.\n",
           (unsigned long)network.logicalCount,(unsigned long)initial,(unsigned long)cap,(unsigned long)starts,
           recent/(float)MAX(1,samples),(unsigned long)typed,(unsigned long)steps,(unsigned long)completed,
           travelled,minimum,(unsigned long)closePairs,(unsigned long)blocked,(unsigned long)newVisible);
    HCheck(!newVisible&&cap<=138&&completed>=10&&typed>steps/2&&travelled>500);
    HCheck(!closePairs);
    HCheck(blocked<steps/100);
}

// Exercise the off-camera admission ring over the actual connected map. Cold
// teleports are a stress case; continuous travel verifies the density fix is
// useful during ordinary gameplay, not just after the camera sits still.
static void CheckCrowdLeg(HWalkNetwork *network,LCCityMap *map,NSMutableArray<HPerson *> *people,
                          simd_float2 from,simd_float2 to,float *time,float duration,const char *label,
                          NSUInteger minimum50,NSUInteger minimum80,NSMutableDictionary *identities,NSMutableDictionary *trips) {
    simd_float2 last={INFINITY,INFINITY};NSUInteger blocked=0,visible=0,overlaps=0;
    int ticks=(int)lroundf(duration*10);
    for(int tick=0;tick<ticks;tick++) @autoreleasepool {
        simd_float2 point=simd_mix(from,to,(simd_float2){1,1}*tick/MAX(1,ticks-1));
        if(tick%30==0||simd_distance(last,point)>24) {
            NSMutableSet *active=[NSMutableSet set];for(HPerson *p in people)[active addObject:p.identifier];
            [network populate:people near:point initial:NO time:*time];last=point;
            HCheck(people.count<=138);
            for(HPerson *p in people) {
                if(![active containsObject:p.identifier])visible+=simd_distance(p.position,point)<75.9f;
                NSString *appearance=identities[p.identifier];
                HCheck(!appearance||[appearance isEqual:p.appearance]);
                HCheck(p.agenda.completedTrips>=[trips[p.identifier] unsignedIntegerValue]);
                identities[p.identifier]=p.appearance;trips[p.identifier]=@(p.agenda.completedTrips);
            }
        }
        for(HPerson *p in people)[p followObjective:.1f time:*time];
        if(tick%10==0)for(NSUInteger i=0;i<people.count;i++) {
            HPerson *p=people[i];
            blocked+=[map blocks:p.position radius:.24f altitude:[map surface:p.position from:nil] travelHeight:nil];
            for(NSUInteger j=0;j<i;j++)overlaps+=simd_distance_squared(p.position,people[j].position)<.47f*.47f;
        }
        *time+=.1f;
    }
    NSUInteger near50=0,near80=0;
    for(HPerson *p in people){float d=simd_distance(p.position,to);near50+=d<50;near80+=d<80;}
    printf("Crowd arrivals %s: 50/80m %lu/%lu, active %lu, overlaps %lu, static collisions %lu, visible promotions %lu.\n",
           label,near50,near80,people.count,overlaps,blocked,visible);fflush(stdout);
    HCheck(!overlaps&&!blocked&&!visible&&near50>=minimum50&&near80>=minimum80);
}
static void CheckNeighborhoodArrivals(void) {
    LCCityMap *map=HTestCity();
    if(!map.pedestrianNetwork)return;
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:map.pedestrianNetwork city:map];
    NSMutableArray *people=[NSMutableArray array];NSMutableDictionary *identities=[NSMutableDictionary dictionary],*trips=[NSMutableDictionary dictionary];
    simd_float2 start=HTestSurvey().spawn,downtown={0,-12},old={-450,75},east={245,-115.3};
    float t=0;[network populate:people near:start initial:YES time:t];
    CheckCrowdLeg(network,map,people,start,start,&t,4.2,"start",20,50,identities,trips);
    CheckCrowdLeg(network,map,people,downtown,downtown,&t,4.2,"downtown arrival",0,0,identities,trips);
    CheckCrowdLeg(network,map,people,old,old,&t,4.2,"old town arrival",0,0,identities,trips);
    CheckCrowdLeg(network,map,people,old,old,&t,41.2,"old town settled",8,30,identities,trips);
    CheckCrowdLeg(network,map,people,downtown,downtown,&t,41.2,"downtown settled",6,14,identities,trips);
    // Continue east at ordinary driving speed along Market Street. The second
    // circuit is independent of the stress relocation history.
    network=[[HWalkNetwork alloc]initWithData:map.pedestrianNetwork city:map];
    [people removeAllObjects];[identities removeAllObjects];[trips removeAllObjects];t=0;
    [network populate:people near:start initial:YES time:t];
    CheckCrowdLeg(network,map,people,start,east,&t,25.2,"Market drive",20,45,identities,trips);
    CheckCrowdLeg(network,map,people,east,east,&t,40,"drive settled",24,32,identities,trips);
}

void HCheckPedestrians(void) {
    CheckPurposefulCrowd();
    CheckNeighborhoodArrivals();
    CheckCharacterModels();
    CheckCharacterPlayback();
    CheckVisibility();
    CheckTurns();
    CheckThroughTraffic();
    CheckSignals();
    NSError *error = nil;
    NSArray<HCarTracks *> *tracks = [HCarTracks entryTracksWithError:&error];
    NSCAssert(tracks.count == 2, @"%@",error);
    CheckCarCamera(tracks[HCarSideLeft]);
    CheckJump(tracks);
    CheckApproach(tracks);

    HWorld *world = HTestWorld();
    NSUInteger index = [world.npcs indexOfObjectPassingTest:^BOOL(HPerson *person, NSUInteger i, BOOL *stop) {
        return person.patrol && !person.patrol.waiting;
    }];
    HCheck(index != NSNotFound);
    HPerson *walker = world.npcs[index];
    HPatrol *path = walker.patrol;
    NSInteger next = path.next;
    [walker react:HReactionBumped];
    simd_float2 stationary = walker.position;
    HCheck(walker.reaction == HReactionBumped);
    HCheck([walker advanceReaction:0.3 facing:(simd_float2){20,20}]);
    [walker followObjective:dt time:0];
    HCheck(simd_equal(walker.position,stationary) && walker.reactionElapsed == 0.3f);
    [walker react:HReactionTalking];
    HCheck(walker.reaction == HReactionTalking && walker.reactionElapsed == 0);
    HCheck(walker.patrol == path && path.next == next);
    NSMutableArray *reordered = [world.npcs mutableCopy];
    [reordered exchangeObjectAtIndex:0 withObjectAtIndex:index];
    world.npcs = reordered;
    HCheck(world.npcs[0] == walker && world.npcs[0].reaction == HReactionTalking && walker.patrol == path && path.next == next);
    [walker advanceReaction:2 facing:(simd_float2){21,20}];
    HCheck(walker.reaction == HReactionNone);
    [walker followObjective:dt time:0];
    HCheck(!simd_equal(walker.position,stationary) && walker.patrol == path && path.next == next);
    [walker react:HReactionTalking];
    [walker enter:HActivityRiding vehicle:@"parked-0" at:0];
    HCheck(walker.reaction == HReactionNone && walker.gait == HGaitIdle);

    HWorld *talk = HTestWorld();
    HPerson *eightBall = Person(@"eight-ball",(simd_float2){-120,58},0,@"local");
    talk.npcs = @[eightBall];
    NSData *content = [@"[{\"id\":\"pedestrian-talk\",\"title\":\"Talk\",\"steps\":[{\"kind\":\"talk\",\"target\":\"eight-ball\",\"objective\":\"Talk to 8-Ball.\"}]}]" dataUsingEncoding:NSUTF8StringEncoding];
    HCheck([talk installQuestPack:content error:nil]);
    talk.player.position = eightBall.position+(simd_float2){1,0};
    Tick(talk,(HarborInput){.interact=true});
    HCheck(talk.missions.missionIndex == 1 && eightBall.reaction == HReactionTalking);

    HWorld *bump = HTestWorld();
    HPerson *contact = Person(@"eight-ball",(simd_float2){-120,58},0,@"local");
    bump.npcs = @[contact];
    bump.cars = @[];
    bump.cameraYaw = M_PI;
    bump.player.position = contact.position+(simd_float2){0,-1.15};
    HarborInput run = {.move={0,1}};
    [bump tick:run dt:1.f/30 aspect:16.f/9];
    HCheck(contact.reaction == HReactionBumped);
    float elapsed = contact.reactionElapsed;
    [bump tick:run dt:1.f/30 aspect:16.f/9];
    HCheck(contact.reactionElapsed > elapsed);
    puts("PASS: pedestrian objectives survive reactions and array reordering; talk and run-in reactions resolve in simulation.");
}
