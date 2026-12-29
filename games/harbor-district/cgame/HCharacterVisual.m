#import "HCharacterVisual.h"
#import "../../../sources/render/ReviewModels.h"
#import "HCharacterAnimation.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"
#import <TargetConditionals.h>

#if defined(HARBOR_EMPTY_MODELS)
@interface HEmptyCharacter : NSObject <HCharacterVisual>
@property(nonatomic,readonly) SCNNode *node;
@end
@implementation HEmptyCharacter
- (instancetype)init { if ((self=[super init])) _node=[SCNNode node]; return self; }
- (int)footContacts { return 0; }
- (BOOL)externalPack { return NO; }
- (void)setVisible:(BOOL)visible { _node.hidden=!visible; }
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    (void)action;(void)identity;(void)player;(void)dt;return YES;
}
- (NSDictionary *)animationReceipt { return @{}; }
@end
#endif

NSArray<NSString *> *HPlayableMotionFamilies(NSString *appearance) {
    NSString *family = HAppearanceFamily(appearance);
    if (!family) return @[];
    if (![appearance isEqualToString:@"player"]) return @[family];
    NSMutableOrderedSet *families = [NSMutableOrderedSet orderedSetWithObject:family];
    for (NSString *key in HCivilianCast()) {
        NSString *candidate = HAppearanceFamily(key);
        if (candidate) [families addObject:candidate];
    }
    return families.array;
}

void HCharacterPresentAction(id<HCharacterVisual> visual, SCNNode *root, HCharacterAction action,
                             NSString *identity, BOOL player, BOOL visible, float dt) {
    [visual setVisible:visible];
    BOOL applied = [visual playAction:action identity:identity player:player deltaTime:dt];
    root.hidden = !visible || !visual.node || !applied;
    if (visible && !applied) [visual setVisible:NO];
}

#if TARGET_OS_OSX
// Retain the immutable launch intent, not the loaded assets. Re-entering
// a game validates the same manifest again, without a process-global pack.
static NSString *RequestedPackPath(BOOL *comparisonAllowed) {
    static NSString *path;
    static BOOL allowComparison;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        path=[([NSUserDefaults.standardUserDefaults stringForKey:@"HarborCharacterPack"] ?:
                NSProcessInfo.processInfo.environment[@"HARBOR_LOCAL_CHARACTER_PACK"]) copy];
        allowComparison=[NSProcessInfo.processInfo.environment[@"HARBOR_CHARACTER_COMPARISON_ONLY"] isEqual:@"1"];
    });
    *comparisonAllowed=allowComparison;
    return path;
}

static NSArray<NSString *> *RequiredActions(NSString *appearance) {
    NSMutableArray *actions=[NSMutableArray arrayWithObject:@"punch"];
    if ([appearance isEqual:@"player"]) [actions addObject:@"jump"];
    if (HBenchMotionForAppearance(appearance)) [actions addObject:@"bench"];
    for (NSString *profile in HVehicleEntryProfiles())
        for (HCarSide side=HCarSideLeft;side<=HCarSideRight;++side)
            [actions addObject:HVehicleTake(HCarEntryTake(side),profile)];
    for (NSString *profile in HVehicleSeatProfiles())
        for (NSString *base in @[@"seat-driver",@"seat-passenger"])
            [actions addObject:HVehicleTake(base,profile)];
    return actions;
}

// One stable game-facing visual regardless of the character's skin encoding.
// Harbor owns only the semantic action, anchor, height and facing convention.
@interface HExternalCharacter : NSObject <HCharacterVisual>
- (instancetype)initWithCharacter:(SkeletalLocalCharacter *)character;
@end
@implementation HExternalCharacter {
    SkeletalLocalCharacter *_character;
}
- (instancetype)initWithCharacter:(SkeletalLocalCharacter *)character {
    if (!character) return nil;
    if ((self=[super init])) {
        _character=character;
        _character.node.name=@"Harbor:character:external";
        _character.node.simdOrientation=SkeletalModelFacing((simd_float2){0,-1});
    }
    return self;
}
- (SCNNode *)node { return _character.node; }
- (NSArray<SCNMaterial *> *)materialInstances {return _character.materials;}
- (BOOL)externalPack { return YES; }
- (int)footContacts { return _character.footContacts; }
- (float)presentationHeight { return (float)_character.height; }
- (void)setVisible:(BOOL)visible { [_character setVisible:visible]; }
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    (void)identity; (void)player;
    return [_character applyRequest:HCharacterRequest(action) deltaTime:dt];
}
- (NSDictionary *)animationReceipt { return _character.animationReceipt; }
@end
#endif

@implementation HCharacterVisualLibrary {
    HStockCharacterRecipes *_stockRecipes;
#if TARGET_OS_OSX
    SkeletalLocalPack *_pack;
#endif
}
#if TARGET_OS_OSX
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue {
    return !_pack || [_pack prepareForCommandQueue:queue];
}
- (void)commitSkinning { [_pack commitSkinning]; }
- (void)waitForSkinning { [_pack waitForSkinning]; }
#else
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue { return YES; }
- (void)commitSkinning {}
- (void)waitForSkinning {}
#endif
- (instancetype)initWithError:(NSError **)error {
    if (!(self=[super init])) return nil;
    if (HReviewSkip(HReviewPeople)) return self;
#if TARGET_OS_OSX
    BOOL comparisonAllowed=NO;
    NSString *path=RequestedPackPath(&comparisonAllowed);
    _localPackRequested=path.length>0;
    if (_localPackRequested) {
        _pack=[[SkeletalLocalPack alloc]initWithURL:[NSURL fileURLWithPath:path]];
        NSArray *cast=[@[@"player"] arrayByAddingObjectsFromArray:HCivilianCast()];
        BOOL valid=_pack && (!_pack.comparisonOnly || comparisonAllowed) &&
              [[NSSet setWithArray:_pack.appearanceKeys] isEqualToSet:[NSSet setWithArray:cast]];
        for (NSString *appearance in cast) {
            if (!valid) break;
            NSArray *required = _pack.comparisonOnly ? @[] : RequiredActions(appearance);
            valid = NO;
            for (NSString *family in HPlayableMotionFamilies(appearance)) {
                if ([_pack validateAppearance:appearance family:family requiredClips:required]) {
                    valid = YES;
                    break;
                }
            }
        }
        if (!valid) {
            HInvalid(error,@"Invalid explicitly selected local character pack. No fallback cast was loaded.");
            return nil;
        }
    }
#endif
    if (!_localPackRequested) _stockRecipes = [HStockCharacterRecipes new];
    return self;
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant {
    return [self characterWithIdentity:identity appearance:appearance clothVariant:clothVariant presented:YES];
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented {
#if defined(HARBOR_EMPTY_MODELS)
    if (HReviewSkip(HReviewPeople)) return [HEmptyCharacter new];
#endif
#if TARGET_OS_OSX
    if (_localPackRequested)
        return [[HExternalCharacter alloc]initWithCharacter:
            [_pack characterForAppearance:appearance variant:clothVariant identity:identity]];
#endif
    // Each imported character retains its rig, materials and playback.
    // Release temporary SceneKit and motion objects before the next import.
    @autoreleasepool {
        return [_stockRecipes characterWithAppearance:appearance clothVariant:clothVariant presented:presented];
    }
}
@end
