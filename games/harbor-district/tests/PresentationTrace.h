#pragma once
#import "Checks.h"

// Read-only QA of the actual renderer-owned roots. Stable key order and
// complete float matrix bytes isolate native pose differences from dictionary
// ordering, timing, antialiasing and raster capture noise.
static inline uint64_t HPresentationMix(uint64_t h,const void *bytes,NSUInteger length) {
    const uint8_t *p=bytes;for(NSUInteger i=0;i<length;++i){h^=p[i];h*=UINT64_C(1099511628211);}return h;
}
static inline uint64_t HPresentationMatrix(uint64_t h,SCNNode *node) {
    bool present=node!=nil;
    h=HPresentationMix(h,&present,sizeof(present));if(!present)return h;
    const simd_float4x4 local=node.simdTransform,global=node.simdWorldTransform;
    bool hidden=node.hidden;
    h=HPresentationMix(h,&local,sizeof(local));h=HPresentationMix(h,&global,sizeof(global));
    return HPresentationMix(h,&hidden,sizeof(hidden));
}
static inline NSDictionary *HPresentationMounts(HRenderer *renderer) {
    // Diagnostic inspection of the existing private render slots, never
    // mutable state or a second actor/mesh implementation.
    NSDictionary *mounted=[renderer valueForKey:@"vehicles"];
    HCheck([mounted isKindOfClass:NSDictionary.class]&&mounted.count>0);
    return mounted;
}
static inline uint64_t HPresentationDigest(HRenderer *renderer,HWorld *world,NSUInteger *count) {
    NSDictionary *mounted=HPresentationMounts(renderer);
    NSArray *keys=[mounted.allKeys sortedArrayUsingSelector:@selector(compare:)];
    uint64_t h=UINT64_C(14695981039346656037);
    for(NSString *identity in keys){
        const char *key=identity.UTF8String;HCheck(key);
        h=HPresentationMix(h,key,strlen(key)+1);
        id view=mounted[identity];SCNNode *root=[view valueForKey:@"root"];
        HVehicleMounted *m=[view valueForKey:@"mounted"];
        HCheck(root&&m&&m.near&&m.far&&m.wheels.count==4);
        h=HPresentationMatrix(h,root);h=HPresentationMatrix(h,m.near);
        h=HPresentationMatrix(h,m.far);h=HPresentationMatrix(h,m.transitSigns);
        for(SCNNode *wheel in m.wheels)h=HPresentationMatrix(h,wheel);
    }
    // Vehicle poses and control-dependent state must both agree. A scene
    // without the original current car is not a successful driving witness.
    const char *occupied=world.occupiedCar.UTF8String?:"";
    h=HPresentationMix(h,occupied,strlen(occupied)+1);
    simd_float2 player=world.player.position;float time=world.elapsed;
    h=HPresentationMix(h,&player,2*sizeof(float));h=HPresentationMix(h,&time,sizeof(time));
    if(world.currentCar){
        HCheck(mounted[world.currentCar.identifier]);
        simd_float2 p=world.currentCar.position;float state[]={world.currentCar.yaw,world.currentCar.speed,world.currentCar.steering};
        h=HPresentationMix(h,&p,2*sizeof(float));h=HPresentationMix(h,state,sizeof(state));
    }
    *count=keys.count;return h;
}
