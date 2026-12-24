#import "Checks.h"

// Pure story-log tests model confirmed ordinary ground contact; HWorld
// movement fixtures still exercise the real physical floor query.
static BOOL (^const GroundContact)(NSDictionary *)=^BOOL(NSDictionary *zone){
    HQuestSurface surface;return HQuestSurfaceDecode(zone,&surface)&&surface.layer==HQuestGround;
};
#import <Metal/Metal.h>

// Exercise the player car and production physics with actual steering,
// throttle and braking inputs. The route is the same cooked directed lane
// used by AI, but the car is explicitly player-controlled (no autopilot).
// Only initialization positions are assigned; all subsequent movement is
// through HWorld.tick. Choose grade-separated flow indices on the CLI.
static NSInteger Nearest(NSArray<NSValue *> *route,simd_float2 zone,float radius) {
    NSInteger index=-1;
    float best=radius;
    for(NSInteger i=0;i<route.count;i++) {
        float distance=simd_distance(HVec(route[i]),zone);
        if(distance<best) {best=distance;index=i;}
    }
    HCheck(index>=0);return index;
}

static void CheckRelayRules(HMissionLog *mission,simd_float2 pickup,simd_float2 delivery,float limit) {
    HMissionLog *log=[mission copy];
    const float start=10;
    HCheck(![log record:@"arrive" actor:nil position:pickup driving:NO speed:0 actors:nil time:start permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:pickup driving:YES speed:2 actors:nil time:start permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:delivery driving:YES speed:0 actors:nil time:start permitsZone:GroundContact]);
    HCheck(log.stepIndex==0);
    HCheck([log record:@"arrive" actor:@"car" position:pickup driving:YES speed:0 actors:nil time:start permitsZone:GroundContact]);
    HCheck(log.stepIndex==1&&![log retryIfExpiredAt:start+limit-.1f]);
    HCheck(![log record:@"arrive" actor:@"car" position:delivery driving:YES speed:2 actors:nil time:start+limit-.1f permitsZone:GroundContact]);
    HCheck(![log record:@"arrive" actor:@"car" position:delivery driving:YES speed:0 actors:nil time:start+limit permitsZone:GroundContact]);
    HCheck([log retryIfExpiredAt:start+limit]&&log.missionIndex==0&&log.stepIndex==0);
    HCheck(![log record:@"arrive" actor:@"car" position:delivery driving:YES speed:0 actors:nil time:start+limit+1 permitsZone:GroundContact]);
    HCheck([log record:@"arrive" actor:@"car" position:pickup driving:YES speed:0 actors:nil time:start+limit+2 permitsZone:GroundContact]);
    HCheck([log record:@"arrive" actor:@"other-car" position:delivery driving:YES speed:0 actors:nil time:start+2*limit+1 permitsZone:GroundContact]);
    HCheck(log.missionIndex==1&&log.stepIndex==0);
    printf("PASS: pickup on-foot/overspeed and wrong destination rejected; expiry at deadline, pickup retry and alternate car accepted.\n");
}

static void Drive(NSInteger flow,NSData *pack) {
    HWorld *world=HTestWorld();
    NSArray<NSValue *> *whole=[world.city flowPoints:flow];
    NSData *heights=[world.city flowHeights:flow];
    HCheck(whole.count>10 && heights.length==whole.count*sizeof(float));
    const float *level=heights.bytes;
    // Keep the full connecting street and road, but don't drive off-map at
    // the external trip gate. Use the same authored lane in both directions.
    NSInteger first=2,last=whole.count-3;
    float relayLimit=0,relayStarted=0,deliveryRadius=0;
    simd_float2 pickup=0,delivery=0;
    NSString *stockFirst=world.missions.mission[@"id"];
    NSUInteger stockCount=world.missions.definitions.count;
    if(pack) {
        NSError *error=nil;
        HCheck([world installQuestPack:pack error:&error]);
        HCheck([world.missions.mission[@"id"] isEqual:@"ridge-relay"]);
        NSArray *steps=world.missions.mission[@"steps"];
        HCheck(steps.count==2&&HPoint(steps[0][@"zone"],&pickup)&&HPoint(steps[1][@"zone"],&delivery));
        relayLimit=[world.missions.mission[@"timeLimit"] floatValue];
        HCheck(relayLimit>0);
        first=Nearest(whole,pickup,[steps[0][@"radius"] floatValue]);
        deliveryRadius=[steps[1][@"radius"] floatValue];
        last=Nearest(whole,delivery,deliveryRadius);
        HCheck(first<last);
        // Both approaches must be on the ground layer. No completion from a
        // different deck overlapping the marker in the X/Z plane.
        for (NSInteger i=0;i<2;i++) {
            simd_float2 p=i?delivery:pickup;
            HCheck(fabsf(level[i?last:first]-[world.city surface:p from:nil])<1);
            HCheck(![HTestCity() deck:p] || fabsf([HTestCity() deck:p].floatValue-[world.city bed:p])<1);
        }
        CheckRelayRules(world.missions,pickup,delivery,relayLimit);
    }
    NSArray *points=[whole subarrayWithRange:NSMakeRange(first,last-first+1)];
    HPatrol *path=[HPatrol new];
    path.route=points;path.next=1;path.flow=@(flow);
    // Manual highway travel is deliberately faster than the mixed-route AI
    // cruise speed; safeSpeedFrom still slows for physical turns.
    path.speed=17;
    path.heights=[heights subdataWithRange:NSMakeRange(first*sizeof(float),points.count*sizeof(float))];
    simd_float2 start=HVec(points.firstObject),end=HVec(points.lastObject);
    HCar *car=[[HCar alloc] initWithID:@"manual-transport-review" position:start
        yaw:HBearing(HVec(points[1])-start) style:0 model:[HCarModel sedan]];
    car.travelHeight=@(level[first]);
    world.cars=@[car];world.npcs=@[];
    // Register the fixture vehicle just as a player-owned car is kept alive.
    NSMutableSet *persistent=[world valueForKey:@"persistent"];
    [persistent addObject:car.identifier];
    [world.player enter:HActivityDriving vehicle:car.identifier at:start];
    world.cameraYaw=car.yaw;
    if (pack) {
        HCheck(world.missions.missionIndex==0&&world.missions.stepIndex==0);
        [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        HCheck(world.missions.missionIndex==0&&world.missions.stepIndex==1);
        HCheck(world.targets.count==1&&simd_distance(HVec(world.targets[0]),delivery)<.01f);
        relayStarted=world.elapsed;
        printf("relay pickup %.2f %.2f height %.2f; deadline %.1fs\n",pickup.x,pickup.y,world.playerBase,relayLimit);
    }
    float length=0;
    for (NSInteger i=1;i<points.count;++i)
        length+=simd_distance(HVec(points[i-1]),HVec(points[i]));
    float previousBase=level[first],peakStep=0,peakGradeStep=0,peakError=0,total=0;
    float low=INFINITY,high=-INFINITY,cover=0,bridge=0,elapsed=0;
    simd_float2 previous=start;
    const float dt=1.f/30;
    int stalled=0;
    BOOL reached=NO;
    for (int tick=0;tick<(int)((length/4+100)/dt);++tick) @autoreleasepool {
        float speed=car.speed,look=fmaxf(5,2.1f+.58f*speed);
        simd_float2 aim=[path lookAheadFrom:car.position metres:look];
        float error=HShortAngle(HBearing(aim-car.position)-car.yaw);
        float goal=fminf(path.speed,[path safeSpeedFrom:car.position brake:4]);
        goal=fminf(goal, fmaxf(4,17-10*fabsf(error)));
        if (path.lastLeg) goal=fminf(goal,sqrtf(5*fmaxf(0,simd_distance(car.position,end)-2)));
        float steer=HClamp(error*2.7f,-1,1);
        HarborInput input={.move={steer,0},
            .gas=HClamp((goal-speed)*.34f,0,1),.brake=HClamp((speed-goal)*.34f,0,1)};
        [world tick:input dt:dt aspect:16.f/9];
        elapsed+=dt;
        HCheck(world.currentCar==car);
        float base=world.playerBase;
        float step=simd_distance(previous,car.position);
        peakStep=fmaxf(peakStep,step);total+=step;
        peakGradeStep=fmaxf(peakGradeStep,fabsf(base-previousBase));
        float expected=[path routeHeightNear:car.position];
        if (isfinite(expected)) peakError=fmaxf(peakError,fabsf(base-expected));
        low=fminf(low,base);high=fmaxf(high,base);
        float bed=[world.city bed:car.position];
        if (bed-base>5) cover+=step;
        if (base-bed>4) bridge+=step;
        if (tick%900==0 || car.damage || stalled==90) {
            printf("flow=%ld t=%.1f next=%ld/%lu x=%.1f z=%.1f speed=%.1f base=%.2f bed=%.2f expected=%.2f damage=%u\n",
                   (long)flow,elapsed,(long)path.next,points.count,car.position.x,car.position.y,speed,base,bed,expected,car.damage);
            fflush(stdout);
        }
        HCheck(step<1.0f && fabsf(base-previousBase)<1.2f && isfinite(base));
        HCheck(car.damage==0);
        if (pack) {
            if(world.missions.missionIndex==1) {
                HCheck(simd_distance(car.position,delivery)<=deliveryRadius&&fabsf(car.speed)<2);
                reached=YES;break;
            }
            HCheck(world.missions.stepIndex==1&&world.elapsed-relayStarted<relayLimit);
        } else if (path.lastLeg && simd_distance(car.position,end)<3.5f && speed<4) { reached=YES;break; }
        if (speed<.4f && goal>4) ++stalled; else stalled=0;
        HCheck(stalled<180);
        previous=car.position;previousBase=base;
    }
    printf("flow=%ld reached=%d route_m=%.1f driven_m=%.1f time_s=%.1f height_min=%.2f max=%.2f peak_step=%.3f peak_grade_step=%.3f route_height_error=%.3f covered_tunnel_m=%.1f elevated_m=%.1f damage=%u\n",
           (long)flow,reached,length,total,elapsed,low,high,peakStep,peakGradeStep,peakError,cover,bridge,car.damage);
    fflush(stdout);
    HCheck(reached && total>length*.94f && total<length*1.1f && peakError<1.8f);
    if(pack) {
        float remaining=relayLimit-(world.elapsed-relayStarted);
        HCheck(remaining>30&&cover>500&&bridge>200);
        HCheck(world.missions.missionIndex==1&&world.missions.stepIndex==0&&
               [world.missions.mission[@"id"] isEqual:stockFirst]&&world.missions.definitions.count==stockCount+1);
        printf("PASS: ridge relay traversed %.1fm, %.1fs / %.1fs deadline, %.1fs remaining; stock campaign next.\n",
               total,world.elapsed-relayStarted,relayLimit,remaining);
    }
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(MTLCreateSystemDefaultDevice());
        HCheck(argc>1);
        BOOL quest=strcmp(argv[1],"--quest")==0;
        HCheck(!quest||argc==4);
        NSData *pack=quest?[NSData dataWithContentsOfFile:@(argv[2])]:nil;
        HCheck(!quest||pack.length);
        for (int i=quest?3:1;i<argc;++i) @autoreleasepool {
            NSInteger flow=atoi(argv[i]);
            HCheck(flow>=0 && flow<HTestCity().flowCount);
            Drive(flow,pack);
        }
    }
    return 0;
}
