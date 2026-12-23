#import "Review.h"

static simd_float4x4 CameraPose(simd_float3 p) {
    simd_float4x4 pose=matrix_identity_float4x4;
    pose.columns[3]=(simd_float4){p.x,p.y,p.z,1};return pose;
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==5,@"Expected MAP X Z tunnel-floor-height-hint");
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        simd_float2 p={strtof(argv[2],NULL),strtof(argv[3],NULL)};
        float floor=[city surface:p from:@(strtof(argv[4],NULL))];
        simd_float3 eye={p.x,floor+1.6f,p.y},surface={p.x,[city bed:p]+1.6f,p.y};
        NSData *lamps=[city tunnelLightsNear:eye];NSUInteger expected=lamps.length/sizeof(simd_float3);
        ReviewRequire(expected>0 && expected<=4 && ![city tunnelLightsNear:surface].length,
                      @"Expected a buried tunnel with real local strip emitters");

        HRenderer *view=ReviewRenderer(world,NULL);
        simd_float4x4 pose=CameraPose(eye);
        [view updateWorld:world dt:0 viewport:CGSizeMake(960,540) cameraPose:&pose];
        NSArray<SCNNode *> *pool=ReviewNodes(view.scene.rootNode,@"CityMap:tunnel-light");
        ReviewRequire(pool.count==expected,@"Unexpected number of local tunnel lights");
        const simd_float3 *positions=lamps.bytes;
        for (SCNNode *node in pool) {
            BOOL matched=NO;
            for (NSUInteger i=0;i<expected;i++) if (simd_distance(node.simdPosition,positions[i])<.01f) matched=YES;
            ReviewRequire(matched && !node.hidden && node.light.intensity>0 && !node.light.castsShadow &&
                          [node.light.type isEqual:SCNLightTypeOmni] && node.light.attenuationEndDistance<=15,
                          @"Tunnel light is not a bounded omni at a real emitter");
        }
        // Same XZ, above the tunnel on the hill: no light leakage and no
        // more nodes are allocated when the camera drops underground again.
        pose=CameraPose(surface);[view updateWorld:world dt:0 viewport:CGSizeMake(960,540) cameraPose:&pose];
        for (SCNNode *node in pool) ReviewRequire(node.hidden && !node.light.intensity,@"Underground light leaked onto the hillside");
        pose=CameraPose(eye);[view updateWorld:world dt:0 viewport:CGSizeMake(960,540) cameraPose:&pose];
        NSArray *returned=ReviewNodes(view.scene.rootNode,@"CityMap:tunnel-light");
        ReviewRequire([NSSet setWithArray:returned].count==pool.count &&
                      [[NSSet setWithArray:returned] isEqual:[NSSet setWithArray:pool]],@"Tunnel lamp pool was not reused");
        for (SCNNode *node in returned) ReviewRequire(!node.hidden && node.light.intensity>0,@"Tunnel lamp did not reactivate");
        printf("PASS: %lu scene omni lights match real tunnel strips, zero outside leakage, reused after camera returns.\n",
               (unsigned long)expected);
    }
}
