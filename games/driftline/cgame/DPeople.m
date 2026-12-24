#import "Driftline.h"
#import "Skeletal.h"
#import "Sandbox.h"

static NSURL *DPeopleDirectory(void) {
    // Only the validated bundle is a runtime asset source. Never discover a
    // raw authoring/cache directory via cwd or silently use the old rig.
    return [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"games/driftline/data/people" isDirectory:YES];
}

@interface DClipRecipe : NSObject
@property (nonatomic, strong) SCNNode *model;
@property (nonatomic, strong) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property (nonatomic) float scale, walkRate, runRate, runAt;
@end
@implementation DClipRecipe @end

@interface DPlayback : NSObject
@property (nonatomic, strong) SkeletalPlayer *player;
@property (nonatomic, strong) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property (nonatomic) double phase;
@property (nonatomic) float walkRate, runRate, runAt;
@property (nonatomic) NSInteger slot;
@end
@implementation DPlayback @end

static NSMutableDictionary<NSString *, DClipRecipe *> *DRecipes;
static NSMapTable<SCNNode *, DPlayback *> *DPlaybacks;

static SkeletalClip *DLoadClip(NSURL *url, BOOL looping) {
    NSDictionary *options = @{SCNSceneSourceAnimationImportPolicyKey: SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
    SCNScene *scene = [SCNScene sceneWithURL:url options:options error:nil];
    SCNNode *rig = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
    return rig ? [SkeletalClip clipFromNode:rig looping:looping blendDuration:0.14] : nil;
}

static DClipRecipe *DRecipe(NSString *appearance) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        DRecipes = [NSMutableDictionary dictionary];
        DPlaybacks = [NSMapTable weakToStrongObjectsMapTable];
    });
    if (DRecipes[appearance]) return DRecipes[appearance];
    NSURL *dir = DPeopleDirectory();
    NSDictionary *manifest = FSJSON([dir URLByAppendingPathComponent:@"motions.json"]);
    NSDictionary *look = manifest[@"appearances"][appearance];
    if ([manifest[@"version"] intValue] != 2 || !look) return nil;
    NSDictionary *family = manifest[@"families"][look[@"family"]];
    if (!family) return nil;
    DClipRecipe *recipe = [DClipRecipe new];
    NSError *error = nil;
    recipe.model = [SCNScene sceneWithURL:[dir URLByAppendingPathComponent:[appearance stringByAppendingPathExtension:@"usdz"]] options:nil error:&error].rootNode;
    __block BOOL bound = NO;
    [recipe.model enumerateChildNodesUsingBlock:^(SCNNode *part, BOOL *stop) {
        if (part.skinner && part.skinner.bones.count == [manifest[@"jointCount"] unsignedIntegerValue]) {
            bound = YES;
            for (SCNMaterial *material in part.geometry.materials) {
                material.diffuse.mipFilter = material.diffuse.minificationFilter = material.diffuse.magnificationFilter = SCNFilterModeLinear;
                material.diffuse.maxAnisotropy = 4;
            }
        }
    }];
    NSMutableDictionary *clips = [NSMutableDictionary dictionary];
    NSArray *slots = @[@"idle", @"walk", @"run"];
    for (NSUInteger i = 0; i < slots.count; i++) {
        NSString *take = family[slots[i]][@"take"];
        if (!take.length) return nil;
        SkeletalClip *clip = DLoadClip([dir URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]], YES);
        if (!clip || clip.duration <= 0.1) { NSLog(@"Missing crew gait %@ for %@", take, appearance); return nil; }
        clips[@(i)] = clip;
    }
    recipe.clips = clips;
    recipe.scale = [look[@"height"] floatValue] / 1.88f;
    recipe.walkRate = [family[@"walk"][@"metresPerSecond"] floatValue];
    recipe.runRate = [family[@"run"][@"metresPerSecond"] floatValue];
    recipe.runAt = [look[@"family"] isEqualToString:@"female"] ? 1.65f : 2.8f;
    if (bound && recipe.model && clips.count == 3 && recipe.scale > 0 && recipe.walkRate > 0 && recipe.runRate > 0) DRecipes[appearance] = recipe;
    else NSLog(@"Independent crew rig did not bind: %@ (%@)", appearance, error);
    return DRecipes[appearance];
}

@implementation DPeople

+ (BOOL)runtimeReady {
    for (NSString *appearance in @[@"player", @"street", @"woman", @"hoodie", @"local"]) {
        if (!DRecipe(appearance)) return NO;
    }
    return YES;
}

+ (SCNNode *)nodeForAppearance:(NSString *)appearance {
    DClipRecipe *recipe = DRecipe(appearance);
    if (!recipe) return nil;
    SCNNode *node = SkeletalCloneRig(recipe.model);
    SCNNode *skeleton = [node childNodeWithName:@"Armature" recursively:YES];
    SkeletalPlayer *player = skeleton ? [[SkeletalPlayer alloc] initWithNode:skeleton clips:recipe.clips] : nil;
    if (!player) return nil;
    node.simdScale = (simd_float3){recipe.scale, recipe.scale, recipe.scale};
    node.simdEulerAngles = (simd_float3){0, M_PI, 0};
    DPlayback *playback = [DPlayback new];
    playback.player = player;
    playback.clips = recipe.clips;
    playback.walkRate = recipe.walkRate;
    playback.runRate = recipe.runRate;
    playback.runAt = recipe.runAt;
    playback.slot = -1;
    [DPlaybacks setObject:playback forKey:node];
    [self pose:node speed:0 dt:0];
    return node;
}

+ (void)pose:(SCNNode *)node speed:(float)speed dt:(float)dt {
    DPlayback *playback = [DPlaybacks objectForKey:node];
    if (!playback) return;
    NSInteger slot = SandboxGaitSlot(speed, 0.14f, playback.runAt);
    if (slot != playback.slot) { playback.phase = 0; playback.slot = slot; }
    SkeletalClip *clip = playback.clips[@(slot)];
    float rate = SandboxGaitRate(speed, node.simdScale.x, (int)slot, playback.walkRate, playback.runRate);
    playback.phase += dt * rate;
    if (clip.duration > 0) playback.phase = fmod(playback.phase, clip.duration);
    [playback.player applyFrame:(SkeletalFrame){.clip = slot, .elapsed = playback.phase} deltaTime:dt];
}

@end
