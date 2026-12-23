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

static void CheckControlAdapter(void) {
    BOOL wasFiring = NO;
    ControlState pad = {.controllerAvailable=YES,.triggersAvailable=YES,
        .leftX=.6f,.leftY=.25f,.rightX=.2f,.rightY=-.4f,
        .leftTrigger=.2f,.rightTrigger=.8f,.buttonEdges=InputButtonEdgeB};
    HarborInput step = HInputFromControls(pad,0,&wasFiring);
    HCheck(step.jump && !step.shutter && !step.interact && !step.togglePhoto);
    HCheck(step.gas==.8f && step.brake==.2f && step.move.x==.6f && step.look.y==-.4f);
    pad.buttonEdges=InputButtonEdgeA|InputButtonEdgeX|InputButtonEdgeY;
    step=HInputFromControls(pad,0,&wasFiring);
    HCheck(!step.jump && step.interact && step.shutter && step.togglePhoto);
    step=HInputFromControls((ControlState){.leftY=-1,.mouseLookX=20,.mouseLookY=-10,.fire=YES},
        InputActionSpace|InputActionConfirm|InputActionTarget,&wasFiring);
    HCheck(step.jump && step.shutter && step.interact && step.togglePhoto && step.brake==1);
    HCheck(fabsf(step.lookDelta.x-.08f)<.00001f && fabsf(step.lookDelta.y+.032f)<.00001f);
    HCheck(!HInputFromControls((ControlState){.fire=YES},0,&wasFiring).shutter);
    HInputFromControls((ControlState){0},0,&wasFiring);
    HCheck(HInputFromControls((ControlState){.fire=YES},0,&wasFiring).shutter);
}

static void CheckMouseLook(void) {
    HWorld *world=HTestWorld();
    world.cameraYaw=2.8f;
    HarborInput pending={.lookDelta={2.2f,.15f}};
    Tick(world,HarborConsumeInput(&pending));
    HCheck(fabsf(HShortAngle(world.cameraYaw-5.0f))<.0001f);
    float yaw=world.cameraYaw;
    Tick(world,HarborConsumeInput(&pending));
    HCheck(world.cameraYaw==yaw);
    Tick(world,(HarborInput){.look={.5f,-.5f}});
    HCheck(fabsf(HShortAngle(world.cameraYaw-yaw)-1.2f*dt)<.0001f);
}

static void CheckPlayerSteering(void) {
    HWorld *world = HTestWorld();
    world.player.position=(simd_float2){-120,58};
    world.player.yaw=world.cameraYaw=0;
    Tick(world,(HarborInput){0});
    world.cars=@[];
    simd_float2 origin=world.player.position;
    Tick(world,(HarborInput){.move={0,1}});
    HCheck(world.player.speed>0 && world.player.speed<1);
    for (int i=1;i<30;i++) Tick(world,(HarborInput){.move={0,1}});
    HCheck(world.player.speed>6.4f && simd_distance(origin,world.player.position)>2.4f);
    for (int i=0;i<30;i++) {
        float oldYaw=world.player.yaw;
        simd_float2 old=world.player.position;
        Tick(world,(HarborInput){.move={0,-1}});
        HCheck(fabsf(HShortAngle(world.player.yaw-oldYaw))<=10.01f*dt);
        simd_float2 delta=world.player.position-old;
        HCheck(simd_dot(delta,HForward(world.player.yaw))>=-.0001f);
        if (i==0) HCheck(world.player.speed==0);
    }
    HCheck(fabsf(HShortAngle(world.player.yaw-(float)M_PI))<.001f);
    HCheck(world.player.speed>6.4f);
    origin=world.player.position;
    for (int i=0;i<20;i++) Tick(world,(HarborInput){0});
    HCheck(world.player.speed==0 && simd_distance(origin,world.player.position)<.6f);
}

static void CheckCarBodyWalking(void) {
    for (NSNumber *rotation in @[@0,@(M_PI_2)]) {
        HWorld *world=HTestWorld();
        HCar *car=Car(@"parked-0",(simd_float2){-120,64},rotation.floatValue,1);
        simd_float2 forward=HForward(car.yaw);
        world.player.position=car.position+forward*(car.model.halfSize.y+2);
        world.player.yaw=world.cameraYaw=HShortAngle(car.yaw+(float)M_PI);
        Tick(world,(HarborInput){0});
        world.cars=@[car];
        for (int i=0;i<90;++i) Tick(world,(HarborInput){.move={0,1}});
        float edge=[car bodySignedDistanceTo:world.player.position];
        HCheck(edge>=.379f && edge<.46f);
        HCheck(simd_distance(world.player.position,car.position)>car.model.halfSize.y+.37f);
    }

    HWorld *world=HTestWorld();
    HCar *car=Car(@"parked-0",(simd_float2){-120,64},0,1);
    world.player.position=car.position-(simd_float2){car.model.halfSize.x+.42f,0};
    world.player.yaw=HBearing((simd_float2){1,-1});
    world.cameraYaw=0;
    Tick(world,(HarborInput){0});
    world.cars=@[car];
    simd_float2 start=world.player.position;
    for (int i=0;i<30;++i) Tick(world,(HarborInput){.move={1,1}});
    HCheck([car bodySignedDistanceTo:world.player.position]>=.379f);
    HCheck(start.y-world.player.position.y>.4f);
}

static void CheckFollowingApproach(void) {
    HWorld *world=HTestWorld();
    HCar *car=Car(@"parked-0",(simd_float2){-120,64},0,1);
    world.player.position=(simd_float2){-120,58};
    Tick(world,(HarborInput){0});
    world.cars=@[car];
    world.player.position=car.position+(simd_float2){0,-4};
    world.player.yaw=0;
    simd_float2 start=world.player.position;
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition!=nil);
    NSUInteger steps=0;
    while (world.carTransition && !world.carTransition.progress && steps++<200) {
        HarborCameraFrame frame=HarborFollowCameraFrame(world.followCamera,
            (simd_float3){world.player.position.x,world.playerBase,world.player.position.y},(simd_float3){0,0,-1},0);
        HCheck(simd_distance(frame.focus.xz,world.player.position)<.001f);
        Tick(world,(HarborInput){0});
    }
    HCheck(world.carTransition.progress!=nil && simd_distance(start,world.player.position)>1.5f && steps<200);
    HCheck(simd_distance(world.followCamera.approachPosition.xz,world.player.position)<.2f);
}

static HWorld *WorldForApproach(HCar **outCar) {
    HWorld *world=HTestWorld();
    HCar *car=Car(@"parked-0",(simd_float2){-120,64},0,1);
    world.player.position=(simd_float2){-120,58};
    Tick(world,(HarborInput){0});
    world.cars=@[car];
    world.player.position=car.position+(simd_float2){0,-4};
    world.player.yaw=0;
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && !world.carTransition.progress);
    *outCar=car;
    return world;
}

static void CheckInterruptedApproach(void) {
    HCar *car;
    HWorld *world=WorldForApproach(&car);
    simd_float2 before=world.player.position;
    Tick(world,(HarborInput){.interact=true});
    HCheck(!world.carTransition && !world.currentCar && simd_equal(before,world.player.position));
    simd_float2 parked=car.position;
    car.speed=2.0f;
    Tick(world,(HarborInput){.interact=true});
    HCheck(!world.carTransition && !world.currentCar);
    car.speed=0;car.position=parked;
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && !world.carTransition.progress);
    before=world.player.position;
    car.position+=(simd_float2){0,.75f};
    Tick(world,(HarborInput){0});
    HCheck(!world.carTransition && !world.currentCar && simd_equal(before,world.player.position));
    HCheck([world.toast isEqual:@"harbor.notice.approach_interrupted"]);

    world=WorldForApproach(&car);
    simd_float2 stance=[car worldPoint:world.carTransition.stance];
    HCar *blocker=Car(@"new-arrival",stance,0,1);
    before=world.player.position;
    world.cars=@[car,blocker];
    Tick(world,(HarborInput){0});
    HCheck(!world.carTransition && simd_equal(before,world.player.position));
    HCheck([world.toast isEqual:@"harbor.notice.approach_interrupted"]);
    // The failed approach does not poison ownership or the next interaction.
    world.cars=@[car];
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition);
    for (int i=0;i<420 && world.carTransition;++i) Tick(world,(HarborInput){0});
    HCheck(world.currentCar==car && world.player.activity==HActivityDriving);
}

static void CheckCameraClearanceRecovery(void) {
    float scale=HarborCameraRecoverScale(1,.34f,dt);
    HCheck(scale==.34f); // Never ease through geometry.
    float slow=scale, fast=scale;
    for (int i=0;i<30;++i) {
        scale=HarborCameraRecoverScale(scale,1,dt);
        HCheck(scale>.34f && scale<=1);
    }
    for (int i=0;i<15;++i) slow=HarborCameraRecoverScale(slow,1,1.f/30);
    for (int i=0;i<60;++i) fast=HarborCameraRecoverScale(fast,1,1.f/120);
    HCheck(scale>.98f && fabsf(scale-slow)<.00001f && fabsf(scale-fast)<.00001f);
    HCheck(HarborCameraRecoverScale(scale,.12f,dt)==.12f);
    HCheck(HarborCameraRecoverScale(.25f,.9f,0)==.25f);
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
    HCheck([world.player jumpHeight] > 0 && simd_distance(start,world.player.position) > 2.4f);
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
    HCheck(fabs(idle.animation.duration-300.0/30)<.001);
    person.speed = 1.2;
    [actor apply:person driverTake:nil progress:0 dt:.07];
    SCNAnimationPlayer *walk = Motion(actor, @"walk");
    HCheck(fabs(walk.animation.duration-41.0/30)<.001);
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
    HCheck(fabs(run.animation.duration-77.0/30)<.001);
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

    // Every female and male NPC has its own correct family. The original
    // seated clip is a shared bind-pose track, with no blend during the
    // externally reoriented seat-to-door exit frame transition.
    for (NSString *look in HCivilianCast()) {
        HSkinnedPerson *model=[HSkinnedPerson make:look];HCheck(model);
        BOOL female=[@[@"woman",@"vera",@"mara",@"ruth"] containsObject:look];
        HCheck(fabs(Motion(model,@"idle").animation.duration-(female?300.:133.)/30)<.001);
        [model apply:nil driverTake:@"seat-driver" progress:1 dt:.2];
        HCheck(Motion(model,@"seat-driver").blendFactor==1);
        [model apply:nil driverTake:HCarExitTake(HCarSideLeft) progress:.25 dt:0];
        HCheck(model.skeleton.animationKeys.count==1 && fabs(Motion(model,HCarExitTake(HCarSideLeft)).animation.timeOffset-35.0/30*.25)<.001);
    }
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

@interface HWalkGradeFixture : NSObject
@end
@implementation HWalkGradeFixture
- (float)trafficGround:(simd_float2)p { (void)p;return 0; }
@end

static void CheckPedestrianVehicleHazards(void) {
    HCar *car=Car(@"hazard",0,0,1);
    car.speed=8;
    HCarObstacle obstacle={car.position,car.model.halfSize,car,0};
    HTrafficSnapshot snapshot={.cars=&obstacle,.carCount=1};
    HTrafficIndex index;
    int links[1],walkers[1];
    HIndexTraffic(&index,snapshot,links,walkers);
    simd_float2 hazard=0;
    float x=obstacle.halfSize.x+.85f;
    HCheck(HWalkTrafficHazard(&index,snapshot,LC2(x,-4),LC2(x-.025f,-4),0,YES,&hazard));
    HCheck(simd_equal(hazard,car.position));
    HCheck(!HWalkTrafficHazard(&index,snapshot,LC2(x+1,-4),LC2(x+1,-4.025f),0,NO,&hazard));
    // Already in the forecast strip? Continue crossing, instead of freezing
    // mid-lane when the vehicle's reciprocal yield is expecting movement.
    HCheck(!HWalkTrafficHazard(&index,snapshot,LC2(0,-4),LC2(.025f,-4),0,NO,&hazard));
    car.speed=-8;
    HCheck(HWalkTrafficHazard(&index,snapshot,LC2(x,4),LC2(x-.025f,4),0,YES,&hazard));
    car.speed=0;
    float edge=obstacle.halfSize.y+.40f;
    HCheck(HWalkTrafficHazard(&index,snapshot,LC2(0,-edge),LC2(0,-edge+.03f),0,NO,&hazard));
    HCheck(!HWalkTrafficHazard(&index,snapshot,LC2(0,-edge+.03f),LC2(0,-edge),0,NO,&hazard));

    HWalkGradeFixture *grade=[HWalkGradeFixture new];
    snapshot.gradeCity=(id<HCity>)grade;
    car.speed=8;
    obstacle.level=12;
    HCheck(!HWalkTrafficHazard(&index,snapshot,LC2(x,-4),LC2(x-.025f,-4),NAN,YES,&hazard));
    obstacle.level=0;
    HCheck(HWalkTrafficHazard(&index,snapshot,LC2(x,-4),LC2(x-.025f,-4),NAN,YES,&hazard));
    puts("PASS: body clearance, impending forward/reverse cross traffic, crossing continuation, passing car and grade separation.");
}

// A small deterministic walk graph tests the route algorithm itself.
// Actual map/crosswalk physics is independently covered in the world fixture.
@interface HDetourCityFixture : NSObject
@end
@implementation HDetourCityFixture
- (simd_float2)low { return LC2(-20,-20); }
- (simd_float2)high { return LC2(20,20); }
- (NSInteger)walkCount { return 0; }
- (BOOL)contains:(simd_float2)p margin:(float)m { return fabsf(p.x)+m<20&&fabsf(p.y)+m<20; }
- (float)surface:(simd_float2)p from:(NSNumber *)h { (void)p;(void)h;return 0; }
- (BOOL)blocks:(simd_float2)p radius:(float)r altitude:(float)y travelHeight:(NSNumber *)h {
    (void)p;(void)r;(void)y;(void)h;return NO;
}
@end

static void DetourWord(NSMutableData *data,uint32_t value) {
    value=CFSwapInt32HostToLittle(value);[data appendBytes:&value length:4];
}

static HWalkNetwork *DetourNetworkLanes(BOOL alternate,uint8_t firstLanes) {
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];
    DetourWord(data,4);DetourWord(data,alternate?4:3);DetourWord(data,0);
    simd_float2 points[]={LC2(0,0),LC2(10,0),LC2(10,8),LC2(0,8)};
    for(int i=0;i<4;i++) for(int axis=0;axis<2;axis++) {
        float f=points[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(data,bits);
    }
    const int edges[][2]={{0,1},{1,2},{0,3},{3,2}};
    for(int i=0;i<(alternate?4:3);i++) {
        DetourWord(data,edges[i][0]);DetourWord(data,edges[i][1]);DetourWord(data,UINT32_MAX);
        uint8_t lanes=i==0?firstLanes:0;[data appendBytes:&lanes length:1];
    }
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    return [[HWalkNetwork alloc]initWithData:@{@"packed":[encoded base64EncodedStringWithOptions:0]}
        city:(id<HCity>)[HDetourCityFixture new]];
}

static HWalkNetwork *DetourNetwork(BOOL alternate) { return DetourNetworkLanes(alternate,0); }

static HPerson *DetourWalker(HWalkNetwork *network) {
    HPerson *p=Person(@"detour-fixture",LC2(3,0),M_PI_2,@"local");
    HWalkAgenda *agenda=[HWalkAgenda new];
    // Internal fixture starts in the middle of a verified existing
    // edge; it does not invent a separate path generator.
    [agenda setValue:network forKey:@"network"];
    [agenda setValue:@0 forKey:@"current"];[agenda setValue:@0 forKey:@"lastNode"];
    [agenda setValue:@2 forKey:@"goal"];[agenda setValue:@42 forKey:@"seed"];
    [agenda setValue:@(HWalkShop) forKey:@"destination"];
    [agenda setValue:@(-1) forKey:@"retreat"];
    [agenda setValue:@{@1:@1,@2:@2} forKey:@"nodesAt"];
    [agenda setValue:@{} forKey:@"gates"];
    p.agenda=agenda;
    HPatrol *path=[HPatrol new];
    path.route=@[HBox(0),HBox(LC2(10,0)),HBox(LC2(10,8))];path.next=1;path.speed=1.5;
    p.patrol=path;
    return p;
}

static void CheckPersistentPedestrianDetour(void) {
    HWalkTrafficCheck blocked=^BOOL(simd_float2 from,simd_float2 next,BOOL crossing,simd_float2 *hazard){
        (void)crossing;*hazard=LC2(4,0);
        return from.y<.2f && next.x>from.x+.001f;
    };
    HPerson *observer=Person(@"observer",LC2(-10,-10),0,@"local");
    for(int scenario=0;scenario<3;++scenario) {
        HWalkNetwork *network=DetourNetwork(scenario!=1);
        HCheck(network!=nil);
        HPerson *walker=DetourWalker(network);
        HPatrol *original=walker.patrol;
        if(scenario==2) {
            // Even a graph with an alternate route may not retreat into
            // an active crossing or bypass a signal.
            original.crossing=[HCheckCrossing new];original.waiting=YES;
        }
        simd_float2 from=walker.position;
        BOOL changed=NO;
        for(int i=1;i<=360;++i) {
            simd_float2 before=walker.position;
            [walker update:dt near:observer time:i*dt traffic:blocked];
            HCheck(simd_distance(before,walker.position)<=1.501f*dt);
            if(walker.patrol!=original && !changed) {
                HCheck(i*dt>=3 && simd_equal(before,walker.position));
                HCheck(simd_equal(HVec(walker.patrol.route.firstObject),from));
                HCheck(simd_equal(HVec(walker.patrol.route.lastObject),LC2(10,8)));
                HCheck([walker.agenda valueForKey:@"goal"] && [[walker.agenda valueForKey:@"goal"] intValue]==2);
                HCheck(walker.agenda.seed==42 && walker.agenda.destination==HWalkShop && walker.agenda.completedTrips==0);
                changed=YES;
            }
        }
        if(scenario==0) {
            HCheck(changed && walker.position.x<2.9f);
            for(int i=361;i<=2400 && walker.agenda.completedTrips==0;++i) {
                simd_float2 before=walker.position;
                [walker update:dt near:observer time:i*dt traffic:blocked];
                HCheck(simd_distance(before,walker.position)<=1.501f*dt);
            }
            HCheck(walker.agenda.completedTrips==1 && simd_distance(walker.position,LC2(10,8))<.04f);
        } else HCheck(!changed && walker.patrol==original && simd_equal(walker.position,from));
    }
    puts("PASS: persistent parked obstruction takes verified same-goal sidewalk detour; no-route and crossing cases wait safely.");
}

static void CheckCrowdPassing(void) {
    // The blocker is stationary in the lane, but all candidate passing
    // positions must stay within the *cooked* strip (not the permissive
    // synthetic city fixture). A genuine narrow route cannot pass.
    for(int scenario=0;scenario<3;++scenario) {
        HWalkNetwork *network=DetourNetworkLanes(NO,scenario==0?3:0);
        HCheck(network);
        HPerson *walker=DetourWalker(network);
        HPerson *blocker=Person(@"stationary-test",LC2(4,0),scenario==2?-M_PI_2:M_PI_2,@"local");
        NSMutableArray *people=[NSMutableArray arrayWithObjects:walker,blocker,nil];
        [network setValue:people forKey:@"activePeople"];
        HPatrol *original=walker.patrol;
        BOOL passed=NO,changed=NO;
        float maxSide=0;
        for(int i=1;i<=720;++i) {
            simd_float2 before=walker.position;
            [walker followObjective:dt time:i*dt];
            HCheck(simd_distance(before,walker.position)<=1.501f*dt);
            HCheck(simd_distance(walker.position,blocker.position)>=.639f);
            HCheck(walker.agenda.seed==42&&walker.agenda.destination==HWalkShop&&
                  [[walker.agenda valueForKey:@"goal"] integerValue]==2);
            if(walker.patrol!=original && !changed) {
                HCheck(simd_equal(walker.position,before)&&
                       simd_equal(HVec(walker.patrol.route.lastObject),LC2(10,8)));
                changed=YES;
            }
            if(walker.position.x<9)maxSide=fmaxf(maxSide,fabsf(walker.position.y));
            passed|=walker.position.x>5;
            if(walker.agenda.completedTrips)break;
        }
        printf("Passing fixture %d: changed %d passed %d maxSide %.3fm\n",scenario,changed,passed,maxSide);fflush(stdout);
        if(scenario==0)HCheck(changed&&passed&&maxSide>=.64f&&maxSide<=.78f);
        else HCheck(!passed&&maxSide<.1f&&walker.agenda.completedTrips==0);
        // No made-up completion or new destination when waiting. Remove
        // the blockage and require genuine arrival at the original goal.
        [people removeObject:blocker];
        for(int i=721;i<=3000&&walker.agenda.completedTrips==0;++i) {
            simd_float2 before=walker.position;
            [walker followObjective:dt time:i*dt];
            HCheck(simd_distance(before,walker.position)<=1.501f*dt);
        }
        HCheck(walker.agenda.completedTrips==1&&simd_distance(walker.position,LC2(10,8))<.04f);
    }
    puts("PASS: verified pedestrian passing strip around a stationary body, no-room stays on original trip, and both resume to the real goal.");
}

static void CheckPedestrianYieldContinuity(void) {
    LCCityMap *city=HTestCity();
    if(!city.pedestrianNetwork)return;
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];
    NSMutableArray<HPerson *> *people=[NSMutableArray array];
    simd_float2 spawn=HTestSurvey().spawn;
    [network populate:people near:spawn initial:YES time:0];
    HPerson *player=Person(@"observer",spawn,0,@"local");
    HPerson *walker=nil;
    float time=0;
    for(int tick=0;tick<600 && !walker;tick++) {
        time+=dt;
        for(HPerson *p in people) {
            [p update:dt near:player time:time];
            if(p.agenda && p.patrol && !p.patrol.waiting && p.speed>.5 &&
               simd_distance(p.position,HVec(p.patrol.route[p.patrol.next]))>1.5) {walker=p;break;}
        }
    }
    HCheck(walker!=nil);
    HPatrol *route=walker.patrol;
    NSInteger next=route.next, seed=walker.agenda.seed;
    HWalkPlace destination=walker.agenda.destination;
    NSUInteger trips=walker.agenda.completedTrips;
    simd_float2 before=walker.position;
    simd_float2 hazard=before+HForward(walker.yaw+M_PI_2)*2;
    HWalkTrafficCheck blocked=^BOOL(simd_float2 from,simd_float2 next,BOOL crossing,simd_float2 *out) {
        *out=hazard;return YES;
    };
    float yaw=walker.yaw;
    for(int i=0;i<60;++i) {
        float old=walker.yaw;
        [walker update:dt near:player time:(time+=dt) traffic:blocked];
        HCheck(walker.speed==0 && simd_equal(before,walker.position));
        HCheck(fabsf(HShortAngle(walker.yaw-old))<=5.01f*dt);
    }
    HCheck(fabsf(HShortAngle(walker.yaw-yaw))>.5f);
    HCheck(route==walker.patrol && route.next==next && walker.agenda.seed==seed &&
           walker.agenda.destination==destination && walker.agenda.completedTrips==trips);
    HWalkTrafficCheck safe=^BOOL(simd_float2 from,simd_float2 next,BOOL crossing,simd_float2 *out){return NO;};
    for(int i=0;i<12;++i) {
        [walker update:dt near:player time:(time+=dt) traffic:safe];
        HCheck(simd_equal(walker.position,before));
    }
    for(int i=0;i<120;++i) {
        [walker update:dt near:player time:(time+=dt) traffic:safe];
        if(simd_distance(walker.position,before)>.2f)break;
    }
    HCheck(simd_distance(walker.position,before)>.2f && walker.patrol==route &&
        walker.agenda.seed==seed && walker.agenda.destination==destination && walker.agenda.completedTrips==trips);
    HPerson *mission=Person(@"mission-protected",spawn,0,@"local");
    HPatrol *missionPath=[HPatrol new];
    missionPath.route=@[HBox(spawn),HBox(spawn+HForward(0)*4)];missionPath.next=1;missionPath.speed=1.5;
    [mission startPatrol:missionPath];
    before=mission.position;
    [mission update:dt near:player time:time traffic:blocked];
    HCheck(simd_distance(mission.position,before)>.01f);
    puts("PASS: traffic hazard yields without teleporting or changing ambient trip; resumes with hysteresis; mission patrol unaffected.");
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
    // The route distances, crossing schedules, and retirement ring vary with
    // the surveyed street graph. Keep the 160 m player walk, then allow
    // one minute at its destination for those real arrivals to finish.
    double activeSeconds=0, signalWait=0, walkingSeconds=0;
    for(int tick=0;tick<2100;tick++){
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
            activeSeconds+=.1;
            if(d>.001f)walkingSeconds+=.1;
            if(p.patrol.waiting && p.patrol.crossing && ![p.patrol.crossing allowsWalkingAt:time])signalWait+=.1;
        }
        if((tick+1)%300==0) {
            printf("Crowd elapsed %.0fs: %lu completed, %.1fm, %.1f%% walking time, %.1f%% signal wait.\n",time+.1f,
                   (unsigned long)completed,travelled,100*walkingSeconds/activeSeconds,100*signalWait/activeSeconds);
            fflush(stdout);
            if(tick==1499)HCheck(completed>=10&&travelled>=.5*activeSeconds);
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
    // Ten completed visits remain required; total motion must average
    // >= 0.5 m per active actor-second (not merely 500 m across the crowd).
    HCheck(!newVisible&&cap<=138&&completed>=10&&typed>steps/2&&travelled>=.5*activeSeconds);
    HCheck(!closePairs);
    HCheck(!blocked);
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

void HCheckPlayerGrade(void) {
    HWorld *world=HTestWorld();
    HCheck([world.city respondsToSelector:@selector(hasGradeTraffic)] && world.city.hasGradeTraffic);
    // Summit has a real surface street over the newly cooked tunnel.
    simd_float2 point={-120,-972};
    float ground=[world.city bed:point];
    float lower=[world.city surface:point from:@15];
    HCheck(ground-lower>12);
    HCar *surface=Car(@"parked-0",point,M_PI_2,1);
    HCar *tunnel=Car(@"parked-1",point,M_PI_2,2);
    surface.travelHeight=@(ground);
    tunnel.travelHeight=@(lower);
    NSArray *tracks=[HCarTracks entryTracksWithError:nil];
    HCarTracks *track=[tracks[HCarSideLeft] fittedTo:surface.model];
    simd_float2 stance=[surface worldPoint:track.stance];
    world.player.position=stance;
    world.player.yaw=HShortAngle(surface.yaw+M_PI_2);
    Tick(world,(HarborInput){0});
    HCheck(world.playerBase>lower+10);
    world.cars=@[tunnel];
    Tick(world,(HarborInput){.interact=true});
    HCheck(!world.carTransition && !world.currentCar);
    // Same-XZ blocker underneath the door must neither block entry nor exit.
    tunnel.position=stance;
    tunnel.travelHeight=@(lower);
    world.cars=@[surface,tunnel];
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && [world.carTransition.identifier isEqual:surface.identifier]);
    for (int i=0;i<420 && world.carTransition;++i) Tick(world,(HarborInput){0});
    HCheck(world.currentCar==surface && world.playerBase>lower+10);
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && world.carTransition.direction==HCarExit && world.carTransition.side==HCarSideLeft);
    for (int i=0;i<240 && world.carTransition;++i) Tick(world,(HarborInput){0});
    HCheck(!world.currentCar && world.playerBase>lower+10);
    puts("PASS: actual stacked tunnel and surface cars: reject below-level entry, permit clear upper-level door and exit.");
}

static void CheckCivilianOccupantIdentity(void) {
    HWorld *world=HTestWorld();
    NSMutableSet<NSString *> *ids=[NSMutableSet set];
    NSUInteger drivers=0,passengers=0;
    for(HCar *car in world.cars) {
        if(!car.patrol) {HCheck(!car.civilianDriver);continue;}
        HVehicleOccupant *driver=car.civilianDriver;
        HCheck(driver && driver.identifier.length && driver.appearance.length &&
               ![ids containsObject:driver.identifier]);
        [ids addObject:driver.identifier];drivers++;
        HCheck(1.464f*(HAppearanceHeight(driver.appearance)/1.79f)<=car.model.height-car.model.lift-.024f);
        if(car.civilianPassenger) {
            HCheck(![ids containsObject:car.civilianPassenger.identifier] &&
                   ![car.civilianPassenger.appearance isEqual:driver.appearance]); // no cloned pair
            [ids addObject:car.civilianPassenger.identifier];passengers++;
        }
        HCar *copy=[car copy];
        HCheck(copy.civilianDriver==driver && copy.civilianPassenger==car.civilianPassenger);
        [copy assignCivilianOccupants];
        HCheck(copy.civilianDriver==driver);
    }
    HCheck(drivers>20 && passengers>0 && passengers<drivers/2);
    printf("Civilian fleet: %lu stable drivers, %lu optional passengers, no duplicate logical IDs.\n",
           (unsigned long)drivers,(unsigned long)passengers);
}

static void CheckCivilianExitAndBoard(void) {
    HWorld *world=HTestWorld();
    HCar *car=nil;
    HVehicleOccupant *driver=nil;
    simd_float2 player=0;
    // Find a real parked curb bay with a verified sidewalk connection,
    // instead of inventing a lane or moving a civilian to a sidewalk.
    for(NSInteger i=0;i<world.city.parkingCount&&!world.civilianExitPose;++i) {
        simd_float3 pose=[world.city parkingPose:i];
        if(simd_distance(pose.xy,HTestSurvey().spawn)>170)continue;
        HCar *candidate=Car(@"civilian-request-fixture",pose.xy,pose.z,31);
        [candidate assignCivilianOccupants];candidate.civilianPassenger=nil;
        simd_float2 near=[candidate worldPoint:LC2(2.1f,1.3f)];
        if(![world.city contains:near margin:.38f] ||
           [world.city blocks:near radius:.38f altitude:-INFINITY travelHeight:nil])continue;
        world.player.position=near;
        Tick(world,(HarborInput){0});
        world.cars=@[candidate];world.npcs=@[];
        // Passenger refusal and moving-car refusal are separate from exit.
        candidate.civilianPassenger=[[HVehicleOccupant alloc]initWithIdentifier:@"fixture-passenger" appearance:@"local"];
        Tick(world,(HarborInput){.interact=true});
        HCheck(!world.civilianExitPose && !world.currentCar && candidate.civilianDriver);
        candidate.civilianPassenger=nil;
        candidate.speed=2;
        Tick(world,(HarborInput){.interact=true});
        HCheck(!world.civilianExitPose && !world.currentCar && candidate.civilianDriver);
        candidate.speed=0;candidate.position=pose.xy;
        Tick(world,(HarborInput){.interact=true});
        if(world.civilianExitPose){car=candidate;driver=car.civilianDriver;player=world.player.position;}
    }
    HCheck(car && driver && world.civilianExitPose && !world.currentCar);
    BOOL opened=NO;
    for(int i=0;i<250&&world.civilianExitPose;++i) {
        HCheck(car.civilianDriver==driver && !world.currentCar &&
               simd_equal(player,world.player.position) && !world.npcs.count);
        opened|=world.civilianExitPose.sample.opening>.99f;
        Tick(world,(HarborInput){.move={1,1},.interact=true,.jump=true,.shutter=true,.togglePhoto=true});
    }
    HCheck(opened && !world.civilianExitPose && !car.civilianDriver && !car.patrol && !world.currentCar);
    HCheck(world.npcs.count==1);
    HPerson *departed=world.npcs.firstObject;
    HCheck([departed.identifier isEqual:driver.identifier] && [departed.appearance isEqual:driver.appearance] &&
           departed.activity==HActivityOnFoot && departed.agenda && departed.patrol);
    simd_float2 stance=departed.position;
    HCheck([car bodyDistanceTo:stance]>.2f);
    NSUInteger trips=departed.agenda.completedTrips;
    for(int i=0;i<180;++i) {
        Tick(world,(HarborInput){0});
        if(simd_distance(stance,departed.position)>.35f)break;
    }
    HCheck(simd_distance(stance,departed.position)>.35f && departed.agenda.completedTrips==trips);
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition && [world.carTransition.identifier isEqual:car.identifier]);
    for(int i=0;i<420&&world.carTransition;++i)Tick(world,(HarborInput){0});
    HCheck(world.currentCar==car && !car.civilianDriver && departed.activity==HActivityOnFoot &&
           [world.npcs containsObject:departed] && world.npcs.count==1);
    puts("PASS: stopped civilian driver exits once, keeps identity and verified walking trip; player boards cleared car; passenger/moving requests refused.");
}

void HCheckCivilianVehicles(void) {
    CheckCivilianOccupantIdentity();
    CheckCivilianExitAndBoard();
}

void HCheckPlayer(void) {
    NSError *error = nil;
    NSArray<HCarTracks *> *tracks = [HCarTracks entryTracksWithError:&error];
    NSCAssert(tracks.count == 2, @"%@",error);
    CheckControlAdapter();
    CheckMouseLook();
    CheckPlayerSteering();
    CheckCarBodyWalking();
    CheckFollowingApproach();
    CheckInterruptedApproach();
    CheckCameraClearanceRecovery();
    CheckCarCamera(tracks[HCarSideLeft]);
    CheckJump(tracks);
    CheckApproach(tracks);
    puts("PASS: native player controls, steering, walk/drive camera, entry routes and jump.");
}

static BOOL TrafficCrossingApproach(LCCityMap *city,simd_float2 start,simd_float2 delta,
                                     simd_float2 *crossing,simd_float2 *approach) {
    if(simd_length(delta)<.3f)return NO;
    simd_float2 dir=simd_normalize(delta),side={-dir.y,dir.x};
    for(int sign=-1;sign<=1;sign+=2) {
        simd_float2 center=start+dir*1.45f+side*(4.4f*sign);
        if([city contains:center margin:1.2f] &&
           ![city blocks:center radius:1.1f altitude:-INFINITY travelHeight:nil]) {
            simd_float2 motion=side*(float)-sign;
            BOOL laneClear=YES;
            for(int step=1;step<=12;step++) {
                simd_float2 q=center+motion*step;
                if(![city contains:q margin:1.1f] ||
                    [city blocks:q radius:1.0f altitude:-INFINITY travelHeight:nil]){laneClear=NO;break;}
            }
            if(laneClear){*crossing=dir;*approach=motion;return YES;}
        }
    }
    return NO;
}

static HPerson *FindTrafficCrossing(LCCityMap *city,HWalkNetwork *network,NSArray<HPerson *> *people,
                                    simd_float2 *crossing,simd_float2 *approach) {
    // Prefer a crossing in the live population's actual future trip.
    // Place a fixture walker at one of its own green crossing waypoints
    // instead of waiting for a particular traffic phase/arrival by chance.
    for(HPerson *p in people) {
        HPatrol *path=p.patrol;
        NSDictionary<NSNumber *,id<HSignal>> *gates=[p.agenda valueForKey:@"gates"];
        for(NSNumber *key in gates) {
            NSUInteger i=key.unsignedIntegerValue;
            id<HSignal> signal=gates[key];
            if(!i || i>=path.route.count || ![signal allowsWalkingAt:0])continue;
            simd_float2 start=HVec(path.route[i-1]),delta=HVec(path.route[i])-start;
            if(!TrafficCrossingApproach(city,start,delta,crossing,approach))continue;
            p.position=start;p.yaw=HBearing(*crossing);p.speed=0;
            path.next=i;path.crossing=signal;path.waiting=YES;
            return p;
        }
    }
    // A changed district may seed no such future trip at launch. Use an
    // actual surveyed zebra (including its original signal and waypoints),
    // never fabricated route points or a synthetic traffic signal.
    for(NSInteger i=0;i<city.walkCount;i++) {
        id<HSignal> signal=[city crossing:i];
        if(!signal||![signal allowsWalkingAt:0])continue;
        NSArray<NSValue *> *points=[city walkPoints:i];
        NSUInteger end=points.count/2;
        if(end<2)continue;
        simd_float2 start=HVec(points.firstObject),delta=HVec(points[1])-start;
        if(!TrafficCrossingApproach(city,start,delta,crossing,approach))continue;
        HPerson *fixture=Person(@"surveyed-crossing-fixture",start,HBearing(*crossing),@"local");
        HWalkAgenda *agenda=[HWalkAgenda new];
        [agenda setValue:network forKey:@"network"];
        [agenda setValue:@(-1) forKey:@"retreat"];
        [agenda setValue:@{@1:signal} forKey:@"gates"];
        fixture.agenda=agenda;
        HPatrol *path=[HPatrol new];
        path.route=[points subarrayWithRange:NSMakeRange(0,end+1)];
        path.next=1;path.speed=1.5;path.crossing=signal;path.waiting=YES;
        fixture.patrol=path;
        return fixture;
    }
    HCheck(NO);
    return nil;
}

// Use actual lane/sidewalk intersections, not a car placed at an
// arbitrary curb offset. Both route indices can change in a map recook.
static float Cross2(simd_float2 a,simd_float2 b) { return a.x*b.y-a.y*b.x; }

static BOOL CrossSegments(simd_float2 a,simd_float2 b,simd_float2 c,simd_float2 d,simd_float2 *hit) {
    simd_float2 u=b-a,v=d-c;
    float cross=Cross2(u,v);
    if(fabsf(cross)<.00001f)return NO;
    float t=Cross2(c-a,v)/cross,s=Cross2(c-a,u)/cross;
    if(t<0||t>1||s<0||s>1)return NO;
    *hit=a+t*u;
    return YES;
}

static simd_float2 BackFromIntersection(NSArray<NSValue *> *path,NSUInteger segment,
                                         simd_float2 hit,float distance,NSUInteger *next) {
    simd_float2 at=hit;
    for(NSInteger j=segment;j>=0;--j) {
        simd_float2 earlier=HVec(path[j]);
        float length=simd_distance(earlier,at);
        if(length>=distance) {
            *next=(NSUInteger)j+1;
            return at+(earlier-at)*(distance/length);
        }
        distance-=length;at=earlier;
    }
    *next=1;
    return at;
}

static void CheckRealLaneCrossing(void) {
    HWorld *world=HTestWorld();
    LCCityMap *city=(LCCityMap *)world.city;
    if(!city.hasSignals)return;
    const simd_float2 site={-243.133f,11.1f};
    NSArray<NSValue *> *zebra=nil,*lane=nil;
    id<HSignal> signal=nil;
    NSInteger flow=-1;
    NSUInteger zebraSegment=0,laneSegment=0;
    simd_float2 intersection=0;
    float best=2;
    for(NSDictionary *junction in city.signals) for(NSNumber *walkID in junction[@"walks"]) {
        NSInteger w=walkID.integerValue;
        id<HSignal> light=[city crossing:w];
        if(![light allowsWalkingAt:0])continue;
        NSArray<NSValue *> *points=[city walkPoints:w];
        NSUInteger end=points.count/2;
        if(!end || simd_distance(HVec(points.firstObject),site)>30)continue;
        for(NSUInteger i=0;i<end;++i) {
            simd_float2 a=HVec(points[i]),b=HVec(points[i+1]);
            if((b-a).x>=0 || simd_distance(a,site)>8)continue;
            for(NSDictionary *stop in junction[@"stops"]) {
                NSInteger f=[stop[@"flow"] integerValue];
                NSArray<NSValue *> *road=[city flowPoints:f];
                for(NSUInteger j=0;j+1<road.count;++j) {
                    simd_float2 c=HVec(road[j]),d=HVec(road[j+1]),hit;
                    if((d-c).y>=0 || simd_distance(c,site)>20)continue;
                    if(!CrossSegments(a,b,c,d,&hit))continue;
                    float gap=simd_distance(hit,site);
                    if(gap>=best)continue;
                    best=gap;intersection=hit;zebra=[points subarrayWithRange:NSMakeRange(0,end+1)];
                    zebraSegment=i;lane=road;laneSegment=j;flow=f;signal=light;
                }
            }
        }
    }
    HCheck(zebra && lane && signal && flow>=0);
    NSUInteger pedNext=0,carNext=0;
    simd_float2 pedStart=BackFromIntersection(zebra,zebraSegment,intersection,1.25f,&pedNext);
    simd_float2 carStart=BackFromIntersection(lane,laneSegment,intersection,4.4f,&carNext);
    HCheck(simd_distance(pedStart,intersection)>1.2f && simd_distance(carStart,intersection)>4.3f);
    HPerson *walker=Person(@"real-lane-crossing",pedStart,HBearing(HVec(zebra[pedNext])-pedStart),@"local");
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];
    HWalkAgenda *agenda=[HWalkAgenda new];
    [agenda setValue:network forKey:@"network"];[agenda setValue:@(-1) forKey:@"retreat"];
    walker.agenda=agenda;
    HPatrol *walk=[HPatrol new];
    walk.route=zebra;walk.next=pedNext;walk.speed=1.5;
    walk.crossing=signal;walk.waiting=NO; // already committed to the green zebra
    walker.patrol=walk;
    HCar *car=Car(@"real-lane-hazard",carStart,HBearing(HVec(lane[carNext])-carStart),1);
    car.speed=8;
    HPatrol *drive=[HPatrol new];drive.route=lane;drive.next=carNext;drive.speed=8;drive.flow=@(flow);
    car.patrol=drive;
    world.cars=@[car];world.npcs=@[walker];
    float minGap=INFINITY;
    BOOL crossed=NO,stopped=NO;
    for(int i=1;i<=600;++i) {
        Tick(world,(HarborInput){0});
        minGap=fminf(minGap,[car bodySignedDistanceTo:walker.position]);
        stopped|=car.speed<.2f;
        if(walker.position.x<intersection.x-2.f && simd_distance(car.position,carStart)>6){crossed=YES;break;}
    }
    HCheck(crossed && stopped && minGap>=.24f);
    printf("PASS: actual flow %ld yields on its green pedestrian zebra and both resume naturally; min body gap %.2fm.\n",(long)flow,minGap);
}

void HCheckPedestrianTrafficWorld(void) {
    // Select a real authored crosswalk from the active native pedestrian
    // graph. The fixture uses a real car, patrol, physics and world tick.
    HWorld *world=HTestWorld();
    LCCityMap *city=(LCCityMap *)world.city;
    if(!city.pedestrianNetwork)return;
    simd_float2 spawn=world.player.position;
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];
    NSMutableArray<HPerson *> *people=[NSMutableArray array];
    [network populate:people near:spawn initial:YES time:0];
    simd_float2 approach=0,crossing=0;
    HPerson *walker=FindTrafficCrossing(city,network,people,&crossing,&approach);
    [people removeAllObjects];[people addObject:walker];
    HPatrol *route=walker.patrol;
    NSInteger next=route.next;
    simd_float2 start=walker.position;
    float facing=walker.yaw,speed=walker.speed;
    // Before: the legacy direct agenda update receives no car state and
    // starts to cross as soon as the signal allows, even with a conflict.
    HCheck([route.crossing allowsWalkingAt:0]);
    [walker update:dt near:world.player time:0];
    HCheck(simd_distance(start,walker.position)>.001f && route.next==next);
    walker.position=start;walker.yaw=facing;walker.speed=speed;route.waiting=YES;
    HCar *car=Car(@"approaching-cross-traffic",start+crossing*1.45f-approach*4.4f,HBearing(approach),1);
    car.speed=8;
    HPatrol *drive=[HPatrol new];
    drive.route=@[HBox(car.position),HBox(car.position+approach*14)];drive.next=1;drive.speed=8;
    car.patrol=drive;
    world.cars=@[car];
    world.npcs=@[walker];
    Tick(world,(HarborInput){0});
    HCheck(simd_equal(walker.position,start) && walker.speed==0 && walker.patrol==route && route.next==next);
    HCheck(world.cars.firstObject==car && car.speed>0);
    simd_float2 previous=car.position;
    for(int i=0;i<6;++i) Tick(world,(HarborInput){0});
    HCheck(simd_distance(previous,car.position)>.1f);
    HCheck(simd_equal(walker.position,start));
    world.cars=@[];
    for(int i=0;i<150;++i) {
        Tick(world,(HarborInput){0});
        if(simd_distance(start,walker.position)>.15f)break;
    }
    HCheck(simd_distance(start,walker.position)>.15f && walker.patrol==route);
    puts("PASS: actual surveyed crossing, native approaching car advances, pedestrian waits and resumes the same route when passage clears.");
    CheckRealLaneCrossing();
}

static void CheckPedestrianTrafficBudget(void) {
    HWorld *world=HTestWorld();
    NSArray<HCar *> *fleet=world.cars;
    NSArray<HPerson *> *people=world.npcs;
    if(!fleet.count || !people.count)return;
    HCarObstacle *cars=calloc(fleet.count,sizeof(*cars));
    int *links=calloc(fleet.count,sizeof(*links));
    HCheck(cars && links);
    int walkerLinks[1];
    HTrafficIndex index;
    HTrafficSnapshot snapshot={.cars=cars,.carCount=fleet.count,
        .gradeCity=world.city.hasGradeTraffic?world.city:nil};
    NSUInteger checks=0,hits=0;
    CFAbsoluteTime before=CFAbsoluteTimeGetCurrent();
    for(int tick=0;tick<120;++tick) {
        for(NSUInteger i=0;i<fleet.count;++i) {
            HCar *car=fleet[i];
            cars[i]=(HCarObstacle){car.position,car.model.halfSize,car,
                car.travelHeight?car.travelHeight.floatValue:NAN};
        }
        HIndexTraffic(&index,snapshot,links,walkerLinks);
        for(HPerson *person in people) {
            if(!person.agenda||!person.patrol)continue;
            simd_float2 p=person.position,dir=HForward(person.yaw),hazard;
            hits+=HWalkTrafficHazard(&index,snapshot,p,p+dir*.025f,NAN,person.patrol.waiting,&hazard);
            checks++;
        }
    }
    printf("Pedestrian traffic local query: %lu initial cars, %lu walkers, %lu queries/120 snapshots, %lu hits, %.3f ms/snapshot (CPU only).\n",
           (unsigned long)fleet.count,(unsigned long)people.count,(unsigned long)checks,(unsigned long)hits,
           (CFAbsoluteTimeGetCurrent()-before)*1000/120);
    if(world.city.pedestrianNetwork) {
        HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:world.city.pedestrianNetwork city:world.city];
        NSMutableArray<HPerson *> *walkers=[NSMutableArray array];
        [network populate:walkers near:world.player.position initial:YES time:0];
        simd_float2 crossing,approach;
        HPerson *walker=FindTrafficCrossing((LCCityMap *)world.city,network,walkers,&crossing,&approach);
        HCar *car=Car(@"fixture-crossing",walker.position+crossing*1.45f-approach*4.4f,HBearing(approach),1);
        car.speed=8;
        HCarObstacle obstacle={car.position,car.model.halfSize,car,NAN};
        HTrafficSnapshot sample={.cars=&obstacle,.carCount=1};
        int one[1],none[1];HTrafficIndex small;
        HIndexTraffic(&small,sample,one,none);
        simd_float2 hazard;
        HCheck(HWalkTrafficHazard(&small,sample,walker.position,walker.position+crossing*.025f,NAN,YES,&hazard));
    }
    free(cars);free(links);
}

void HCheckPedestrianTraffic(void) {
    CheckPedestrianVehicleHazards();
    CheckPedestrianYieldContinuity();
    CheckPersistentPedestrianDetour();
    CheckCrowdPassing();
    CheckPedestrianTrafficBudget();
}

void HCheckPedestrians(void) {
    HCheckPedestrianTraffic();
    HCheckCivilianVehicles();
    HCheckPedestrianTrafficWorld();
    CheckPurposefulCrowd();
    CheckNeighborhoodArrivals();
    CheckCharacterModels();
    CheckCharacterPlayback();
    CheckVisibility();
    CheckTurns();
    CheckThroughTraffic();
    CheckSignals();
    HCheckPlayer();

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

    // A real low-speed contact may precede the qualifying running bump;
    // sustained overlap must not replay the same reaction every frame.
    HPerson *listener=Person(@"listener",0,0,@"local");
    HPerson *runner=Person(@"runner",LC2(0,-.8f),0,@"player");
    runner.speed=1.5f;
    [listener update:dt near:runner time:0];
    HCheck(listener.reaction==HReactionNone && !listener.bumpedByPlayerInContact);
    runner.speed=4;
    [listener update:dt near:runner time:dt];
    HCheck(listener.reaction==HReactionBumped && listener.bumpedByPlayerInContact);
    for(int i=1;i<=70;i++) [listener update:dt near:runner time:(i+1)*dt];
    HCheck(listener.reaction==HReactionNone && listener.bumpedByPlayerInContact);
    runner.speed=0;
    [listener update:dt near:runner time:2];
    runner.speed=4;
    [listener update:dt near:runner time:2+dt];
    HCheck(listener.reaction==HReactionNone);
    runner.position=LC2(0,-2);
    [listener update:dt near:runner time:2+2*dt];
    HCheck(!listener.bumpedByPlayerInContact);
    runner.position=LC2(0,-.8f);
    [listener update:dt near:runner time:2+3*dt];
    HCheck(listener.reaction==HReactionBumped);

    HWorld *bump = HTestWorld();
    HPerson *contact = Person(@"eight-ball",(simd_float2){-120,58},0,@"local");
    bump.npcs = @[contact];
    bump.cars = @[];
    bump.cameraYaw = bump.player.yaw = M_PI;
    bump.player.position = contact.position+(simd_float2){0,-2.5f};
    HarborInput run = {.move={0,1}};
    BOOL reached=NO;
    for(int i=0;i<60;++i) {
        Tick(bump,run);
        if(contact.reaction==HReactionBumped){reached=YES;break;}
        HCheck(simd_distance(contact.position,bump.player.position)>=1.05f || bump.player.gait!=HGaitRun);
    }
    HCheck(reached && bump.player.gait==HGaitRun && simd_distance(contact.position,bump.player.position)<1.05f);
    float elapsed = contact.reactionElapsed;
    Tick(bump,run);
    HCheck(contact.reactionElapsed > elapsed);

    HWorld *close=HTestWorld();
    HPerson *nearby=Person(@"eight-ball",(simd_float2){-120,58},0,@"local");
    close.npcs=@[nearby];close.cars=@[];
    close.cameraYaw=close.player.yaw=M_PI;
    close.player.position=nearby.position+LC2(0,-.9f);
    for(int i=0;i<8;i++) Tick(close,(HarborInput){.move={0,.12f}});
    HCheck(nearby.reaction==HReactionNone && close.player.gait==HGaitWalk &&
           simd_distance(nearby.position,close.player.position)<1.05f);
    for(int i=0;i<10 && nearby.reaction==HReactionNone;i++)Tick(close,run);
    HCheck(nearby.reaction==HReactionBumped && close.player.gait==HGaitRun &&
           nearby.bumpedByPlayerInContact);
    puts("PASS: pedestrian objectives survive reactions and array reordering; talk and run-in reactions resolve in simulation.");
}
