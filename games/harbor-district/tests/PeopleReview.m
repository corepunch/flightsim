#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static SCNNode *Child(SCNNode *root, NSString *name) {
    SCNNode *node = [root childNodeWithName:name recursively:YES];
    HCheck(node);
    return node;
}

static void Look(SCNNode *camera, simd_float3 target) {
    [camera simdLookAt:target up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
}

static void Verify(SCNNode *rig, NSString *slot, int intervals) {
    NSString *key = [@"Harbor:locomotion:" stringByAppendingString:slot];
    HCheck([rig.animationKeys isEqual:@[key]]);
    SCNAnimation *clip = [rig animationPlayerForKey:key].animation;
    NSCAssert(fabs(clip.duration - intervals / 30.0) < 0.001, @"Wrong take for %@, duration %g", slot, clip.duration);
}

static NSImage *Frame(SCNRenderer *renderer, double time, CGSize size) {
    // Match SCNView. Advancing sceneTime here masked frozen T-poses in-game.
    renderer.sceneTime = 0;
    [renderer updateAtTime:time];
    return [renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
}

static void Write(NSBitmapImageRep *bitmap, NSURL *output, NSString *name) {
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([png writeToURL:[output URLByAppendingPathComponent:name] atomically:NO]);
}

static void Caption(NSString *text, NSPoint point, CGFloat size) {
    [text drawAtPoint:point withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:size],
        NSForegroundColorAttributeName: NSColor.whiteColor}];
}

// Render front, side and rear character checks from the active game scene.
static void SaveCastSheets(SCNRenderer *renderer, HWorld *world, NSURL *output, double time, BOOL walking) {
    NSArray *people = [@[world.player] arrayByAddingObjectsFromArray:world.npcs];
    NSArray *labels = [people valueForKey:@"appearance"];
    NSMutableArray<SCNNode *> *actors = [NSMutableArray array];
    NSMutableArray *visibility = [NSMutableArray array];
    for (HPerson *person in people) {
        SCNNode *actor = Child(renderer.scene.rootNode, [@"Harbor:pedestrian:" stringByAppendingString:person.identifier]);
        SCNNode *character = Child(actor, @"Harbor:character");
        [actors addObject:character];
        [visibility addObject:@(character.hidden)];
    }
    const int tile = 448, header = 44;
    NSArray *views = @[@"Front", @"Left profile", @"Right profile", @"Back"];
    SCNNode *camera = renderer.pointOfView;
    simd_float4x4 originalTransform = camera.simdTransform;
    CGFloat originalFOV = camera.camera.fieldOfView;
    camera.camera.fieldOfView = 34;
    const struct { __unsafe_unretained NSString *name, *heading; float height, distance, rise; } passes[] = {
        {@"Face", @"face, neckline and shoulders", 1.49, 1.25, 0.03},
        {@"Full-Body", @"full body in game lighting", 0.91, 3.55, 0.12},
        {@"Trousers", @"waistband and pocket placement", 0.86, 1.12, 0.04},
        {@"Legs", @"knee folds and drape over the shoes", 0.41, 1.44, 0.03},
        {@"Footwear", @"shoe profiles and heels", 0.16, 1.03, 0},
        {@"Hands", @"palms, fingers and cuffs", 0.84, 0.62, 0.01}
    };
    for (int pass = 0; pass < sizeof(passes) / sizeof(*passes); pass++) @autoreleasepool {
        NSString *name = passes[pass].name;
        BOOL hands = [name isEqualToString:@"Hands"];
        if (walking && !hands && ![name isEqualToString:@"Legs"]) continue;
        NSInteger width = views.count * tile, height = header + actors.count * tile;
        NSBitmapImageRep *sheet = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
            isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:sheet];
        HCheck(context);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = context;
        [[NSColor colorWithCalibratedWhite:0.08 alpha:1] setFill];
        NSRectFill(NSMakeRect(0, 0, width, height));
        Caption([NSString stringWithFormat:@"Harbor District cast — %@%@", passes[pass].heading, walking ? @" in stride" : @""],
                NSMakePoint(14, header + 12), 18);
        [NSGraphicsContext restoreGraphicsState];
        for (NSInteger row = 0; row < actors.count; row++) {
            SCNNode *character = actors[row];
            // Adjacent actors can occlude the profiles.
            for (SCNNode *actor in actors) actor.hidden = actor != character;
            simd_float3 center = character.simdWorldPosition + (simd_float3){0, passes[pass].height, 0};
            simd_float3 front = simd_normalize([character simdConvertVector:(simd_float3){0, 0, 1} toNode:nil]);
            simd_float3 right = simd_normalize([character simdConvertVector:(simd_float3){1, 0, 0} toNode:nil]);
            simd_float3 directions[] = {front, -right, right, -front};
            for (NSInteger column = 0; column < views.count; column++) {
                NSString *label = views[column];
                if (hands) {
                    // Frame the near hand so the opposite thigh clears the profile.
                    NSString *side = column == 1 ? @"Right" : @"Left";
                    SCNNode *hand = Child(character, [side stringByAppendingString:@"Hand"]);
                    SCNNode *knuckle = Child(character, [side stringByAppendingString:@"HandMiddle1"]);
                    center = knuckle.presentationNode.simdWorldPosition;
                    HCheck(simd_distance(hand.presentationNode.simdWorldPosition, center) < 0.15);
                    if (column == 1 || column == 2) label = [side stringByAppendingString:@" hand"];
                }
                // The leveled heel view grazes the pavement and can cull the mesh.
                float elevation = [name isEqualToString:@"Footwear"] && column == 3 ? 0.38 : passes[pass].rise;
                camera.simdPosition = center + directions[column] * passes[pass].distance + (simd_float3){0, elevation, 0};
                Look(camera, center);
                NSImage *image = Frame(renderer, time, CGSizeMake(tile, tile));
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = context;
                CGFloat y = height - (row + 1) * tile;
                [image drawInRect:NSMakeRect(column * tile, y, tile, tile)];
                Caption([NSString stringWithFormat:@"%@ · %@", labels[row], label], NSMakePoint(column * tile + 8, y + 8), 15);
                [NSGraphicsContext restoreGraphicsState];
            }
        }
        Write(sheet, output, [NSString stringWithFormat:@"Harbor-Cast-%@%@-Review.png", name, walking ? @"-Walk" : @""]);
    }
    for (NSUInteger i = 0; i < actors.count; i++) actors[i].hidden = [visibility[i] boolValue];
    camera.simdTransform = originalTransform;
    camera.camera.fieldOfView = originalFOV;
}

// Measure rendered motion during the flat part of stance.
static void CheckFootContactFamily(id<MTLDevice> device, BOOL female) {
    SCNScene *scene = SCNScene.scene;
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.playing = YES;
    renderer.scene = scene;
    NSString *appearance=female ? @"female-island" : HPlayerAppearance();
    HSkinnedPerson *actor = [HSkinnedPerson make:appearance];
    HCheck(actor);
    SCNNode *root = SCNNode.node, *camera = SCNNode.node;
    [scene.rootNode addChildNode:root];
    [root addChildNode:actor.node];
    camera.camera = SCNCamera.camera;
    camera.simdPosition = (simd_float3){0, 1, 4};
    [root addChildNode:camera];
    renderer.pointOfView = camera;
    SCNNode *toe = Child(actor.skeleton, @"LeftToeBase"), *ankle = Child(actor.skeleton, @"LeftFoot");
    // The toe pivots are at different distances above each rig's sole.
    const float groundToe = toe.simdWorldPosition.y;
    const double tick = 1.0 / 60;
    double now = 0;
    float speeds[] = {1.1f, 1.65f, 4.5f, 6.5f};
    HPerson *person = [[HPerson alloc] initWithID:@"review" position:(simd_float2){0, 0} yaw:0 appearance:appearance];
    for (int s = 0; s < 4; s++) {
        float speed = speeds[s], plant = NAN, drift = 0, priorZ = NAN;
        int samples = 0;
        person.speed = speed;
        person.gait = HGaitForSpeed(HGaitIdle, speed);
        for (int i = 0; i < 110; i++) @autoreleasepool {
            now += tick;
            root.simdPosition -= (simd_float3){0, 0, speed * (float)tick};
            [actor apply:person driverTake:nil progress:0 dt:tick];
            // SceneKit publishes presentation transforms only on a render.
            [renderer snapshotAtTime:now withSize:CGSizeMake(32, 32) antialiasingMode:SCNAntialiasingModeNone];
            HCheck(fabsf(root.presentationNode.simdPosition.z - root.simdPosition.z) < 0.001);
            simd_float3 foot = toe.presentationNode.simdWorldPosition;
            float z = ankle.presentationNode.simdWorldPosition.z - root.presentationNode.simdWorldPosition.z;
            BOOL stance = z > priorZ && fabsf(z) < .20f && foot.y < groundToe + .02f;
            priorZ = z;
            if (i <= 14 || !stance) {
                plant = NAN;
                continue;
            }
            if (isnan(plant)) plant = foot.z;
            else {
                samples++;
                drift = fmaxf(drift, fabsf(foot.z - plant));
            }
        }
        printf("%s left toe at %g m/s, %d contact intervals, maximum drift %g m\n",appearance.UTF8String,speed,samples,drift);
        NSCAssert(samples >= 3 && samples < 80 && drift < 0.015, @"Planted foot drift at %g m/s", speed);
    }
}

static void CheckFootContact(id<MTLDevice> device) {
    CheckFootContactFamily(device,NO);
    CheckFootContactFamily(device,YES);
}

// Measure the shoulder-to-wrist drop in native rig metres.
static float ArmDrop(SCNNode *rig) {
    SCNNode *reference = rig.presentationNode;
    float minimum = INFINITY;
    for (NSString *side in @[@"Left", @"Right"]) {
        SCNNode *shoulder = Child(rig, [side stringByAppendingString:@"Arm"]).presentationNode;
        float y = [reference simdConvertPosition:shoulder.simdWorldPosition fromNode:nil].y;
        for (NSString *joint in @[@"Hand"]) {
            SCNNode *part = Child(rig, [side stringByAppendingString:joint]).presentationNode;
            float drop = y - [reference simdConvertPosition:part.simdWorldPosition fromNode:nil].y;
            minimum = fminf(minimum, drop);
        }
    }
    return minimum;
}

static void SavePlayerMotion(SCNRenderer *renderer, HRenderer *view, HWorld *world, NSURL *output) {
    world.npcs = @[];
    HPerson *player = world.player;
    player.position = (simd_float2){-120, 62};
    double time = 0;
    const struct { __unsafe_unretained NSString *name; float speed, yaw; } poses[] = {
        {@"Idle", 0, M_PI}, {@"Side", 0, M_PI_2}, {@"Back", 0, 0},
        {@"Walk", 1.3, M_PI + 0.4}, {@"Walk-Profile", 1.3, M_PI_2},
        {@"Run", 4.5, M_PI + 0.9}, {@"Run-Back", 4.5, .25}
    };
    for (int i = 0; i < sizeof(poses)/sizeof(*poses); i++) @autoreleasepool {
        player.yaw = poses[i].yaw;
        player.speed = poses[i].speed;
        player.gait = HGaitForSpeed(HGaitIdle, player.speed);
        for (int frame = 0; frame < 18; frame++) {
            [view updateWorld:world dt:1.0/60 viewport:CGSizeZero];
            time += 1.0/60;
            Frame(renderer, time, CGSizeMake(32,32));
        }
        SCNNode *root = Child(view.scene.rootNode, @"Harbor:character");
        simd_float3 center = root.simdWorldPosition + (simd_float3){0,.91,0};
        view.camera.simdPosition = center + (simd_float3){0,.12,3.55};
        Look(view.camera, center);
        view.camera.camera.fieldOfView = 34;
        NSImage *image = Frame(renderer, time, CGSizeMake(600,800));
        Write([NSBitmapImageRep imageRepWithData:image.TIFFRepresentation], output,
              [NSString stringWithFormat:@"Player-%@.png", poses[i].name]);
    }
}

static void SavePedestrians(SCNRenderer *renderer, HRenderer *view, HWorld *world, NSURL *output) {
    NSArray *looks = HCivilianCast();
    NSMutableArray *people = [NSMutableArray array];
    world.player.position = (simd_float2){-125, 62};
    for (NSUInteger i = 0; i < looks.count; i++) {
        simd_float2 position = {-120 + ((int)(i % 3) - 1) * 1.15f, 62};
        [people addObject:[[HPerson alloc] initWithID:looks[i] position:position yaw:M_PI appearance:looks[i]]];
    }
    world.npcs = people;
    simd_float3 center = {-120, [world.city bed:(simd_float2){-120, 62}] + .89f, 62};
    view.camera.simdPosition = center + (simd_float3){0,.26,4.27};
    Look(view.camera, center);
    view.camera.camera.fieldOfView = 34;
    simd_float4x4 pose = view.camera.simdTransform;
    const int width = 1260, height = 780, label = 38;
    NSUInteger rows=(looks.count+2)/3;
    double time = 0;
    for (NSString *state in @[@"Idle", @"Walk", @"Run"]) @autoreleasepool {
        for (HPerson *person in people) {
            person.speed = [state isEqual:@"Idle"] ? 0 : [state isEqual:@"Walk"] ? 1.3 : 4.5;
            person.gait = HGaitForSpeed(HGaitIdle, person.speed);
            person.yaw = M_PI + (person.speed ? .75 : 0);
        }
        for (int frame = 0; frame < 18; frame++) {
            [view updateWorld:world dt:1.0/60 viewport:CGSizeMake(width,height) cameraPose:&pose];
            [renderer updateAtTime:(time += 1.0/60)];
        }
        NSBitmapImageRep *sheet = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:width pixelsHigh:rows*(height+label) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
            isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:sheet];
        for (NSUInteger row=0; row<rows; row++) {
            for (NSUInteger i = 0; i < looks.count; i++) {
                SCNNode *root = Child(view.scene.rootNode, [@"Harbor:pedestrian:" stringByAppendingString:looks[i]]);
                Child(root, @"Harbor:character").hidden = i / 3 != row;
                HCheck(!root.hidden);
            }
            NSImage *image = Frame(renderer, time, CGSizeMake(width,height));
            for (NSUInteger col=0; col<3 && row*3+col<looks.count; col++) {
                NSString *look=looks[row*3+col];
                SCNNode *root = Child(view.scene.rootNode, [@"Harbor:pedestrian:" stringByAppendingString:look]);
                SCNNode *rig = Child(root, @"Armature");
                NSString *key = [@"Harbor:locomotion:" stringByAppendingString:state.lowercaseString];
                NSCAssert([rig.animationKeys containsObject:key], @"Missing %@ on %@", state, look);
                if ([state isEqual:@"Idle"]) NSCAssert(ArmDrop(rig) > .1, @"Unposed arms on %@", look);
            }
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = context;
            CGFloat y = (rows-1-row)*(height+label);
            [image drawInRect:NSMakeRect(0,y+label,width,height)];
            [[NSColor colorWithCalibratedWhite:.1 alpha:1] setFill];
            NSRectFill(NSMakeRect(0,y,width,label));
            for (NSUInteger col=0; col<3 && row*3+col<looks.count; col++)
                Caption([looks[row*3+col] capitalizedString], NSMakePoint((col+.5)*width/3-26,y+6), 21);
            [NSGraphicsContext restoreGraphicsState];
        }
        Write(sheet, output, [NSString stringWithFormat:@"Pedestrians-%@.png", state]);
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        HWorld *world = HTestWorld();
        HRenderer *view = HTestRenderer(world);
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSCAssert(device, @"Metal required for character review");
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.playing = YES;
        renderer.scene = view.scene;
        renderer.pointOfView = view.camera;
        NSURL *output = [NSURL fileURLWithPath:argc > 1 ? @(argv[1]) : @"/tmp" isDirectory:YES];
        world.cars = @[];
        if (argc > 2 && !strcmp(argv[2], "--feet")) {CheckFootContact(device);return 0;}
        if (argc > 2 && !strcmp(argv[2], "--cast")) {
            SavePedestrians(renderer, view, world, output);
            return 0;
        }
        if (argc > 2 && !strcmp(argv[2], "--player")) {
            SavePlayerMotion(renderer, view, world, output);
            CheckFootContact(device);
            return 0;
        }
        world.npcs = @[
            [[HPerson alloc] initWithID:@"ward-review" position:(simd_float2){-121.7, 62.4} yaw:M_PI appearance:HWardAppearance()],
            [[HPerson alloc] initWithID:@"woman-review" position:(simd_float2){-118.3, 61.7} yaw:M_PI - 0.18 appearance:@"female-island"],
            [[HPerson alloc] initWithID:@"pike-review" position:(simd_float2){-116.5, 61.3} yaw:M_PI + 0.22 appearance:HPikeAppearance()]
        ];
        HPerson *street = world.npcs[0], *woman = world.npcs[1], *player = world.player;
        street.speed = 1.55;
        woman.speed = 4.5;
        player.position = (simd_float2){-120, 62};
        player.yaw = M_PI + 0.12;
        player.speed = 0;
        // Establish steady gaits before measuring locomotion.
        [view updateWorld:world dt:0.16 viewport:CGSizeZero];
        void (^closeup)(float) = ^(float z) {
            view.camera.simdPosition = (simd_float3){-119.4, 2.4, z};
            Look(view.camera, (simd_float3){-119.4, 1.65, 61.5});
            view.camera.camera.fieldOfView = 38;
        };
        closeup(67.8);
        NSMutableArray<SCNNode *> *rigs = [NSMutableArray array], *joints = [NSMutableArray array];
        [view.scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
            if (![node.name isEqualToString:@"Harbor:character"]) return;
            SCNNode *rig = [node childNodeWithName:@"Armature" recursively:YES];
            if (rig) [rigs addObject:rig];
        }];
        NSCAssert(rigs.count == 4, @"Every actor must load a wardrobe rig");
        HCheck([NSSet setWithArray:rigs].count == 4);
        for (SCNNode *rig in rigs) [joints addObject:Child(rig, @"LeftFoot")];
        CGSize size = CGSizeMake(1360, 768);
        Frame(renderer, 0, size);
        [view updateWorld:world dt:0.21 viewport:CGSizeZero];
        Frame(renderer, 0.21, size);
        simd_float3 start[4];
        for (int i = 0; i < 4; i++) {
            NSCAssert(ArmDrop(rigs[i]) > 0.1, @"A character is still in its bind T-pose");
            start[i] = joints[i].presentationNode.simdWorldPosition;
        }
        [view updateWorld:world dt:0.42 viewport:CGSizeZero];
        Frame(renderer, 0.63, size);
        float displacement[4];
        int moving = 0;
        for (int i = 0; i < 4; i++) {
            displacement[i] = simd_distance(start[i], joints[i].presentationNode.simdWorldPosition);
            moving += displacement[i] > 0.045;
        }
        printf("Independent skin motion (m): [%g, %g, %g, %g].\n", displacement[0], displacement[1], displacement[2], displacement[3]);
        NSCAssert(moving >= 2, @"Walk and jog must both animate their skeletons");
        SCNNode *playerRig = rigs[0], *womanRig = rigs[2];
        float speeds[] = {1.55, 4.5, 1.55, 0, 4.5, 0, 1.55, 0, 4.5, 0};
        const double startTime = 0.65, tick = 1.0 / 60;
        int sample = 0;
        float minimumDrop = 100;
        for (int i = 0; i < sizeof(speeds) / sizeof(*speeds); i++) {
            player.speed = woman.speed = speeds[i];
            // Alternate completed and rapidly interrupted fades.
            int frames = i < 4 ? 18 : (i % 2 == 0 ? 2 : 3);
            for (int j = 0; j < frames; j++) @autoreleasepool {
                [view updateWorld:world dt:tick viewport:CGSizeZero];
                Frame(renderer, startTime + ++sample * tick, size);
                float drop = ArmDrop(playerRig);
                minimumDrop = fminf(minimumDrop, drop);
                NSCAssert(drop > 0.05, @"T-pose during locomotion transition, frame %d, speed %g, drop %g", sample, speeds[i], drop);
                for (SCNNode *rig in @[playerRig, womanRig]) {
                    HCheck(ArmDrop(rig) > 0.05);
                    CGFloat sum = 0;
                    NSUInteger count = 0;
                    for (NSString *key in rig.animationKeys) {
                        SCNAnimationPlayer *animation = [rig animationPlayerForKey:key];
                        if (animation) {
                            sum += animation.blendFactor;
                            count++;
                        }
                    }
                    NSCAssert(fabs(sum - 1) < 0.001 && count <= 3, @"Incomplete or unbounded animation blend at frame %d", sample);
                }
                SCNAnimationPlayer *run = [playerRig animationPlayerForKey:@"Harbor:locomotion:run"];
                NSCAssert(!run || fabs(run.animation.duration - 22.0 / 30) < 0.001, @"Wrong player run");
            }
        }
        printf("PASS: %d idle/walk/run transition frames never reach T-pose; minimum arm drop %g m.\n", sample, minimumDrop);
        // A completed handoff must leave exactly the intended take on each rig.
        player.speed = 1.3;
        woman.speed = 0;
        world.cameraYaw = player.yaw;
        [view updateWorld:world dt:0.2 viewport:CGSizeZero];
        Verify(playerRig, @"walk", 37);
        Verify(rigs[1], @"walk", 37);
        Verify(womanRig, @"idle", 300);
        Verify(rigs[3], @"idle", 133);
        double settled = startTime + sample * tick + 0.2;
        Frame(renderer, settled, size);
        SCNNode *idleHand = Child(womanRig, @"LeftHand");
        simd_float3 initialHand = idleHand.presentationNode.simdWorldPosition;
        void (^save)(double, NSString *) = ^(double time, NSString *filename) {
            NSImage *image = Frame(renderer, time, size);
            HCheck(image.TIFFRepresentation);
            Write([NSBitmapImageRep imageRepWithData:image.TIFFRepresentation], output, filename);
        };
        save(settled + 0.3, @"Harbor-Third-Person.png");
        closeup(67.8);
        save(settled + 0.6, @"Harbor-Pedestrian-Cast.png");
        NSCAssert(simd_distance(initialHand, idleHand.presentationNode.simdWorldPosition) > 0.001, @"Wardrobe idle is frozen");
        closeup(55.9);
        save(settled + 0.9, @"Harbor-Pedestrian-Cast-Back.png");

        // Use the same clear stretch of road for every turntable angle.
        player.speed = 0;
        player.yaw = M_PI;
        for (HPerson *npc in world.npcs) {
            npc.speed = 0;
            npc.position = player.position;
            npc.yaw = M_PI;
        }
        [view updateWorld:world dt:0.25 viewport:CGSizeZero];
        Frame(renderer, settled + 1.15, size);
        SaveCastSheets(renderer, world, output, settled + 1.35, NO);
        player.speed = 1.3;
        for (HPerson *npc in world.npcs) npc.speed = 1.3;
        [view updateWorld:world dt:0.25 viewport:CGSizeZero];
        Frame(renderer, settled + 1.6, size);
        SaveCastSheets(renderer, world, output, settled + 1.6, YES);
        player.speed = 0;
        for (HPerson *npc in world.npcs) npc.speed = 0;
        street.speed = 4.5;
        const simd_float2 sites[] = {{-120, 62}, {-120, 36}};
        // Outside the 64 m visibility limit, but inside the 80 m view cache.
        const float ranges[] = {3, 72, 40, 3};
        for (int i = 0; i < 2; i++) {
            player.position = sites[i];
            for (int j = 0; j < 4; j++) {
                float range = ranges[j];
                street.position = sites[i] + (simd_float2){-1, -range};
                woman.position = sites[i] + (simd_float2){1, -range};
                [view updateWorld:world dt:0.2 viewport:CGSizeZero];
                Verify(rigs[1], @"run", 22);
                for (SCNNode *rig in @[rigs[1], womanRig]) {
                    SCNAnimationPlayer *animation = [rig animationPlayerForKey:rig.animationKeys[0]];
                    NSCAssert(animation.paused == (range > 64), @"Wrong animation LOD at site %d", i);
                }
            }
        }
        simd_float2 reactionSite = {-120, 62};
        player.position = reactionSite;
        street.position = reactionSite + (simd_float2){-1, -3};
        street.yaw = M_PI;
        street.speed = 0;
        [street react:HReactionBumped];
        for (int i = 0; i < 5; i++) [world tick:(HarborInput){0} dt:1.0 / 30 aspect:16.0 / 9];
        SCNNode *reactionRoot = Child(view.scene.rootNode, @"Harbor:pedestrian:ward-review");
        [view updateWorld:world dt:0.16 viewport:CGSizeZero];
        float facingYaw = HBearing(player.position - street.position);
        simd_float4 forward = reactionRoot.simdTransform.columns[2];
        NSCAssert(fabsf(HShortAngle(HBearing((simd_float2){-forward.x, -forward.z}) - facingYaw)) < 0.5,
                  @"A reacting pedestrian did not turn toward the player");
        Verify(rigs[1], @"idle", 133);
        // Move the camera out of sight without evicting the actor from the population.
        simd_float4x4 distant = view.camera.simdTransform;
        distant.columns[3].xz = street.position + (simd_float2){72, 0};
        for (int i = 0; i < 45; i++) {
            [world tick:(HarborInput){0} dt:1.0 / 30 aspect:16.0 / 9];
            [view updateWorld:world dt:1.0 / 30 viewport:CGSizeZero cameraPose:&distant];
            HCheck(reactionRoot.parentNode && reactionRoot.hidden);
        }
        NSCAssert(street.reaction == HReactionNone, @"A culled reaction did not expire in the simulation");
        [view updateWorld:world dt:0.2 viewport:CGSizeZero];
        NSCAssert(!reactionRoot.hidden, @"The reacted pedestrian did not become visible again");
        forward = reactionRoot.simdTransform.columns[2];
        NSCAssert(fabsf(HShortAngle(HBearing((simd_float2){-forward.x, -forward.z}) - street.yaw)) < 0.03,
                  @"The visual turn did not reset after reaction expiry and culling");
        Verify(rigs[1], @"idle", 133);
        puts("PASS: run and idle play, pause and resume along Central Avenue.");
        puts("PASS: pedestrians face the player during reactions, keep the authored idle take and reset after culled expiry.");
        CheckFootContact(device);
    }
}
