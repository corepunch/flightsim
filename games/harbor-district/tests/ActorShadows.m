#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static NSBitmapImageRep *Frame(SCNRenderer *renderer, double time, CGSize size, SCNAntialiasingMode mode) {
    NSImage *image = [renderer snapshotAtTime:time withSize:size antialiasingMode:mode];
    HCheck(image.TIFFRepresentation);
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    HCheck(bitmap);
    return bitmap;
}

static void CheckPersonShadow(SCNRenderer *renderer, SCNNode *person, NSBitmapImageRep *lit, double time) {
    NSArray *casters = [person childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
        return node.geometry && node.castsShadow;
    }];
    for (SCNNode *node in casters) node.castsShadow = NO;
    CGSize size = CGSizeMake(lit.pixelsWide, lit.pixelsHigh);
    NSBitmapImageRep *bare = Frame(renderer, time, size, SCNAntialiasingModeMultisampling4X);
    for (SCNNode *node in casters) node.castsShadow = YES;
    // Sample pavement on the sun-opposite side of the boots, outside the body.
    int total = 0, dark = 0;
    for (int y = size.height*.85; y < size.height; y += 3) {
        for (int x = size.width*.66; x < size.width*.88; x += 3) {
            CGFloat road = [bare colorAtX:x y:y].greenComponent;
            if ([lit colorAtX:x y:y].greenComponent < road*.8) dark++;
            total++;
        }
    }
    NSCAssert(dark > total*.12, @"Missing pedestrian shadow on sunlit asphalt (%d/%d samples)", dark, total);
}

// Read linear green radiance, not tone-mapped snapshot colors: compare one
// receiver texel with and without the hidden vehicle's analytic sky blockage.
static float RoadRadiance(SCNRenderer *renderer) {
    [SCNTransaction flush];
    const NSUInteger side = 256;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
        width:side height:side mipmapped:NO];
    desc.usage = MTLTextureUsageRenderTarget;
    desc.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [renderer.device newTextureWithDescriptor:desc];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = tex;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandQueue> queue = [renderer.device newCommandQueue];
    id<MTLCommandBuffer> command = [queue commandBuffer];
    [renderer renderAtTime:1 viewport:CGRectMake(0,0,side,side) commandBuffer:command passDescriptor:pass];
    [command commit];
    [command waitUntilCompleted];
    HCheck(command.status == MTLCommandBufferStatusCompleted);
    __fp16 pixel[4];
    [tex getBytes:pixel bytesPerRow:sizeof(pixel) fromRegion:MTLRegionMake2D(side/2,side/2,1,1) mipmapLevel:0];
    return (float)pixel[1];
}

static void CheckRoad(HWorld *world, HRenderer *view, SCNRenderer *renderer, SCNNode *vehicle) {
    // Compare the road under the hidden fifth car with the same pixel after removing it.
    vehicle.hidden = YES;
    simd_float3 target = vehicle.simdWorldPosition;
    NSMutableArray<HCar *> *cars = [world.cars mutableCopy];
    for (int i = 1; i <= 4; i++) {
        [cars addObject:[[HCar alloc] initWithID:[NSString stringWithFormat:@"closer-%d", i]
            position:cars[0].position + (simd_float2){6, i * 6} yaw:0 style:0 model:HCarModel.sedan]];
    }
    world.cars = cars;
    view.camera.simdPosition = target + (simd_float3){0, 48, 36};
    [view.camera simdLookAt:target up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
    simd_float4x4 pose = view.camera.simdTransform;
    NSArray<SCNNode *> *lights = [view.scene.rootNode childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
        return node.light != nil;
    }];
    NSMutableArray<NSNumber *> *intensities = [NSMutableArray arrayWithCapacity:lights.count];
    for (SCNNode *node in lights) [intensities addObject:@(node.light.intensity)];
    float sky[2], direct[2];
    for (int i = 0; i < 2; i++) {
        [view updateWorld:world dt:0 viewport:CGSizeZero cameraPose:&pose];
        for (NSUInteger j=0; j<lights.count; ++j) {
            SCNLight *light = lights[j].light;
            // Keep the directional light graph present to avoid SceneKit's
            // automatic preview lighting, but remove its visible contribution.
            light.intensity = [light.type isEqualToString:SCNLightTypeAmbient] ? intensities[j].doubleValue : .001;
        }
        sky[i] = RoadRadiance(renderer);
        for (NSUInteger j=0; j<lights.count; ++j) {
            SCNLight *light = lights[j].light;
            light.intensity = [light.type isEqualToString:SCNLightTypeAmbient] ? 0 : intensities[j].doubleValue;
        }
        direct[i] = RoadRadiance(renderer);
        if (i == 0) {
            [cars removeObjectAtIndex:0];
            world.cars = cars;
        }
    }
    for (NSUInteger j=0; j<lights.count; ++j) lights[j].light.intensity = intensities[j].doubleValue;
    printf("Distant floor pan, linear green under / clear: sky %.4f/%.4f, direct %.4f/%.4f\n",
        sky[0],sky[1],direct[0],direct[1]);
    fflush(stdout);
    NSCAssert(sky[1] > .01f && sky[0] < sky[1] * .65f, @"Missing floor pan sky occlusion beyond four cars and 42 m");
    NSCAssert(direct[1] > .01f && fabsf(direct[0]-direct[1]) < .001f,
              @"Floor pan changed direct sunlight instead of just sky visibility");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        HCheck(argc > 1);
        NSURL *out = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        HWorld *world = HTestWorld();
        HRenderer *view = HTestRenderer(world);
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        renderer.scene = view.scene;
        renderer.pointOfView = view.camera;
        world.npcs = @[];
        world.cars = @[world.cars[0]];
        world.cars[0].position = (simd_float2){-121.8, 60.2};
        world.cars[0].yaw = M_PI_2;
        world.player.position = (simd_float2){-120, 62};
        world.photoMode = NO;
        [view updateWorld:world dt:0 viewport:CGSizeZero];
        view.camera.simdPosition = (simd_float3){-119.8, 3.2, 67.2};
        [view.camera simdLookAt:(simd_float3){-121.5, 1.18, 60.4} up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
        view.camera.camera.fieldOfView = 47;
        SCNNode *scene = view.scene.rootNode;
        SCNNode *person = [scene childNodeWithName:@"Harbor:character" recursively:YES];
        SCNNode *vehicle = [scene childNodeWithName:@"Vehicle:near" recursively:YES].parentNode;
        NSCAssert(person.parentNode.childNodes.count == 1, @"Extra geometry under a pedestrian");
        for (SCNNode *node in vehicle.childNodes) {
            HCheck(![node.name containsString:@"contact"] && ![node.geometry isKindOfClass:SCNPlane.class]);
        }
        HCheck([scene childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
            return [node.light.type isEqualToString:SCNLightTypeDirectional] && node.light.castsShadow;
        }].count == 1);
        SCNNode *rig = [person childNodeWithName:@"Armature" recursively:YES];
        SCNNode *hand = [rig childNodeWithName:@"L_Hand" recursively:YES];
        SCNNode *shoulder = [rig childNodeWithName:@"L_UpperArm" recursively:YES];
        for (SCNNode *root in @[person, vehicle]) {
            NSArray *casters = [root childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
                return node.geometry && node.castsShadow;
            }];
            NSCAssert(casters.count, @"Missing a real character or vehicle shadow caster");
        }
        renderer.sceneTime = 0;
        CGSize size = CGSizeMake(1170, 670);
        [renderer updateAtTime:0];
        [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
        [renderer updateAtTime:0.65];
        NSBitmapImageRep *frame = Frame(renderer, 0.65, size, SCNAntialiasingModeMultisampling4X);
        HCheck(shoulder.presentationNode.simdWorldPosition.y - hand.presentationNode.simdWorldPosition.y > 0.1);
        NSData *data = [frame representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        HCheck([data writeToURL:[out URLByAppendingPathComponent:@"Harbor-No-Blob-Shadows.png"] atomically:NO]);
        CheckPersonShadow(renderer, person, frame, 0.65);
        CheckRoad(world, view, renderer, vehicle);
        puts("PASS: visible pedestrian shadow, ambient-only vehicle floor shade and mesh casters without blob geometry.");
    }
}
