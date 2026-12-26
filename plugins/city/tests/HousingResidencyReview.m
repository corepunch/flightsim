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

static void Compare(NSData *candidate, NSData *reference, NSUInteger mounted, NSUInteger total, int pose, const char *arm) {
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
    printf("pose=%d arm=%s mounted=%lu/%lu changed=%lu beyond-8=%lu largest-channel-delta=%d\n",
           pose, arm, (unsigned long)mounted, (unsigned long)total,
           (unsigned long)different, (unsigned long)large, maximum);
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
        NSMutableData *repeat = [candidate mutableCopy];
        SCNNode *sun = [view.scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
        simd_float4x4 origin = view.camera.simdTransform;
        NSUInteger culled = 0;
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
            Draw(renderer, queue, pass, size, world.elapsed, candidate);
            Draw(renderer, queue, pass, size, world.elapsed, repeat);
            Compare(candidate, repeat, mounted, mounted, i, "candidate-first-repeat");
            [scenery updateForCamera:view.camera viewport:size time:world.elapsed];
            NSUInteger total = Mounted(scenery);
            Draw(renderer, queue, pass, size, world.elapsed, reference);
            ReviewRequire(mounted > 0 && mounted <= total, @"Invalid housing publication");
            Compare(repeat, reference, mounted, total, i, "candidate-reference");
            Draw(renderer, queue, pass, size, world.elapsed, repeat);
            Compare(repeat, reference, total, total, i, "reference-first-repeat");
            Draw(renderer, queue, pass, size, world.elapsed, candidate);
            Compare(repeat, candidate, total, total, i, "reference-repeat-repeat");
            [view publishViewport:size];
            Draw(renderer, queue, pass, size, world.elapsed, repeat);
            Compare(repeat, candidate, Mounted(scenery), total, i, "reference-candidate");

            BOOL shadows = sun.light.castsShadow;
            sun.light.castsShadow = NO;
            [view publishViewport:size];
            NSUInteger unshadowedMounted = Mounted(scenery);
            Draw(renderer, queue, pass, size, world.elapsed, candidate);
            Draw(renderer, queue, pass, size, world.elapsed, candidate);
            [scenery updateForCamera:view.camera viewport:size time:world.elapsed];
            Draw(renderer, queue, pass, size, world.elapsed, reference);
            Draw(renderer, queue, pass, size, world.elapsed, reference);
            Compare(candidate, reference, unshadowedMounted, total, i, "no-shadows-candidate-reference");
            sun.light.castsShadow = shadows;
            culled += total - mounted;
        }
        ReviewRequire(culled > 0, @"Full-ring reference and perspective path mounted the same geometry");
        return 0;
    }
}
