#import "Review.h"
#import "../../../sources/shared/Shared.h"

static void Draw(SCNRenderer *renderer, id<MTLCommandQueue> queue, MTLRenderPassDescriptor *pass,
                 CGSize size, float time, NSMutableData *pixels) {
    @autoreleasepool {
        [SCNTransaction flush];
        id<MTLCommandBuffer> commands = queue.commandBuffer;
        [renderer renderAtTime:time viewport:(CGRect){CGPointZero,size}
            commandBuffer:commands passDescriptor:pass];
        [commands commit];
        [commands waitUntilCompleted];
        ReviewRequire(commands.status == MTLCommandBufferStatusCompleted, @"Housing review did not draw");
        [pass.colorAttachments[0].texture getBytes:pixels.mutableBytes bytesPerRow:size.width * 4
            fromRegion:MTLRegionMake2D(0,0,size.width,size.height) mipmapLevel:0];
    }
}

static NSUInteger Mounted(LCCityScenery *scenery) {
    NSUInteger count = 0;
    for (SCNNode *cell in ReviewNodes(scenery.node, @"CityMap:buildings"))
        count += cell.childNodes.count > 0;
    return count;
}

static NSUInteger MountedSignals(LCCityScenery *scenery) {
    NSUInteger count = 0;
    for (SCNNode *junction in scenery.node.childNodes)
        count += [junction.name hasPrefix:@"CityMap:signal-junction:"];
    return count;
}

static void CheckSignalLenses(SCNNode *junction, LCCityMap *city, NSUInteger index, float time) {
    static const uint32_t colors[] = {0xff2519,0xff9010,0x00ff79,0x36ff92};
    LCSignalCycle cycle = [city signalCycle:index];
    ReviewRequire(junction.childNodes.count > 0,@"Signal junction did not publish its heads");
    for (SCNNode *head in junction.childNodes) {
        NSInteger stage = [[[head.name componentsSeparatedByString:@":"] lastObject] integerValue];
        LCSignalAspect aspect = LCSignalAspectAt(cycle,stage,time);
        NSUInteger lit = 0;
        for (SCNMaterial *material in head.geometry.materials)
            lit += [material.emission.contents isEqual:LCCityPaint(colors[aspect],1)];
        ReviewRequire(lit == 1,@"Signal mounted with the wrong phase for the city clock");
    }
}

static void CheckSignalResidency(LCCityScenery *scenery, LCCityMap *city, CGSize size) {
    NSUInteger index = 0;
    NSMutableIndexSet *junctions = [NSMutableIndexSet indexSet];
    for (NSDictionary *junction in city.signals) {
        if ([junction[@"heads"] count]) [junctions addIndex:index];
        index++;
    }
    ReviewRequire(junctions.count > 1,@"Expected surveyed traffic and pedestrian signals");
    index = junctions.firstIndex;
    NSArray<NSDictionary *> *heads = city.signals[index][@"heads"];
    NSDictionary *first = heads.firstObject;
    simd_float2 point = LCJSONRenderPoint(first[@"point"]);
    float z = point.y;
    for (NSDictionary *head in heads) z = fmaxf(z,LCJSONRenderPoint(head[@"point"]).y);

    SCNNode *camera = [SCNNode node];
    camera.camera = [SCNCamera camera];
    camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
    camera.camera.fieldOfView = 57;
    camera.camera.zFar = 900;
    camera.position = SCNVector3Make(point.x,[city bed:point]+2,z+60);
    [scenery.node addChildNode:camera];
    NSString *name = [NSString stringWithFormat:@"CityMap:signal-junction:%lu",(unsigned long)index];
    [scenery updateForPerspectiveCamera:camera viewport:size time:0 sun:nil];
    SCNNode *initial = [scenery.node childNodeWithName:name recursively:NO];
    CheckSignalLenses(initial,city,index,0);

    camera.eulerAngles = SCNVector3Make(0,M_PI,0);
    LCSignalCycle cycle = [city signalCycle:index];
    NSInteger stage = [first[@"stage"] integerValue];
    float period = LCSignalPeriod(cycle), time = 0;
    do { time += 1; } while (time < period && LCSignalAspectAt(cycle,stage,time) == LCSignalAspectAt(cycle,stage,0));
    ReviewRequire(time < period,@"Expected a phase change at the surveyed signal");
    [scenery updateForPerspectiveCamera:camera viewport:size time:time sun:nil];
    ReviewRequire(initial.parentNode == nil && ![scenery.node childNodeWithName:name recursively:NO],
                  @"Off-camera signals stayed mounted after turning away");

    camera.eulerAngles = SCNVector3Make(0,0,0);
    [scenery publishForPerspectiveCamera:camera viewport:size sun:nil];
    SCNNode *returned = [scenery.node childNodeWithName:name recursively:NO];
    ReviewRequire(returned != initial,@"Returning reused a retired signal node");
    CheckSignalLenses(returned,city,index,time);
    ReviewRequire(MountedSignals(scenery) < junctions.count,@"Perspective camera mounted every city signal");

    camera.camera.usesOrthographicProjection = YES;
    [scenery publishForPerspectiveCamera:camera viewport:size sun:nil];
    ReviewRequire(MountedSignals(scenery) == junctions.count,@"Unsupported camera lost surveyed signals");
    CheckSignalLenses([scenery.node childNodeWithName:name recursively:NO],city,index,time);
    [camera removeFromParentNode];
}

static void Compare(NSData *candidate, NSData *reference, NSUInteger mounted, NSUInteger total, int pose) {
    NSUInteger different = 0, large = 0;
    int maximum = 0;
    const uint8_t *a = candidate.bytes, *b = reference.bytes;
    for (NSUInteger i = 0; i < reference.length; i += 4) {
        int delta = 0;
        for (int channel = 0; channel < 3; channel++)
            delta = MAX(delta, abs(a[i + channel] - b[i + channel]));
        different += delta != 0;
        large += delta > 8;
        maximum = MAX(maximum, delta);
    }
    printf("pose=%d mounted=%lu/%lu changed=%lu beyond-8=%lu largest-channel-delta=%d\n",
           pose, (unsigned long)mounted, (unsigned long)total,
           (unsigned long)different, (unsigned long)large, maximum);
    ReviewRequire(large <= 2 && different <= 32, @"Scenery residency changed rendered city coverage or shadows");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        ReviewRequire(argc == 2, @"Expected cooked Harbor map");
        setbuf(stdout, NULL);
        [NSApplication sharedApplication];
        FSSetGame(@"HarborDistrict");
        HWorld *world = ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        WorldScene *scene;
        HRenderer *view = ReviewRenderer(world, &scene);
        LCCityScenery *scenery = (LCCityScenery *)scene.renderer;
        id<MTLDevice> device = scene.device;
        ReviewRequire(view && scenery && device, @"Could not open native city and Metal device");
        id<MTLCommandQueue> queue = device.newCommandQueue;
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene = view.scene;
        renderer.pointOfView = view.camera;
        CGSize size = {960, 540};
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        MTLTextureDescriptor *color = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
            width:size.width height:size.height mipmapped:NO];
        color.storageMode = MTLStorageModeShared;
        color.usage = MTLTextureUsageRenderTarget;
        MTLTextureDescriptor *depth = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
            width:size.width height:size.height mipmapped:NO];
        depth.storageMode = MTLStorageModePrivate;
        depth.usage = MTLTextureUsageRenderTarget;
        pass.colorAttachments[0].texture = [device newTextureWithDescriptor:color];
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.depthAttachment.texture = [device newTextureWithDescriptor:depth];
        pass.depthAttachment.loadAction = MTLLoadActionClear;
        pass.depthAttachment.clearDepth = 1;
        ReviewRequire(queue && pass.colorAttachments[0].texture && pass.depthAttachment.texture, @"Cannot allocate native targets");
        NSMutableData *candidate = [NSMutableData dataWithLength:size.width * size.height * 4];
        NSMutableData *reference = [candidate mutableCopy];
        if (getenv("SIGNALS_ONLY")) {
            CheckSignalResidency(scenery,(LCCityMap *)world.city,size);
            printf("SIGNALS retired, returned at current phase, orthographic fallback passed\n");
            return 0;
        }
        simd_float4x4 origin = view.camera.simdTransform;
        NSUInteger culled = 0, signalsCulled = 0;
        // Fixed spawn, abrupt reversal, then an elevated street-level
        // section crossing and return to the original camera.
        for (int i = 0; i < 4; i++) @autoreleasepool {
            simd_float4x4 pose = origin;
            if (i == 1) {
                pose.columns[0] = -pose.columns[0];
                pose.columns[2] = -pose.columns[2];
            } else if (i == 2) {
                pose.columns[3] = (simd_float4){
                    -120, [world.city bed:(simd_float2){-120,65}] + 18, 65, 1
                };
            }
            [view publishWorld:world dt:0 viewport:size cameraPose:&pose];
            for (int attempt = 0; !scenery.buildingsReady && attempt < 400; attempt++) {
                [NSThread sleepForTimeInterval:.01];
                [view publishWorld:world dt:0 viewport:size cameraPose:&pose];
            }
            ReviewRequire(scenery.buildingsReady, @"Housing LODs did not settle");
            if (i == 0) {
                // A drawable can widen between fixed simulation ticks.
                // Publish its new projection without stepping the city.
                [view publishViewport:CGSizeMake(540, 540)];
                NSUInteger square = Mounted(scenery);
                [view publishViewport:size];
                ReviewRequire(Mounted(scenery) >= square, @"Widening retired housing within the view");
            }
            NSUInteger mounted = Mounted(scenery);
            NSUInteger signals = MountedSignals(scenery);
            Draw(renderer, queue, pass, size, world.elapsed, candidate);
            Draw(renderer, queue, pass, size, world.elapsed, candidate);
            [scenery updateForCamera:view.camera viewport:size time:world.elapsed];
            NSUInteger total = Mounted(scenery);
            NSUInteger allSignals = MountedSignals(scenery);
            Draw(renderer, queue, pass, size, world.elapsed, reference);
            Draw(renderer, queue, pass, size, world.elapsed, reference);
            ReviewRequire(mounted > 0 && mounted <= total, @"Invalid housing publication");
            Compare(candidate, reference, mounted, total, i);
            culled += total - mounted;
            ReviewRequire(signals <= allSignals,@"Perspective camera mounted more signals than the full reference");
            printf("pose=%d signal-junctions=%lu/%lu\n", i, (unsigned long)signals, (unsigned long)allSignals);
            signalsCulled += allSignals - signals;
        }
        ReviewRequire(culled > 0, @"Full-ring reference and perspective path mounted the same geometry");
        ReviewRequire(signalsCulled > 0,@"Full-map reference and perspective path mounted the same signals");
        CheckSignalResidency(scenery,(LCCityMap *)world.city,size);
        return 0;
    }
}
