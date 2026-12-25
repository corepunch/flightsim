#import "HCharacterVisual.h"
#import "HCharacterAnimation.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"
#import <TargetConditionals.h>

#if TARGET_OS_OSX
static SkeletalLocalPack *Pack;
static BOOL Requested;
static BOOL Valid;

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

static void Prepare(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path=[NSUserDefaults.standardUserDefaults stringForKey:@"HarborCharacterPack"] ?:
                       NSProcessInfo.processInfo.environment[@"HARBOR_LOCAL_CHARACTER_PACK"];
        Requested=path.length>0;
        if (!Requested) { Valid=YES; return; }
        Pack=[[SkeletalLocalPack alloc]initWithURL:[NSURL fileURLWithPath:path]];
        BOOL comparisonAllowed=[NSProcessInfo.processInfo.environment[@"HARBOR_CHARACTER_COMPARISON_ONLY"] isEqual:@"1"];
        NSArray *cast=[@[@"player"] arrayByAddingObjectsFromArray:HCivilianCast()];
        Valid=Pack && (!Pack.comparisonOnly || comparisonAllowed) &&
              [[NSSet setWithArray:Pack.appearanceKeys] isEqualToSet:[NSSet setWithArray:cast]];
        for (NSString *appearance in cast) {
            NSString *family=HAppearanceFamily(appearance);
            if (!Valid || !family || ![Pack validateAppearance:appearance family:family
                requiredClips:Pack.comparisonOnly?@[]:RequiredActions(appearance)]) {
                Valid=NO;
                break;
            }
        }
        if (!Valid) Pack=nil;
    });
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
- (BOOL)externalPack { return YES; }
- (int)footContacts { return _character.footContacts; }
- (void)setVisible:(BOOL)visible { [_character setVisible:visible]; }
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    (void)identity; (void)player;
    return [_character applyRequest:HCharacterRequest(action) deltaTime:dt];
}
- (NSDictionary *)animationReceipt { return _character.animationReceipt; }
@end
#endif

BOOL HLocalCharacterPackRequested(void) {
#if TARGET_OS_OSX
    Prepare();
    return Requested;
#else
    return NO;
#endif
}
BOOL HPrepareCharacterVisuals(NSError **error) {
#if TARGET_OS_OSX
    Prepare();
    if (!Valid) return HInvalid(error,@"Invalid explicitly selected local character pack. No fallback cast was loaded.");
#endif
    return YES;
}
id<HCharacterVisual> HMakeCharacterVisual(NSString *identity, NSString *appearance, NSUInteger clothVariant) {
#if TARGET_OS_OSX
    Prepare();
    if (Requested) {
        if (!Valid) return nil;
        return [[HExternalCharacter alloc]initWithCharacter:
            [Pack characterForAppearance:appearance variant:clothVariant identity:identity targetHeight:HAppearanceHeight(appearance)]];
    }
#endif
    return [HSkinnedPerson make:appearance clothVariant:clothVariant];
}
