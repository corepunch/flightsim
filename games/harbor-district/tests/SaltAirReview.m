#import "Checks.h"
#import <Metal/Metal.h>

// Scoped physical acceptance review. The full authored mission is validated
// against the real map; the separate parking+walk fixture deliberately starts
// at step two's actual approach, using a distinct two-step suffix pack. It is
// NOT a continuous citywide playthrough and never assigns a running cursor.
static const float dt=1.f/30,aspect=16.f/9;
static BOOL (^const GroundContact)(NSDictionary *)=^BOOL(NSDictionary *zone){
    HQuestSurface surface; return HQuestSurfaceDecode(zone,&surface)&&surface.layer==HQuestGround;
};

static simd_float2 SaltPoint(id row) {
    simd_float2 p;
    HCheck(HPoint(row,&p));return p;
}

static HWorld *World(NSData *pack) {
    NSError *error=nil;
    // Keep the real static world, physical player car, door and contact
    // systems. No random traffic: dynamic bay conflicts need a separate test.
    HWorld *w=[[HWorld alloc]initWithDirectory:HTestMapDirectory() content:nil deferTraffic:YES error:&error];
    HCheck(w);
    HCheck([w installQuestPack:pack error:&error]);
    return w;
}

static NSArray<NSValue *> *Boxes(NSArray *rows) {
    NSMutableArray *out=[NSMutableArray array];
    for(id row in rows)[out addObject:HBox(SaltPoint(row))];
    return out;
}

static HCar *Driver(HWorld *w,NSArray<NSValue *> *path) {
    HCheck(w.elapsed==0&&path.count>=2);
    HCarModel *compact=nil;
    for(HCarModel *model in [HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:nil])
        if([model.identifier isEqual:@"pico"]){compact=model;break;}
    HCheck(compact&&compact.halfSize.x<=.99&&compact.halfSize.y<=2.18);
    simd_float2 start=HVec(path[0]), next=HVec(path[1]);
    NSNumber *level=[w.city groundSurfaceAt:start];
    HCheck(level&&[w clear:start radius:.4]);
    HCar *car=[[HCar alloc]initWithID:@"salt-air-review-car" position:start yaw:HBearing(next-start) style:0 model:compact];
    car.travelHeight=level;
    // Explicit deterministic fleet and cast, retaining the actual authored
    // mission actor. The ordinary HWorld tick creates and animates the car.
    w.cars=@[car];
    NSMutableArray *cast=[NSMutableArray array];
    for(HPerson *person in w.npcs)if([person.identifier isEqual:@"walker-150"])[cast addObject:person];
    HCheck(cast.count==1);w.npcs=cast;
    [(NSMutableSet *)[w valueForKey:@"persistent"] addObject:car.identifier];
    [w.player enter:HActivityDriving vehicle:car.identifier at:start];
    w.cameraYaw=car.yaw;
    return car;
}

static void Guidance(HWorld *w,simd_float2 a,simd_float2 b) {
    LCCityMap *city=(LCCityMap *)w.city;
    NSNumber *start=[city groundSurfaceAt:a], *goal=[city groundSurfaceAt:b];
    HCheck(start&&goal);
    HNavigationRoute *route=[city.navigation routeFrom:(simd_float3){a.x,start.floatValue,a.y} yaw:nil
                       to:(simd_float3){b.x,goal.floatValue,b.y} allowOtherDestinationLevel:NO];
    HCheck(route&&route.metres>1000&&route.startAccess<32&&route.goalAccess<32);
    // Guidance only: access links and steering through junctions are NOT
    // implied by these points. Validate actual layer for each graph sample.
    const simd_float3 *p=route.points.bytes;
    NSUInteger n=route.points.length/sizeof(*p);HCheck(n>10);
    for(NSUInteger i=0;i<n;++i){
        simd_float2 q={p[i].x,p[i].z};float floor=[city surface:q from:@(p[i].y)];
        HCheck(isfinite(floor)&&fabsf(floor-p[i].y)<2.25f);
    }
    printf("native ground road guidance %.1fm %.1fs access=%.2f/%.2fm (not a steering path)\n",
           route.metres,route.seconds,route.startAccess,route.goalAccess);
}

static void Rules(HWorld *w,simd_float2 first,simd_float2 second,simd_float2 contact) {
    HMissionLog *log=[w.missions copy];
    BOOL (^noContact)(NSDictionary *)=^BOOL(NSDictionary *row){return NO;};
    HCheck(![log record:@"arrive" actor:nil position:first driving:NO speed:0 actors:nil time:1 permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:first driving:YES speed:2 actors:nil time:1 permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:second driving:YES speed:0 actors:nil time:1 permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:first driving:YES speed:0 actors:nil time:1 permitsZone:noContact]);
    HCheck(log.stepIndex==0);
    HCheck([log record:@"arrive" actor:@"car" position:first driving:YES speed:0 actors:nil time:2 permitsZone:GroundContact]);
    HCheck(log.stepIndex==1);
    HCheck(![log record:@"arrive" actor:nil position:second driving:NO speed:0 actors:nil time:3 permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:second driving:YES speed:2 actors:nil time:3 permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:second driving:YES speed:0 actors:nil time:3 permitsZone:noContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:first driving:YES speed:0 actors:nil time:3 permitsZone:GroundContact]);
    HCheck([log record:@"arrive" actor:@"car" position:second driving:YES speed:0 actors:nil time:4 permitsZone:GroundContact]);
    HCheck(log.stepIndex==2);
    HCheck(![log record:@"talk" actor:@"wrong" position:contact driving:NO speed:0 actors:nil time:5 permitsZone:GroundContact]);
    HCheck([log record:@"talk" actor:@"walker-150" position:contact driving:NO speed:0 actors:nil time:6 permitsZone:GroundContact]);
    HCheck(log.missionIndex==1&&log.stepIndex==0&&[log.mission[@"id"] isEqual:w.missions.definitions[1][@"id"]]);
    HCheck(w.missions.missionIndex==0&&w.missions.stepIndex==0);
    puts("PASS: independent full sequence rejects wrong order, on-foot/moving arrival, wrong floor and wrong contact; stock follows.");
}

static void DriveStop(HWorld *w,NSArray<NSValue *> *route,float radius) {
    HCar *car=Driver(w,route);
    simd_float2 start=car.position,end=HVec(route.lastObject),previous=start;
    HPatrol *path=[HPatrol new];
    path.route=route;path.flow=@0;path.next=1; // finite, not the actual flow index: local steering only
    path.speed=4.5;
    float metres=0,peakStep=0;
    for (int tick=0;tick<45/dt;++tick) @autoreleasepool {
        float speed=car.speed,range=simd_distance(car.position,end);
        simd_float2 aim=[path lookAheadFrom:car.position metres:fmaxf(2.5f,1.8f+.4f*speed)];
        float error=HShortAngle(HBearing(aim-car.position)-car.yaw);
        float goal=fminf(path.speed,[path safeSpeedFrom:car.position brake:4]);
        goal=fminf(goal,fmaxf(1,4.5f-3*fabsf(error)));
        if(path.lastLeg||range<8)goal=fminf(goal,sqrtf(3*fmaxf(0,range-.25f)));
        HarborInput input={.move={HClamp(error*2.7f,-1,1),0},
            .gas=HClamp((goal-speed)*.55f,0,1),.brake=speed>.4f?HClamp((speed-goal)*.55f,0,1):0};
        if(range<.65f)input=(HarborInput){.brake=speed>.4f?1:0};
        NSInteger beforeStep=w.missions.stepIndex;
        [w tick:input dt:dt aspect:aspect];
        float step=simd_distance(previous,car.position);metres+=step;peakStep=fmaxf(peakStep,step);previous=car.position;
        HCheck(w.currentCar==car&&car.damage==0&&step<.6f);
        // The real HWorld chooses the cursor; we never set it.
        if(beforeStep==0&&w.missions.stepIndex==1)
            HCheck(simd_distance(car.position,end)<=radius&&fabsf(car.speed)<2);
        if(w.missions.stepIndex==1) {
            HCheck(w.missions.missionIndex==0);
            HCheck(simd_distance(car.position,end)<=radius+.5f);
            if(fabsf(car.speed)<.25f&&simd_distance(car.position,end)<.85f) {
                HCheck(metres>simd_distance(start,end)*.94f);
                printf("PASS: actual local drive %.1fm, %.1fs, end error %.3fm, stopped %.3fm/s, peak tick %.3fm\n",
                       metres,w.elapsed,simd_distance(car.position,end),car.speed,peakStep);
                return;
            }
        }
        if(!(tick%300)){
            printf("local drive t=%.1f x=%.2f z=%.2f speed=%.2f error=%.2f step=%ld\n",
                   w.elapsed,car.position.x,car.position.y,car.speed,range,(long)w.missions.stepIndex);fflush(stdout);
        }
    }
    HCheck(NO);
}

static void WalkTo(HWorld *w,simd_float2 target,float *distance) {
    simd_float2 previous=w.player.position;
    for (int tick=0;tick<15/dt;++tick) @autoreleasepool {
        simd_float2 delta=target-w.player.position;
        float range=simd_length(delta);
        if(range<.14f){
            for(int i=0;i<5;++i){
                simd_float2 before=w.player.position;
                [w tick:(HarborInput){0} dt:dt aspect:aspect];
                *distance+=simd_distance(before,w.player.position);
            }
            return;
        }
        simd_float2 f=HForward(w.cameraYaw),r={-f.y,f.x};
        simd_float2 move=delta/range*fminf(.45f,range*.8f);
        [w tick:(HarborInput){.move={simd_dot(move,r),simd_dot(move,f)}} dt:dt aspect:aspect];
        float step=simd_distance(previous,w.player.position);*distance+=step;previous=w.player.position;
        HCheck(w.player.activity==HActivityOnFoot&&step<.3f&&w.missions.stepIndex==1);
    }
    fprintf(stderr,"Walk blocked near [%.3f,%.3f], waypoint [%.3f,%.3f]\n",
            w.player.position.x,w.player.position.y,target.x,target.y);
    HCheck(NO);
}

static void ExitAndWalk(HWorld *w,NSArray<NSDictionary *> *waypoints,simd_float2 contact) {
    HCheck(w.missions.stepIndex==1&&[w.targetID isEqual:@"walker-150"]);
    HCar *car=w.currentCar; HCheck(car);
    [w tick:(HarborInput){.interact=true} dt:dt aspect:aspect];
    HCheck(w.carTransition);
    for(int tick=0;w.carTransition&&tick<10/dt;++tick) @autoreleasepool {
        [w tick:(HarborInput){0} dt:dt aspect:aspect];
    }
    HCheck(w.player.activity==HActivityOnFoot&&!w.currentCar);
    float distance=0;
    // If the driver's door leaves us on the carriageway side, walk around
    // the nose (never through the parked car) before joining the sidewalk.
    simd_float2 f=HForward(car.yaw),r={-f.y,f.x};
    if(simd_dot(w.player.position-car.position,r)<0){
        simd_float2 nose=car.position+f*(car.model.halfSize.y+1.1f);
        float flank=car.model.halfSize.x+.85f;
        WalkTo(w,nose-r*flank,&distance);WalkTo(w,nose+r*flank,&distance);
    }
    HCheck(simd_distance(w.player.position,SaltPoint(waypoints[0][@"point"]))<10);
    for(NSDictionary *row in waypoints){
        NSNumber *index=row[@"crossing"];
        if(index){
            id<HSignal> signal=[w.city crossing:index.integerValue];
            for(int i=0;signal&&![signal allowsWalkingAt:w.elapsed]&&i<180/dt;++i) @autoreleasepool {
                [w tick:(HarborInput){0} dt:dt aspect:aspect];
            }
            HCheck(!signal||[signal allowsWalkingAt:w.elapsed]);
        }
        simd_float2 point=SaltPoint(row[@"point"]);
        // Stop within actual interaction range, not on/through the contact.
        if(simd_distance(w.player.position,contact)<2.4f)break;
        WalkTo(w,point,&distance);
    }
    HCheck(distance>200&&distance<280);
    HCheck(simd_distance(w.player.position,contact)<3.0f);
    [w tick:(HarborInput){.interact=true} dt:dt aspect:aspect];
    HCheck(w.missions.missionIndex==1&&w.missions.stepIndex==0);
    printf("PASS: actual local curb exit, %.1fm footway walk and contact interaction; stock starts.\n",distance);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc==3&&MTLCreateSystemDefaultDevice());
        NSData *pack=[NSData dataWithContentsOfFile:@(argv[1])];
        NSDictionary *fixtures=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:nil];
        NSArray *defs=[NSJSONSerialization JSONObjectWithData:pack options:0 error:nil];
        HCheck(defs.count==1&&[defs[0][@"id"] isEqual:@"salt-air"]&&fixtures);
        NSArray *steps=defs[0][@"steps"];HCheck(steps.count==3);
        simd_float2 a=SaltPoint(steps[0][@"zone"]),b=SaltPoint(steps[1][@"zone"]),c=SaltPoint(steps[2][@"place"]);
        NSString *stockFirst;
        @autoreleasepool {
            HWorld *world=World(pack);
            stockFirst=world.missions.definitions[1][@"id"];
            Guidance(world,world.player.position,a);
            Guidance(world,a,b);
            Rules(world,a,b,c);
            DriveStop(world,Boxes(fixtures[@"yard"]),[steps[0][@"radius"] floatValue]);
            HCheck(world.targetZone&&simd_distance(HVec(world.targetZone),b)<.01f);
        }
        @autoreleasepool {
            // Explicitly scope a fresh test mission to the real last two
            // authored steps. No mutation of world, mission index or actor
            // location after starting this fixture.
            NSData *suffix=[NSJSONSerialization dataWithJSONObject:@[@{@"id":@"salt-air-parking-fixture",
                @"title":@"Salt Air local parking and walk", @"steps":@[steps[1],steps[2]]}] options:0 error:nil];
            HWorld *world=World(suffix);
            DriveStop(world,Boxes(fixtures[@"park"]),[steps[1][@"radius"] floatValue]);
            ExitAndWalk(world,fixtures[@"walk"],c);
            HCheck([world.missions.mission[@"id"] isEqual:stockFirst]);
        }
        puts("PASS: scoped physical Salt Air acceptance (not uninterrupted cross-city driving).");
    }
    return 0;
}
