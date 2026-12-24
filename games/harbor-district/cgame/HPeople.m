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

static NSError *HCharacterError(NSInteger code) {
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:nil];
}

static NSArray<NSString *> *HClipSlots(void) {
    static NSArray<NSString *> *slots;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *names=[@[@"idle",@"walk",@"run",@"jump",@"punch"] mutableCopy];
        for(NSString *profile in HVehicleEntryProfiles())
            for(HCarSide side=HCarSideLeft;side<=HCarSideRight;++side)
                [names addObject:HVehicleTake(HCarEntryTake(side),profile)];
        for(NSString *profile in HVehicleSeatProfiles())
            for(NSString *base in @[@"seat-driver",@"seat-passenger"])
                [names addObject:HVehicleTake(base,profile)];
        [names addObject:@"bench"];
        slots=names.copy;
    });
    return slots;
}

static SkeletalClip *HCharacterClip(NSString *slot, NSURL *url, NSError **error) {
    static NSMutableDictionary<NSString *, SkeletalClip *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];

    if (cache[url.path]) return cache[url.path];
    NSDictionary *options = @{SCNSceneSourceAnimationImportPolicyKey: SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
    SCNScene *scene = [SCNScene sceneWithURL:url options:options error:error];
    if (!scene) return nil;
    SCNNode *rig = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
    BOOL looping = [slot isEqualToString:@"idle"] || [slot isEqualToString:@"walk"] || [slot isEqualToString:@"run"];
    SkeletalClip *clip = [SkeletalClip clipFromNode:rig looping:looping
                                      blendDuration:HFadeDuration];
    if (!clip) {
        *error = HCharacterError(NSFileReadCorruptFileError);
        return nil;
    }
    clip.key = [@"Harbor:locomotion:" stringByAppendingString:slot];
    clip.usesPlayerClock = [slot isEqualToString:@"idle"];
    cache[url.path] = clip;
    return clip;
}

static HPersonRecipe *HLoadCharacter(NSString *appearance, NSError **error) {
    static NSURL *directory;
    static HMotionSet *motions;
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
            motions = [HMotionSet load:directory error:&error];
            libraryError = error;
        }
        else libraryError = HCharacterError(NSFileNoSuchFileError);
    });
    if (!motions) {
        *error = libraryError;
        return nil;
    }
    BOOL player = [appearance isEqualToString:@"player"];
    HMotionSet *family=[motions motionForAppearance:appearance];
    float height=[motions heightForAppearance:appearance];
    if (!family || height<=0) {*error=HCharacterError(NSFileReadCorruptFileError);return nil;}
    NSMutableDictionary<NSNumber *, SkeletalClip *> *clips = [NSMutableDictionary dictionary];
    for (NSString *slot in HClipSlots()) {
        if (!player && [slot isEqualToString:@"jump"]) continue;
        HBenchMotion *bench=[slot isEqualToString:@"bench"]?HBenchMotionForAppearance(appearance):nil;
        if([slot isEqualToString:@"bench"]&&!bench)continue;
        NSString *take=bench.take?:[family movement:slot].take ?: ([slot isEqualToString:@"idle"] ? family.idle : slot);
        NSURL *url = [directory URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]];
        SkeletalClip *clip = HCharacterClip(slot, url, error);
        if (!clip) return nil;
        clips[@([HClipSlots() indexOfObject:slot])] = clip;
    }
    NSURL *model = [directory URLByAppendingPathComponent:[appearance stringByAppendingString:@".usdz"]];
    SCNNode *templateNode = [SCNScene sceneWithURL:model options:nil error:error].rootNode;
    if (!templateNode) return nil;
    SCNNode *rig = [templateNode childNodeWithName:@"Armature" recursively:YES];
    if (![rig childNodeWithName:@"L_Foot" recursively:YES]) {
        *error = HCharacterError(NSFileReadCorruptFileError);
        return nil;
    }
    HPersonRecipe *recipe = [HPersonRecipe new];
    recipe.templateNode = templateNode;
    recipe.clips = clips;
    recipe.motions = family;
    recipe.scale = height / 1.88f;
    return recipe;
}

@implementation HSkinnedPerson {
    SCNNode *_skeleton;
    NSDictionary<NSNumber *, SkeletalClip *> *_clips;
    SkeletalPlayer *_player;
    HMotionSet *_motions;
    NSString *_driverTake;
    __weak SCNAnimationPlayer *_idlePlayer;
    double _phase;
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
        // Wardrobe forward +Z, Harbor actor forward -Z.
        _node.simdEulerAngles = (simd_float3){0, M_PI, 0};
        _node.name = @"Harbor:character";
        [self apply:nil driverTake:nil progress:0 dt:0];
    }
    return self;
}

- (void)apply:(HPerson *)person driverTake:(NSString *)take progress:(float)progress dt:(float)dt {
    _footContacts=0;
    float rate;
    BOOL player = [person.appearance isEqualToString:@"player"];
    NSString *ground = [_motions slotForGait:person.gait speed:person.speed scale:_node.simdScale.x rate:&rate];
    BOOL punching = person.swingAge != nil;
    BOOL jumping = player && person.jumpElapsed != nil;
    BOOL reverse=[take hasPrefix:@"car-exit"];
    BOOL bench=person.benchProgress!=nil&&!take;
    NSString *slot = take ?: (bench ? @"bench" : punching ? @"punch" : jumping ? @"jump" : ground);
    if(reverse)slot=[@"car-entry" stringByAppendingString:[take substringFromIndex:@"car-exit".length]];
    // Opposite doors use opposite facing frames. Do not blend through the car.
    if (take && _driverTake && ([take containsString:@"-right"] != [_driverTake containsString:@"-right"] ||
        [take hasPrefix:@"seat-"] != [_driverTake hasPrefix:@"seat-"])) [_player reset];
    _driverTake = take;

    SkeletalFrame frame = {.clip = [HClipSlots() indexOfObject:slot]};
    SkeletalClip *clip = _clips[@(frame.clip)];
    if (!clip) return;
    HMovement *movement = [_motions movement:slot];
    double phase = _phase;
    if (movement && !player) {
        uint32_t spread = (uint32_t)person.identifier.hash * 2654435761u;
        phase += spread / 4294967296.0;
    }
    if (take) {
        frame.elapsed = (reverse ? 1-progress : progress) * clip.duration;
    } else if (bench) {
        frame.elapsed=HClamp(person.benchProgress.floatValue,0,1)*clip.duration;
    } else if (punching) {
        frame.elapsed = HClamp(person.swingAge.floatValue / HSwingDuration, 0, 1) * clip.duration;
    } else if (jumping) {
        frame.elapsed = person.jumpProgress * clip.duration;
    } else if (movement && !_player.paused) {
        double advance = LocomotionPhaseAdvance(rate, movement.strides, dt, clip.duration);
        if(player)_footContacts=HSoundFootContacts(_phase,_phase+advance);
        _phase += advance;
        phase += advance;
        frame.elapsed = [movement offsetForPhase:phase duration:clip.duration];
    }
    [_player applyFrame:frame deltaTime:dt];
    // Idle runs on SceneKit's real animation clock. Stagger its initial phase
    // per identity so people arriving at a stop do not breathe or shift their
    // weight in lockstep. Do this once per idle track, not on every frame.
    if (person && !player && [slot isEqualToString:@"idle"]) {
        SCNAnimationPlayer *idle = [_skeleton animationPlayerForKey:clip.key];
        if (idle && idle != _idlePlayer) {
            uint32_t spread = (uint32_t)person.identifier.hash * 2654435761u;
            idle.animation.timeOffset = clip.duration * (spread / 4294967296.0);
            _idlePlayer = idle;
        }
    }
    if (_player.paused || take || bench || punching || jumping) return;
    if (movement && _player.isBlending) {
        // Keep both planted feet on the same stride during a walk/run handoff.
        NSString *other = movement == _motions.walk ? @"run" : @"walk";
        NSInteger index = [HClipSlots() indexOfObject:other];
        HMovement *otherMovement = [_motions movement:other];
        double offset = [otherMovement offsetForPhase:phase duration:_clips[@(index)].duration];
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

