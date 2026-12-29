#import "Checks.h"
#import "Shared.h"
#import "../cgame/HCharacterVisual.h"
#import "SkeletalLocalCharacterPack.h"
#import <Metal/Metal.h>

// Check exactly what SceneKit reads, after completion on the render queue.
static float Compare(SkeletalLocalCharacter *cpu, SkeletalLocalCharacter *gpu) {
    NSDictionary *a = cpu.animationReceipt, *b = gpu.animationReceipt;
    HCheck([a[@"worldPose"] isEqual:b[@"worldPose"]]);
    HCheck(fabs([a[@"supportY"] doubleValue]-[b[@"supportY"] doubleValue]) < 2.e-5);
    HCheck(fabs([a[@"placementY"] doubleValue]-[b[@"placementY"] doubleValue]) < 2.e-5);
    id<MTLBuffer> vb = [gpu valueForKey:@"vertexBuffer"];
    SCNGeometrySource *ps = [cpu.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *ns = [cpu.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    NSUInteger count = ps.vectorCount;
    HCheck(count && vb.length == count*6*sizeof(float));
    const float *g = vb.contents, *p = ps.data.bytes, *n = ns.data.bytes;
    float error = 0;
    for (NSUInteger i=0; i<count; ++i) for (unsigned j=0; j<3; ++j) {
        float dp = fabsf(g[i*6+j]-p[i*3+j]), dn = fabsf(g[i*6+3+j]-n[i*3+j]);
        HCheck(dp < 2.e-5f && dn < 2.e-5f);
        error = fmaxf(error,fmaxf(dp,dn));
    }
    return error;
}

int main(int argc, const char **argv) { @autoreleasepool {
    HCheck(argc == 1);
    FSSetGame(@"HarborDistrict");
    NSURL *url = HCharacterPackURL();
    HCheck(url);
    NSString *pin = HCharacterRoster.shared.manifestSHA256;
    SkeletalLocalPack *cpuPack = [[SkeletalLocalPack alloc] initWithURL:url manifestSHA256:pin];
    SkeletalLocalPack *gpuPack = [[SkeletalLocalPack alloc] initWithURL:url manifestSHA256:pin];
    id<MTLCommandQueue> queue = [MTLCreateSystemDefaultDevice() newCommandQueue];
    HCheck(cpuPack && [gpuPack prepareForCommandQueue:queue]);
    NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];
    NSMutableSet *tested = [NSMutableSet set];
    float maximum = 0;
    for (NSString *role in cpuPack.appearanceKeys) {
        NSArray *models = manifest[@"appearances"][role][@"variants"];
        for (NSUInteger v=0; v<models.count; ++v) @autoreleasepool {
            if ([tested containsObject:models[v]]) continue;
            [tested addObject:models[v]];
            SkeletalLocalCharacter *cpu = [cpuPack characterForAppearance:role variant:v identity:role];
            SkeletalLocalCharacter *gpu = [gpuPack characterForAppearance:role variant:v identity:role];
            HCheck(cpu && gpu);
            id buffer = [gpu valueForKey:@"vertexBuffer"];
            SCNGeometry *geometry = gpu.node.geometry;
            SkeletalMotionRequest gait = {@"walk",SkeletalMotionClockDistance,0,YES,NO,0,.7f};
            for (int i=0; i<5; ++i) {
                HCheck([cpu applyRequest:gait deltaTime:.07] && [gpu applyRequest:gait deltaTime:.07]);
                [gpuPack commitSkinning];
                [gpuPack waitForSkinning];
                maximum = fmaxf(maximum,Compare(cpu,gpu));
                HCheck(buffer == [gpu valueForKey:@"vertexBuffer"] && geometry == gpu.node.geometry);
            }
            [cpu setVisible:NO];
            [gpu setVisible:NO];
            HCheck([cpu suspendPresentation] && [gpu suspendPresentation]);
            HCheck(![gpu valueForKey:@"vertexBuffer"]);
            HCheck([cpu applyRequest:gait deltaTime:.39] && [gpu applyRequest:gait deltaTime:.39]);
            [cpu setVisible:YES];
            [gpu setVisible:YES];
            HCheck([cpu resumePresentation] && [gpu resumePresentation]);
            [gpuPack waitForSkinning];
            maximum = fmaxf(maximum,Compare(cpu,gpu));
        }
    }
    HCheck(tested.count && [tested isEqualToSet:[NSSet setWithArray:[manifest[@"profiles"] allKeys]]]);
    HCheck(cpuPack.retainedSkinInfluenceBytes == gpuPack.retainedSkinInfluenceBytes);
    printf("Metal skinning: %lu models, max component error %.8g, contact and re-entry OK\n",
           (unsigned long)tested.count,maximum);
    return 0;
}}
