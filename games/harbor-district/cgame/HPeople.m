#import "Harbor.h"
#include "../../../plugins/locomotion/Locomotion.h"

static const float HFadeDuration = 0.14f;

@interface HPersonRecipe : NSObject
@property(nonatomic, strong) SCNNode *templateNode;
@property(nonatomic, copy) NSDictionary<NSString *, SCNAnimation *> *clips;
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

static SCNAnimation *HCharacterClip(NSString *take, NSURL *directory, NSError **error) {
    static NSMutableDictionary<NSString *, SCNAnimation *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    if (cache[take]) return cache[take];
    BOOL driving = [take hasPrefix:@"car-"];
    NSString *file = [NSString stringWithFormat:@"%@%@.usdz", driving ? @"" : @"mixamo-", take];
    NSDictionary *options = @{SCNSceneSourceAnimationImportPolicyKey: SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
    SCNScene *scene = [SCNScene sceneWithURL:[directory URLByAppendingPathComponent:file] options:options error:error];
    if (!scene) return nil;
    SCNNode *rig = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
    NSString *key = rig.animationKeys.firstObject;
    SCNAnimation *clip = key ? [rig animationPlayerForKey:key].animation : nil;
    if (clip.duration <= 0) {
        *error = HCharacterError(NSFileReadCorruptFileError);
        return nil;
    }
    clip.repeatCount = driving || [take isEqualToString:@"jump"] ? 1 : INFINITY;
    if (driving) {
        clip.removedOnCompletion = NO;
        clip.fillsForward = YES;
    }
    clip.blendInDuration = 0;
    clip.blendOutDuration = 0;
    clip.usesSceneTimeBase = NO;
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
        takes[@"jump"] = library.jump;
        for (NSString *take in @[@"car-entry", @"car-exit", @"car-entry-right", @"car-exit-right"]) takes[take] = take;
    }
    NSMutableDictionary<NSString *, SCNAnimation *> *clips = [NSMutableDictionary dictionary];
    for (NSString *slot in takes) {
        SCNAnimation *clip = HCharacterClip(takes[slot], directory, error);
        if (!clip) return nil;
        clips[slot] = clip;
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
    NSDictionary<NSString *, SCNAnimation *> *_clips;
    HMotionSet *_motions;
    NSString *_current;
    NSMutableDictionary<NSString *, SCNAnimationPlayer *> *_players;
    NSDictionary<NSString *, NSNumber *> *_startWeights;
    NSMutableDictionary<NSString *, NSNumber *> *_weights;
    float _fadeElapsed;
    BOOL _visible;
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
        _node = [recipe.templateNode clone];
        _skeleton = [_node childNodeWithName:@"Armature" recursively:YES];
        if (!_skeleton) return nil;
        _clips = recipe.clips;
        _motions = recipe.motions;
        _players = [NSMutableDictionary dictionary];
        _weights = [NSMutableDictionary dictionary];
        _fadeElapsed = HFadeDuration;
        _visible = YES;
        _node.simdScale = simd_make_float3(recipe.scale);
        // Mixamo forward +Z, Harbor actor forward -Z.
        _node.simdEulerAngles = (simd_float3){0, M_PI, 0};
        _node.name = @"Harbor:character";
        [self apply:nil driverTake:nil progress:0 dt:0];
    }
    return self;
}

- (NSString *)key:(NSString *)slot {
    return [@"Harbor:locomotion:" stringByAppendingString:slot];
}

- (void)removePlayers {
    for (NSString *slot in _players) [_skeleton removeAnimationForKey:[self key:slot]];
    [_players removeAllObjects];
    [_weights removeAllObjects];
}

- (void)transition:(NSString *)slot {
    SCNAnimation *clip = _clips[slot];
    if (!clip) return;
    if ([slot hasPrefix:@"car-"] && [_current hasPrefix:@"car-"] &&
        [slot hasSuffix:@"-right"] != [_current hasSuffix:@"-right"]) {
        // The poses align in world space but use inward-facing frames on opposite sides.
        [self removePlayers];
    }
    BOOL first = _players.count == 0;
    if (!_players[slot]) {
        SCNAnimationPlayer *player = [SCNAnimationPlayer animationPlayerWithAnimation:[clip copy]];
        if (![slot isEqualToString:@"idle"]) player.speed = 0;
        player.blendFactor = first ? 1 : 0;
        [_skeleton addAnimationPlayer:player forKey:[self key:slot]];
        [player play];
        player.paused = !_visible;
        _players[slot] = player;
        _weights[slot] = @(player.blendFactor);
    }
    _startWeights = [_weights copy];
    _fadeElapsed = first ? HFadeDuration : 0;
    _current = slot;
}

- (void)advanceBlend:(float)dt slot:(NSString *)active {
    _fadeElapsed = fminf(HFadeDuration, _fadeElapsed + fmaxf(0, dt));
    float t = _fadeElapsed / HFadeDuration;
    float smooth = t * t * (3 - 2 * t);
    for (NSString *slot in _players.allKeys) {
        BOOL current = [slot isEqualToString:active];
        float weight = _startWeights[slot].floatValue * (1 - smooth) + (current ? smooth : 0);
        _players[slot].blendFactor = weight;
        _weights[slot] = @(weight);
        if (t >= 1 && !current) {
            [_skeleton removeAnimationForKey:[self key:slot]];
            [_players removeObjectForKey:slot];
            [_weights removeObjectForKey:slot];
        }
    }
}

- (void)apply:(HPerson *)person driverTake:(NSString *)take progress:(float)progress dt:(float)dt {
    if (person.swingAge) {
        if (!_punchPose) {
            [self removePlayers];
            _current = nil;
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
    if (![_current isEqualToString:slot]) [self transition:slot];
    if (_fadeElapsed < HFadeDuration) [self advanceBlend:dt slot:slot];
    if (!_visible) return;

    SCNAnimationPlayer *player = _players[slot];
    HMovement *movement = [_motions movement:slot];
    if (take && player) {
        player.animation.timeOffset = progress * player.animation.duration;
    } else if (person.jumpElapsed && _players[@"jump"]) {
        SCNAnimation *animation = _players[@"jump"].animation;
        animation.timeOffset = person.jumpProgress * animation.duration;
    } else if (movement && _clips[slot]) {
        _phase += LocomotionPhaseAdvance(rate, movement.strides, dt, _clips[slot].duration);
        for (NSString *playing in _players) {
            HMovement *source = [_motions movement:playing];
            SCNAnimation *animation = _players[playing].animation;
            if (source) animation.timeOffset = [source offsetForPhase:_phase duration:animation.duration];
        }
    } else if (_players.count == 1) {
        _phase = 0;
    }
}

- (SCNNode *)skeleton { return _skeleton; }

- (void)setVisible:(BOOL)visible {
    if (_visible == visible) return;
    _visible = visible;
    for (SCNAnimationPlayer *player in _players.allValues) player.paused = !visible;
}
@end
