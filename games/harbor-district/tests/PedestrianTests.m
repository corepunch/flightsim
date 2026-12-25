#import "Checks.h"
#import "../cgame/HAction.h"
static BOOL ActualCrowdBlocked(LCCityMap *map,HPerson *p);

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

static void CheckFittedDoorGeometry(NSArray<HCarTracks *> *tracks) {
    NSError *error=nil;
    NSArray *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:&error];
    HCheck(models.count==11);
    for(HCarModel *model in models) {
        HCar *car=[[HCar alloc]initWithID:model.identifier position:LC2(0,0) yaw:0 style:0 model:model];
        HCarTracks *left=[tracks[HCarSideLeft] fittedTo:model],*right=[tracks[HCarSideRight] fittedTo:model];
        HCheck(left.frameCount==36&&right.frameCount==48);
        HCheck(simd_distance(left.seat.offset,(simd_float2){model.seat.x,model.seat.z})<.0001f);
        HCheck(simd_equal(left.seat.offset,right.seat.offset)&&left.seat.seatBlend==1&&right.seat.seatBlend==1);
        HCheck(fabsf(left.seat.lift-model.seatLift)<.0001f);
        simd_float2 closed=[model doorGripAtOpening:0]-[HCarModel.sedan doorGripAtOpening:0];
        HCheck(simd_distance(left.stance,tracks[HCarSideLeft].stance+closed)<.0001f);
        for(NSUInteger i=0;i<36;++i) {
            HCarSample raw=[tracks[HCarSideLeft] frame:i],a=[left frame:i],b=[right frame:i];
            float t=HClamp((raw.offset.x-tracks[HCarSideLeft].stance.x)/
                           (tracks[HCarSideLeft].seat.offset.x-tracks[HCarSideLeft].stance.x),0,1);
            simd_float2 grip=[model doorGripAtOpening:raw.opening]-[HCarModel.sedan doorGripAtOpening:raw.opening];
            simd_float2 seat=(simd_float2){model.seat.x,model.seat.z}-tracks[HCarSideLeft].seat.offset;
            HCheck(simd_distance(a.offset,raw.offset+grip*(1-t)+seat*t)<.0001f);
            HCheck(simd_distance(b.offset,a.offset*(simd_float2){-1,1})<.0001f);
            HCheck(a.opening==raw.opening&&a.seatBlend==t&&fabsf(a.lift-model.seatLift*t)<.0001f);
        }
        // The outer swing now includes a real step around the trailing
        // edge. A blocker there must reject entry even with clear stance.
        simd_float2 blocked=[car worldPoint:[left frame:11].offset];
        HCheck([left doorClearOn:car free:^BOOL(simd_float2 p){return YES;}]);
        HCheck(![left doorClearOn:car free:^BOOL(simd_float2 p){return simd_distance(p,blocked)>.10f;}]);
    }
    puts("PASS: actual fitted rotating pulls, mirror paths and visual seat support in all eleven vehicles.");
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
            HCheck(!world.driverPose.seated && HCharacterActionForVehiclePose(world.driverPose,car.model).kind==HCharacterActionEnter);
            HCheck(simd_distance(world.player.position,[car worldPoint:sample.offset]) < 0.001);
            HCheck(fabsf(HShortAngle(world.player.yaw-car.yaw-M_PI_2)) < 0.001);
            opened |= sample.opening == 1;
            closed |= opened && sample.opening == 0;
        }
        Tick(world,disruptive);
    }
    HCheck(opened && closed && world.currentCar && simd_equal(world.currentCar.position,parkedPosition));
    HCheck(world.driverPose.seated && world.driverPose.progress == 1 && world.driverPose.sample.opening == 0);
    HCheck(HCharacterActionForVehiclePose(world.driverPose,car.model).kind==HCharacterActionSeatDriver);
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
        HCheck(pose && !pose.seated && pose.direction == HCarExit && pose.progress > elapsed);
        HCheck(HCharacterActionForVehiclePose(pose,car.model).kind==HCharacterActionExit && fabsf(HCharacterActionForVehiclePose(pose,car.model).progress-(1-pose.progress))<1e-6);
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
            HCheck(!pose.seated && pose.side == HCarSideRight && pose.direction == HCarEntry);
            HCheck(HCharacterActionForVehiclePose(pose,car.model).anchor==HCharacterAnchorDoorRight);
            HCheck(fabsf(HShortAngle(world.player.yaw-car.yaw+M_PI_2)) < 0.001);
            passengerOpened |= pose.sample.opening == 1;
        }
        Tick(world,(HarborInput){0});
    }
    HCheck(passengerOpened && [world.occupiedCar isEqual:car.identifier]);
    HCheck(world.driverPose.seated && HCharacterActionForVehiclePose(world.driverPose,car.model).anchor==HCharacterAnchorSeat);
    HCarSample seat = world.driverPose.sample, expected = leftTrack.seat;
    HCheck(simd_equal(seat.offset,expected.offset) && seat.opening == expected.opening && seat.lift == expected.lift && seat.seatBlend==1 && expected.seatBlend==1);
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
    HCheck(idle.speed == 0 && idle.blendFactor == 1);
    // Idle has an explicit simulation-owned sample just like walk and run.
    [actor apply:person driverTake:nil progress:0 dt:.1];
    double idleBefore=idle.animation.timeOffset;
    [actor apply:person driverTake:nil progress:0 dt:.2];
    HCheck(fabs(remainder(idle.animation.timeOffset-idleBefore,idle.animation.duration)-.2)<1e-6);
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
        HCheck(model.skeleton.animationKeys.count==1 && fabs(Motion(model,HCarEntryTake(HCarSideLeft)).animation.timeOffset-35.0/30*.75)<.001);
    }
    for(NSString *profile in HVehicleEntryProfiles()) {
        HSkinnedPerson *fit=[HSkinnedPerson make:@"player"];HCheck(fit);
        for(HCarSide side=HCarSideLeft;side<=HCarSideRight;++side) {
            NSString *entry=HVehicleTake(HCarEntryTake(side),profile);
            NSString *exitTake=HVehicleTake(HCarExitTake(side),profile);
            [fit apply:nil driverTake:entry progress:1 dt:.2];
            SCNAnimation *clip=Motion(fit,entry).animation;
            HCheck(fabs(clip.duration-(side==HCarSideLeft?35.:47.)/30)<.001);
            HCheck(fabs(clip.timeOffset-clip.duration)<.001);
            [fit apply:nil driverTake:exitTake progress:.25 dt:0];
            HCheck(fit.skeleton.animationKeys.count==1 && fabs(clip.timeOffset-clip.duration*.75)<.001);
            HCheck(![fit.skeleton animationPlayerForKey:[@"Harbor:locomotion:" stringByAppendingString:exitTake]]);
        }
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
    SCNAnimation *exit = Motion(actor, HCarEntryTake(HCarSideRight)).animation;
    HCheck(actor.skeleton.animationKeys.count == 1 && fabs(exit.timeOffset - exit.duration * .75) < .001);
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
@property(nonatomic) BOOL immutableWalk, blockedWalk, blockedSide;
@property(nonatomic) NSUInteger walkChecks;
@end
@implementation HDetourCityFixture
- (simd_float2)low { return LC2(-20,-20); }
- (simd_float2)high { return LC2(20,20); }
- (NSInteger)walkCount { return 0; }
- (BOOL)contains:(simd_float2)p margin:(float)m { return fabsf(p.x)+m<20&&fabsf(p.y)+m<20; }
- (float)surface:(simd_float2)p from:(NSNumber *)h { (void)p;(void)h;return 0; }
- (BOOL)staticWalkCollision { return self.immutableWalk; }
- (BOOL)blocks:(simd_float2)p radius:(float)r altitude:(float)y travelHeight:(NSNumber *)h {
    (void)r;(void)y;(void)h;self.walkChecks++;
    return p.x>3.5f&&p.x<6.5f&&
        ((self.blockedWalk&&fabsf(p.y)<1)||(self.blockedSide&&p.y>.3f&&p.y<1));
}
@end

static void DetourWord(NSMutableData *data,uint32_t value) {
    value=CFSwapInt32HostToLittle(value);[data appendBytes:&value length:4];
}

static NSDictionary *VisitorFixture(int mode){
    BOOL tail=mode!=0;uint32_t n=tail?5:3,e=tail?(mode==3?5:mode==8?3:4):2,p=tail?1:0;
    NSMutableData *raw=[NSMutableData dataWithBytes:"PWN1" length:4];DetourWord(raw,n);DetourWord(raw,e);DetourWord(raw,p);
    simd_float2 points[]={LC2(0,0),LC2(4,0),LC2(8,0),LC2(4,4),LC2(4,8)};
    for(uint32_t i=0;i<n;++i)for(int j=0;j<2;++j){float f=points[i][j];uint32_t bits;memcpy(&bits,&f,4);DetourWord(raw,bits);}
    const int edges[][2]={{0,1},{1,2},{1,3},{3,4},{4,2}};
    for(uint32_t i=0;i<e;++i){int j=mode==8&&i==2?3:i;DetourWord(raw,edges[j][0]);DetourWord(raw,edges[j][1]);DetourWord(raw,UINT32_MAX);uint8_t flags=0;[raw appendBytes:&flags length:1];}
    uint8_t kind=mode==4?HWalkWork:mode==9?HWalkTransit:HWalkPark;
    if(tail){DetourWord(raw,4);[raw appendBytes:&kind length:1];}
    uint32_t stamp=2166136261u;const uint8_t *bytes=raw.bytes;
    for(NSUInteger i=0;i<raw.length;++i)stamp=(stamp^bytes[i])*16777619u;
    NSData *encoded=[raw compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(encoded);
    NSMutableDictionary *d=[@{@"packed":[encoded base64EncodedStringWithOptions:0],@"randomIdentity":@"spatial-mm-v1"} mutableCopy];
    if(mode!=6)d[@"dwell"]=@{@"version":@1,@"anchors":tail&&mode!=3?@[@[@4,@(kind),@5,@8]]:@[]};
    // Mode7 is the legacy public graph without an explicit visitor
    // extension. Compatibility is deliberate; only the declared new
    // visitor tail is excluded from resident origin selection.
    if(tail&&mode!=7)d[@"visitOnly"]=@{@"version":@1,@"first":mode==5?@2:@3,@"end":@5,@"sourceStamp":@(stamp+(mode==2?1:0))};
    return d;
}
static void CheckVisitorTailOrigins(void){
    NSArray *origin=nil;
    for(int mode=0;mode<10;++mode){
        HWalkNetwork *net=[[HWalkNetwork alloc]initWithData:VisitorFixture(mode) city:(id<HCity>)[HDetourCityFixture new]];
        if(mode==0||mode==1||mode==7){
            HCheck(net);NSArray *seeds=[net valueForKey:@"seeds"];
            HCheck(seeds.count==(mode==7?5:3));
            if(mode==0)origin=seeds;
            if(mode==1)HCheck([origin isEqualToArray:seeds]);
        }else HCheck(!net);
    }
    puts("PASS: genuine public visitor-only append preserves every original resident address; stale, malformed, transit/work, isolated or through-shortcut extensions fail closed.");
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

static void CheckRetreatBlockAge(void) {
    // A real yielding walker on a narrow surveyed strip is blocked from
    // retreating by a following body. Neither collision nor goal changes;
    // the previously frozen retreat timer now reaches its retry threshold.
    HWalkNetwork *network=DetourNetworkLanes(NO,0);HCheck(network);
    HPerson *walker=DetourWalker(network),*front=Person(@"retreat-front",LC2(4.7f,0),-M_PI_2,@"local"),
            *behind=Person(@"retreat-behind",LC2(3.35f,0),M_PI_2,@"local");
    walker.position=LC2(4,0);walker.yaw=HBearing(LC2(-1,0));
    [walker.agenda setValue:@0 forKey:@"retreat"];[walker.agenda setValue:front forKey:@"yieldTo"];
    [walker.agenda setValue:@.867f forKey:@"blockedAge"];
    NSMutableArray *people=[NSMutableArray arrayWithObjects:walker,front,behind,nil];
    [network setValue:people forKey:@"activePeople"];
    HPatrol *path=walker.patrol;
    for(int i=1;i<=90;++i){
        [walker followObjective:dt time:i*dt];
        HCheck(simd_equal(walker.position,LC2(4,0))&&walker.patrol==path&&walker.agenda.completedTrips==0);
        HCheck(simd_distance(walker.position,behind.position)>=.639f);
    }
    HCheck([[walker.agenda valueForKey:@"blockedAge"] floatValue]>1.5f);
    [people removeObject:behind];[people removeObject:front];
    for(int i=91;i<=2400&&!walker.agenda.completedTrips;++i){
        simd_float2 before=walker.position;[walker followObjective:dt time:i*dt];
        HCheck(simd_distance(before,walker.position)<=1.501f*dt);
    }
    HCheck(walker.agenda.completedTrips==1&&simd_distance(walker.position,LC2(10,8))<.04f&&
           [[walker.agenda valueForKey:@"goal"] integerValue]==2);
    puts("PASS: body-blocked retreat ages/retries safely, then genuinely completes its unchanged destination.");
}

// These are test-only declarations of the existing native graph methods;
// neither the production game nor UI depends on the packed graph internals.

@interface HWalkNetwork (DwellFixture)
- (float)dwellForNode:(NSInteger)node kind:(HWalkPlace)kind seed:(NSInteger)seed trips:(NSUInteger)trips facing:(float *)facing;
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt;
- (void)retire:(HPerson *)person time:(float)time;
- (HRemoteWalker)state:(NSNumber *)seed time:(float)time;
@end

static NSDictionary *DwellGraph(id dwell) {
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];
    DetourWord(data,4);DetourWord(data,3);DetourWord(data,2);
    simd_float2 points[]={LC2(0,0),LC2(10,0),LC2(10,8),LC2(0,8)};
    for(int i=0;i<4;i++)for(int axis=0;axis<2;axis++) {
        float f=points[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(data,bits);
    }
    const int edges[][2]={{0,1},{1,2},{0,3}};
    uint8_t lanes=0;
    for(int i=0;i<3;i++){DetourWord(data,edges[i][0]);DetourWord(data,edges[i][1]);DetourWord(data,UINT32_MAX);[data appendBytes:&lanes length:1];}
    uint8_t park=HWalkPark,transit=HWalkTransit;
    DetourWord(data,2);[data appendBytes:&park length:1];
    DetourWord(data,1);[data appendBytes:&transit length:1];
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    NSMutableDictionary *result=[@{@"packed":[encoded base64EncodedStringWithOptions:0]} mutableCopy];
    if(dwell)result[@"dwell"]=dwell;
    return result;
}

static void CheckPlaceDwell(void) {
    NSDictionary *valid=@{@"version":@1,@"anchors":@[@[@2,@(HWalkPark),@12,@8]]};
    HDetourCityFixture *city=[HDetourCityFixture new];
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:DwellGraph(valid) city:(id<HCity>)city];
    HCheck(network);
    float facing=0;
    float duration=[network dwellForNode:2 kind:HWalkPark seed:42 trips:1 facing:&facing];
    HCheck(duration>=20&&duration<=33&&fabsf(HShortAngle(facing-M_PI_2))<.001f);
    HCheck([network dwellForNode:1 kind:HWalkTransit seed:42 trips:1 facing:NULL]==0);
    // Present but malformed metadata must not enable an unsafe stationary visit.
    NSArray *invalid=@[
        @{@"version":@2,@"anchors":@[]},
        @{@"version":@1,@"anchors":@[@[@1,@(HWalkTransit),@12,@0]]},
        @{@"version":@1,@"anchors":@[@[@2,@(HWalkShop),@12,@8]]},
        @{@"version":@1,@"anchors":@[@[@2,@(HWalkPark),@10,@8]]},
        @{@"version":@1,@"anchors":@[@[@2,@(HWalkPark),@12,@8],@[@2,@(HWalkPark),@11,@8]]}
    ];
    for(id bad in invalid)HCheck(![[HWalkNetwork alloc]initWithData:DwellGraph(bad) city:(id<HCity>)city]);
    HWalkNetwork *legacy=[[HWalkNetwork alloc]initWithData:DwellGraph(nil) city:(id<HCity>)city];
    float legacyWait=[legacy dwellForNode:2 kind:HWalkPark seed:42 trips:1 facing:NULL];
    HCheck(legacy&&[legacy dwellForNode:1 kind:HWalkTransit seed:42 trips:1 facing:NULL]==0&&legacyWait>=5&&legacyWait<=9);

    HPerson *walker=DetourWalker(network);[walker.agenda setValue:@(HWalkPark) forKey:@"destination"];
    float arrival=0;
    for(int i=1;i<=1800&&walker.agenda.completedTrips==0;++i) {
        arrival=i*dt;[walker followObjective:dt time:arrival];
    }
    HCheck(walker.agenda.completedTrips==1 && simd_distance(walker.position,LC2(10,8))<.04f);
    HCheck(fabsf(walker.agenda.dwellUntil-arrival-duration)<.001f);
    simd_float2 standing=walker.position;
    for(int i=1;i<=240;++i)[walker followObjective:dt time:arrival+i*dt];
    HCheck(simd_equal(walker.position,standing)&&walker.speed==0&&fabsf(HShortAngle(walker.yaw-facing))<.08f);
    // One park-specific glance, then back toward the genuine focal point.
    for(float t=arrival+4;t<arrival+duration*.55f;t+=dt)[walker followObjective:dt time:t];
    HCheck(fabsf(HShortAngle(walker.yaw-facing))>.5f&&simd_equal(walker.position,standing));
    for(float t=arrival+duration*.55f;t<arrival+duration*.92f;t+=dt)[walker followObjective:dt time:t];
    HCheck(fabsf(HShortAngle(walker.yaw-facing))<.08f&&simd_equal(walker.position,standing));

    // A real through-node arrival never turns into a prolonged idle.
    HPerson *through=DetourWalker(network);
    [through.agenda setValue:@1 forKey:@"goal"];
    [through.agenda setValue:@(HWalkTransit) forKey:@"destination"];
    [through.agenda setValue:@{@1:@1} forKey:@"nodesAt"];
    through.patrol.route=@[HBox(0),HBox(LC2(10,0))];
    float throughArrival=0;
    for(int i=1;i<=1800&&through.agenda.completedTrips==0;++i) {
        throughArrival=i*dt;[through followObjective:dt time:throughArrival];
    }
    HCheck(through.agenda.completedTrips==1&&fabsf(through.agenda.dwellUntil-throughArrival)<.001f);

    // Remote walkers finish analytically. The same seed/typed stop/trip
    // must use exactly the same duration, without creating a new identity.
    HPerson *remote=DetourWalker(network);[remote.agenda setValue:@(HWalkPark) forKey:@"destination"];
    [network retire:remote time:0];
    HRemoteWalker latent=[network state:@42 time:10.1f]; // 15m at 1.5m/s
    HCheck(latent.node==2&&latent.trips==1&&!latent.pending&&latent.dwelling&&latent.visiting&&
           fabsf(latent.arrival-10-duration)<.001f);
    latent=[network state:@42 time:10+duration+.01f];
    HCheck(!latent.dwelling&&!latent.visiting&&latent.node==2&&latent.trips==1);
    puts("PASS: genuine place-specific arrival/facing and one glance, no through-path dwell; latent and active duration identical; malformed anchors rejected.");
}

static void CheckWalkCollisionProofCache(void) {
    for(int mode=0;mode<2;++mode) {
        HDetourCityFixture *city=[HDetourCityFixture new];city.immutableWalk=mode;
        HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:DwellGraph(nil) city:(id<HCity>)city];
        NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
        NSArray *first=[network path:0 to:2 gates:gates nodesAt:nodes];
        HCheck(first.count&&city.walkChecks>0);
        NSUInteger checks=city.walkChecks;
        [gates removeAllObjects];[nodes removeAllObjects];
        NSArray *second=[network path:0 to:2 gates:gates nodesAt:nodes];
        HCheck([first isEqual:second]);
        if(mode)HCheck(city.walkChecks==checks);
        else {
            HCheck(city.walkChecks>checks);
            city.blockedWalk=YES;
            [gates removeAllObjects];[nodes removeAllObjects];
            HCheck(![network path:0 to:2 gates:gates nodesAt:nodes]);
        }
    }
    puts("PASS: immutable surveyed walk proof reuses exact route; mutable collision reader revalidates and rejects new obstruction.");
}

// A failed lateral geometry proof must retry the identical graph
// centreline without repeating A*. A disconnected-by-detour search
// must still fail, without attempting any unproved geometric shortcut.
@interface HWalkNetwork (SearchReuseFixture)
- (BOOL)searchFrom:(int)from to:(int)goal avoid:(simd_int2)avoid;
- (NSArray<NSValue *> *)geometryFrom:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt lanes:(BOOL)lanes;
- (NSArray<NSValue *> *)path:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt avoid:(simd_int2)avoid;
@end
@interface HSearchCountNetwork : HWalkNetwork
@property(nonatomic) NSUInteger searches,geometries;
@end
@implementation HSearchCountNetwork
- (BOOL)searchFrom:(int)from to:(int)goal avoid:(simd_int2)avoid {
    self.searches++;
    return [super searchFrom:from to:goal avoid:avoid];
}
- (NSArray<NSValue *> *)geometryFrom:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt lanes:(BOOL)lanes {
    self.geometries++;
    return [super geometryFrom:from to:goal gates:gates nodesAt:nodesAt lanes:lanes];
}
@end
static void CheckWalkSearchReuse(void) {
    NSMutableDictionary *packed=[DwellGraph(nil) mutableCopy];
    NSData *encoded=[[NSData alloc] initWithBase64EncodedString:packed[@"packed"] options:0];
    NSMutableData *raw=[[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil] mutableCopy];
    // PWN1 header + four XY pairs + first edge's 12 bytes before lanes.
    uint8_t *bytes=raw.mutableBytes;bytes[16+4*8+12]=1;
    packed[@"packed"]=[[raw compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil] base64EncodedStringWithOptions:0];
    HDetourCityFixture *city=[HDetourCityFixture new];city.blockedSide=YES;
    HSearchCountNetwork *network=[[HSearchCountNetwork alloc]initWithData:packed city:(id<HCity>)city];
    HCheck(network);
    NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
    NSArray *path=[network path:0 to:2 gates:gates nodesAt:nodes];
    NSArray *expected=@[HBox(0),HBox(LC2(10,0)),HBox(LC2(10,8))];
    HCheck([path isEqual:expected]&&network.searches==1&&network.geometries==2);
    HCheck([nodes isEqual:@{@1:@1,@2:@2}]&&!gates.count);
    NSUInteger checks=city.walkChecks;
    [nodes removeAllObjects];[gates removeAllObjects];
    HCheck(![network path:0 to:2 gates:gates nodesAt:nodes avoid:(simd_int2){0,1}]);
    HCheck(network.searches==2&&network.geometries==2&&city.walkChecks==checks&&!nodes.count&&!gates.count);
    city.blockedSide=NO;
    path=[network path:0 to:2 gates:gates nodesAt:nodes];
    HCheck(path.count>expected.count&&network.searches==3&&network.geometries==3);
    [nodes removeAllObjects];[gates removeAllObjects];
    city.blockedWalk=YES;
    HCheck(![network path:0 to:2 gates:gates nodesAt:nodes]);
    HCheck(network.searches==4&&network.geometries==5);
    // High-degree synthetic graph crosses the initial heap capacity.
    // The following query exercises the retained buffer after reset.
    NSMutableData *star=[NSMutableData dataWithBytes:"PWN1" length:4];
    DetourWord(star,301);DetourWord(star,300);DetourWord(star,0);
    simd_float2 points[301];points[0]=0;
    for(int i=1;i<=300;i++)points[i]=LC2(10*cosf(i*2*M_PI/300),10*sinf(i*2*M_PI/300));
    for(int i=0;i<=300;i++)for(int axis=0;axis<2;axis++){float f=points[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(star,bits);}
    for(int i=1;i<=300;i++){DetourWord(star,0);DetourWord(star,i);DetourWord(star,UINT32_MAX);uint8_t lanes=0;[star appendBytes:&lanes length:1];}
    city.blockedWalk=NO;
    network=[[HSearchCountNetwork alloc]initWithData:@{@"packed":[[star compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil] base64EncodedStringWithOptions:0]} city:(id<HCity>)city];
    HCheck(network);
    for(int i=1;i<=300;i+=137){
        [nodes removeAllObjects];[gates removeAllObjects];
        path=[network path:0 to:i gates:gates nodesAt:nodes];
        HCheck([path isEqual:@[HBox(0),HBox(points[i])]]&&[nodes isEqual:@{@1:@(i)}]);
    }
    puts("PASS: lateral proof retries exact same graph centreline once, no-route avoids duplicate search, blocked routes still fail, reusable queue grows safely.");
}

@interface HChoiceCityFixture : NSObject
@end
@implementation HChoiceCityFixture
- (simd_float2)low { return LC2(-256,-256); }
- (simd_float2)high { return LC2(256,256); }
- (NSInteger)walkCount { return 0; }
- (BOOL)contains:(simd_float2)p margin:(float)m { return fabsf(p.x)+m<=256&&fabsf(p.y)+m<=256; }
@end
@interface HWalkNetwork (ChoiceFixture)
- (NSInteger)choose:(HWalkPlace)kind from:(NSInteger)from seed:(uint32_t)seed focus:(const simd_float2 *)focus;
- (NSInteger)chooseStreetFrom:(NSInteger)current position:(simd_float2)position seed:(uint32_t)seed
                         focus:(const simd_float2 *)focus except:(HWalkAgenda *)excluded;
@end

static void CheckIndexedPlaceChoice(void) {
    // Two symmetric home destinations in different 128m cells. The
    // earlier packed record is deliberately visited later spatially;
    // seed20512 yields the same old hash rank for node1 and node2.
    simd_float2 points[]={LC2(0,0),LC2(-76,0),LC2(76,0),LC2(-19,0),
        LC2(-38,0),LC2(-57,0),LC2(19,0),LC2(38,0),LC2(57,0)};
    const int edges[][2]={{0,3},{3,4},{4,5},{5,1},{0,6},{6,7},{7,8},{8,2}};
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];
    DetourWord(data,9);DetourWord(data,8);DetourWord(data,2);
    for(int i=0;i<9;++i)for(int axis=0;axis<2;++axis) {
        float f=points[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(data,bits);
    }
    uint8_t zero=0;
    for(int i=0;i<8;++i){DetourWord(data,edges[i][0]);DetourWord(data,edges[i][1]);DetourWord(data,UINT32_MAX);[data appendBytes:&zero length:1];}
    DetourWord(data,2);[data appendBytes:&zero length:1];
    DetourWord(data,1);[data appendBytes:&zero length:1];
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:@{@"packed":[encoded base64EncodedStringWithOptions:0]}
                                                      city:(id<HCity>)[HChoiceCityFixture new]];
    HCheck(network&&[network choose:HWalkHome from:0 seed:20512 focus:NULL]==2);
    HPerson *actor=Person(@"choice-owner",LC2(0,0),0,@"local");
    HWalkAgenda *agenda=[HWalkAgenda new];[agenda setValue:@2 forKey:@"goal"];actor.agenda=agenda;
    NSMutableArray *people=[NSMutableArray arrayWithObject:actor];
    [network setValue:people forKey:@"activePeople"];
    HCheck([network choose:HWalkHome from:0 seed:20512 focus:NULL]==1);
    // New snapshot on every choice, never stale across changed goals.
    [agenda setValue:@1 forKey:@"goal"];
    HCheck([network choose:HWalkHome from:0 seed:20512 focus:NULL]==2);
    HPerson *another=Person(@"choice-other",LC2(0,0),0,@"local");
    HWalkAgenda *other=[HWalkAgenda new];[other setValue:@2 forKey:@"goal"];another.agenda=other;[people addObject:another];
    HCheck([network choose:HWalkHome from:0 seed:20512 focus:NULL]==-1);
    [people removeAllObjects];
    simd_float2 remote=LC2(250,250);
    HCheck([network choose:HWalkHome from:0 seed:20512 focus:&remote]==-1);
    HCheck([network choose:HWalkHome from:0 seed:20512 focus:NULL]==2);
    // Keep only the two distant symmetric candidates unoccupied;
    // all intermediate eligible graph vertices have active owners.
    for(NSNumber *node in @[@4,@5,@7,@8]) {
        HPerson *owner=Person(@"street-owner",LC2(0,0),0,@"local");
        HWalkAgenda *a=[HWalkAgenda new];[a setValue:node forKey:@"goal"];owner.agenda=a;[people addObject:owner];
    }
    HCheck([network chooseStreetFrom:0 position:LC2(0,0) seed:1172 focus:NULL except:nil]==1);
    // Excluding the choosing agenda does not free another owner's same
    // goal. Refresh the snapshot across mutations exactly as before.
    [agenda setValue:@1 forKey:@"goal"];[other setValue:@1 forKey:@"goal"];
    [people addObject:actor];[people addObject:another];
    HCheck([network chooseStreetFrom:0 position:LC2(0,0) seed:1172 focus:NULL except:agenda]==2);
    [other setValue:@2 forKey:@"goal"];
    HCheck([network chooseStreetFrom:0 position:LC2(0,0) seed:1172 focus:NULL except:agenda]==1);
    HCheck([network chooseStreetFrom:0 position:LC2(0,0) seed:1172 focus:&remote except:agenda]==-1);
    puts("PASS: typed/street spatial indexes preserve original tie order, focus eligibility and fresh occupied goals/except actor.");
}

static void CheckIndexedChoiceBounds(void) {
    // Real parser-compatible short edges, plus typed nodes on the exact
    // eligibility boundaries. Distinct near-boundary vertices connect
    // to the same ordinary chain node, not an invalid <.015m edge.
    const float targets[]={24,23.999f,155,155.001f,215,215.001f,
                           30,29.999f,125,125.001f,43,43.001f};
    const int base=12,typed=(int)(sizeof(targets)/sizeof(*targets)),count=base+typed;
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];
    DetourWord(data,count);DetourWord(data,base-1+typed);DetourWord(data,typed);
    for(int i=0;i<count;++i) {
        float point[]={i<base?i*20.f:targets[i-base],0};
        for(int axis=0;axis<2;++axis){uint32_t bits;memcpy(&bits,&point[axis],4);DetourWord(data,bits);}
    }
    uint8_t zero=0;
    for(int i=1;i<base;++i){
        DetourWord(data,i-1);DetourWord(data,i);DetourWord(data,UINT32_MAX);[data appendBytes:&zero length:1];
    }
    for(int i=0;i<typed;++i){
        DetourWord(data,(uint32_t)lroundf(targets[i]/20));DetourWord(data,base+i);DetourWord(data,UINT32_MAX);[data appendBytes:&zero length:1];
    }
    for(int i=0;i<typed;++i){DetourWord(data,base+i);[data appendBytes:&zero length:1];}
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:@{@"packed":[encoded base64EncodedStringWithOptions:0]}
                                                      city:(id<HCity>)[HChoiceCityFixture new]];
    HCheck(network);
    NSMutableArray *people=[NSMutableArray array];
    [network setValue:people forKey:@"activePeople"];
    for(int i=0;i<typed;++i){
        [people removeAllObjects];
        int candidate=base+i;
        for(int j=0;j<count;++j)if(j!=candidate){
            HPerson *owner=Person(@"boundary-owner",LC2(0,0),0,@"local");
            HWalkAgenda *agenda=[HWalkAgenda new];[agenda setValue:@(j) forKey:@"goal"];owner.agenda=agenda;[people addObject:owner];
        }
        // Typed min24, max155 without focus and max215 with eligible
        // focus entry along the same route.
        if(i<6){
            simd_float2 focus=LC2(100,0);
            HCheck([network choose:HWalkHome from:0 seed:1 focus:(i>=4?&focus:NULL)]==(i%2==0?candidate:-1));
        } else {
            // Ordinary street min30/max125; focus maximum43. Preserve
            // actual actor position independently of its graph node.
            simd_float2 focus=LC2(0,0);
            HCheck([network chooseStreetFrom:0 position:LC2(0,0) seed:1 focus:(i>=10?&focus:NULL) except:nil]==(i%2==0?candidate:-1));
        }
    }
    puts("PASS: typed 24/155/215m and street 30/125/43m eligibility boundaries remain exact.");
}

// Independent pre-index linear oracle on actual packed map data. This
// is a CPU regression/diagnostic, not a graphics frame-rate assertion.
@interface HWalkAgenda (ChoiceOracle)
@property(nonatomic,readonly) NSInteger goal;
@end
typedef struct {int node,kind;} HChoicePlace;
static uint32_t ChoiceRead(const uint8_t **p) {
    uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v);
}
static uint32_t ChoiceMix(uint32_t x) {
    x^=x>>16;x*=0x7feb352d;x^=x>>15;x*=0x846ca68b;return x^(x>>16);
}
static uint32_t ChoiceSpatialKey(simd_float2 point) {
    // Independent full-scan oracle: same documented millimetre coordinate
    // identity, not the runtime's precomputed key array.
    uint32_t x=(uint32_t)(int64_t)llround((double)point.x*1000),
             z=(uint32_t)(int64_t)llround((double)point.y*1000);
    return ChoiceMix(x^ChoiceMix(z^0x9e3779b9u));
}
static BOOL ChoiceSpatialBefore(simd_float2 a,simd_float2 b) {
    return a.x<b.x||(a.x==b.x&&a.y<b.y);
}
@interface HWalkNetwork (SpatialIdentityFixture)
- (uint32_t)randomIdentityForSeed:(NSInteger)seed;
@end
static HWalkNetwork *SpatialIdentityNetwork(const int *remap,NSString *version) {
    simd_float2 points[]={LC2(0,0),LC2(-76,0),LC2(76,0),LC2(-19,0),
        LC2(-38,0),LC2(-57,0),LC2(19,0),LC2(38,0),LC2(57,0)};
    const int edges[][2]={{0,3},{3,4},{4,5},{5,1},{0,6},{6,7},{7,8},{8,2}};
    simd_float2 packedPoints[9];for(int i=0;i<9;++i)packedPoints[remap[i]]=points[i];
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];
    DetourWord(data,9);DetourWord(data,8);DetourWord(data,2);
    for(int i=0;i<9;++i)for(int axis=0;axis<2;++axis) {
        float f=packedPoints[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(data,bits);
    }
    uint8_t zero=0;
    for(int i=0;i<8;++i){DetourWord(data,remap[edges[i][0]]);DetourWord(data,remap[edges[i][1]]);DetourWord(data,UINT32_MAX);[data appendBytes:&zero length:1];}
    // Deliberately reverse the typed-record order when remapping the graph;
    // equal rank must resolve by physical coordinate, not row ordering.
    BOOL reversed=remap[0]!=0;
    DetourWord(data,remap[reversed?1:2]);[data appendBytes:&zero length:1];
    DetourWord(data,remap[reversed?2:1]);[data appendBytes:&zero length:1];
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    return [[HWalkNetwork alloc]initWithData:@{@"packed":[encoded base64EncodedStringWithOptions:0],@"randomIdentity":version}
                                        city:(id<HCity>)[HChoiceCityFixture new]];
}
static void CheckSpatialIdentityReindex(void) {
    const int original[]={0,1,2,3,4,5,6,7,8},permuted[]={7,3,8,1,6,0,4,2,5};
    HWalkNetwork *a=SpatialIdentityNetwork(original,@"spatial-mm-v1"),*b=SpatialIdentityNetwork(permuted,@"spatial-mm-v1");
    HCheck(a&&b&&a.logicalCount==b.logicalCount);
    const simd_float2 *points=((NSData *)[a valueForKey:@"nodes"]).bytes;
    for(int i=0;i<9;++i){
        uint32_t key=[a randomIdentityForSeed:i];
        HCheck(key==ChoiceSpatialKey(points[i])&&key==[b randomIdentityForSeed:permuted[i]]);
    }
    HCheck([a randomIdentityForSeed:-1]==UINT32_MAX&&[b randomIdentityForSeed:-1]==UINT32_MAX);
    for(uint32_t seed=0;seed<4096;++seed) {
        NSInteger first=[a choose:HWalkHome from:0 seed:seed focus:NULL],
                  second=[b choose:HWalkHome from:permuted[0] seed:seed focus:NULL];
        HCheck(first>=0&&second==permuted[first]);
        first=[a chooseStreetFrom:0 position:LC2(0,0) seed:seed focus:NULL except:nil];
        second=[b chooseStreetFrom:permuted[0] position:LC2(0,0) seed:seed focus:NULL except:nil];
        HCheck(first>=0&&second==permuted[first]);
    }
    HCheck(!SpatialIdentityNetwork(original,@"unknown-version"));
    puts("PASS: 4,096 stable typed/street scores, coordinate ties and all keys unchanged under independent graph/record reindex; graph IDs remain distinct.");
}
static int ChoiceRoot(int *parents,int i) {
    while(parents[i]!=i){parents[i]=parents[parents[i]];i=parents[i];}return i;
}
static float ChoiceWalkEntry(simd_float2 a,simd_float2 b,simd_float2 focus,float radius) {
    simd_float2 start=a-focus,delta=b-a;
    float length=simd_length(delta),r2=radius*radius;
    if(simd_length_squared(start)<=r2)return 0;
    if(length<.001f)return INFINITY;
    simd_float2 u=delta/length;
    float axis=-simd_dot(start,u),perpendicular=simd_length_squared(start+u*axis);
    if(axis<0||perpendicular>r2)return INFINITY;
    float entry=axis-sqrtf(fmaxf(0,r2-perpendicular));
    return entry<=length?fmaxf(0,entry):INFINITY;
}
static BOOL ChoiceOccupied(NSArray<HPerson *> *people,NSInteger goal,HWalkAgenda *except) {
    for(HPerson *person in people)if(person.agenda&&person.agenda!=except&&person.agenda.goal==goal)return YES;
    return NO;
}
static NSInteger LinearTypedChoice(const simd_float2 *points,const int *roots,const HChoicePlace *places,
                                    uint32_t count,int from,HWalkPlace kind,uint32_t seed,
                                    const simd_float2 *focus,NSArray<HPerson *> *people,BOOL spatialRandom) {
    float best=INFINITY;NSInteger found=-1;simd_float2 here=points[from];
    for(uint32_t i=0;i<count;++i) {
        HChoicePlace p=places[i];if(p.kind!=kind||roots[p.node]!=roots[from])continue;
        float d=simd_distance(points[p.node],here);if(d<24||d>(focus?215:155))continue;
        float entry=focus?ChoiceWalkEntry(here,points[p.node],*focus,60):0;
        if(entry>100||ChoiceOccupied(people,p.node,nil))continue;
        float rank=(ChoiceMix(seed^(spatialRandom?ChoiceSpatialKey(points[p.node]):(uint32_t)p.node))%10000)/10000.f+fabsf(d-76)/105+entry/48;
        if(rank<best||(spatialRandom&&found>=0&&rank==best&&ChoiceSpatialBefore(points[p.node],points[found]))){best=rank;found=p.node;}
    }
    return found;
}
static NSInteger LinearStreetChoice(const simd_float2 *points,const int *roots,uint32_t count,
                                     int from,simd_float2 position,uint32_t seed,const simd_float2 *focus,
                                     NSArray<HPerson *> *people,HWalkAgenda *excluded,BOOL spatialRandom) {
    float best=INFINITY;NSInteger found=-1;
    for(uint32_t i=0;i<count;++i)if(roots[i]==roots[from]) {
        float d=simd_distance(points[i],position);if(d<30||d>125)continue;
        if(focus&&simd_distance(points[i],*focus)>43)continue;
        if(ChoiceOccupied(people,i,excluded))continue;
        float rank=(ChoiceMix(seed^(spatialRandom?ChoiceSpatialKey(points[i]):i))%1000)/1000.f+fabsf(d-65)/65;
        if(focus)rank+=simd_distance(points[i],*focus)/50.f;
        if(rank<best||(spatialRandom&&found>=0&&rank==best&&ChoiceSpatialBefore(points[i],points[found]))){best=rank;found=i;}
    }
    return found;
}
// Independent legacy NSMutableData queue on the native graph's exact
// decoded edges and congestion snapshot. Compare the search state, not
// merely its endpoint: tie order and the bounded failure must stay exact.
typedef struct {uint32_t to;int32_t crossing;float cost;uint8_t lanes;} HSearchOracleEdge;
typedef struct {int node;float score;} HSearchOracleItem;
static void OraclePush(NSMutableData *heap,HSearchOracleItem item) {
    NSUInteger i=heap.length/sizeof(item);[heap appendBytes:&item length:sizeof(item)];
    HSearchOracleItem *q=heap.mutableBytes;
    while(i){NSUInteger p=(i-1)/2;if(q[p].score<=item.score)break;q[i]=q[p];i=p;}
    q[i]=item;
}
static int OraclePop(NSMutableData *heap) {
    HSearchOracleItem *q=heap.mutableBytes,out=q[0];NSUInteger n=heap.length/sizeof(*q)-1;
    HSearchOracleItem last=q[n];NSUInteger i=0;
    while(2*i+1<n){NSUInteger j=2*i+1;if(j+1<n&&q[j+1].score<q[j].score)j++;
        if(q[j].score>=last.score)break;q[i]=q[j];i=j;}
    if(n)q[i]=last;
    heap.length=n*sizeof(*q);return out.node;
}
static uint32_t WalkPacketStamp(NSData *data) {
    const uint8_t *b=data.bytes;uint32_t h=2166136261u;
    for(NSUInteger i=0;i<data.length;i++)h=(h^b[i])*16777619u;
    return h;
}
static void CheckCompactFootwaySidecar(void) {
    NSMutableDictionary *g=[DwellGraph(nil) mutableCopy];
    NSData *encoded=[[NSData alloc] initWithBase64EncodedString:g[@"packed"] options:0];
    NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw);
    NSDictionary *valid=@{@"version":@1,@"edgeCount":@3,@"sourceStamp":@(WalkPacketStamp(raw)),@"bits":@"AQ=="};
    for(int test=0;test<5;test++){
        NSMutableDictionary *side=[valid mutableCopy];
        if(test==1)side[@"sourceStamp"]=@0;if(test==2)side[@"edgeCount"]=@4;
        if(test==3)side[@"bits"]=@"gQ==";if(test==4)side[@"bits"]=@"AAEA";
        g[@"compactWalks"]=side;
        HWalkNetwork *net=[[HWalkNetwork alloc]initWithData:g city:(id<HCity>)[HDetourCityFixture new]];HCheck(net);
        NSData *info=[net valueForKey:@"edges"],*offData=[net valueForKey:@"offsets"];
        const uint32_t *off=offData.bytes;const HSearchOracleEdge *edges=info.bytes;int correct=0;
        for(int a=0;a<4;a++)for(uint32_t j=off[a];j<off[a+1];j++){
            uint8_t expected=(test||!((a==0&&edges[j].to==1)||(a==1&&edges[j].to==0)))?0:a==0?4:8;
            HCheck(edges[j].lanes==expected);correct++;
        }
        HCheck(correct==6);
    }
}
// Independent base-game oracle. A signed-stop waiting leaf is not a public
// street destination. Reconstruct the entire pre-extension PWN1 from its
// authenticated-by-structure immutable prefix; do not compare a second copy
// of the new public/private filter against itself or silently skip queries.
static NSDictionary *BaselinePublicWalkGraph(NSDictionary *g) {
    NSArray *pads=g[@"busQueuePads"];if(!pads.count){
        if(!g[@"compactWalks"]&&!g[@"approachRooms"]&&!g[@"groundApproachRooms"])return g;
        NSMutableDictionary *base=[g mutableCopy];[base removeObjectForKey:@"compactWalks"];[base removeObjectForKey:@"approachRooms"];[base removeObjectForKey:@"groundApproachRooms"];return base.copy;
    }
    NSData *encoded=[[NSData alloc]initWithBase64EncodedString:g[@"packed"] options:0];
    NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw.length>=16);
    const uint8_t *base=raw.bytes,*p=base+4;HCheck(!memcmp(base,"PWN1",4));
    uint32_t n=ChoiceRead(&p),e=ChoiceRead(&p),k=ChoiceRead(&p),extra=(uint32_t)pads.count;HCheck(n>extra&&e>extra);
    uint32_t oldN=n-extra,oldE=e-extra;HCheck(raw.length==16+8ull*n+13ull*e+5ull*k);
    const uint8_t *points=p,*edges=points+8ull*n,*places=edges+13ull*e;
    p=edges;for(uint32_t i=0;i<e;i++){
        uint32_t a=ChoiceRead(&p),b=ChoiceRead(&p),sig=ChoiceRead(&p);uint8_t flags=*p++;
        if(i<oldE){HCheck(a<oldN&&b<oldN);continue;}
        NSArray *row=pads[i-oldE];HCheck(row.count==2&&[row[0] unsignedIntValue]<oldN&&[row[1] unsignedIntValue]==oldN+i-oldE);
        HCheck(a<oldN&&b==[row[1] unsignedIntValue]&&sig==UINT32_MAX&&flags==0);
    }
    p=places;for(uint32_t i=0;i<k;i++){HCheck(ChoiceRead(&p)<oldN);++p;}
    uint32_t header[]={CFSwapInt32HostToLittle(oldN),CFSwapInt32HostToLittle(oldE),CFSwapInt32HostToLittle(k)};
    NSMutableData *public=[NSMutableData data];[public appendBytes:base length:4];[public appendBytes:header length:sizeof(header)];
    [public appendBytes:points length:8ull*oldN];[public appendBytes:edges length:13ull*oldE];[public appendBytes:places length:5ull*k];
    NSData *compressed=[public compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(compressed.length>0);
    NSMutableDictionary *actual=[g mutableCopy];actual[@"packed"]=[compressed base64EncodedStringWithOptions:0];[actual removeObjectForKey:@"busQueuePads"];
    // The full independent A* oracle below must see the *original* edge
    // cost bits, not the geometry-only shortcut packet under test.
    [actual removeObjectForKey:@"compactWalks"];[actual removeObjectForKey:@"approachRooms"];[actual removeObjectForKey:@"groundApproachRooms"];
    if(actual[@"visitOnly"]){
        // Private waiting leaves are omitted only from this independent
        // oracle. The public visitor extension is still the exact same
        // origin policy, so re-stamp its reconstructed raw packet.
        NSMutableDictionary *visit=[actual[@"visitOnly"] mutableCopy];visit[@"sourceStamp"]=@(WalkPacketStamp(public));
        actual[@"visitOnly"]=visit;
    }
    return actual.copy;
}
static void ValidateActualCompactWalkEdges(HWalkNetwork *net,NSDictionary *g) {
    NSDictionary *side=g[@"compactWalks"];if(!side)return;
    NSData *enc=[[NSData alloc] initWithBase64EncodedString:g[@"packed"] options:0];
    NSData *raw=[enc decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw);
    const uint8_t *p=(const uint8_t *)raw.bytes+4;uint32_t n=ChoiceRead(&p),e=ChoiceRead(&p);(void)ChoiceRead(&p);p+=8ull*n;
    NSData *data=[[NSData alloc] initWithBase64EncodedString:side[@"bits"] options:0];
    HCheck(data.length==(e+3)/4&&[side[@"sourceStamp"] isEqual:@(WalkPacketStamp(raw))]);
    const uint8_t *mask=data.bytes;NSData *edgesData=[net valueForKey:@"edges"],*offData=[net valueForKey:@"offsets"];
    const HSearchOracleEdge *edges=edgesData.bytes;const uint32_t *off=offData.bytes;
    NSUInteger compact=0;
    for(uint32_t i=0;i<e;i++){
        uint32_t a=ChoiceRead(&p),b=ChoiceRead(&p),signal=ChoiceRead(&p);uint8_t orig=*p++;
        unsigned extra=(mask[i>>2]>>(2*(i&3)))&3u;
        HCheck(!(orig&extra)&&(!extra||signal==UINT32_MAX));compact+=extra!=0;
        uint8_t forward=orig|(extra<<2);
        // Parse the original and additional masks independently: on the
        // reverse adjacency a left becomes a right at each physical width.
        uint8_t reverse=((orig&1u)<<1)|((orig&2u)>>1)|((extra&1u)<<3)|((extra&2u)<<1);
        int matches=0;for(uint32_t k=off[a];k<off[a+1];k++)if(edges[k].to==b){HCheck(edges[k].lanes==forward);matches++;}
        for(uint32_t k=off[b];k<off[b+1];k++)if(edges[k].to==a){HCheck(edges[k].lanes==reverse);matches++;}
        HCheck(matches==2);
    }
    HCheck(compact>0);printf("PASS: %lu of %u public edges with compact passing geometry; every original and supplementary directed mask verified against the actual cooked record.\n",(unsigned long)compact,e);
}
static void ValidateActualApproachRooms(HWalkNetwork *network,LCCityMap *city,BOOL unsignedGround){
    NSString *key=unsignedGround?@"groundApproachRooms":@"approachRooms",*other=unsignedGround?@"approachRooms":@"groundApproachRooms";
    NSDictionary *packet=city.pedestrianNetwork[key];if(!packet)return;
    NSDictionary *decoded=[network valueForKey:key];NSArray *rows=packet[@"rows"];
    HCheck(rows.count&&decoded.count==rows.count);
    // Stale source, fake ordinary endpoint and invalid room lists fail
    // closed; old graph remains readable and all stock routes remain.
    for(int mode=0;mode<(unsignedGround?4:3);mode++){
        NSMutableDictionary *d=[city.pedestrianNetwork mutableCopy],*bad=[packet mutableCopy];
        if(mode==0)bad[@"sourceStamp"]=@([packet[@"sourceStamp"] unsignedIntValue]+1u);
        else{
            NSMutableArray *wrong=[rows mutableCopy],*row=[wrong[0] mutableCopy];
            if(mode==1)row[1]=row[0];else if(mode==2)row[3]=@[@[@0,@0,@100]];
            else {NSInteger badWalk=-1;for(LCLocalZebraCrossing *cross in city.localYieldCrossings)if(!cross.ground){badWalk=cross.walk;break;} HCheck(badWalk>=0);row[2]=@(badWalk);}
            wrong[0]=row;bad[@"rows"]=wrong;
        }
        d[key]=bad;HWalkNetwork *fallback=[[HWalkNetwork alloc]initWithData:d city:city];HCheck(fallback&&![[(NSDictionary *)[fallback valueForKey:key] allKeys] count]);
        HCheck([[(NSDictionary *)[fallback valueForKey:other] allKeys] count]==[[(NSDictionary *)[network valueForKey:other] allKeys] count]);
    }
    NSArray *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:nil];HCheck(models.count);
    NSDictionary *byID=[NSDictionary dictionaryWithObjects:models forKeys:[models valueForKey:@"identifier"]];
    NSUInteger examined=0,samples=0;
    for(NSArray *row in rows){
        typedef struct {simd_float2 center;float radius;} HOracleLandingRoom;
        NSData *bytes=decoded[row[0]];HCheck(bytes.length==[row[3] count]*sizeof(HOracleLandingRoom));NSUInteger index=0;
        for(NSArray *room in row[3]){
            simd_float2 center={[room[0] floatValue],[room[1] floatValue]};float radius=[room[2] floatValue];
            HOracleLandingRoom native;memcpy(&native,(const uint8_t *)bytes.bytes+index++*sizeof(native),sizeof(native));
            HCheck(simd_equal(native.center,center)&&native.radius==radius);
            for(NSInteger j=0;j<city.parkingCount;++j){
                simd_float3 pose=[city parkingPose:j];HCarModel *m=byID[[city parkingModel:j]];HCheck(m);
                float search=radius+simd_length(m.halfSize)+.38f;if(simd_distance_squared(center,pose.xy)>search*search)continue;
                simd_float2 u=HForward(pose.z),v={-u.y,u.x},d=center-pose.xy;
                simd_float2 q=simd_abs((simd_float2){simd_dot(d,v),simd_dot(d,u)})-m.halfSize;
                float clearance=simd_length(simd_max(q,(simd_float2){0,0}))+fminf(fmaxf(q.x,q.y),0);
                HCheck(clearance>=radius+.37f); // native actual body, original .38m cooker margin (1cm float/quantization)
            }
            int rings=MAX(1,(int)ceilf(radius/.22f));
            for(int j=0;j<=rings;++j){
                float r=radius*j/rings;int steps=MAX(1,(int)ceilf(2*M_PI*r/.22f));
                for(int k=0;k<steps;++k){
                    float angle=2*M_PI*k/steps;simd_float2 p=center+r*(simd_float2){cosf(angle),sinf(angle)};
                    NSNumber *ground=[city groundSurfaceAt:p];HCheck(ground&&![city blocks:p radius:.24f altitude:[city surface:p from:nil] travelHeight:nil]);samples++;
                }
            }
            examined++;
        }
    }
    printf("PASS: %lu actual %s dry approach rooms / %lu physical native ground and 24cm collision samples; every fitted public parked body retains surveyed room clearance.\n",(unsigned long)examined,unsignedGround?"ordinary ground":"signed-curb ordinary",(unsigned long)samples);
}

static void CheckSearchActual(void) {
    LCCityMap *city=HTestCity();if(!city.pedestrianNetwork)return;
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];HCheck(network);
    ValidateActualCompactWalkEdges(network,city.pedestrianNetwork);
    ValidateActualApproachRooms(network,city,NO);
    ValidateActualApproachRooms(network,city,YES);
    NSDictionary *baseGraph=BaselinePublicWalkGraph(city.pedestrianNetwork);
    HWalkNetwork *reference=baseGraph==city.pedestrianNetwork?network:[[HWalkNetwork alloc]initWithData:baseGraph city:city];HCheck(reference);
    NSData *nodeData=[reference valueForKey:@"nodes"],*edgeData=[reference valueForKey:@"edges"],
        *offData=[reference valueForKey:@"offsets"],*rootData=[reference valueForKey:@"components"];
    // Every extra terminal really connects in both directions. The original
    // 768 searches below run on exactly the old streets/indices, and the
    // independent heap must match the new runtime on every original node.
    for(NSArray *pair in city.pedestrianNetwork[@"busQueuePads"]) {
        int canonical=[pair[0] intValue],pad=[pair[1] intValue];simd_int2 no={-1,-1};
        HCheck([network searchFrom:canonical to:pad avoid:no]&&[network searchFrom:pad to:canonical avoid:no]);
    }
    const simd_float2 *points=nodeData.bytes;int n=(int)(nodeData.length/sizeof(*points));
    const HSearchOracleEdge *edges=edgeData.bytes;const uint32_t *off=offData.bytes;const int *roots=rootData.bytes;
    float *d=malloc(n*sizeof(*d));int *prev=malloc(n*sizeof(*prev));
    HSearchOracleEdge *via=malloc(n*sizeof(*via));uint8_t *closed=malloc(n);
    HCheck(d&&prev&&via&&closed);
    NSMutableArray<HPerson *> *people=[NSMutableArray array];
    [network setValue:people forKey:@"activePeople"];
    NSUInteger queries=0,failures=0,caps=0;uint64_t legacyWork=0,candidateWork=0;
    double oldTime=0,newTime=0;
    for(uint32_t q=0;q<768;++q) {
        uint32_t seed=ChoiceMix(q+907u);int from=seed%n;
        if(!off[from+1]||off[from]==off[from+1])continue;
        simd_float2 here=points[from];
        int goal=(int)[network choose:(HWalkPlace)(q%5) from:from seed:seed focus:NULL];
        if(goal<0)goal=(int)[network chooseStreetFrom:from position:here seed:seed focus:NULL except:nil];
        if(goal<0||goal==from||roots[from]!=roots[goal])continue;
        // Actual adjacency and a valid current route index for all
        // sampled congestion locations. No city or live actor is moved.
        [people removeAllObjects];
        int a=from;
        for(int i=0;i<24;i++) {
            uint32_t count=off[a+1]-off[a];if(!count)break;
            int b=edges[off[a]+ChoiceMix(seed+i)%count].to;
            HPerson *walker=Person(@"oracle",points[a],0,@"local");
            HWalkAgenda *agenda=[HWalkAgenda new];
            [agenda setValue:@(a) forKey:@"lastNode"];
            [agenda setValue:@{@1:@(b)} forKey:@"nodesAt"];
            walker.agenda=agenda;HPatrol *patrol=[HPatrol new];
            patrol.route=@[HBox(points[a]),HBox(points[b])];patrol.next=1;walker.patrol=patrol;
            [people addObject:walker];a=b;
        }
        simd_int2 avoid=q%5==0?(simd_int2){from,(int)edges[off[from]].to}:(simd_int2){-1,-1};
        double start=CFAbsoluteTimeGetCurrent();
        BOOL found=[network searchFrom:from to:goal avoid:avoid];
        newTime+=CFAbsoluteTimeGetCurrent()-start;
        NSData *congData=[network valueForKey:@"searchCongestion"],*actualDistance=[network valueForKey:@"searchDistance"],
            *actualPrev=[network valueForKey:@"searchPrevious"],*actualVia=[network valueForKey:@"searchVia"],
            *actualClosed=[network valueForKey:@"searchClosed"];
        const float *congestion=congData.bytes;
        start=CFAbsoluteTimeGetCurrent();
        memset(closed,0,n);for(int i=0;i<n;++i)d[i]=INFINITY;
        d[from]=0;prev[from]=-1;NSMutableData *heap=[NSMutableData data];
        OraclePush(heap,(HSearchOracleItem){from,simd_distance(points[from],points[goal])});
        NSUInteger expanded=0;
        while(heap.length&&expanded<3500) {
            a=OraclePop(heap);if(closed[a])continue;closed[a]=1;expanded++;
            if(a==goal)break;
            for(uint32_t j=off[a];j<off[a+1];j++) {
                HSearchOracleEdge e=edges[j];int b=e.to;float cost=d[a]+e.cost+fminf(20,congestion[b]);
                if(e.crossing<0)cost+=e.cost*(e.lanes==0?.45f:e.lanes==3?0:.15f);
                if((a==avoid.x&&b==avoid.y)||(a==avoid.y&&b==avoid.x))continue;
                if(cost>=d[b]||cost>440)continue;
                d[b]=cost;prev[b]=a;via[b]=e;
                OraclePush(heap,(HSearchOracleItem){b,cost+simd_distance(points[b],points[goal])});
            }
        }
        BOOL expected=closed[goal]!=0;
        if(expected){float length=0;for(int i=goal;i!=from;i=prev[i])length+=via[i].cost;expected=!(length>310);}
        oldTime+=CFAbsoluteTimeGetCurrent()-start;
        HCheck(expected==found&&!memcmp(closed,actualClosed.bytes,n)&&!memcmp(d,actualDistance.bytes,n*sizeof(*d)));
        const int *ap=actualPrev.bytes;const HSearchOracleEdge *av=actualVia.bytes;
        for(int i=0;i<n;i++)if(i!=from&&isfinite(d[i]))
            HCheck(ap[i]==prev[i]&&av[i].to==via[i].to&&av[i].crossing==via[i].crossing&&av[i].cost==via[i].cost&&(av[i].lanes&3u)==via[i].lanes);
        queries++;failures+=!found;caps+=expanded==3500;
        candidateWork+=expanded;legacyWork+=expanded*(found?1:2);
    }
    HCheck(queries>0);
    printf("Native exact A* oracle: %lu queries, %lu failed, %lu capped; old minimum work %llu vs %llu expansions; legacy single graph %.3fms, candidate graph+congestion %.3fms (not like-for-like).\n",
        (unsigned long)queries,(unsigned long)failures,(unsigned long)caps,(unsigned long long)legacyWork,(unsigned long long)candidateWork,oldTime*1000,newTime*1000);
    free(d);free(prev);free(via);free(closed);
    puts("PASS: native original A* exact graph costs, predecessor edges, queue tie/closed set and bounded failures retained.");
}

static void CheckIndexedChoiceActual(void) {
    LCCityMap *city=HTestCity();NSDictionary *packed=city.pedestrianNetwork;
    if(!packed)return;
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:packed city:city];HCheck(network);
    packed=BaselinePublicWalkGraph(packed); // independent actual old road/goal/lookup oracle; candidate remains full
    NSData *encoded=[[NSData alloc]initWithBase64EncodedString:packed[@"packed"] options:0];
    NSData *data=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];
    HCheck(data.length>=16&&!memcmp(data.bytes,"PWN1",4));
    const uint8_t *read=(const uint8_t *)data.bytes+4;
    uint32_t n=ChoiceRead(&read),e=ChoiceRead(&read),p=ChoiceRead(&read);
    HCheck(n&&p&&data.length==16+8*(NSUInteger)n+13*(NSUInteger)e+5*(NSUInteger)p);
    simd_float2 *points=calloc(n,sizeof(*points));int *roots=calloc(n,sizeof(*roots));HChoicePlace *places=calloc(p,sizeof(*places));
    int *nearNodes=calloc(n,sizeof(*nearNodes));int *nearPlaces=calloc(p,sizeof(*nearPlaces));
    HCheck(points&&roots&&places&&nearNodes&&nearPlaces);
    for(uint32_t i=0;i<n;++i){
        roots[i]=(int)i;
        for(int axis=0;axis<2;++axis){uint32_t v=ChoiceRead(&read);float f;memcpy(&f,&v,4);points[i][axis]=f;}
    }
    for(uint32_t i=0;i<e;++i){
        int a=(int)ChoiceRead(&read),b=(int)ChoiceRead(&read);(void)ChoiceRead(&read);read++;
        int ra=ChoiceRoot(roots,a),rb=ChoiceRoot(roots,b);roots[ra]=rb;
    }
    for(uint32_t i=0;i<n;++i)roots[i]=ChoiceRoot(roots,(int)i);
    for(uint32_t i=0;i<p;++i){places[i].node=(int)ChoiceRead(&read);places[i].kind=*read++;}
    int isolated=-1;for(uint32_t i=0;i<n;++i)if(roots[i]!=roots[0]){isolated=roots[i];break;}
    NSMutableArray<HPerson *> *people=[NSMutableArray array];
    [network setValue:people forKey:@"activePeople"];
    double typedOld=0,typedNew=0,streetOld=0,streetNew=0;
    NSUInteger typedFound=0,streetFound=0,queries=0;
    const unsigned counts[]={0,24,60,116,138};
    for(uint32_t snapshot=0;snapshot<32;++snapshot) @autoreleasepool {
        int center=(int)(ChoiceMix(snapshot+0x9e3779b9u)%n);
        if(snapshot%8==0&&isolated>=0){for(uint32_t i=0;i<n;++i)if(roots[i]==isolated){center=(int)i;break;}}
        simd_float2 c=points[center];int nn=0,np=0;
        for(uint32_t i=0;i<n;++i)if(simd_distance(points[i],c)<=150)nearNodes[nn++]=(int)i;
        for(uint32_t i=0;i<p;++i)if(simd_distance(points[places[i].node],c)<=215)nearPlaces[np++]=places[i].node;
        HCheck(nn>0);[people removeAllObjects];
        for(unsigned j=0;j<counts[snapshot%5];++j){
            uint32_t h=ChoiceMix(snapshot*7919+j*31);
            int goal=j%13==0?-1:((j%3==0&&np)?nearPlaces[h%np]:nearNodes[h%nn]);
            HPerson *person=Person(@"choice-oracle",c,0,@"local");
            HWalkAgenda *agenda=[HWalkAgenda new];[agenda setValue:@(goal) forKey:@"goal"];person.agenda=agenda;[people addObject:person];
        }
        for(uint32_t j=0;j<32;++j){
            uint32_t seed=ChoiceMix(snapshot*0x85ebca6bu+j*0xc2b2ae35u);
            int from=nearNodes[ChoiceMix(seed)%nn];
            HWalkPlace kind=(HWalkPlace)(j%5);
            simd_float2 focus=c+(simd_float2){(float)((seed>>8)%261)-130,(float)((ChoiceMix(seed)>>8)%261)-130};
            if(j%17==0)focus=c+LC2(450,-450);
            const simd_float2 *f=j%3?&focus:NULL;
            simd_float2 position=points[from]+(simd_float2){(float)(seed%9)-4,(float)(ChoiceMix(seed)%9)-4};
            HWalkAgenda *excluded=people.count?people[seed%people.count].agenda:nil;
            CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
            NSInteger old=LinearTypedChoice(points,roots,places,p,from,kind,seed,f,people,[packed[@"randomIdentity"] isEqual:@"spatial-mm-v1"]);
            typedOld+=CFAbsoluteTimeGetCurrent()-start;start=CFAbsoluteTimeGetCurrent();
            NSInteger indexed=[network choose:kind from:from seed:seed focus:f];
            typedNew+=CFAbsoluteTimeGetCurrent()-start;HCheck(old==indexed);typedFound+=indexed>=0;
            start=CFAbsoluteTimeGetCurrent();
            old=LinearStreetChoice(points,roots,n,from,position,seed,f,people,excluded,[packed[@"randomIdentity"] isEqual:@"spatial-mm-v1"]);
            streetOld+=CFAbsoluteTimeGetCurrent()-start;start=CFAbsoluteTimeGetCurrent();
            indexed=[network chooseStreetFrom:from position:position seed:seed focus:f except:excluded];
            streetNew+=CFAbsoluteTimeGetCurrent()-start;HCheck(old==indexed);streetFound+=indexed>=0;queries++;
        }
    }
    printf("Spatial choice actual map %u nodes/%u places: %lu exact typed + street choices (%lu/%lu found); CPU linear/indexed typed %.2f/%.2fus, street %.2f/%.2fus per choice.\n",
           n,p,(unsigned long)queries,(unsigned long)typedFound,(unsigned long)streetFound,
           typedOld*1e6/queries,typedNew*1e6/queries,streetOld*1e6/queries,streetNew*1e6/queries);
    free(points);free(roots);free(places);free(nearNodes);free(nearPlaces);
}

static void CheckActualDwellAnchors(void) {
    LCCityMap *city=HTestCity();NSDictionary *packed=city.pedestrianNetwork;
    NSDictionary *dwell=packed[@"dwell"];
    if(!dwell)return; // old compatibility map has no surveyed wait proof
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:packed city:city];HCheck(network);
    NSData *encoded=[[NSData alloc]initWithBase64EncodedString:packed[@"packed"] options:0];
    NSData *data=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];
    HCheck(data.length>=16&&!memcmp(data.bytes,"PWN1",4));
    const uint8_t *read=(const uint8_t *)data.bytes+4;
    uint32_t n=ChoiceRead(&read),e=ChoiceRead(&read),p=ChoiceRead(&read);
    HCheck(n&&data.length==16+8*(NSUInteger)n+13*(NSUInteger)e+5*(NSUInteger)p);
    simd_float2 *points=calloc(n,sizeof(*points));int *neighbor=calloc(n,sizeof(*neighbor));
    uint32_t *degree=calloc(n,sizeof(*degree));HCheck(points&&neighbor&&degree);
    for(uint32_t i=0;i<n;++i){
        neighbor[i]=-1;
        for(int axis=0;axis<2;++axis){uint32_t v=ChoiceRead(&read);float f;memcpy(&f,&v,4);points[i][axis]=f;}
    }
    for(uint32_t i=0;i<e;++i){
        int a=(int)ChoiceRead(&read),b=(int)ChoiceRead(&read),crossing=(int32_t)ChoiceRead(&read);read++;
        degree[a]++;degree[b]++;
        if(crossing<0){neighbor[a]=b;neighbor[b]=a;}
    }
    NSUInteger counts[5]={0},proofs[5]={0};
    // These are actual authored leisure focal points from this survey, not
    // a camera-selected location or a fabricated park. Prove one full
    // ordinary runtime choice, walk and stationary visit per headland.
    NSData *authoredData=[NSData dataWithContentsOfFile:@"games/harbor-district/maps/Smena.json"];
    NSDictionary *authored=authoredData ? [NSJSONSerialization JSONObjectWithData:authoredData options:0 error:NULL] : nil;
    NSMutableDictionary<NSString *,NSString *> *focusSites=[NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *sites=[NSMutableSet set],*headlandProofs=[NSMutableSet set];
    for(NSDictionary *site in authored[@"waterfront"][@"headlandAmenities"]) {
        NSString *name=site[@"name"];[sites addObject:name];
        NSMutableArray *foci=[NSMutableArray arrayWithArray:site[@"shadeSeats"]?:@[]];
        for(NSDictionary *facility in site[@"facilities"]) if([@[@"parkPergola",@"picnicTable",@"beachShower",@"beachChanging"] containsObject:facility[@"kind"]])
            [foci addObject:facility[@"point"]];
        for(NSArray *focus in foci) focusSites[[NSString stringWithFormat:@"%.3f/%.3f",[focus[0] floatValue],[focus[1] floatValue]]]=name;
    }
    NSMutableIndexSet *seating=[NSMutableIndexSet indexSet];
    for(NSArray *row in packed[@"benchSeating"][@"anchors"]) [seating addIndex:[row[0] unsignedIntegerValue]];
    for(NSArray *row in dwell[@"anchors"]) {
        int node=[row[0] intValue],kind=[row[1] intValue];
        HCheck(node>=0&&node<n&&kind>=0&&kind<5&&degree[node]==1&&neighbor[node]>=0);
        simd_float2 point=points[node],focus={[row[2] floatValue],[row[3] floatValue]};
        HCheck(![city blocks:point radius:.24f altitude:[city surface:point from:nil] travelHeight:nil]);
        counts[kind]++;
        if(kind==HWalkPark&&[seating containsIndex:node])continue;
        // Test actual shop/park/transit behavior using their genuine
        // surveyed leaf approach, not teleported or fabricated actors.
        NSString *site=kind==HWalkPark ? focusSites[[NSString stringWithFormat:@"%.3f/%.3f",focus.x,focus.y]] : nil;
        BOOL proveHeadland=site && ![headlandProofs containsObject:site];
        if(!proveHeadland && (proofs[kind]||!(kind==HWalkShop||kind==HWalkPark||kind==HWalkTransit)))continue;
        int from=neighbor[node];uint32_t visitSeed=42+kind;float distance=0;
        NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
        NSArray *route=nil;
        if(proveHeadland) {
            // Find a genuine through-footway origin within normal trip
            // range, and a seed that selects this actual leisure goal in
            // the production chooser. No teleport, invented path, or
            // forced trip across an uncontrolled road.
            for(uint32_t origin=0;origin<n&&!route;++origin) {
                float d=simd_distance(points[origin],point);
                if(degree[origin]<2||d<24||d>95)continue;
                uint32_t seed=0;
                for(;seed<128;++seed) if([network choose:HWalkPark from:origin seed:seed focus:NULL]==node)break;
                if(seed==128)continue;
                [gates removeAllObjects];[nodes removeAllObjects];
                NSArray *candidate=[network path:(int)origin to:node gates:gates nodesAt:nodes];
                if(candidate.count<2||gates.count)continue;
                float length=0;
                for(NSUInteger i=1;i<candidate.count;++i)length+=simd_distance(HVec(candidate[i-1]),HVec(candidate[i]));
                if(length<24||length>135)continue;
                from=(int)origin;visitSeed=seed;route=candidate;distance=length;
            }
            // Some more remote focus could be unselected; test a succeeding
            // actual focus on this same headland instead of failing early.
            if(!route)continue;
        } else route=[network path:from to:node gates:gates nodesAt:nodes];
        if(route.count<2)continue;
        HPerson *visitor=Person([NSString stringWithFormat:@"actual-dwell-%d",kind],points[from],HBearing(HVec(route[1])-points[from]),@"local");
        HWalkAgenda *agenda=[HWalkAgenda new];
        [agenda setValue:network forKey:@"network"];
        [agenda setValue:@(visitSeed) forKey:@"seed"];[agenda setValue:@(from) forKey:@"current"];[agenda setValue:@(from) forKey:@"lastNode"];
        [agenda setValue:@(-1) forKey:@"home"];[agenda setValue:@(-1) forKey:@"work"];
        [agenda setValue:@(node) forKey:@"goal"];[agenda setValue:@(kind) forKey:@"destination"];
        [agenda setValue:@(-1) forKey:@"retreat"];[agenda setValue:gates.copy forKey:@"gates"];[agenda setValue:nodes.copy forKey:@"nodesAt"];
        visitor.agenda=agenda;
        HPatrol *path=[HPatrol new];path.route=route;path.next=1;path.speed=1.5;path.crossing=gates[@1];path.waiting=path.crossing!=nil;visitor.patrol=path;
        float arrival=0;
        for(int i=1;i<=(proveHeadland?8000:1800)&&agenda.completedTrips==0;++i){
            arrival=i*dt;simd_float2 before=visitor.position;[visitor followObjective:dt time:arrival];
            float step=simd_distance(before,visitor.position);
            // At distant survey coordinates the final float position
            // addition rounds by a few micrometres (native route step
            // remains 1.5m/s). Bound that representation error, not
            // an extra simulated movement or collision allowance.
            float rounding=2*FLT_EPSILON*fmaxf(1,simd_length(before));
            HCheck(step<=1.5f*dt+rounding);
            HCheck(![city blocks:visitor.position radius:.24f altitude:[city surface:visitor.position from:nil] travelHeight:nil]);
        }
        HCheck(agenda.completedTrips==1&&simd_distance(visitor.position,point)<.04f);
        float angle=0,duration=[network dwellForNode:node kind:(HWalkPlace)kind seed:visitSeed trips:1 facing:&angle];
        HCheck(duration>0&&fabsf(agenda.dwellUntil-arrival-duration)<.001f&&fabsf(HShortAngle(angle-HBearing(focus-point)))<.001f);
        simd_float2 standing=visitor.position;
        for(int i=1;i<=240;++i)[visitor followObjective:dt time:arrival+i*dt];
        HCheck(simd_equal(visitor.position,standing)&&visitor.speed==0&&fabsf(HShortAngle(visitor.yaw-angle))<.08f);
        [visitor followObjective:dt time:arrival+duration+.01f];
        HCheck(simd_equal(visitor.position,standing)&&![[agenda valueForKey:@"visiting"] boolValue]);
        if(!proofs[kind])proofs[kind]++;
        if(proveHeadland) {
            HCheck(duration>=20&&duration<=33&&distance>=24);
            [headlandProofs addObject:site];
            printf("Actual leisure %s: %.1fm ordinary route, seed %u, %.1fs dwell.\n",site.UTF8String,distance,visitSeed,duration);
        }
        printf("Actual dwell kind %d node %d at (%.2f,%.2f), %.1fs visit, real focus (%.2f,%.2f).\n",kind,node,point.x,point.y,duration,focus.x,focus.y);
    }
    for(int kind=0;kind<5;++kind)if((kind==HWalkShop||kind==HWalkPark||kind==HWalkTransit)&&counts[kind])HCheck(proofs[kind]==1);
    HCheck([headlandProofs isEqualToSet:sites]);
    printf("Actual safe dwell anchors home/shop/work/park/transit: %lu/%lu/%lu/%lu/%lu; actual route/facing verified %lu/%lu/%lu.\n",
           counts[0],counts[1],counts[2],counts[3],counts[4],proofs[1],proofs[3],proofs[4]);
    free(points);free(neighbor);free(degree);
}

static void CheckActualIndustrialWorkVisits(void) {
    LCCityMap *city=HTestCity();
    NSData *layoutData=[NSData dataWithContentsOfURL:[city.directory URLByAppendingPathComponent:@"layout.json"]];
    NSDictionary *layout=layoutData?[NSJSONSerialization JSONObjectWithData:layoutData options:0 error:NULL]:nil;
    NSMutableDictionary *yards=[layout[@"industrialYards"] mutableCopy];
    NSDictionary *offices=layout[@"industrialServices"];
    for(NSString *site in offices)yards[[NSString stringWithFormat:@"office-%@",site]]=offices[site];
    NSMutableArray<NSString *> *keys=[NSMutableArray array];
    for(NSString *key in yards)if(yards[key][@"workVisit"])[keys addObject:key];
    if(!keys.count)return; // old maps have no opt-in industrial work labels
    [keys sortUsingSelector:@selector(compare:)];
    NSDictionary *packed=city.pedestrianNetwork;
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:packed city:city];HCheck(network);
    NSData *encoded=[[NSData alloc]initWithBase64EncodedString:packed[@"packed"] options:0];
    NSData *data=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(data.length>=16&&!memcmp(data.bytes,"PWN1",4));
    const uint8_t *read=(const uint8_t *)data.bytes+4;
    uint32_t n=ChoiceRead(&read),e=ChoiceRead(&read),p=ChoiceRead(&read);
    HCheck(n&&data.length==16+8*(NSUInteger)n+13*(NSUInteger)e+5*(NSUInteger)p);
    simd_float2 *points=calloc(n,sizeof(*points));uint32_t *degree=calloc(n,sizeof(*degree));
    uint8_t *crossing=calloc(n,1),*work=calloc(n,1);HCheck(points&&degree&&crossing&&work);
    for(uint32_t i=0;i<n;++i)for(int axis=0;axis<2;++axis) {
        uint32_t v=ChoiceRead(&read);float f;memcpy(&f,&v,4);points[i][axis]=f;
    }
    for(uint32_t i=0;i<e;++i) {
        int a=(int)ChoiceRead(&read),b=(int)ChoiceRead(&read),w=(int32_t)ChoiceRead(&read);read++;
        degree[a]++;degree[b]++;if(w>=0)crossing[a]=crossing[b]=1;
    }
    for(uint32_t i=0;i<p;++i) {
        uint32_t node=ChoiceRead(&read);if(*read++==HWalkWork)work[node]=1;
    }
    NSMutableSet *seen=[NSMutableSet set];
    for(NSString *key in keys) @autoreleasepool {
        NSDictionary *visit=yards[key][@"workVisit"];int node=[visit[@"node"] intValue];
        NSArray *xy=visit[@"point"];simd_float2 target={[xy[0] floatValue],[xy[1] floatValue]};
        BOOL office=[key hasPrefix:@"office-"];
        HCheck(node>=0&&node<n&&work[node]&&(office?degree[node]==1:degree[node]>=2)&&!crossing[node]&&simd_distance(points[node],target)<.002f);
        if(office) {
            int joined=[visit[@"joinedNode"] intValue];NSArray *door=yards[key][@"door"];
            simd_float2 entrance={[door[0] floatValue],[door[1] floatValue]};
            HCheck(joined>=0&&joined<n&&joined<node&&degree[joined]>=3&&simd_distance(target,entrance)>=.85f&&simd_distance(target,entrance)<=2.0f);
            NSArray *box=yards[key][@"box"];HCheck(box.count==4);
            simd_float2 center={([box[0] floatValue]+[box[2] floatValue])*.5f,([box[1] floatValue]+[box[3] floatValue])*.5f};
            HCheck([city blocks:center radius:.20f altitude:[city surface:center from:nil] travelHeight:nil]);
        }
        HCheck(![seen containsObject:@(node)]);[seen addObject:@(node)];
        HCheck([network dwellForNode:node kind:HWalkWork seed:42 trips:1 facing:NULL]==0);
        HCheck(![city blocks:target radius:.24f altitude:[city surface:target from:nil] travelHeight:nil]);
        // Use the ordinary work chooser from a real through-footway origin.
        // No made-up goal, private shortcut or artificial stationary worker.
        NSInteger from=-1;uint32_t visitSeed=0;float distance=0;
        NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
        NSArray *route=nil;
        for(uint32_t origin=0;origin<n&&!route;++origin) {
            float d=simd_distance(points[origin],target);
            if(degree[origin]<2||crossing[origin]||d<24||d>95)continue;
            uint32_t seed=0;for(;seed<128;++seed)if([network choose:HWalkWork from:origin seed:seed focus:NULL]==node)break;
            if(seed==128)continue;
            [gates removeAllObjects];[nodes removeAllObjects];
            NSArray *candidate=[network path:(int)origin to:node gates:gates nodesAt:nodes];
            if(candidate.count<2||gates.count)continue;
            float length=0;for(NSUInteger i=1;i<candidate.count;++i)length+=simd_distance(HVec(candidate[i-1]),HVec(candidate[i]));
            if(length<24||length>135)continue;
            route=candidate;from=origin;visitSeed=seed;distance=length;
        }
        printf("Industrial work %s node %d choice origin %ld seed %u route %.1fm.\n",key.UTF8String,node,(long)from,visitSeed,distance);
        HCheck(route&&from>=0);
        HPerson *visitor=Person([NSString stringWithFormat:@"yard-work-%@",key],points[from],HBearing(HVec(route[1])-points[from]),@"local");
        HWalkAgenda *agenda=[HWalkAgenda new];
        [agenda setValue:network forKey:@"network"];[agenda setValue:@(visitSeed) forKey:@"seed"];
        [agenda setValue:@(from) forKey:@"current"];[agenda setValue:@(from) forKey:@"lastNode"];
        [agenda setValue:@(-1) forKey:@"home"];[agenda setValue:@(-1) forKey:@"work"];
        [agenda setValue:@(node) forKey:@"goal"];[agenda setValue:@(HWalkWork) forKey:@"destination"];
        [agenda setValue:@(-1) forKey:@"retreat"];[agenda setValue:gates.copy forKey:@"gates"];[agenda setValue:nodes.copy forKey:@"nodesAt"];
        visitor.agenda=agenda;
        HPatrol *path=[HPatrol new];path.route=route;path.next=1;path.speed=1.5;visitor.patrol=path;
        float arrival=0;
        for(int i=1;i<=8000&&agenda.completedTrips==0;++i) {
            arrival=i*dt;simd_float2 before=visitor.position;[visitor followObjective:dt time:arrival];
            float rounding=2*FLT_EPSILON*fmaxf(1,simd_length(before));
            HCheck(simd_distance(before,visitor.position)<=1.5f*dt+rounding);
            HCheck(![city blocks:visitor.position radius:.24f altitude:[city surface:visitor.position from:nil] travelHeight:nil]);
        }
        HCheck(agenda.completedTrips==1&&simd_distance(visitor.position,target)<.04f);
        // Through-footway label is an actual arrival, never an authorized
        // stationary dwell. Runtime clears its zero-duration visit immediately.
        HCheck(fabsf(agenda.dwellUntil-arrival)<.001f);
        [visitor followObjective:dt time:arrival+dt];
        HCheck(![[agenda valueForKey:@"visiting"] boolValue]);
    }
    printf("Actual industrial public work visits: %lu verified ordinary choices, collision-free arrivals, zero stationary dwell.\n",(unsigned long)keys.count);
    free(points);free(degree);free(crossing);free(work);
}

@interface HDayChoiceCityFixture : NSObject
@property(nonatomic) float hour;
@end
@implementation HDayChoiceCityFixture
- (simd_float2)low { return LC2(-200,-200); }
- (simd_float2)high { return LC2(200,200); }
- (NSInteger)walkCount { return 0; }
- (BOOL)contains:(simd_float2)p margin:(float)m { return fabsf(p.x)+m<=200&&fabsf(p.y)+m<=200; }
- (float)surface:(simd_float2)p from:(NSNumber *)h { (void)p;(void)h;return 0; }
- (BOOL)blocks:(simd_float2)p radius:(float)r altitude:(float)y travelHeight:(NSNumber *)h {
    (void)p;(void)r;(void)y;(void)h;return NO;
}
- (BOOL)staticWalkCollision { return YES; }
- (float)hourAtSimulationTime:(double)seconds { (void)seconds;return self.hour; }
@end
@interface HWalkNetwork (DayScheduleFixture)
- (BOOL)route:(HWalkAgenda *)agenda person:(HPerson *)person time:(float)time;
@end

static HWalkNetwork *DayScheduleNetwork(HDayChoiceCityFixture *city,uint8_t mask) {
    // Five real typed leaf destinations 76m from the shared node. Each
    // uses four legal 19m graph links; all can be reached without crossing
    // a road. The availability mask deliberately removes classes.
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];
    int places=0;for(int k=0;k<5;++k)places+=(mask&(1u<<k))!=0;
    DetourWord(data,21);DetourWord(data,20);DetourWord(data,places);
    simd_float2 points[21]={0};
    for(int k=0;k<5;++k)for(int j=1;j<=4;++j)
        points[1+k*4+j-1]=HForward((float)(k*2*M_PI/5))*19*j;
    for(int i=0;i<21;++i)for(int axis=0;axis<2;++axis){
        float f=points[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(data,bits);
    }
    uint8_t lanes=0;
    for(int k=0;k<5;++k)for(int j=1;j<=4;++j){
        int node=1+k*4+j-1,previous=j==1?0:node-1;
        DetourWord(data,previous);DetourWord(data,node);DetourWord(data,UINT32_MAX);[data appendBytes:&lanes length:1];
    }
    for(int k=0;k<5;++k)if(mask&(1u<<k)){
        DetourWord(data,4+k*4);uint8_t kind=k;[data appendBytes:&kind length:1];
    }
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    return [[HWalkNetwork alloc]initWithData:@{@"packed":[encoded base64EncodedStringWithOptions:0]} city:(id<HCity>)city];
}
static HPerson *DaySchedulePerson(HWalkNetwork *network,NSInteger seed,NSUInteger trips) {
    HPerson *person=Person(@"day-schedule",LC2(0,0),0,@"local");
    HWalkAgenda *agenda=[HWalkAgenda new];
    [agenda setValue:network forKey:@"network"];[agenda setValue:@(seed) forKey:@"seed"];
    [agenda setValue:@(trips) forKey:@"completedTrips"];
    [agenda setValue:@0 forKey:@"current"];[agenda setValue:@0 forKey:@"lastNode"];
    [agenda setValue:@(-1) forKey:@"home"];[agenda setValue:@(-1) forKey:@"work"];[agenda setValue:@(-1) forKey:@"retreat"];
    person.agenda=agenda;return person;
}
@interface HAtomicRenewalCity : HChoiceCityFixture
@property(nonatomic) BOOL blockRoutes;
@end
@implementation HAtomicRenewalCity
- (float)surface:(simd_float2)p from:(NSNumber *)h { (void)p;(void)h;return 0; }
- (BOOL)blocks:(simd_float2)p radius:(float)r altitude:(float)y travelHeight:(NSNumber *)h {
    (void)r;(void)y;(void)h;
    return self.blockRoutes&&((p.x>15&&p.x<25&&fabsf(p.y)<1)||(p.y>15&&p.y<25&&fabsf(p.x-10)<1));
}
@end
static void CheckAtomicWorkRenewal(void) {
    // Same completed work leaf and ordinary objective in two immutable
    // collision fixtures. Failed route must not relabel the old work trip;
    // a proved route must commit the new street identity normally.
    simd_float2 points[]={LC2(0,0),LC2(10,0),LC2(20,0),LC2(40,0),LC2(65,0),
                          LC2(10,20),LC2(10,40),LC2(10,64),LC2(10,84)};
    const int edges[][2]={{0,1},{1,2},{2,3},{3,4},{1,5},{5,6},{6,7},{7,8}};
    NSMutableData *data=[NSMutableData dataWithBytes:"PWN1" length:4];DetourWord(data,9);DetourWord(data,8);DetourWord(data,1);
    for(int i=0;i<9;++i)for(int axis=0;axis<2;++axis){float f=points[i][axis];uint32_t bits;memcpy(&bits,&f,4);DetourWord(data,bits);}
    uint8_t zero=0,work=HWalkWork;
    for(int i=0;i<8;++i){DetourWord(data,edges[i][0]);DetourWord(data,edges[i][1]);DetourWord(data,UINT32_MAX);[data appendBytes:&zero length:1];}
    DetourWord(data,0);[data appendBytes:&work length:1];
    NSData *encoded=[data compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];
    for(int blocked=1;blocked>=0;--blocked){
        HAtomicRenewalCity *city=[HAtomicRenewalCity new];city.blockRoutes=blocked;
        HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:@{@"packed":[encoded base64EncodedStringWithOptions:0],@"dwell":@{@"version":@1,@"anchors":@[]}}
                                                            city:(id<HCity>)city];HCheck(network);
        HPerson *owner=Person(@"renewal-occupied",LC2(-20,-20),0,@"local");
        HWalkAgenda *occupied=[HWalkAgenda new];[occupied setValue:@3 forKey:@"goal"];owner.agenda=occupied;
        NSMutableArray *people=[NSMutableArray arrayWithObject:owner];[network setValue:people forKey:@"activePeople"];
        uint32_t seed=0;
        for(;seed<1024;++seed)
            if([network chooseStreetFrom:0 position:points[0] seed:ChoiceMix(seed+7919) focus:NULL except:nil]==4)break;
        HCheck(seed<1024);
        HPerson *visitor=Person(@"completed-work-leaf",points[0],M_PI_2,@"local");
        HWalkAgenda *agenda=[HWalkAgenda new];[agenda setValue:network forKey:@"network"];
        [agenda setValue:@(seed) forKey:@"seed"];[agenda setValue:@0 forKey:@"current"];[agenda setValue:@0 forKey:@"lastNode"];
        [agenda setValue:@0 forKey:@"goal"];[agenda setValue:@0 forKey:@"work"];[agenda setValue:@(-1) forKey:@"home"];
        [agenda setValue:@(HWalkWork) forKey:@"destination"];[agenda setValue:@1 forKey:@"completedTrips"];
        [agenda setValue:@YES forKey:@"dwelling"];[agenda setValue:@YES forKey:@"visiting"];[agenda setValue:@(-1) forKey:@"retreat"];
        NSDictionary *oldGates=@{},*oldNodes=@{@1:@0};
        [agenda setValue:oldGates forKey:@"gates"];[agenda setValue:oldNodes forKey:@"nodesAt"];
        HPatrol *old=Patrol(@[HBox(points[1]),HBox(points[0])],1.5f,1);
        visitor.agenda=agenda;visitor.patrol=old;[people addObject:visitor];
        BOOL routed=[network route:agenda person:visitor time:0];HCheck(routed==!blocked);
        HCheck(agenda.completedTrips==1&&agenda.seed==seed&&[[agenda valueForKey:@"current"] integerValue]==0&&
               [[agenda valueForKey:@"lastNode"] integerValue]==0&&[[agenda valueForKey:@"work"] integerValue]==0&&
               [[agenda valueForKey:@"home"] integerValue]==-1&&simd_equal(visitor.position,points[0]));
        if(blocked){
            HCheck(agenda.destination==HWalkWork&&[[agenda valueForKey:@"goal"] integerValue]==0&&
                   visitor.patrol==old&&old.next==1&&[[agenda valueForKey:@"gates"] isEqual:oldGates]&&
                   [[agenda valueForKey:@"nodesAt"] isEqual:oldNodes]);
            // Repeated failed renewal preserves the same typed identity.
            HCheck(![network route:agenda person:visitor time:2]&&agenda.destination==HWalkWork&&
                   agenda.completedTrips==1&&[[agenda valueForKey:@"goal"] integerValue]==0&&visitor.patrol==old);
        }else{
            NSInteger goal=[[agenda valueForKey:@"goal"] integerValue];HCheck(goal==4);
            HCheck(agenda.destination==HWalkStreet&&visitor.patrol!=old);
            for(int i=1;i<=3600&&agenda.completedTrips==1;++i){
                simd_float2 before=visitor.position;[visitor followObjective:dt time:i*dt];
                HCheck(simd_distance(before,visitor.position)<.031f&&
                       ![city blocks:visitor.position radius:.24f altitude:0 travelHeight:nil]);
            }
            HCheck(agenda.completedTrips==2&&simd_distance(visitor.position,points[goal])<.04f);
        }
    }
    puts("PASS: failed street renewal preserves typed work identity, target, addresses, gates, path and trip count; verified renewal commits and walks to its real destination.");
}

static void CheckDaySchedule(void) {
    // Shared clock arithmetic is the existing presentation clock, now
    // available to headless simulation. Fixed review overrides wrap too.
    HCityClock clock={1800,12,-1};
    HCheck(HCityClockHour(clock,0)==12&&HCityClockHour(clock,900)==0&&HCityClockHour(clock,1800)==12);
    clock.fixedHour=7.25f;HCheck(HCityClockHour(clock,999)==7.25f);
    LCCityMap *actual=HTestCity();
    HCityClock configured=HCityClockForRoots(actual.roots);
    for(int i=0;i<=4;++i)
        HCheck(fabsf([actual hourAtSimulationTime:i*450.]-HCityClockHour(configured,i*450.))<.001f);
    HDayChoiceCityFixture *city=[HDayChoiceCityFixture new];
    HWalkNetwork *network=DayScheduleNetwork(city,31);HCheck(network);
    static const HWalkPlace jobs[][4]={{HWalkWork,HWalkShop,HWalkWork,HWalkHome},
        {HWalkShop,HWalkTransit,HWalkShop,HWalkHome},{HWalkPark,HWalkShop,HWalkPark,HWalkHome},
        {HWalkWork,HWalkTransit,HWalkHome,HWalkShop}};
    NSUInteger distribution[4][5]={0};
    const float hours[]={0,8,12,19};
    for(int h=0;h<4;++h) {
        city.hour=hours[h];
        for(uint32_t seed=0;seed<256;++seed)for(NSUInteger trip=0;trip<4;++trip) @autoreleasepool {
            HPerson *person=DaySchedulePerson(network,seed,trip);
            HCheck([network route:person.agenda person:person time:0]);
            HWalkPlace actual=person.agenda.destination;
            HCheck(actual>=HWalkHome&&actual<HWalkStreet&&person.patrol.route.count>1);
            distribution[h][actual]++;
            if(h==2){
                uint32_t identity=ChoiceMix(seed);
                HCheck(actual==jobs[identity%4][(trip+(identity>>8))%4]);
            }
        }
        printf("Native day %.0f typed choices home/shop/work/park/transit %lu/%lu/%lu/%lu/%lu.\n",
               hours[h],distribution[h][0],distribution[h][1],distribution[h][2],distribution[h][3],distribution[h][4]);
    }
    HCheck(distribution[0][HWalkHome]>1024*.65&&distribution[1][HWalkWork]+distribution[1][HWalkTransit]>1024*.55&&
           distribution[3][HWalkHome]>1024*.45);
    HWalkNetwork *onlyShop=DayScheduleNetwork(city,1u<<HWalkShop);HCheck(onlyShop);
    for(int h=0;h<4;++h){
        city.hour=hours[h];
        for(int seed=0;seed<64;++seed){
            HPerson *person=DaySchedulePerson(onlyShop,seed,2);
            HCheck([onlyShop route:person.agenda person:person time:0]);
            // Fixed noon retains even the historical non-focused fallback.
            // Off-hour plans always try every actual destination class.
            HCheck(person.agenda.destination==HWalkShop||
                   (h==2&&person.agenda.destination==HWalkStreet));
        }
    }
    city.hour=8;
    HPerson *moving=DaySchedulePerson(network,42,0);
    HCheck([network route:moving.agenda person:moving time:0]);
    HPatrol *pending=moving.patrol;NSInteger goal=[[moving.agenda valueForKey:@"goal"] integerValue];HWalkPlace kind=moving.agenda.destination;
    city.hour=19; // clock changes, outstanding itinerary does not
    for(int i=1;i<=180;++i)[moving followObjective:dt time:i*dt];
    HCheck(moving.patrol==pending&&[[moving.agenda valueForKey:@"goal"] integerValue]==goal&&moving.agenda.destination==kind&&
           moving.agenda.completedTrips==0&&simd_distance(moving.position,LC2(0,0))>1);
    // A known actual home is not replaced by somebody else's address
    // when the actor is already there during off-hours.
    city.hour=0;
    HPerson *resident=DaySchedulePerson(network,45,0);
    resident.position=HForward(0)*76;
    [resident.agenda setValue:@4 forKey:@"home"];[resident.agenda setValue:@4 forKey:@"current"];[resident.agenda setValue:@4 forKey:@"lastNode"];
    HCheck([network route:resident.agenda person:resident time:0]&&
           [[resident.agenda valueForKey:@"home"] integerValue]==4&&resident.agenda.destination!=HWalkHome);
    puts("PASS: shared city clock, exact historical noon circuit, morning/evening/night route preferences, genuine unavailable-type fallback and pending-trip continuity.");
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
            blocked+=ActualCrowdBlocked(map,p);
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
static BOOL ActualCrowdBlocked(LCCityMap *map,HPerson *p){
    if(p.benchProgress){HCheck(p.benchFixture&&p.benchFloor&&HBenchMotionForAppearance(p.appearance));
        HCheck(p.agenda.destination==HWalkPark);return ![map publicBench:p.benchFixture.unsignedIntegerValue clearAt:p.position radius:.34f floor:p.benchFloor.floatValue];}
    return [map blocks:p.position radius:.24f altitude:[map surface:p.position from:nil] travelHeight:nil];
}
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
            blocked+=ActualCrowdBlocked(map,p);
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
        HCheck([HVehicleOccupantCast(car.model,NO) containsObject:driver.appearance]);
        if(car.civilianPassenger) {
            HCheck(![ids containsObject:car.civilianPassenger.identifier] &&
                   ![car.civilianPassenger.appearance isEqual:driver.appearance] &&
                   [HVehicleOccupantCast(car.model,YES) containsObject:car.civilianPassenger.appearance]); // fitted, no cloned pair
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
    CheckFittedDoorGeometry(tracks);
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

// Actual authored deck-edge lowered curbs must be real physical mesh
// support, not merely a graph/paint record. Probe both foot-width edges.
static void CheckNativeLocalRampCurbSupport(void) {
    NSDictionary *layout=LCReadCityJSON(HTestSurvey().directory,@"layout.json",NULL);
    NSArray *rows=layout[@"transportWayfinding"][@"crossings"];
    if(!rows.count)return;
    LCCityMap *city=HTestCity();
    for(NSDictionary *row in rows){
        NSArray *slopes=row[@"curbRamps"];HCheck(slopes.count==2);
        NSInteger w=[row[@"walk"] integerValue];
        HCheck(w>=0&&w<city.walkCount&&![city crossing:w]);
        NSArray<NSValue *> *loop=[city walkPoints:w];HCheck(loop.count>=4&&loop.count%2==0);
        NSArray<NSValue *> *zebra=[loop subarrayWithRange:NSMakeRange(0,loop.count/2+1)];
        float maxStep=0;NSUInteger deckOnly=0,probes=0;
        simd_float2 dir=simd_normalize(HVec(zebra.lastObject)-HVec(zebra.firstObject)),across={-dir.y,dir.x};
        for(int lateral=-1;lateral<=1;lateral++){
            float prev=NAN;
            for(NSUInteger i=0;i+1<zebra.count;i++){
                simd_float2 a=HVec(zebra[i])+across*(.35f*lateral),b=HVec(zebra[i+1])+across*(.35f*lateral);
                int steps=MAX(1,(int)ceilf(simd_distance(a,b)/.10f));
                for(int j=0;j<=steps;j++){
                    simd_float2 p=a+(b-a)*((float)j/steps);
                    NSNumber *ground=[city groundSurfaceAt:p],*deck=[city deckSurfaceAt:p elevation:[city bed:p] tolerance:.22f];
                    HCheck(ground||deck);
                    float y=[city surface:p from:nil];
                    HCheck((deck&&fabsf(y-deck.floatValue)<.025f)||(ground&&fabsf(y-ground.floatValue)<.025f));
                    HCheck(![city blocks:p radius:lateral==0?.38f:.038f altitude:-INFINITY travelHeight:@(y)]);
                    if(!ground&&deck)deckOnly++;
                    if(isfinite(prev))maxStep=fmaxf(maxStep,fabsf(y-prev));
                    prev=y;probes++;
                }
            }
        }
        HCheck(deckOnly>45);
        for(NSArray *slope in slopes){
            HCheck(slope.count==5&&fabsf([slope[4] floatValue]-.78f)<.001f);
            simd_float2 edge={[slope[0] floatValue],[slope[1] floatValue]},v={[slope[2] floatValue],[slope[3] floatValue]},side={-v.y,v.x};
            HCheck(fabsf(simd_length(v)-1.f)<.001f);
            NSNumber *d=[city deckSurfaceAt:edge elevation:[city bed:edge] tolerance:.22f];
            // Quantized boundary can fall a millimetre outside the triangle.
            if(!d)d=[city deckSurfaceAt:edge-v*.012f elevation:[city bed:edge] tolerance:.22f];
            HCheck(d!=nil);
            for(int lateral=-1;lateral<=1;lateral++){
                float previous=d.floatValue,first=NAN,last=NAN,firstRise=NAN,lastRise=NAN,step=0;
                for(int i=1;i<=16;i++){
                    simd_float2 p=edge+v*(1.56f*i/16.f)+side*(.35f*lateral);
                    NSNumber *ground=[city groundSurfaceAt:p];HCheck(ground);
                    float y=ground.floatValue;
                    HCheck(![city blocks:p radius:lateral==0?.38f:.038f altitude:-INFINITY travelHeight:@(y)]);
                    if(!isfinite(first)){first=y;firstRise=y-[city trafficGround:p];}last=y;lastRise=y-[city trafficGround:p];step=fmaxf(step,fabsf(y-previous));previous=y;
                }
                printf("ACTUAL_NATIVE_CURB edge=(%.3f,%.3f) lateral=%d deck=%.4f firstWalk=%.4f farWalk=%.4f maxPhysicalStep=%.4fm.\n",edge.x,edge.y,lateral,d.floatValue,first,last,step);
                HCheck(step<=.12f&&lastRise-firstRise>.045f);
            }
        }
        printf("ACTUAL_LOWERED_RAMP_SUPPORT walk=%ld probes=%lu deckOnly=%lu maxPhysicalStep=%.4fm.\n",(long)w,(unsigned long)probes,(unsigned long)deckOnly,maxStep);fflush(stdout);
        HCheck(maxStep<=.12f);
    }
}

@interface HWalkNetwork (HLocalRampWitness)
- (simd_float2)point:(int)i;
- (BOOL)searchFrom:(int)from to:(int)goal avoid:(simd_int2)avoid;
- (NSArray<NSValue *> *)geometryFrom:(int)from to:(int)goal gates:(NSMutableDictionary *)gates nodesAt:(NSMutableDictionary *)nodesAt lanes:(BOOL)lanes;
@end

// Physical new local zebra: actual map, signed stop/curb metadata, actual
// graded portal lane/native fleet, ordinary unsignalized walking. Include a
// full-visibility normal arrival and the precise prior late-contact conflict
// without deleting the failing state. No actor is repositioned after setup.
static BOOL CheckLocalRampArrival(LCCityMap *city,HWorld *world,NSDictionary *row,NSDictionary *approach,
                                 NSArray<NSValue *> *zebra,BOOL reverse,int scenario) {
    NSInteger flow=[approach[@"flow"] integerValue];
    HCheck(flow>=0&&flow<city.flowCount);
    NSArray<NSValue *> *lane=[city flowPoints:flow];
    NSUInteger zebraSegment=0,laneSegment=0;
    simd_float2 hit=0;BOOL found=NO;
    for(NSUInteger i=0;i+1<zebra.count&&!found;i++)
        for(NSUInteger j=0;j+1<lane.count&&!found;j++)
            if(CrossSegments(HVec(zebra[i]),HVec(zebra[i+1]),HVec(lane[j]),HVec(lane[j+1]),&hit)) {
                zebraSegment=i;laneSegment=j;found=YES;
            }
    HCheck(found);
    simd_float2 first=HVec(zebra.firstObject),last=HVec(zebra.lastObject);
    simd_float2 walkDir=simd_normalize(last-first);
    simd_float2 laneDir=simd_normalize(HVec(lane[laneSegment+1])-HVec(lane[laneSegment]));
    NSUInteger carNext=0,pedNext=1;
    float legal=[approach[@"speed"] floatValue],sight=[approach[@"brakingSight"] floatValue];
    HCheck(legal>0&&legal<=10.05f&&sight>=legal*legal/4.5f+2.99f);
    BOOL emergency=scenario==2,ground=[row[@"surface"] isEqual:@"ground"];
    float arrivalDistance=ground?sight+([approach[@"centerAt"] floatValue]-[approach[@"stopAt"] floatValue]):sight;
    simd_float2 carStart=BackFromIntersection(lane,laneSegment,hit,emergency?4.4f:arrivalDistance,&carNext);
    if(!emergency) {
        NSArray *reported=approach[@"approach"];
        simd_float2 expected={ [reported[0] floatValue], [reported[1] floatValue] };
        HCheck(simd_distance(carStart,expected)<.09f);
    } else HCheck(simd_distance(carStart,hit)>4.3f);
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];
    NSMutableArray *route=[zebra mutableCopy];
    if(scenario==1) {
        // Start on the actual original safe sidewalk node and traverse its
        // certified connector into the same curb; this creates a genuinely
        // later arrival without teleporting the pedestrian into the lane.
        int side=reverse?1:0;
        int from=[row[@"connectedOldNodes"][side] intValue],curb=[row[@"curbNodes"][side] intValue];
        NSMutableDictionary *gates=[NSMutableDictionary dictionary],*nodes=[NSMutableDictionary dictionary];
        HCheck([network searchFrom:from to:curb avoid:(simd_int2){-1,-1}]);
        NSArray<NSValue *> *access=[network geometryFrom:from to:curb gates:gates nodesAt:nodes lanes:NO];
        HCheck(access.count>=2&&gates.count==0&&simd_distance(HVec(access.lastObject),first)<.005f);
        float len=0;for(NSUInteger i=1;i<access.count;i++)len+=simd_distance(HVec(access[i]),HVec(access[i-1]));
        HCheck(len>.05f&&len<8.f);
        route=[access mutableCopy];
        [route addObjectsFromArray:[zebra subarrayWithRange:NSMakeRange(1,zebra.count-1)]];
        printf("Native actual sidewalk approach node%d→curb%d %.3fm.\n",from,curb,len);
    }
    simd_float2 pedStart=HVec(route.firstObject);
    if(emergency)pedStart=BackFromIntersection(zebra,zebraSegment,hit,1.25f,&pedNext);
    // Initial observation position is selected on actual collision-clear
    // ground outside the route. No movement of either actor after setup.
    BOOL observer=NO;
    for(int radius=10;radius<=20&&!observer;radius+=2)for(int a=0;a<16&&!observer;a++){
        float angle=(float)a*(float)M_PI/8;
        simd_float2 p=hit+((simd_float2){cosf(angle),sinf(angle)})*radius;
        NSNumber *y=[city groundSurfaceAt:p];
        if(y&&fabsf(simd_dot(p-hit,walkDir))>7.f&&![city blocks:p radius:.38f altitude:-INFINITY travelHeight:y]){
            [world.player enter:HActivityOnFoot vehicle:nil at:p];observer=YES;
        }
    }
    HCheck(observer);
    HPerson *walker=Person(@"actual-ramp-zebra-walker",pedStart,HBearing(HVec(route[pedNext])-pedStart),@"local");
    HWalkAgenda *agenda=[HWalkAgenda new];
    [agenda setValue:network forKey:@"network"];[agenda setValue:@(-1) forKey:@"retreat"];
    walker.agenda=agenda;
    HPatrol *walk=Patrol(route,1.5,(int)pedNext);
    walk.crossing=nil;walk.waiting=NO;walker.patrol=walk;
    HCar *car=Car(@"actual-ramp-zebra-driver",carStart,HBearing(HVec(lane[carNext])-carStart),1);
    car.speed=emergency?fminf(8,legal):legal;
    float initial=car.speed;
    HPatrol *drive=Patrol(lane,emergency?initial:[city flowSpeed:flow],(int)carNext);
    drive.flow=@(flow);car.patrol=drive;
    // The full normal route uses the exact legal speed and grade profile.
    // The emergency case deliberately retains the original reviewed late
    // fixture's native patrol setup to reproduce its precise failure.
    if(!emergency){
        drive.heights=[city flowHeights:flow];drive.speedProfile=[city flowSpeedProfile:flow];
        drive.yieldSegments=[city flowYieldSegments:flow];
    }
    car.travelHeight=@([city surface:carStart from:nil]);
    world.cars=@[car];world.npcs=@[walker];
    float minGap=INFINITY,furthestCar=-INFINITY,furthestPed=-INFINITY,minCarSpeed=INFINITY;
    BOOL stopped=NO,yielded=NO,passed=NO;
    float clear=ground?simd_dot(last-hit,walkDir)-.18f:fminf(1.7f,simd_dot(last-hit,walkDir)-.18f);
    HCheck(clear>.8f);
    for(int i=1;i<=1800;i++) {
        Tick(world,(HarborInput){0});
        minGap=fminf(minGap,[car bodySignedDistanceTo:walker.position]);
        furthestCar=fmaxf(furthestCar,simd_dot(car.position-hit,laneDir));
        furthestPed=fmaxf(furthestPed,simd_dot(walker.position-hit,walkDir));
        if(furthestPed<clear) {
            minCarSpeed=fminf(minCarSpeed,car.speed);
            stopped|=car.speed<.2f;
            yielded|=car.speed<initial-1.f;
        }
        if(i%300==0) {
            simd_float2 nose=HForward(car.yaw),right={-nose.y,nose.x},delta=walker.position-car.position;
            printf("Ramp native trace scenario%d reverse%d tick%d walker=(%.3f,%.3f) car=(%.3f,%.3f) speed %.3f/%.3f longitudinal %.3f lateral %.3f body %.3f.\n",
                   scenario,reverse,i,walker.position.x,walker.position.y,car.position.x,car.position.y,walker.speed,car.speed,simd_dot(delta,nose),simd_dot(delta,right),[car bodySignedDistanceTo:walker.position]);
        }
        if(furthestPed>=clear&&furthestCar>4.0f){passed=YES;break;}
    }
    printf("%s walk=%ld scenario=%d reverse=%d flow=%ld legal=%.3f sight=%.3f initial=%.3f minCarspeed=%.3f minBodyGap=%.3f stopped=%d yielded=%d pedAdvance=%.3f carAdvance=%.3f bothResumed=%d elapsed=%.3f.\n",
           ground?"GROUND_ZEBRA_RESULT":"RAMP_RESULT",(long)[row[@"walk"] integerValue],scenario,reverse,(long)flow,legal,sight,initial,minCarSpeed,minGap,stopped,yielded,furthestPed,furthestCar,passed,world.elapsed);
    fflush(stdout);
    // A normal crossing that harmlessly clears before the driver reaches it
    // need not force a full stop. The exact emergency witness must stop and
    // resume; the same collision safety bound is retained for every case.
    return passed&&minGap>=.24f&&(!emergency||stopped);
}
static void CheckRealLocalRampCrossings(void) {
    NSDictionary *layout=LCReadCityJSON(HTestSurvey().directory,@"layout.json",NULL);
    NSArray *rows=layout[@"transportWayfinding"][@"crossings"];
    if(NSProcessInfo.processInfo.environment[@"HARBOR_REQUIRE_RAMP_CROSSING"])HCheck(rows.count>0);
    NSArray<LCLocalZebraCrossing *> *controls=HTestCity().localYieldCrossings;
    NSUInteger decks=0;for(LCLocalZebraCrossing *cross in controls)if(!cross.ground)decks++;
    HCheck(rows.count==decks);
    BOOL all=YES,witnessed=NO;
    for(NSDictionary *row in rows) {
        LCCityMap *city=HTestCity();
        NSInteger w=[row[@"walk"] integerValue];
        HCheck(w>=0&&w<city.walkCount&&![city crossing:w]);
        LCLocalZebraCrossing *actual=nil;
        for(LCLocalZebraCrossing *z in controls)if(z.walk==w){actual=z;break;}
        HCheck(actual&&actual.approaches.count==[row[@"actualApproaches"] count]);
        for(LCLocalZebraApproach *stop in actual.approaches){
            NSDictionary *src=nil;for(NSDictionary *candidate in row[@"actualApproaches"])if([candidate[@"flow"] integerValue]==stop.flow){src=candidate;break;}
            HCheck(src&&stop.sight>=[src[@"speed"] floatValue]*[src[@"speed"] floatValue]/4.5f+2.99f&&fabsf(stop.sight-[src[@"brakingSight"] floatValue])<.003f&&stop.stopSegment>=0);
            NSArray *point=src[@"stopPoint"];
            HCheck(simd_distance(stop.stopPoint,((simd_float2){[point[0] floatValue],[point[1] floatValue]}))<.018f);
            printf("NATIVE_LOCAL_ZEBRA_STOP walk=%ld flow=%ld segment=%ld offset=%.4fm stop=(%.4f,%.4f) normal=(%.4f,%.4f) sight=%.3fm.\n",
                   (long)w,(long)stop.flow,(long)stop.stopSegment,stop.stopOffset,stop.stopPoint.x,stop.stopPoint.y,stop.normal.x,stop.normal.y,stop.sight);
        }
        NSArray<NSValue *> *loop=[city walkPoints:w];
        HCheck(loop.count>=4&&loop.count%2==0);
        NSArray<NSValue *> *zebra=[loop subarrayWithRange:NSMakeRange(0,loop.count/2+1)];
        simd_float2 first=HVec(zebra.firstObject),last=HVec(zebra.lastObject);
        HCheck([city groundSurfaceAt:first]&&[city groundSurfaceAt:last]);
        NSUInteger actualDeckPoints=0,probes=0;float maxGradeStep=0,previous=NAN;
        for(NSUInteger i=0;i+1<zebra.count;i++) {
            simd_float2 a=HVec(zebra[i]),b=HVec(zebra[i+1]);
            int steps=MAX(1,(int)ceilf(simd_distance(a,b)/.10f));
            for(int j=0;j<=steps;j++) {
                simd_float2 p=a+(b-a)*((float)j/steps);
                NSNumber *ground=[city groundSurfaceAt:p],*deck=[city deckSurfaceAt:p elevation:[city bed:p] tolerance:.21f];
                HCheck(ground||deck);
                float y=[city surface:p from:nil];
                HCheck((deck&&fabsf(y-deck.floatValue)<.025f)||(ground&&fabsf(y-ground.floatValue)<.025f));
                HCheck(![city blocks:p radius:.38f altitude:-INFINITY travelHeight:@(y)]);
                if(!ground&&deck)actualDeckPoints++;
                if(isfinite(previous))maxGradeStep=fmaxf(maxGradeStep,fabsf(y-previous));
                previous=y;probes++;
            }
        }
        HCheck(actualDeckPoints>15&&maxGradeStep<=.12f);
        printf("RAMP_SUPPORT walk=%ld probes=%lu deckOnly=%lu maxStep=%.4fm.\n",(long)w,(unsigned long)probes,(unsigned long)actualDeckPoints,maxGradeStep);
        NSArray *approaches=row[@"actualApproaches"];HCheck(approaches.count>0);
        for(NSDictionary *approach in approaches)for(int reverse=0;reverse<2;reverse++){
            NSArray *path=reverse?[[zebra reverseObjectEnumerator] allObjects]:zebra;
            for(int scenario=0;scenario<3;scenario++) {
                if(scenario==2&&reverse)continue; // exact prior late failure, no duplicate
                HWorld *world=HTestWorld();
                BOOL passed=CheckLocalRampArrival((LCCityMap *)world.city,world,row,approach,path,reverse,scenario);
                all&=passed;witnessed=YES;
            }
        }
    }
    if(NSProcessInfo.processInfo.environment[@"HARBOR_REQUIRE_RAMP_CROSSING"])HCheck(witnessed);
    HCheck(all);
}

// Normal vehicle and two ordinary opposite walkers on the *actual* source
// zebra and its actual verified passing lanes from the no-progress receipt.
// Test IDs only select the reproduced fixture; source/runtime fit is generic.
static BOOL CheckObservedGroundZebraPair(LCCityMap *city,LCLocalZebraCrossing *z,LCLocalZebraApproach *stop) {
    HWorld *world=HTestWorld();
    NSArray<NSValue *> *loop=[city walkPoints:z.walk];
    NSArray<NSValue *> *cross=[loop subarrayWithRange:NSMakeRange(0,loop.count/2+1)];
    NSArray<NSValue *> *lane=[city flowPoints:stop.flow];
    NSUInteger j=stop.stopSegment+1;
    simd_float2 initial=BackFromIntersection(lane,stop.stopSegment,stop.stopPoint,stop.sight,&j);
    HCheck(j>0&&j<lane.count&&simd_distance(initial,stop.stopPoint)>21.f);
    HCarModel *model=nil;
    for(HCarModel *m in [HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:nil])
        if(simd_distance(m.halfSize,(simd_float2){.934f,2.766f})<.004f){HCheck(!model);model=m;}
    HCheck(model!=nil);
    HCar *car=[[HCar alloc]initWithID:@"actual-ordinary-zebra-body" position:initial yaw:HBearing(HVec(lane[j])-initial) style:1 model:model];
    car.speed=[city flowSpeed:stop.flow];
    HCheck(car.speed>9.6f&&car.speed<9.8f);
    HPatrol *drive=Patrol(lane,car.speed,(int)j);
    drive.flow=@(stop.flow);drive.heights=[city flowHeights:stop.flow];drive.speedProfile=[city flowSpeedProfile:stop.flow];
    drive.yieldSegments=[city flowYieldSegments:stop.flow];car.patrol=drive;
    car.travelHeight=@([city surface:initial from:nil]);

    NSMutableArray *otherSide=[NSMutableArray arrayWithCapacity:cross.count];
    for(NSValue *v in cross.reverseObjectEnumerator){
        simd_float2 q=HVec(v)-z.normal*.68f;NSNumber *floor=[city groundSurfaceAt:q];
        HCheck(floor&&![city blocks:q radius:.24f altitude:-INFINITY travelHeight:floor]);
        [otherSide addObject:HBox(q)];
    }
    HPerson *east=Person(@"actual-zebra-center-walker",HVec(cross.firstObject),HBearing(z.direction),@"local");
    HPerson *west=Person(@"actual-zebra-opposite-lane-walker",HVec(otherSide.firstObject),HBearing(-z.direction),@"local");
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:city.pedestrianNetwork city:city];
    NSMutableArray *people=[NSMutableArray arrayWithObjects:east,west,nil];
    [network setValue:people forKey:@"activePeople"];
    for(HPerson *p in people){
        HWalkAgenda *agenda=[HWalkAgenda new];
        [agenda setValue:network forKey:@"network"];[agenda setValue:@(-1) forKey:@"retreat"];
        p.agenda=agenda;p.patrol=Patrol(p==east?cross:otherSide,p==east?1.82f:1.73f,1);
    }
    // A real clear observer does not create another crossing hazard.
    simd_float2 middle=(z.first+z.last)*.5f;BOOL observed=NO;
    for(int radius=20;radius<=30&&!observed;radius+=2)for(int a=0;a<16&&!observed;a++){
        float theta=a*(float)M_PI/8;simd_float2 q=middle+(simd_float2){cosf(theta),sinf(theta)}*radius;
        NSNumber *floor=[city groundSurfaceAt:q];
        if(floor&&fabsf(simd_dot(q-middle,z.direction))>15.f&&![city blocks:q radius:.38f altitude:-INFINITY travelHeight:floor]){
            [world.player enter:HActivityOnFoot vehicle:nil at:q];observed=YES;
        }
    }
    HCheck(observed);world.cars=@[car];world.npcs=people;
    float minGap=INFINITY,minPeople=INFINITY,minStop=INFINITY,maxForward=-INFINITY;
    BOOL stopped=NO,eastDone=NO,westDone=NO,passed=NO;
    for(int tick=1;tick<=2100;tick++){
        Tick(world,(HarborInput){0});
        minGap=fminf(minGap,fminf([car bodySignedDistanceTo:east.position],[car bodySignedDistanceTo:west.position]));
        minPeople=fminf(minPeople,simd_distance(east.position,west.position));
        eastDone|=simd_distance(east.position,HVec(cross.lastObject))<.20f;
        westDone|=simd_distance(west.position,HVec(otherSide.lastObject))<.20f;
        float eastAlong=simd_dot(east.position-z.first,z.direction),westAlong=simd_dot(west.position-z.first,z.direction);
        BOOL activePaint=(eastAlong>=z.deckMin-.38f&&eastAlong<=z.deckMax+.38f)||
                         (westAlong>=z.deckMin-.38f&&westAlong<=z.deckMax+.38f);
        if(activePaint){
            simd_float2 f=HForward(car.yaw),r={-f.y,f.x};
            float extent=fabsf(simd_dot(f,stop.normal))*model.halfSize.y+fabsf(simd_dot(r,stop.normal))*model.halfSize.x;
            minStop=fminf(minStop,simd_dot(stop.stopPoint-car.position,stop.normal)-extent);
            stopped|=car.speed<.2f;
        }
        maxForward=fmaxf(maxForward,simd_dot(car.position-stop.stopPoint,stop.normal));
        if(eastDone&&westDone&&maxForward>7.f){passed=YES;break;}
    }
    printf("ACTUAL_GROUND_OPPOSING_PAIR walk=%ld flow=%ld model=%s carStopped=%d eastFarCurb=%d westFarCurb=%d continued=%d bodyGap=%.3fm pedestrianGap=%.3fm upstreamNose=%.3fm elapsed=%.3fs.\n",
           (long)z.walk,(long)stop.flow,model.identifier.UTF8String,stopped,eastDone,westDone,passed,minGap,minPeople,minStop,world.elapsed);fflush(stdout);
    return passed&&stopped&&minGap>=.365f&&minPeople>=.63f&&minStop>=.05f;
}

static void CheckSeaLevelTriangleContact(LCCityMap *city) {
    // Exact 14 real packed curb-edge probes revealed by the native audit:
    // chosen physical WALK triangles have Y=(.125,0,0), a rounding-only
    // negative barycentric weight <6e-8, adjacent ROAD/STRIPE triangles Y=0.
    // Their physical support is zero metres, not sea/water/hidden terrain.
    const float z[]={129.1f,200.9f,219.1f,265.9f,284.1f,400.9f,419.1f};
    const float x[]={-641.5f,-648.5f};
    NSUInteger supported=0;
    for(int i=0;i<7;i++)for(int j=0;j<2;j++){
        simd_float2 point={x[j],z[i]};NSNumber *ground=[city groundSurfaceAt:point];
        HCheck(ground&&ground.floatValue>=0&&ground.floatValue<.00001f);
        HCheck(![city blocks:point radius:.38f altitude:-INFINITY travelHeight:ground]);
        ++supported;
    }
    // Existing independently verified actual MissionLayerReview sites:
    // a real water bridge and hidden cut remain non-ground, while the
    // real ground surface high above the Summit tunnel remains valid.
    simd_float2 water={918,-700},cut={-650,-972},underpass={-120,-968};
    HCheck(![city groundSurfaceAt:water]&&[city deckSurfaceAt:water elevation:10.5f tolerance:.5f]);
    HCheck(![city groundSurfaceAt:cut]&&[city deckSurfaceAt:cut elevation:17.8f tolerance:2.f]);
    NSNumber *ground=[city groundSurfaceAt:underpass],*tunnel=[city deckSurfaceAt:underpass elevation:15.02f tolerance:.5f];
    HCheck(ground&&tunnel&&ground.floatValue-tunnel.floatValue>10.f);
    printf("ACTUAL_SEA_LEVEL_CONTACT corrected=%lu/14 exact physical curb samples; real water/hidden cut rejected and separated tunnel retained.\n",(unsigned long)supported);fflush(stdout);
}

static void CheckRealOrdinaryGroundZebras(void) {
    LCCityMap *city=HTestCity();
    NSDictionary *layout=LCReadCityJSON(HTestSurvey().directory,@"layout.json",nil);
    NSArray *rows=layout[@"transportWayfinding"][@"groundCrossings"];
    if(!rows.count)return;
    CheckSeaLevelTriangleContact(city);
    NSMutableArray<LCLocalZebraCrossing *> *grounds=[NSMutableArray array];
    for(LCLocalZebraCrossing *z in city.localYieldCrossings)if(z.ground)[grounds addObject:z];
    HCheck(rows.count==grounds.count);
    // All source certificates must bind to actual old walk slots, not any
    // newly authored route or signed signal. Verify native spatial lookup.
    for(LCLocalZebraCrossing *z in grounds){
        HCheck(![city crossing:z.walk]&&z.approaches.count&&[[city localYieldCrossingsAt:z.first] containsObject:z]&&[[city localYieldCrossingsAt:z.last] containsObject:z]);
        // Previously certified survey-only but *actual packed native*
        // grade spans .546/.494/.478m exceeded the shared .47m limit.
        // Generic source must independently refuse those steep corridors.
        HCheck(z.walk!=2816&&z.walk!=2987&&z.walk!=3040);
        for(LCLocalZebraApproach *a in z.approaches)HCheck(isfinite(a.sight)&&a.sight<=45.f&&[city groundSurfaceAt:a.stopPoint]);
    }
    LCLocalZebraCrossing *observed=nil;
    for(LCLocalZebraCrossing *z in grounds)if(z.walk==3117){observed=z;break;}
    HCheck(observed!=nil);LCLocalZebraApproach *flow=nil;
    for(LCLocalZebraApproach *a in observed.approaches)if(a.flow==16){flow=a;break;}
    HCheck(flow!=nil&&CheckObservedGroundZebraPair(city,observed,flow));
    // Stable geometry/order representatives at three independent ends of
    // the certified catalogue, not hand-picked successful actor IDs.
    NSMutableArray *others=[grounds mutableCopy];[others removeObject:observed];
    if(others.count){
        NSUInteger indices[]={0,others.count/2,others.count-1};
        NSMutableSet *done=[NSMutableSet set];
        for(int i=0;i<3;i++){
            LCLocalZebraCrossing *z=others[indices[i]];if([done containsObject:z])continue;[done addObject:z];
            NSDictionary *row=nil;for(NSDictionary *v in rows)if([v[@"walk"] integerValue]==z.walk){row=v;break;}
            HCheck(row!=nil);NSDictionary *approach=[row[@"actualApproaches"] firstObject];
            NSArray<NSValue *> *loop=[city walkPoints:z.walk];
            NSArray<NSValue *> *zebra=[loop subarrayWithRange:NSMakeRange(0,loop.count/2+1)];
            for(int side=0;side<2;side++){
                HWorld *world=HTestWorld();
                NSArray *path=side?[[zebra reverseObjectEnumerator] allObjects]:zebra;
                HCheck(CheckLocalRampArrival((LCCityMap *)world.city,world,row,approach,path,side,0));
            }
        }
    }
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
    CheckNativeLocalRampCurbSupport();
    CheckRealLocalRampCrossings();
    CheckRealOrdinaryGroundZebras();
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
    CheckRetreatBlockAge();
    CheckPlaceDwell();
    CheckVisitorTailOrigins();
    CheckWalkCollisionProofCache();
    CheckWalkSearchReuse();
    CheckIndexedPlaceChoice();
    CheckSpatialIdentityReindex();
    CheckIndexedChoiceBounds();
    CheckIndexedChoiceActual();
    CheckCompactFootwaySidecar();
    CheckSearchActual();
    CheckActualDwellAnchors();
    CheckActualIndustrialWorkVisits();
    CheckAtomicWorkRenewal();
    CheckDaySchedule();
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
