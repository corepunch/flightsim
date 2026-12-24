#import "Harbor.h"
#include "../../../plugins/locomotion/Locomotion.h"
#import "Skeletal.h"

static const float HFadeDuration = 0.14f;

@interface HPersonRecipe : NSObject
@property(nonatomic, strong) SCNNode *templateNode;
@property(nonatomic, copy) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property(nonatomic, strong) HMotionSet *motions;
@property(nonatomic) float scale;
@property(nonatomic) NSUInteger clothVariant;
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

// Resident clothing is a stable visual subdivision of an existing
// appearance; it does not change the actor's casting, movement or route.
NSUInteger HResidentClothVariant(NSString *identity) {
    if (![identity hasPrefix:@"resident-"] || identity.length<=9) return 0;
    const unsigned char *p=(const unsigned char *)identity.UTF8String+9;
    uint32_t h=2166136261u;
    while (*p) {
        if (*p<'0'||*p>'9') return 0;
        h^=*p++; h*=16777619u;
    }
    h^=h>>16;h*=0x7feb352du;h^=h>>15;h*=0x846ca68bu;h^=h>>16;
    return h&3u;
}

static NSDictionary *HClothPalette(NSURL **folder) {
    static NSURL *directory;
    static NSDictionary *looks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSURL *root in HDataDirectories()) {
            NSURL *people=[root URLByAppendingPathComponent:@"people"];
            if (![NSFileManager.defaultManager fileExistsAtPath:[people URLByAppendingPathComponent:@"motions.json"].path]) continue;
            directory=[people URLByAppendingPathComponent:@"wardrobe-colors" isDirectory:YES];
            NSData *data=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"wardrobe-colors.json"]];
            id doc=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
            if ([doc isKindOfClass:NSDictionary.class] && [doc[@"version"] isEqual:@1] &&
                [doc[@"atlasSize"] isEqual:@512] && [doc[@"maskSize"] isEqual:@256] &&
                [doc[@"variantCount"] isEqual:@4] && [doc[@"looks"] isKindOfClass:NSDictionary.class])
                looks=[doc[@"looks"] copy];
            break; // Exactly the same original character library selected by HLoadCharacter.
        }
    });
    if (folder) *folder=directory;
    return looks;
}
static BOOL HClothNumbers(id values, NSUInteger count, float lo, float hi) {
    if (![values isKindOfClass:NSArray.class] || [values count]!=count) return NO;
    for (id value in values)
        if (![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue]) ||
            [value doubleValue]<lo || [value doubleValue]>hi) return NO;
    return YES;
}
static NSValue *HClothVector(NSArray *a) {
    return [NSValue valueWithSCNVector3:SCNVector3Make([a[0] floatValue],[a[1] floatValue],[a[2] floatValue])];
}
static NSString *const HClothShader =
    @"#pragma arguments\n"
    @"texture2d<float> dyeMask;\n"
    @"float3 dyeTop;\n"
    @"float3 dyePants;\n"
    @"float dyeTopBase;\n"
    @"float dyePantsBase;\n"
    @"#pragma body\n"
    @"float2 uv=_surface.diffuseTexcoord;\n"
    // Native USD import already converts to top-origin diffuseTexcoord
    // (verified in a real SceneKit UV-classification capture). Clothing
    // is y=[0,336/512), shirt y=[0,168/512); never flip again. The hard
    // guard also prevents distant mips tinting a protected chart.
    @"if (uv.y >= 0.0 && uv.y < (336.0/512.0) && uv.x >= 0.0 && uv.x <= 1.0) {\n"
    @"    constexpr sampler dyes(filter::linear,mip_filter::linear,s_address::clamp_to_edge,t_address::clamp_to_edge);\n"
    @"    float weight=dyeMask.sample(dyes,uv).a;\n"
    @"    bool upper=uv.y<(168.0/512.0);\n"
    @"    float3 c=_surface.diffuse.rgb;\n"
    @"    float luma=dot(c,float3(0.2126,0.7152,0.0722));\n"
    @"    float base=upper?dyeTopBase:dyePantsBase;\n"
    @"    float3 target=upper?dyeTop:dyePants;\n"
    @"    float shade=pow(clamp(luma/max(base,0.005),0.0,2.8),0.85);\n"
    @"    _surface.diffuse.rgb=mix(c,saturate(target*shade),weight);\n"
    @"}\n";

static HPersonRecipe *HClothRecipe(HPersonRecipe *base,NSString *appearance,NSUInteger variant) {
    NSURL *directory=nil;
    id data=HClothPalette(&directory)[appearance];
    if (![data isKindOfClass:NSDictionary.class]) return nil;
    NSArray *rows=[data[@"variants"] isKindOfClass:NSArray.class]?data[@"variants"]:nil;
    NSArray *levels=data[@"baseLuma"];
    NSString *maskName=[appearance stringByAppendingString:@"-cloth-mask.png"];
    if (rows.count!=4 || variant>=rows.count || variant==0 || !HClothNumbers(levels,2,.005f,1.f) ||
        ![data[@"mask"] isEqual:maskName]) return nil;
    id color=rows[variant];if (![color isKindOfClass:NSDictionary.class]) return nil;
    NSArray *top=color[@"top"],*pants=color[@"pants"];
    if (!HClothNumbers(top,3,0.f,1.f)||!HClothNumbers(pants,3,0.f,1.f)) return nil;
    NSURL *mask=[directory URLByAppendingPathComponent:maskName];
    if (![NSFileManager.defaultManager fileExistsAtPath:mask.path]) return nil;
    SCNMaterialProperty *dyeMask=[SCNMaterialProperty materialPropertyWithContents:mask];
    dyeMask.minificationFilter=SCNFilterModeLinear;
    dyeMask.magnificationFilter=SCNFilterModeLinear;
    dyeMask.mipFilter=SCNFilterModeLinear;
    dyeMask.wrapS=dyeMask.wrapT=SCNWrapModeClamp;
    // Clone the rig to a new cached appearance recipe only once per variant.
    // Copy the single mesh geometry/material value, NOT its texture, vertex
    // arrays, skeleton, skin weights or bind transforms. Original recipe and
    // the other three variants continue to share the original diffuse image.
    SCNNode *root=SkeletalCloneRig(base.templateNode);
    if (!root) return nil;
    __block NSUInteger count=0;
    __block BOOL failed=NO;
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
        if (!node.skinner) return;
        SCNNode *copy=SkeletalCopyMesh(node);
        SCNGeometry *mesh=copy.geometry;
        if (!copy.skinner || mesh.materials.count!=1) {failed=YES;*stop=YES;return;}
        SCNMaterial *material=[mesh.firstMaterial copy];
        if (!material || material.shaderModifiers.count) {failed=YES;*stop=YES;return;}
        material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:HClothShader};
        [material setValue:dyeMask forKey:@"dyeMask"];
        [material setValue:HClothVector(top) forKey:@"dyeTop"];
        [material setValue:HClothVector(pants) forKey:@"dyePants"];
        [material setValue:levels[0] forKey:@"dyeTopBase"];
        [material setValue:levels[1] forKey:@"dyePantsBase"];
        mesh.materials=@[material];
        node.geometry=mesh;
        node.skinner=copy.skinner;
        ++count;
    }];
    if (failed || count!=1) return nil;
    HPersonRecipe *recipe=[HPersonRecipe new];
    recipe.templateNode=root;recipe.clips=base.clips;recipe.motions=base.motions;
    recipe.scale=base.scale;recipe.clothVariant=variant;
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
    return [self make:appearance identity:nil];
}
+ (instancetype)make:(NSString *)appearance identity:(NSString *)identity {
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
    NSUInteger variant=HResidentClothVariant(identity);
    if (recipe && variant) {
        NSString *key=[NSString stringWithFormat:@"%@#%lu",appearance,(unsigned long)variant];
        if (![tried containsObject:key]) {
            [tried addObject:key];
            HPersonRecipe *dyed=HClothRecipe(recipe,appearance,variant);
            if (dyed) recipes[key]=dyed;
        }
        recipe=recipes[key]?:recipe; // Missing optional palette is stock art, never a false class.
    }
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
        _clothVariant=recipe.clothVariant;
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

