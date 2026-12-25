// Helpers shared by the human-input native station witnesses.
#import "World.h"
#import "../cgame/DHumanContact.h"

typedef void (^StationWalkStep)(DInput input,size_t goalIndex);
static float WalkWithStep(DWorld *w,const simd_float3 *goals,size_t count,StationWalkStep step) {
    NSString *station=w.interior;float metres=0,lo=w.player.position.y,hi=lo;
    for(size_t n=0;n<count;n++){
        simd_float3 goal=goals[n],detour=0;float best=1.e7f;int stagnant=0,attempt=0,wait=0;BOOL sidestepping=NO;
        for(int tick=0;tick<6000;tick++) @autoreleasepool {
            simd_float3 from=w.player.position,delta=goal-from;float rem=hypotf(delta.x,delta.z);
            if(rem<.145f)break;
            if(wait>0){step((DInput){0},n);wait--;continue;}
            if(sidestepping){delta=detour-from;rem=hypotf(delta.x,delta.z);
                if(rem<.145f){sidestepping=NO;stagnant=0;best=1.e7f;wait=45;continue;}
            }
            if(rem<best-.01f){best=rem;stagnant=0;}else stagnant++;
            if(stagnant>45&&!sidestepping&&attempt<4){
                // A genuine new worker may temporarily stand on the planned
                // aisle. Emulate ordinary human side-step input, not a path
                // teleport or a relaxed target tolerance. Only try this on
                // an actual nearby body; static obstructions stay failures.
                DPerson *obstacle=nil;float gap=1.14f;simd_float3 direction={delta.x/rem,0,delta.z/rem};
                for(DPerson *npc in w.crew){simd_float3 rel=npc.position-from;float d=hypotf(rel.x,rel.z);
                    if(DHumanHeightOverlap(from.y,npc.position.y)&&d<gap&&simd_dot(rel,direction)>-.12f){obstacle=npc;gap=d;}}
                if(obstacle){
                    attempt++;simd_float3 side={direction.z,0,-direction.x};
                    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world") interface:@protocol(WorldLoaderV1) version:1 error:NULL];
                    id<WorldCollisionV1> c=[loader loadWorldAtURL:FSURL(@"maps",station,@"bsp") unitsPerMeter:32 error:NULL].collision;CHECK(c);
                    float chosen=0;simd_float3 want=from;
                    for(int i=0;i<2;i++){
                        simd_float3 candidate=from+side*(i?-1.03f:1.03f);
                        WorldTrace walk=[c traceFrom:from to:candidate mins:(simd_float3){-.32,.05,-.32} maxs:(simd_float3){.32,1.65,.32} purpose:WorldTraceMovement];
                        float clearance=simd_distance(candidate,obstacle.position);
                        if(!walk.startSolid&&!walk.hit&&clearance>chosen){chosen=clearance;want=candidate;}
                    }
                    if(chosen>.78f){detour=want;sidestepping=YES;stagnant=0;best=1.e7f;
                        printf("ordinary input sidestep around actual %s gap%.3fm toward unchanged waypoint %zu\n",obstacle.identifier.UTF8String,gap,n);continue;}
                    // A blocked narrow aisle can legitimately be occupied for
                    // a short time. Stay put and let the existing shift move.
                    wait=120;stagnant=0;best=1.e7f;continue;
                }
            }
            if(stagnant>100){
                fprintf(stderr,"%s blocked toward waypoint %zu at (%.3f %.3f %.3f), %.3fm left\n",station.UTF8String,n,from.x,from.y,from.z,rem);
                for(DPerson *npc in w.crew)if(simd_distance(from,npc.position)<2)fprintf(stderr," nearby actor %s %.2f %.2f %.2f state %s goal %s\n",npc.identifier.UTF8String,npc.position.x,npc.position.y,npc.position.z,npc.dutyState.UTF8String,npc.dutyDestination.UTF8String);exit(1);
            }
            float a=w.lookYaw;
            simd_float2 input={delta.x*cosf(a)-delta.z*sinf(a),delta.x*sinf(a)+delta.z*cosf(a)};
            step((DInput){.move=input*.74f/rem},n);
            CHECK([w.interior isEqualToString:station]);float stride=simd_distance(w.player.position,from);
            CHECK(stride<.43f);metres+=stride;lo=fminf(lo,w.player.position.y);hi=fmaxf(hi,w.player.position.y);
        }
        simd_float3 d=w.player.position-goal;CHECK(hypotf(d.x,d.z)<.15f&&fabsf(d.y)<.22f);
        // The HUD reads this exact DWorld key every frame. Check real boots on
        // a floor, not the marker center or an arbitrary manually elevated sample.
        NSString *zone=nil;
        if ([station isEqualToString:@"ship"] && goal.z==21) zone=@"driftline.zone.avionics";
        if ([station isEqualToString:@"drift"] && goal.x==24) zone=@"driftline.zone.lounge";
        if ([station isEqualToString:@"freeport"] && goal.z>30) zone=@"driftline.zone.mess";
        if ([station isEqualToString:@"cinder"] && goal.z>26) zone=@"driftline.zone.furnace";
        if ([station isEqualToString:@"sluice"] && goal.z>30) zone=@"driftline.zone.filter";
        if(zone){CHECK([[w zoneName] isEqualToString:zone]);}

    }
    printf("PASS physical %s: %zu walking goals, %.2fm, %.2fm elevation change, no intermediate pose overrides\n",station.UTF8String,count,metres,hi-lo);
    return metres;
}
static void Walk(DWorld *w,const simd_float3 *goals,size_t count) {
    WalkWithStep(w,goals,count,^(DInput input,size_t goalIndex){
        (void)goalIndex;[w step:1.f/60 input:input];
    });
}
