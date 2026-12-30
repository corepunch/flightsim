#import "HCharacterVisual.h"
#import "HCharacterAnimation.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"

NSURL *HCharacterPackURL(void) {
    NSString *directory = HCharacterRoster.shared.directory;
    if (!directory) return nil;
#if TARGET_OS_OSX
    // Both the app and headless checks run below the checkout's build directory.
    NSURL *root = NSBundle.mainBundle.executableURL.URLByResolvingSymlinksInPath.URLByDeletingLastPathComponent;
    while (root.path.length > 1 && ![root.lastPathComponent isEqualToString:@"build"]) {
        root = root.URLByDeletingLastPathComponent;
    }
    if (root.path.length <= 1) return nil;
    NSURL *packs = [root.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"LocalCharacterPacks" isDirectory:YES];
#else
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
    NSURL *packs = [support URLByAppendingPathComponent:@"CorePunch/LocalCharacterPacks" isDirectory:YES];
#endif
    return [[packs URLByAppendingPathComponent:directory isDirectory:YES] URLByAppendingPathComponent:@"manifest.json"];
}

void HCharacterPresentAction(id<HCharacterVisual> visual, SCNNode *root, HCharacterAction action,
                             NSString *identity, BOOL player, BOOL visible, float dt) {
    [visual setVisible:visible];
    BOOL applied = [visual playAction:action identity:identity player:player deltaTime:dt];
    root.hidden = !visible || !visual.node || !applied;
    if (visible && !applied) [visual setVisible:NO];
}

static NSArray<NSString *> *RequiredActions(NSString *appearance) {
    NSMutableArray *actions=[NSMutableArray arrayWithObject:@"punch"];
    if ([appearance hasPrefix:@"patrol-"]) [actions addObjectsFromArray:@[@"jump", @"jump-running"]];
    else [actions addObject:@"bench"];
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
@interface HCastCharacter : NSObject <HCharacterVisual>
- (instancetype)initWithCharacter:(SkeletalLocalCharacter *)character;
@end
@implementation HCastCharacter {
    SkeletalLocalCharacter *_character;
}
- (instancetype)initWithCharacter:(SkeletalLocalCharacter *)character {
    if (!character) return nil;
    if ((self=[super init])) {
        _character=character;
        if (character.node) [self configureNode];
    }
    return self;
}
- (SCNNode *)node { return _character.node; }
- (SkeletalLocalDirectDrawData *)directDrawData { return _character.directDrawData; }
- (NSArray<SCNMaterial *> *)materialInstances {return _character.materials;}
- (BOOL)suspendPresentation { return [_character suspendPresentation]; }
- (BOOL)resumePresentation {
    if (![_character resumePresentation]) return NO;
    if (_character.node) [self configureNode];
    return YES;
}
- (void)configureNode {
    _character.node.name = @"Harbor:character:external";
    _character.node.simdOrientation = SkeletalModelFacing((simd_float2){0,-1});
}
- (int)footContacts { return _character.footContacts; }
- (float)presentationHeight { return (float)_character.height; }
- (void)setVisible:(BOOL)visible { [_character setVisible:visible]; }
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    (void)identity; (void)player;
    return [_character applyRequest:HCharacterRequest(action) deltaTime:dt];
}
- (NSDictionary *)animationReceipt { return _character.animationReceipt; }
- (double)verticalMotionDuration:(NSString *)semantic { return [_character verticalMotionDuration:semantic]; }
@end

@implementation HCharacterVisualLibrary {
    SkeletalLocalPack *_pack;
    NSString *_patrol;
}
- (BOOL)prepareForCommandQueue:(id<MTLCommandQueue>)queue {
    return !_pack || [_pack prepareForCommandQueue:queue];
}
- (void)commitSkinning { [_pack commitSkinning]; }
- (void)waitForSkinning { [_pack waitForSkinning]; }
- (instancetype)initWithError:(NSError **)error {
    if (!(self = [super init])) return nil;
    HCharacterRoster *roster = HCharacterRoster.shared;
    NSURL *url = HCharacterPackURL();
    if (!roster || !url) {
        HInvalid(error, @"Invalid Harbor cast or patrol selection.");
        return nil;
    }
    _pack = [[SkeletalLocalPack alloc] initWithURL:url manifestSHA256:roster.manifestSHA256];
    if (!_pack || _pack.comparisonOnly || _pack.appearanceKeys.count != roster.roles.count) {
        HInvalid(error, [NSString stringWithFormat:@"Missing or invalid Harbor character pack at %@",url.path]);
        return nil;
    }
    for (NSString *key in roster.roles) {
        HCharacterRole *role = roster.roles[key];
        if (![_pack matchesAppearance:key variants:role.variants rig:role.rig] ||
            ![_pack validateAppearance:key family:role.family requiredClips:RequiredActions(key)]) {
            HInvalid(error, [NSString stringWithFormat:@"Invalid character or incomplete actions for %@",key]);
            return nil;
        }
    }
    _patrol = [@"patrol-" stringByAppendingString:roster.patrolFamily];
    return self;
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant {
    return [self characterWithIdentity:identity appearance:appearance clothVariant:clothVariant presented:YES];
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented {
    NSString *role = [appearance isEqual:@"player"] ? _patrol : appearance;
    SkeletalLocalCharacter *actor = [_pack characterForAppearance:role variant:clothVariant identity:identity presented:presented];
    if (!actor) return nil;
    if ([role isEqual:_patrol]) {
        HCharacterRoster *roster = HCharacterRoster.shared;
        if (fabs([actor verticalMotionDuration:@"jump"] - roster.standingJump) > 1e-6 ||
            fabs([actor verticalMotionDuration:@"jump-running"] - roster.runningJump) > 1e-6) return nil;
    }
    return [[HCastCharacter alloc] initWithCharacter:actor];
}
- (id<HCharacterVisual>)directCharacterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                                        clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented {
    NSString *role = [appearance isEqual:@"player"] ? _patrol : appearance;
    SkeletalLocalCharacter *actor = [_pack characterForAppearance:role variant:clothVariant identity:identity presented:NO];
    if (!actor) return nil;
    [actor selectDirectPresentation];
    if (presented && ![actor beginDirectPresentation]) return nil;
    if ([role isEqual:_patrol]) {
        HCharacterRoster *roster = HCharacterRoster.shared;
        if (fabs([actor verticalMotionDuration:@"jump"] - roster.standingJump) > 1e-6 ||
            fabs([actor verticalMotionDuration:@"jump-running"] - roster.runningJump) > 1e-6) return nil;
    }
    [actor setVisible:presented];
    return [[HCastCharacter alloc] initWithCharacter:actor];
}
@end
