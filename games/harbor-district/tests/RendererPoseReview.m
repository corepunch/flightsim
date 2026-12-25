// Actual stock city presentation A/B. The CI caller swaps only the exact
// production HRenderer implementation from the parent revision. Each
// process has a real independent session and the same cooked map.
#import "PresentationTrace.h"
#import "Common.h"
#import <time.h>

static double CPU(void) {
    struct timespec now;clock_gettime(CLOCK_PROCESS_CPUTIME_ID,&now);
    return now.tv_sec+now.tv_nsec*1e-9;
}
static void PoseLine(HRenderer *v,HWorld*w,NSString*label,NSUInteger frame){
    NSUInteger count=0;uint64_t h=HPresentationDigest(v,w,&count);
    printf("PRESENTATION-POSE %s %lu %lu %016llx\n",label.UTF8String,(unsigned long)frame,(unsigned long)count,(unsigned long long)h);
}
static NSUInteger Difference(NSSet *a,NSSet *b){
    NSMutableSet *only=[a mutableCopy];[only minusSet:b];return only.count;
}

int main(int argc,char **argv){@autoreleasepool{
    HCheck(argc==2);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    HSession *session=[[HSession alloc]initSimulationWithMapDirectory:map];
    HWorld *world=session.world;HCheck(world&&world.ambientPopulationEnabled&&world.transitSchedulePilotEnabled);
    HRenderer *view=HTestRenderer(world);
    CGSize viewport=CGSizeMake(960,540);
    double cpu=0;NSUInteger measured=0,peak=0;
    for(NSUInteger frame=0;frame<120;++frame)@autoreleasepool{
        // Actual game controls, not synthetic node transforms. Starting
        // district walk / look input exercises moving people, traffic and
        // the ordinary camera, with no route edits or new actors.
        HarborInput input={0};
        if(frame>=20&&frame<85){input.move=(simd_float2){0,.26f};input.lookDelta=(simd_float2){.002f,0};}
        for(int tick=0;tick<2;++tick)[world tick:input dt:1.f/60 aspect:16.f/9];
        HCheck(!world.transitPilotFault);
        double start=CPU();[view publishWorld:world dt:1.f/30 viewport:viewport cameraPose:NULL];[SCNTransaction flush];
        double cost=CPU()-start;
        if(frame>=20){cpu+=cost;++measured;}
        peak=MAX(peak,HPresentationMounts(view).count);
        PoseLine(view,world,@"normal",frame);
    }
    // The existing diagnostic camera API can observe real distant city
    // traffic and then return to the ordinary follow camera. This tests
    // view retirement/recreation independently from the timed control trace.
    NSSet *initial=[NSSet setWithArray:HPresentationMounts(view).allKeys];
    HCar*far=nil;float distance=0;
    for(HCar*car in world.cars)if(car.flow){
        float d=simd_distance(car.position,world.player.position);
        if(d>distance){far=car;distance=d;}
    }
    HCheck(far&&distance>450);
    simd_float4x4 camera=matrix_identity_float4x4;
    camera.columns[3]=(simd_float4){far.position.x,[world.city bed:far.position]+2,far.position.y,1};
    [view publishWorld:world dt:0 viewport:viewport cameraPose:&camera];[SCNTransaction flush];
    NSSet *distant=[NSSet setWithArray:HPresentationMounts(view).allKeys];
    HCheck(Difference(initial,distant)>0&&Difference(distant,initial)>0);
    PoseLine(view,world,@"distant-recreated",120);
    [view publishWorld:world dt:0 viewport:viewport cameraPose:NULL];[SCNTransaction flush];
    NSSet *returned=[NSSet setWithArray:HPresentationMounts(view).allKeys];
    HCheck(Difference(returned,distant)>0&&Difference(distant,returned)>0);
    PoseLine(view,world,@"return-recreated",121);
    // A real renderer parent is allowed to move without every descendant's
    // local pose changing. This is diagnostic only, never part of performance
    // timings or normal simulation, and is immediately restored.
    SCNNode*parent=[view valueForKey:@"moving"];HCheck(parent);
    simd_float4x4 original=parent.simdTransform;parent.simdPosition+=(simd_float3){.5f,-.2f,.17f};
    [view publishWorld:world dt:0 viewport:viewport cameraPose:NULL];[SCNTransaction flush];
    PoseLine(view,world,@"parent-moved",122);
    parent.simdTransform=original;
    [view publishWorld:world dt:0 viewport:viewport cameraPose:NULL];[SCNTransaction flush];
    PoseLine(view,world,@"parent-restored",123);
    printf("PRESENTATION-MEASURE frames=%lu peak-mounted=%lu real-cars=%lu cpu-ms/frame=%.6f retired=%lu recreated=%lu\n",
           (unsigned long)measured,(unsigned long)peak,(unsigned long)world.cars.count,cpu*1000./measured,
           (unsigned long)Difference(initial,distant),(unsigned long)Difference(returned,distant));
    return 0;
}}
