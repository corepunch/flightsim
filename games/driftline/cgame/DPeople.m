#import "Driftline.h"
#import "Skeletal.h"
#include "../../../plugins/locomotion/Locomotion.h"

static NSURL *DPeopleDirectory(void) {
    for (NSURL *root in FSGameResourceDirectories(@"driftline", @"data/people")) {
        if ([NSFileManager.defaultManager fileExistsAtPath:[root URLByAppendingPathComponent:@"motions.json"].path])
            return root;
    }
    return FSGameResourceDirectories(@"driftline", @"data/people").lastObject;
}

@interface DClipRecipe : NSObject
@property (nonatomic, strong) SCNNode *model;
@property (nonatomic, strong) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property (nonatomic) float scale;
@end
@implementation DClipRecipe @end

@interface DPlayback : NSObject
@property (nonatomic, strong) SkeletalPlayer *player;
@property (nonatomic, strong) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property (nonatomic) double phase;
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
    DClipRecipe *recipe = [DClipRecipe new];
    recipe.model = [SCNScene sceneWithURL:[dir URLByAppendingPathComponent:[appearance stringByAppendingPathExtension:@"usdz"]] options:nil error:nil].rootNode;
    NSMutableDictionary *clips = [NSMutableDictionary dictionary];
    NSArray *slots = @[@"idle", @"walk", @"run"];
    for (NSUInteger i = 0; i < slots.count; i++) {
        NSString *take = slots[i];
        if ([take isEqualToString:@"run"] && ![appearance isEqualToString:@"player"]) take = @"run-civi";
        SkeletalClip *clip = DLoadClip([dir URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]], YES);
        if (clip) clips[@(i)] = clip;
    }
    recipe.clips = clips;
    NSDictionary *heights = @{@"player": @1.79, @"street": @1.83, @"woman": @1.67, @"hoodie": @1.82, @"local": @1.74};
    recipe.scale = [heights[appearance] floatValue] / 1.88f ?: 1;
    if (recipe.model && clips.count) DRecipes[appearance] = recipe;
    return DRecipes[appearance];
}

@implementation DPeople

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
    [DPlaybacks setObject:playback forKey:node];
    [self pose:node speed:0 dt:0];
    return node;
}

+ (void)pose:(SCNNode *)node speed:(float)speed dt:(float)dt {
    DPlayback *playback = [DPlaybacks objectForKey:node];
    if (!playback) return;
    NSInteger slot = fabsf(speed) < 0.2f ? 0 : (fabsf(speed) > 3.4f ? 2 : 1);
    SkeletalClip *clip = playback.clips[@(slot)];
    float reference = slot == 2 ? 4.4f : 1.55f;
    float rate = slot == 0 ? 1 : LocomotionPlaybackRate(speed, node.simdScale.x, reference);
    playback.phase += dt * rate;
    if (clip.duration > 0) playback.phase = fmod(playback.phase, clip.duration);
    [playback.player applyFrame:(SkeletalFrame){.clip = slot, .elapsed = playback.phase} deltaTime:dt];
}

@end
