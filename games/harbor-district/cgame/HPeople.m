#import "Harbor.h"
#include "../../../plugins/locomotion/Locomotion.h"
#import "Skeletal.h"

static const float HFadeDuration = 0.14f;

@interface HPersonRecipe : NSObject
@property(nonatomic, strong) SCNNode *templateNode;
@property(nonatomic, copy) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property(nonatomic, strong) HMotionSet *motions;
@property(nonatomic) float scale;
@end
@implementation HPersonRecipe
@end

@interface HPunchPose : NSObject
- (instancetype)initWithSkeleton:(SCNNode *)skeleton;
- (void)restore;
- (void)pose:(float)reach;
@end

@implementation HPunchPose {
    NSMutableDictionary<NSString *, SCNNode *> *_joints;
    NSMutableDictionary<NSString *, NSValue *> *_rest;
}

- (instancetype)initWithSkeleton:(SCNNode *)skeleton {
    if ((self = [super init])) {
        _joints = [NSMutableDictionary dictionary];
        _rest = [NSMutableDictionary dictionary];
        [skeleton enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
            if (!node.name) return;
            self->_joints[node.name] = node;
            simd_quatf rest = node.simdOrientation;
            self->_rest[node.name] = [NSValue valueWithBytes:&rest objCType:@encode(char[sizeof(simd_quatf)])];
        }];
    }
    return self;
}

- (simd_quatf)rest:(NSString *)name {
    simd_quatf rest = simd_quaternion(0, (simd_float3){1,0,0});
    [_rest[name] getValue:&rest size:sizeof rest];
    return rest;
}

- (void)restore {
    for (NSString *name in _joints) _joints[name].simdOrientation = [self rest:name];
}

- (void)pose:(float)reach {
    simd_quatf twist = simd_quaternion(0.48f * reach, (simd_float3){0,1,0});
    _joints[@"Spine"].simdOrientation = simd_mul(twist, simd_quaternion(0.16f * reach, (simd_float3){1,0,0}));
    _joints[@"Head"].simdOrientation = simd_inverse(twist);
    for (NSString *prefix in @[@"Left", @"Right"]) {
        float side = [prefix isEqualToString:@"Left"] ? 1 : -1;
        float t = side < 0 ? reach : 0;
        simd_float3 aim = {0.22f * side, -0.83f + 0.78f * t, 0.22f + 0.78f * t};
        simd_quatf arm = simd_quaternion((simd_float3){side,0,0}, simd_normalize(aim));
        simd_quatf bend = simd_quaternion(-1.22f * (1 - t), (simd_float3){1,0,0});
        _joints[[prefix stringByAppendingString:@"Arm"]].simdOrientation = simd_mul(simd_inverse(twist), arm);
        _joints[[prefix stringByAppendingString:@"ForeArm"]].simdOrientation = simd_mul(simd_mul(simd_inverse(arm), bend), arm);
        for (NSString *finger in @[@"Index", @"Middle", @"Ring", @"Pinky"]) {
            for (int i = 1; i <= 3; i++) {
                NSString *name = [NSString stringWithFormat:@"%@Hand%@%d", prefix, finger, i];
                _joints[name].simdOrientation = simd_mul([self rest:name], simd_quaternion(-side * 1.1f, (simd_float3){0,0,1}));
            }
        }
    }
}
@end

static NSError *HCharacterError(NSInteger code) {
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:nil];
}

// The same slot identifies a motion across all appearance-specific clip libraries.
static NSArray<NSString *> *HClipSlots(void) {
    static NSArray<NSString *> *slots;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        slots = @[@"idle", @"walk", @"run", @"jump", HCarEntryTake(HCarSideLeft), HCarExitTake(HCarSideLeft),
                  HCarEntryTake(HCarSideRight), HCarExitTake(HCarSideRight)];
    });
    return slots;
}

static SkeletalClip *HCharacterClip(NSString *slot, NSString *take, NSURL *directory, NSError **error) {
    static NSMutableDictionary<NSString *, SkeletalClip *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    if (cache[take]) return cache[take];
    BOOL driving = [take hasPrefix:@"car-"];
    NSString *file = [NSString stringWithFormat:@"%@%@.usdz", driving ? @"" : @"mixamo-", take];
    NSDictionary *options = @{SCNSceneSourceAnimationImportPolicyKey: SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
    SCNScene *scene = [SCNScene sceneWithURL:[directory URLByAppendingPathComponent:file] options:options error:error];
    if (!scene) return nil;
    SCNNode *rig = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
    SkeletalClip *clip = [SkeletalClip clipFromNode:rig looping:!driving && ![slot isEqualToString:@"jump"]
                                      blendDuration:HFadeDuration];
    if (!clip) {
        *error = HCharacterError(NSFileReadCorruptFileError);
        return nil;
    }
    clip.key = [@"Harbor:locomotion:" stringByAppendingString:slot];
    clip.usesPlayerClock = [slot isEqualToString:@"idle"];
    cache[take] = clip;
    return clip;
}

static HPersonRecipe *HLoadCharacter(NSString *appearance, NSError **error) {
    static NSURL *directory;
    static HMotionLibrary *library;
    static NSError *libraryError;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSURL *root in HDataDirectories()) {
            NSURL *candidate = [root URLByAppendingPathComponent:@"people"];
            if ([NSFileManager.defaultManager fileExistsAtPath:[candidate URLByAppendingPathComponent:@"motions.json"].path]) {
                directory = candidate;
                break;
            }
        }
        if (directory) {
            NSError *error = nil;
            library = [HMotionLibrary load:directory error:&error];
            libraryError = error;
        }
        else libraryError = HCharacterError(NSFileNoSuchFileError);
    });
    if (!library) {
        *error = libraryError;
        return nil;
    }
    HMotionSet *motions = [library motions:appearance];
    NSMutableDictionary<NSString *, NSString *> *takes = [@{@"idle":motions.idle, @"walk":motions.walk.take, @"run":motions.run.take} mutableCopy];
    if ([appearance isEqualToString:@"player"]) {
        takes[@"idle"] = @"idle-player";
        takes[@"jump"] = library.jump;
        for (NSString *slot in HClipSlots()) if ([slot hasPrefix:@"car-"]) takes[slot] = slot;
    }
    NSMutableDictionary<NSNumber *, SkeletalClip *> *clips = [NSMutableDictionary dictionary];
    for (NSString *slot in takes) {
        SkeletalClip *clip = HCharacterClip(slot, takes[slot], directory, error);
        if (!clip) return nil;
        clips[@([HClipSlots() indexOfObject:slot])] = clip;
    }
    NSURL *model = [directory URLByAppendingPathComponent:[appearance stringByAppendingString:@".usdz"]];
    SCNNode *templateNode = [SCNScene sceneWithURL:model options:nil error:error].rootNode;
    if (!templateNode) return nil;
    SCNNode *rig = [templateNode childNodeWithName:@"Armature" recursively:YES];
    if (![rig childNodeWithName:@"LeftFoot" recursively:YES]) {
        *error = HCharacterError(NSFileReadCorruptFileError);
        return nil;
    }
    NSDictionary<NSString *, NSNumber *> *heights = @{@"player":@1.79f, @"street":@1.83f, @"woman":@1.67f, @"local":@1.74f};
    HPersonRecipe *recipe = [HPersonRecipe new];
    recipe.templateNode = templateNode;
    recipe.clips = clips;
    recipe.motions = motions;
    recipe.scale = heights[appearance].floatValue / 1.82f;
    return recipe;
}

@implementation HSkinnedPerson {
    SCNNode *_skeleton;
    NSDictionary<NSNumber *, SkeletalClip *> *_clips;
    SkeletalPlayer *_player;
    HMotionSet *_motions;
    NSString *_driverTake;
    double _phase;
    HPunchPose *_punchPose;
}

+ (instancetype)make:(NSString *)appearance {
    static NSMutableDictionary<NSString *, HPersonRecipe *> *recipes;
    static NSMutableSet<NSString *> *tried;
    if (!recipes) {
        recipes = [NSMutableDictionary dictionary];
        tried = [NSMutableSet set];
    }
    if (![tried containsObject:appearance]) {
        [tried addObject:appearance];
        NSError *error = nil;
        HPersonRecipe *recipe = HLoadCharacter(appearance, &error);
        if (recipe) recipes[appearance] = recipe;
        else NSLog(@"Harbor character %@: %@", appearance, error);
    }
    HPersonRecipe *recipe = recipes[appearance];
    return recipe ? [[self alloc] initWithRecipe:recipe] : nil;
}

- (instancetype)initWithRecipe:(HPersonRecipe *)recipe {
    if ((self = [super init])) {
        _node = SkeletalCloneRig(recipe.templateNode);
        _skeleton = [_node childNodeWithName:@"Armature" recursively:YES];
        _clips = recipe.clips;
        _player = [[SkeletalPlayer alloc] initWithNode:_skeleton clips:_clips];
        if (!_player) return nil;
        _motions = recipe.motions;
        _node.simdScale = (simd_float3){recipe.scale, recipe.scale, recipe.scale};
        // Mixamo forward +Z, Harbor actor forward -Z.
        _node.simdEulerAngles = (simd_float3){0, M_PI, 0};
        _node.name = @"Harbor:character";
        [self apply:nil driverTake:nil progress:0 dt:0];
    }
    return self;
}

- (void)apply:(HPerson *)person driverTake:(NSString *)take progress:(float)progress dt:(float)dt {
    if (person.swingAge) {
        if (!_punchPose) {
            [_player reset];
            _driverTake = nil;
            _punchPose = [[HPunchPose alloc] initWithSkeleton:_skeleton];
        }
        [_punchPose pose:person.swingExtension];
        return;
    }
    if (_punchPose) {
        [_punchPose restore];
        _punchPose = nil;
    }
    float rate;
    NSString *ground = [_motions slotForGait:person.gait speed:person.speed scale:_node.simdScale.x rate:&rate];
    NSString *slot = take ?: (person.jumpElapsed ? @"jump" : ground);
    // Opposite doors use opposite facing frames. Do not blend through the car.
    if (take && _driverTake && [take hasSuffix:@"-right"] != [_driverTake hasSuffix:@"-right"]) [_player reset];
    _driverTake = take;

    SkeletalFrame frame = {.clip = [HClipSlots() indexOfObject:slot]};
    SkeletalClip *clip = _clips[@(frame.clip)];
    if (!clip) return;
    HMovement *movement = [_motions movement:slot];
    if (take || person.jumpElapsed) {
        frame.elapsed = (take ? progress : person.jumpProgress) * clip.duration;
    } else if (movement && !_player.paused) {
        _phase += LocomotionPhaseAdvance(rate, movement.strides, dt, clip.duration);
        frame.elapsed = [movement offsetForPhase:_phase duration:clip.duration];
    }
    [_player applyFrame:frame deltaTime:dt];
    if (_player.paused || take || person.jumpElapsed) return;
    if (movement && _player.isBlending) {
        // Keep both planted feet on the same stride during a walk/run handoff.
        NSString *other = movement == _motions.walk ? @"run" : @"walk";
        NSInteger index = [HClipSlots() indexOfObject:other];
        double offset = [[_motions movement:other] offsetForPhase:_phase duration:_clips[@(index)].duration];
        [_player sampleFrame:(SkeletalFrame){index, offset}];
    } else if (!movement && !_player.isBlending) {
        _phase = 0;
    }
}

- (SCNNode *)skeleton { return _skeleton; }

- (void)setVisible:(BOOL)visible {
    _player.paused = !visible;
}
@end
