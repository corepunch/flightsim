#import "Checks.h"
#import <Metal/Metal.h>

// The complete original neighborhood ride, not a cursor/pose simulation.
// Only refusal tests place actors before their first tick. The full test
// starts at the real player spawn, walks, interacts, drives the actual Bahia
// and completes the original mission before verifying a cold checkpoint.
static const float RideDT=1.f/30, RideAspect=16.f/9;
static BOOL (^const RideGround)(NSDictionary *)=^BOOL(NSDictionary *zone){
    HQuestSurface surface; return HQuestSurfaceDecode(zone,&surface)&&surface.layer==HQuestGround;
};

static simd_float2 RidePoint(id row) {
    simd_float2 p;HCheck(HPoint(row,&p));return p;
}

static HPerson *RideActor(HWorld *w,NSString *name) {
    for(HPerson *person in w.npcs)if([person.identifier isEqual:name])return person;
    return nil;
}
static HCar *RideCar(HWorld *w,NSString *name) {
    for(HCar *car in w.cars)if([car.identifier isEqual:name])return car;
    return nil;
}
static NSArray<NSValue *> *RidePoints(NSArray *rows) {
    NSMutableArray *out=[NSMutableArray array];
    for(id row in rows)[out addObject:HBox(RidePoint(row))];
    return out;
}
static void RideTick(HWorld *w,HarborInput input) {
    [w tick:input dt:RideDT aspect:RideAspect];
}
static NSData *RideData(NSArray *steps, NSString *identifier) {
    return [NSJSONSerialization dataWithJSONObject:@[@{@"id":identifier,@"title":@"Ride review fixture",@"steps":steps}]
                                            options:0 error:nil];
}
static HWorld *RideWorld(NSData *pack) {
    NSError *error=nil;
    HWorld *w=[[HWorld alloc]initWithDirectory:HTestMapDirectory() content:nil deferTraffic:YES error:&error];
    if(!w)NSLog(@"Ride map: %@",error.localizedDescription);
    HCheck(w);
    HCheck([w installQuestPack:pack error:&error]);
    return w;
}

static void RideRules(HWorld *w,NSArray *steps) {
    HMissionLog *log=[w.missions copy];
    simd_float2 a=RidePoint(steps[0][@"place"]),b=RidePoint(steps[2][@"zone"]),c=RidePoint(steps[3][@"zone"]);
    BOOL (^wrongFloor)(NSDictionary *)=^BOOL(NSDictionary *zone){return NO;};
    HCheck([log record:@"talk" actor:@"walker-150" position:a driving:NO speed:0 actors:nil time:1 permitsZone:RideGround]);
    HCheck(![log record:@"drive" actor:@"parked-192" position:a driving:YES speed:0 actors:nil time:2 permitsZone:RideGround]);
    HCheck([log record:@"drive" actor:@"parked-0" position:a driving:YES speed:0 actors:nil time:2 permitsZone:RideGround]);
    HCheck(log.stepIndex==2);
    HCheck(![log record:@"arrive" actor:@"parked-192" position:b driving:YES speed:0 actors:nil time:3 permitsZone:RideGround]);
    HCheck(![log record:@"arrive" actor:nil position:b driving:NO speed:0 actors:nil time:3 permitsZone:RideGround]);
    HCheck(![log record:@"arrive" actor:@"parked-0" position:b driving:YES speed:2 actors:nil time:3 permitsZone:RideGround]);
    HCheck(![log record:@"arrive" actor:@"parked-0" position:b driving:YES speed:0 actors:nil time:3 permitsZone:wrongFloor]);
    HCheck([log record:@"arrive" actor:@"parked-0" position:b driving:YES speed:0 actors:nil time:4 permitsZone:RideGround]);
    HCheck(log.stepIndex==3);
    NSSet *riders=[NSSet setWithObject:@"walker-150"];
    HCheck(![log record:@"arrive" actor:@"parked-0" position:c driving:YES speed:0 actors:nil time:5 permitsZone:RideGround]);
    HCheck(![log record:@"arrive" actor:@"parked-192" position:c driving:YES speed:0 actors:riders time:5 permitsZone:RideGround]);
    HCheck(![log record:@"arrive" actor:@"parked-0" position:c driving:YES speed:2 actors:riders time:5 permitsZone:RideGround]);
    HCheck(![log record:@"arrive" actor:@"parked-0" position:c driving:YES speed:0 actors:riders time:5 permitsZone:wrongFloor]);
    HCheck([log record:@"arrive" actor:@"parked-0" position:c driving:YES speed:0 actors:riders time:6 permitsZone:RideGround]);
    HCheck(log.missionIndex==1&&log.stepIndex==0&&w.missions.stepIndex==0);
    puts("PASS: real pack rule sequence rejects wrong car, on-foot, speed, wrong physical floor and missing rider.");
}

static void RefusePickup(NSDictionary *step,BOOL remote) {
    HWorld *w=RideWorld(RideData(@[step],@"ride-refusal-fixture"));
    HPerson *rider=RideActor(w,@"walker-150");
    HCar *car=RideCar(w,remote?@"parked-0":@"parked-192");
    HCheck(rider&&car);
    // Initial state only, in a distinct negative fixture. No fake success
    // and no state assignments after ticks to make either refusal pass.
    simd_float2 pickup=RidePoint(step[@"zone"]);
    car.position=pickup;car.yaw=M_PI_2;car.speed=0;
    car.travelHeight=[w.city groundSurfaceAt:pickup];
    rider.patrol=nil;
    [rider enter:HActivityOnFoot vehicle:nil at:remote?(simd_float2){-30.75,-112}: (simd_float2){-60.205,-112}];
    w.npcs=@[rider];w.cars=@[car];
    [(NSMutableSet *)[w valueForKey:@"persistent"] addObject:car.identifier];
    [w.player enter:HActivityDriving vehicle:car.identifier at:pickup];
    RideTick(w,(HarborInput){0});
    HCheck(w.missions.missionIndex==0&&w.missions.stepIndex==0&&rider.activity==HActivityOnFoot&&!rider.vehicleIdentifier);
    printf("PASS: real pickup rejects %s at the otherwise valid curb marker.\n",remote?"remote passenger":"wrong car");
}

static void RideWalk(HWorld *w,simd_float2 target) {
    for(int tick=0;tick<20/RideDT;++tick) @autoreleasepool {
        simd_float2 delta=target-w.player.position;float range=simd_length(delta);
        if(range<.18f){for(int i=0;i<5;++i)RideTick(w,(HarborInput){0});return;}
        simd_float2 f=HForward(w.cameraYaw),r={-f.y,f.x},move=delta/range*fminf(.50f,range*.8f);
        simd_float2 before=w.player.position;
        RideTick(w,(HarborInput){.move={simd_dot(move,r),simd_dot(move,f)}});
        HCheck(w.player.activity==HActivityOnFoot&&simd_distance(before,w.player.position)<.3f);
    }
    fprintf(stderr,"Ride walk blocked [%.2f,%.2f] toward [%.2f,%.2f]\n",w.player.position.x,w.player.position.y,target.x,target.y);
    HCheck(NO);
}

static void RideDrive(HWorld *w,NSArray<NSValue *> *points,NSInteger expected,float *distance) {
    HCar *car=w.currentCar;HCheck(car&&[car.identifier isEqual:@"parked-0"]);
    HPatrol *path=[HPatrol new];path.route=points;path.next=1;path.flow=@0;path.speed=4.5f;
    simd_float2 start=car.position,end=HVec(points.lastObject),previous=start;
    float length=0;for(NSUInteger i=1;i<points.count;++i)length+=simd_distance(HVec(points[i-1]),HVec(points[i]));
    float travelled=0,peakStep=0,peakError=0;
    for(int tick=0;tick<(int)((length/.8f+35)/RideDT);++tick) @autoreleasepool {
        float speed=car.speed,range=simd_distance(car.position,end);
        simd_float2 aim=[path lookAheadFrom:car.position metres:fmaxf(2.5f,1.8f+.4f*speed)];
        float error=HShortAngle(HBearing(aim-car.position)-car.yaw);
        float goal=fminf(path.speed,[path safeSpeedFrom:car.position brake:4]);
        goal=fminf(goal,fmaxf(1,4.5f-3*fabsf(error)));
        if(path.lastLeg||range<8)goal=fminf(goal,sqrtf(3*fmaxf(0,range-.25f)));
        HarborInput input={.move={HClamp(error*2.7f,-1,1),0},.gas=HClamp((goal-speed)*.55f,0,1),
            .brake=speed>.4f?HClamp((speed-goal)*.55f,0,1):0};
        if(range<.65f)input=(HarborInput){.brake=speed>.4f?1:0};
        RideTick(w,input);
        float step=simd_distance(previous,car.position);travelled+=step;peakStep=fmaxf(peakStep,step);previous=car.position;
        HCheck(w.currentCar==car&&car.damage==0&&step<.6f&&isfinite(w.playerBase));
        float lateral=INFINITY;
        for(NSInteger j=MAX(1,path.next-2);j<MIN((NSInteger)points.count,path.next+3);j++){
            simd_float2 a=HVec(points[j-1]),d=HVec(points[j])-a;
            float t=HClamp(simd_dot(car.position-a,d)/fmaxf(.001f,simd_length_squared(d)),0,1);
            lateral=fminf(lateral,simd_distance(car.position,a+d*t));
        }
        peakError=fmaxf(peakError,lateral);
        if(fabsf(car.speed)<.25f&&simd_distance(car.position,end)<.85f){
            HCheck(w.missions.missionIndex==0&&w.missions.stepIndex==expected&&travelled>length*.86f&&travelled<length*1.18f);
            *distance+=travelled;
            printf("PASS: actual ride drive %.1fm, expected %.1fm, stopped %.3f, error %.3fm, max tick %.3fm, tracking %.3fm.\n",
                   travelled,length,car.speed,simd_distance(car.position,end),peakStep,peakError);
            return;
        }
        if(!(tick%300)){
            printf("ride t=%.1f next=%ld/%lu x=%.2f z=%.2f speed=%.2f error=%.2f step=%ld damage=%u\n",
                   w.elapsed,(long)path.next,points.count,car.position.x,car.position.y,speed,range,(long)w.missions.stepIndex,car.damage);
            fflush(stdout);
        }
    }
    HCheck(NO);
}

static void NoRideCheckpoint(HWorld *w) {
    BOOL complete=YES;HCheck(![w takeCompletedCheckpoint:&complete]&&!complete);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc==3&&MTLCreateSystemDefaultDevice());
        NSData *pack=[NSData dataWithContentsOfFile:@(argv[1])];
        NSDictionary *fixture=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:nil];
        NSArray *defs=[NSJSONSerialization JSONObjectWithData:pack options:0 error:nil];
        HCheck(defs.count==1&&[defs[0][@"id"] isEqual:@"late-shift-ride"]&&fixture);
        NSArray *steps=defs[0][@"steps"];HCheck(steps.count==4);
        RefusePickup(steps[2],YES);RefusePickup(steps[2],NO);
        HWorld *w=RideWorld(pack);
        w.checkpointingEnabled=YES;
        HPerson *rider=RideActor(w,@"walker-150");
        HCar *taxi=RideCar(w,@"parked-0");
        HCheck(rider&&taxi&&[taxi.model.identifier isEqual:@"bahia"]);
        HCheck(simd_distance(taxi.position,(simd_float2){[fixture[@"startCar"][0] floatValue],[fixture[@"startCar"][1] floatValue]})<.03f);
        NSString *stockFirst=w.missions.definitions[1][@"id"];
        RideRules(w,steps);
        // Keep the actual parked cars and reserved stock contacts. Add one
        // isolated test pedestrian at the real drop sidewalk spot before
        // play begins, to exercise a blocked drop. It will walk away through
        // normal on-foot simulation, never be teleported or removed.
        simd_float2 drop=RidePoint(steps[3][@"dropAt"]);
        HPerson *blocker=[[HPerson alloc]initWithID:@"ride-review-blocker" position:drop yaw:0 appearance:rider.appearance];
        w.npcs=[w.npcs arrayByAddingObject:blocker];
        RideWalk(w,(simd_float2){w.player.position.x,-112});
        RideWalk(w,(simd_float2){-62.0,-112});
        RideTick(w,(HarborInput){.interact=true});
        HCheck(w.missions.stepIndex==1&&rider.activity==HActivityOnFoot);
        RideWalk(w,(simd_float2){taxi.position.x,-112});
        RideTick(w,(HarborInput){.interact=true});
        HCheck(w.carTransition);
        for(int i=0;i<15/RideDT&&w.carTransition;++i) @autoreleasepool {RideTick(w,(HarborInput){0});}
        HCheck(!w.carTransition&&w.currentCar==taxi&&w.missions.stepIndex==2);
        NoRideCheckpoint(w);
        float distance=0;
        RideDrive(w,RidePoints(fixture[@"pickup"]),3,&distance);
        HCheck(rider.activity==HActivityRiding&&[rider.vehicleIdentifier isEqual:taxi.identifier]);
        NoRideCheckpoint(w);
        RideDrive(w,RidePoints(fixture[@"ride"]),3,&distance);
        HCheck(distance>190&&w.currentCar==taxi&&rider.activity==HActivityRiding);
        NoRideCheckpoint(w);
        // The intended sidewalk is occupied, so no remote or obstructed
        // drop-out, no cursor advancement, no premature checkpoint.
        HPatrol *walk=[HPatrol new];walk.route=RidePoints(fixture[@"dropExitPath"]);walk.next=1;walk.speed=1.5f;
        [blocker startPatrol:walk];
        for(int i=0;i<12/RideDT&&w.missions.missionIndex==0;++i) @autoreleasepool {
            RideTick(w,(HarborInput){0});
        }
        HCheck(w.missions.missionIndex==1&&w.missions.stepIndex==0&&[w.missions.mission[@"id"] isEqual:stockFirst]);
        HCheck(rider.activity==HActivityOnFoot&&!rider.vehicleIdentifier&&simd_distance(rider.position,drop)<.01f);
        HCheck(simd_distance(blocker.position,drop)>=.76f&&[taxi bodyDistanceTo:drop]>.38f&&
               [w.city groundSurfaceAt:drop]&&fabsf(taxi.speed)<2);
        BOOL complete=NO;NSDictionary *row=[w takeCompletedCheckpoint:&complete];
        HCheck(complete&&row&&[row[@"progress"][@"completed"] integerValue]==1);
        HCheck([row[@"current"] isEqual:@"parked-0"]);
        simd_float2 final=w.player.position;
        HWorld *restored=RideWorld(pack);
        restored.checkpointingEnabled=YES;
        NSError *error=nil;
        HCheck([restored restoreCompletedCheckpoint:row error:&error]&&!error);
        HCheck(restored.missions.missionIndex==1&&restored.missions.stepIndex==0&&
               [restored.missions.mission[@"id"] isEqual:stockFirst]);
        HCheck([restored.occupiedCar isEqual:@"parked-0"]&&simd_distance(restored.player.position,final)<.03f);
        HPerson *after=RideActor(restored,@"walker-150");HCheck(!after||after.activity==HActivityOnFoot);
        HCheck(![restored.ridersInCurrentCar containsObject:@"walker-150"]);
        NoRideCheckpoint(restored);
        printf("PASS: uninterrupted original ride %.1fm, blocked drop waited for actual sidewalk walker, explicit on-foot drop, cold checkpoint restored stock campaign.\n",distance);
    }
    return 0;
}
