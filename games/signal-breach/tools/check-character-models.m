#import "ModelChecks.h"
#import <AppKit/AppKit.h>
#import "../cgame/BreachActorShadow.h"
#import "../cgame/BreachArachnid.h"
#import "../cgame/BreachFlyingInsect.h"
#import "../cgame/BreachRollingMonster.h"

static BreachMonster *Enemy(NSURL *url, NSString *name) {
    if ([name isEqualToString:@"Titan"]) {
        BreachSpiderArt *art = [[BreachSpiderArt alloc] initWithURL:url];
        return [[BreachTitan alloc] initWithArt:art radius:1];
    }
    if ([name isEqualToString:@"Roller"]) {
        BreachRollingArt *art = [[BreachRollingArt alloc] initWithURL:url];
        return [[BreachRoller alloc] initWithArt:art radius:1];
    }
    BOOL scout = [name isEqualToString:@"Skitter"];
    BreachInsectArt *art = [[BreachInsectArt alloc] initWithURL:url kind:scout ? BreachScout : BreachSentry];
    return scout ? [[BreachDragonfly alloc] initWithArt:art radius:1] :
                   [[BreachBeetle alloc] initWithArt:art radius:1];
}

static void Advance(BreachMonster *enemy, int frames) {
    for (int i = 0; i < frames; ++i)
        [enemy poseX:0 z:0 angle:0 moving:NO attack:NO dt:1.f/60];
}

static BOOL Changed(SCNNode *body, simd_float4x4 rest) {
    return simd_distance(body.simdTransform.columns[3], rest.columns[3]) > .08f ||
           simd_distance(body.simdTransform.columns[1], rest.columns[1]) > .08f;
}

static void CheckReactions(BreachMonster *enemy, NSString *name) {
    Advance(enemy, 1);
    simd_float4x4 rest = enemy.body.simdTransform;
    [enemy reactToHit:NO];
    Advance(enemy, 4);
    Require(Changed(enemy.body, rest) && !enemy.keepsFallPose, @"%@ did not flinch", name);
    Advance(enemy, 20);
    Require(enemy.recoil == 0 && enemy.collapse == 0 && enemy.node.opacity == 1,
            @"%@ failed to recover", name);

    [enemy reactToHit:NO];
    Advance(enemy, 2);
    [enemy reactToHit:YES];
    Advance(enemy, 20);
    Require(enemy.keepsFallPose && enemy.collapse > 0 && enemy.collapse < 1 && enemy.node.opacity == 1,
            @"%@ should still be falling", name);
    [enemy reactToHit:NO];
    Advance(enemy, 20);
    Require(enemy.collapse == 1 && Changed(enemy.body, rest) && enemy.keepsFallPose,
            @"%@ failed to settle after a lethal hit", name);
    Advance(enemy, 32);
    Require(!enemy.keepsFallPose && enemy.node.opacity == 0, @"%@ never faded out", name);
}

// MARK: - Offscreen shadow check

static SCNNode *TestPlane(float x, float y, float width, NSColor *color) {
    SCNNode *plane = [SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:width height:width]];
    plane.geometry.firstMaterial.diffuse.contents = color;
    plane.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
    plane.eulerAngles = SCNVector3Make(-M_PI_2, 0, 0);
    plane.position = SCNVector3Make(x, y, 0);
    return plane;
}

static void CheckShadowOverlap(void) {
    [NSApplication sharedApplication];
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:nil options:nil];
    renderer.scene = [SCNScene scene];
    renderer.scene.background.contents = NSColor.blackColor;
    SCNNode *root = renderer.scene.rootNode;
    SCNNode *camera = [SCNNode node];
    camera.camera = [SCNCamera camera];
    camera.camera.usesOrthographicProjection = YES;
    camera.camera.orthographicScale = 1;
    camera.position = SCNVector3Make(0, 5, 0);
    camera.eulerAngles = SCNVector3Make(-M_PI_2, 0, 0);
    camera.camera.technique = [BreachActorShadow deckTechnique];
    [root addChildNode:camera];
    renderer.pointOfView = camera;
    [root addChildNode:TestPlane(0, 0, 4, NSColor.whiteColor)];
    [root addChildNode:TestPlane(0, .15, .15, NSColor.redColor)];

    // Leave only the projections. The two outer strips have one layer each.
    // The middle contains two front faces and one back face.
    SCNNode *actor = [SCNNode node];
    SCNNode *left = TestPlane(-.25, .4, 1, NSColor.whiteColor);
    SCNNode *right = TestPlane(.25, .5, 1, NSColor.whiteColor);
    SCNNode *back = TestPlane(0, .6, .48, NSColor.whiteColor);
    back.eulerAngles = SCNVector3Make(M_PI_2, 0, 0);
    for (SCNNode *plane in @[left, right, back]) [actor addChildNode:plane];
    [root addChildNode:[[BreachActorShadow alloc] initWithActor:actor excluding:nil]];
    left.geometry = right.geometry = back.geometry = nil;

    for (int frame = 0; frame < 2; ++frame) {
        NSImage *image = [renderer snapshotAtTime:frame/30.0 withSize:CGSizeMake(200, 200)
                              antialiasingMode:SCNAntialiasingModeNone];
        NSBitmapImageRep *pixels = [[NSBitmapImageRep alloc] initWithCGImage:
                                    [image CGImageForProposedRect:NULL context:nil hints:nil]];
        NSColor *single = [pixels colorAtX:50 y:100];
        Require(single && single.greenComponent > .1 && single.greenComponent < .9,
                @"The single shadow must be visible over white");
        for (int x = 35; x <= 165; ++x) {
            if (abs(x - 100) < 10) continue;
            Require(fabs([pixels colorAtX:x y:100].greenComponent - single.greenComponent) < .01,
                    @"Shadow coverage changed at column %d on frame %d", x, frame);
        }
        NSColor *front = [pixels colorAtX:100 y:100];
        Require(front.redComponent > .95 && front.greenComponent < .25, @"Shadow covered a raised object");
    }
    puts("Projected shadows passed for both windings, overlap, occlusion and frame reset");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--shadow-overlap")) {
            CheckShadowOverlap();
            return 0;
        }
        NSString *path = argc > 1 ? @(argv[1]) : @"models";
        NSURL *directory = [NSURL fileURLWithPath:path isDirectory:YES];
        const struct { NSString *name; NSUInteger bones; } actors[] = {
            {@"Skitter", 5}, {@"Sentry", 13}, {@"Titan", 13}, {@"Roller", 1}
        };
        for (size_t i = 0; i < sizeof(actors) / sizeof(actors[0]); i++) {
            NSString *actor = actors[i].name;
            NSURL *url = [[directory URLByAppendingPathComponent:actor] URLByAppendingPathExtension:@"usdz"];
            BreachMonster *enemy = Enemy(url, actor);
            Require(enemy.body != nil, @"Missing body for %@", actor);
            SCNNode *root = enemy.node;
            CheckArmor(root, actors[i].bones, actor);
            BreachActorShadow *carrier = [[BreachActorShadow alloc] initWithActor:root excluding:nil];
            SCNNode *armor = [carrier childNodeWithName:@"Armor" recursively:YES];
            SCNNode *shadow = [armor childNodeWithName:@"Deck silhouette" recursively:NO];
            Require(shadow.geometry != armor.geometry && [shadow.skinner.bones isEqualToArray:armor.skinner.bones],
                    @"%@ shadow must follow the live joints on a separate mesh", actor);
            SCNMaterial *material = shadow.geometry.firstMaterial;
            Require(material.transparency == .75 && material.shaderModifiers[SCNShaderModifierEntryPointGeometry],
                    @"%@ must use the shared deck projection and opacity", actor);
            SCNNode *clone = SkeletalCloneRig(root);
            CheckArmor(clone, actors[i].bones, [actor stringByAppendingString:@" clone"]);
            SCNSkinner *primary = [clone childNodeWithName:@"Armor" recursively:YES].skinner;
            SCNSkinner *secondary = [clone childNodeWithName:shadow.name recursively:YES].skinner;
            Require([primary.bones isEqualToArray:secondary.bones], @"Meshes must share cloned joints in bind order");
            CheckReactions(enemy, actor);
            printf("%s: %lu bones, diffuse atlas, projected shadow, hurt and death\n", actor.UTF8String, (unsigned long)actors[i].bones);
        }
    }
    return 0;
}
