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
    CGFloat samples[2];
    for (int i = 0; i < 2; i++) {
        [view updateWorld:world dt:0 viewport:CGSizeZero cameraPose:&pose];
        NSColor *pixel = [Frame(renderer, 1, CGSizeMake(256, 256), SCNAntialiasingModeNone) colorAtX:128 y:128];
        HCheck(pixel);
        samples[i] = pixel.greenComponent;
        if (i == 0) {
            [cars removeObjectAtIndex:0];
            world.cars = cars;
        }
    }
    NSCAssert(samples[0] < samples[1] * 0.65, @"Missing floor pan shade beyond four cars and 42 m");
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
        world.cars[0].position = (simd_float2){437.6, 62};
        world.cars[0].yaw = M_PI_2;
        world.player.position = (simd_float2){439.4, 63.8};
        world.photoMode = NO;
        [view updateWorld:world dt:0 viewport:CGSizeZero];
        view.camera.simdPosition = (simd_float3){439.6, 2.9, 68.6};
        [view.camera simdLookAt:(simd_float3){437.2, 1.32, 62} up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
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
        SCNNode *hand = [rig childNodeWithName:@"LeftHand" recursively:YES];
        SCNNode *shoulder = [rig childNodeWithName:@"LeftArm" recursively:YES];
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
        CheckRoad(world, view, renderer, vehicle);
        puts("PASS: character and car retain mesh casters without any blob geometry.");
    }
}
