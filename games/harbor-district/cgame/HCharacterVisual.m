#import "HCharacterVisual.h"
#import "HCharacterAnimation.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"

static NSURL *LocalPack(NSString *directory) {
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
    return [packs URLByAppendingPathComponent:directory isDirectory:YES];
}

NSURL *HCharacterPackURL(void) {
    return [LocalPack(HCharacterRoster.shared.directory) URLByAppendingPathComponent:@"manifest.json"];
}

static SkeletalGroundClips *InstalledGroundClips(void) {
    NSDictionary *pin = HGroundMotionPin();
    NSURL *url = [LocalPack(pin[@"directory"]) URLByAppendingPathComponent:pin[@"file"]];
    if (!url || ![url checkResourceIsReachableAndReturnError:NULL]) return nil;
    SkeletalGroundClips *clips = [[SkeletalGroundClips alloc] initWithURL:url SHA256:pin[@"SHA256"]];
    if (!clips) NSLog(@"Harbor ignored the ground takes at %@: they do not match the pinned file.", url.path);
    return clips;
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

// MARK: - Patrol rig binding

static int16_t Joint(SkeletalOffsetRig *rig, NSString *name) {
    NSUInteger index = [rig.names indexOfObject:name];
    return index == NSNotFound ? -1 : (int16_t)index;
}

@interface HPatrolMotion : NSObject <SkeletalLocalGroundMotion>
@property(nonatomic) simd_float2 position;
@property(nonatomic) float yaw;
- (void)setGroundHeight:(float)y query:(LocomotionSupportQuery)query context:(void *)context;
@property(nonatomic,readonly) LocomotionBipedPose pose;
@property(nonatomic,readonly) simd_float3 landing;
@property(nonatomic,readonly) uint8_t motionNode;
@property(nonatomic,readonly) float motionWeight;
@property(nonatomic,readonly) float stepPhase;
@end

@implementation HPatrolMotion {
    LocomotionHumanoid _body;
    LocomotionHumanoidMotion _motion;
    NSData *_bind, *_parents, *_pose;
    BOOL _located;
    NSInteger _footContacts;
    float _groundHeight;
    LocomotionSupportQuery _supportQuery;
    void *_supportContext;
}
- (BOOL)bindRig:(SkeletalOffsetRig *)rig basis:(simd_double4x4)basis support:(SkeletalBindSupport)support {
    // Both patrol families publish bind coordinates in scene metres.
    if (!simd_equal(basis, matrix_identity_double4x4) || rig.names.count > INT16_MAX) return NO;
    LocomotionHumanoidJoints joints = {
        .hips = Joint(rig, @"Hips"), .spine = Joint(rig, @"Spine"),
        .chest = Joint(rig, @"Spine2"), .head = Joint(rig, @"Head")
    };
    for (int i=0; i<2; ++i) {
        NSString *side = i ? @"Right" : @"Left";
        joints.upperLeg[i] = Joint(rig, [side stringByAppendingString:@"UpLeg"]);
        joints.lowerLeg[i] = Joint(rig, [side stringByAppendingString:@"Leg"]);
        joints.foot[i] = Joint(rig, [side stringByAppendingString:@"Foot"]);
        joints.toe[i] = Joint(rig, [side stringByAppendingString:@"ToeBase"]);
        joints.upperArm[i] = Joint(rig, [side stringByAppendingString:@"Arm"]);
        joints.lowerArm[i] = Joint(rig, [side stringByAppendingString:@"ForeArm"]);
    }
    NSMutableData *parents = [NSMutableData dataWithLength:rig.names.count*sizeof(int16_t)];
    int16_t *indices = parents.mutableBytes;
    for (NSUInteger i=0; i<rig.names.count; ++i) indices[i] = rig.parents[i].shortValue;
    _parents = parents;
    _bind = rig.bindWorld;
    if (!LocomotionHumanoidInitialize(&_body, joints, _bind.bytes, indices, rig.names.count, support.floorY)) return NO;
    _Static_assert(SkeletalOutsolePoints == LocomotionOutsolePoints, "Inconsistent outsole calibration");
    // Use the entire shoe span for tread clearance and the measured
    // underside for rolling contact on the supporting plane.
    for (int i=0; i<2; ++i) {
        LocomotionBipedLeg *leg = &_body.config.legs[i];
        leg->heel.z = support.backZ - leg->sole.z;
        leg->ball.z = support.frontZ - leg->sole.z;
        for (int j=0; j<LocomotionOutsolePoints; ++j) {
            if (!isfinite(support.outsole[i][j].y)) return NO;
            leg->outsole[j] = support.outsole[i][j] - (simd_float2){leg->sole.z,support.floorY};
        }
    }
    // The pack may present an initial pose before the first physical sample.
    LocomotionBipedInput input = {.grounded=true};
    LocomotionHumanoidAdvance(&_motion, &_body.config, &input);
    return _motion.gait.initialized;
}
- (void)setGroundHeight:(float)y query:(LocomotionSupportQuery)query context:(void *)context {
    _groundHeight = y;
    _supportQuery = query;
    _supportContext = context;
}
- (BOOL)advanceSeconds:(double)seconds restarting:(BOOL)restart {
    if (!isfinite(_position.x) || !isfinite(_position.y) || !isfinite(_groundHeight) || !isfinite(_yaw)) return NO;
    if (!_located || restart) _motion = (LocomotionHumanoidMotion){0};
    _located = YES;
    uint64_t before = _motion.gait.contactSequence;
    // The world owns root elevation and optional terrain sampling.
    // Match the +Z to Harbor -Z rotation of both renderers.
    LocomotionBipedInput input = {
        .position={_position.x,_groundHeight,_position.y}, .yaw=(float)M_PI-_yaw,
        .dt=(float)seconds, .grounded=true, .query=_supportQuery, .context=_supportContext
    };
    LocomotionHumanoidAdvance(&_motion, &_body.config, &input);
    _footContacts = _motion.gait.contactSequence - before;
    _pose = nil;
    return _motion.gait.initialized;
}
- (NSInteger)footContacts { return _footContacts; }
- (double)phase {
    // Left swing ends half a cycle after its lift.
    const float phase = _motion.gait.phase;
    return phase < .5f ? phase + .5f : phase - .5f;
}
- (LocomotionBipedPose)pose { return LocomotionBipedEvaluate(&_motion.gait, &_body.config); }
- (simd_float3)landing { return _motion.gait.landing.position; }
- (uint8_t)motionNode { return _motion.node; }
- (float)motionWeight { return _motion.weights[_motion.node]; }
- (float)stepPhase { return _motion.stepPhase; }
- (NSData *)worldPose {
    if (!_pose) {
        NSMutableData *pose = [NSMutableData dataWithLength:_bind.length];
        if (!LocomotionHumanoidEvaluate(&_body, _bind.bytes, _parents.bytes, &_motion,
                                        pose.mutableBytes)) return nil;
        _pose = pose;
    }
    return _pose;
}
@end

// MARK: - Character presentation

// One stable game-facing visual regardless of the character's skin encoding.
// Harbor owns only the semantic action, anchor, height and facing convention.
@interface HCastCharacter : NSObject <HCharacterVisual>
- (instancetype)initWithCharacter:(SkeletalLocalCharacter *)character motion:(id<SkeletalLocalGroundMotion>)motion;
@end
@implementation HCastCharacter {
    SkeletalLocalCharacter *_character;
    HPatrolMotion *_motion;
    SkeletalGroundClipMotion *_takes;
    float _groundHeight;
}
- (instancetype)initWithCharacter:(SkeletalLocalCharacter *)character motion:(id<SkeletalLocalGroundMotion>)motion {
    if (!character) return nil;
    if ((self=[super init])) {
        _character=character;
        if ([motion isKindOfClass:HPatrolMotion.class]) _motion=(HPatrolMotion *)motion;
        else _takes=(SkeletalGroundClipMotion *)motion;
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
    _motion.position = action.position;
    _motion.yaw = action.yaw;
    // Match the +Z to Harbor -Z rotation of both renderers.
    _takes.position = (simd_float3){action.position.x,_groundHeight,action.position.y};
    _takes.yaw = (float)M_PI-action.yaw;
    _takes.turn = -action.turn;
    _takes.speed = action.speed;
    return [_character applyRequest:HCharacterRequest(action) deltaTime:dt];
}
- (NSDictionary *)animationReceipt {
    NSDictionary *receipt = _character.animationReceipt;
    if (_takes && [receipt[@"procedural"] boolValue]) {
        NSMutableDictionary *result = receipt.mutableCopy;
        result[@"plantedMask"] = @(_takes.plantedMask);
        return result;
    }
    if (!_motion || ![receipt[@"procedural"] boolValue]) return receipt;
    NSMutableDictionary *result = receipt.mutableCopy;
    LocomotionBipedPose pose = _motion.pose;
    result[@"plantedMask"] = @(pose.soles[0].planted | (pose.soles[1].planted << 1));
    result[@"motionNode"] = @(_motion.motionNode);
    result[@"motionWeight"] = @(_motion.motionWeight);
    result[@"stepPhase"] = @(_motion.stepPhase);
    return result;
}
- (BOOL)readBipedPose:(LocomotionBipedPose *)pose landing:(simd_float3 *)landing {
    if (!_motion || ![_character.animationReceipt[@"procedural"] boolValue]) return NO;
    *pose = _motion.pose;
    *landing = _motion.landing;
    return pose->valid;
}
- (void)setGroundHeight:(float)y query:(LocomotionSupportQuery)query context:(void *)context {
    [_motion setGroundHeight:y query:query context:context];
    _groundHeight = y;
    _takes.supportQuery = query;
    _takes.supportContext = context;
}
- (double)verticalMotionDuration:(NSString *)semantic { return [_character verticalMotionDuration:semantic]; }
@end

@implementation HCharacterVisualLibrary {
    SkeletalLocalPack *_pack;
    SkeletalGroundClips *_groundClips;
    NSString *_patrol;
}
- (BOOL)groundClipsInstalled { return _groundClips != nil; }
- (id<SkeletalLocalGroundMotion>)motionForRole:(NSString *)role {
    if (![role hasPrefix:@"patrol-"]) return nil;
    if (_groundClips && _groundClipsEnabled) return [[SkeletalGroundClipMotion alloc] initWithClips:_groundClips];
    return [HPatrolMotion new];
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
    _groundClips = InstalledGroundClips();
    _groundClipsEnabled = YES;
    return self;
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant {
    return [self characterWithIdentity:identity appearance:appearance clothVariant:clothVariant presented:YES];
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented {
    NSString *role = [appearance isEqual:@"player"] ? _patrol : appearance;
    id<SkeletalLocalGroundMotion> motion = [self motionForRole:role];
    SkeletalLocalCharacter *actor = [_pack characterForAppearance:role variant:clothVariant identity:identity presented:presented groundMotion:motion];
    if (!actor) return nil;
    if ([role isEqual:_patrol]) {
        HCharacterRoster *roster = HCharacterRoster.shared;
        if (fabs([actor verticalMotionDuration:@"jump"] - roster.standingJump) > 1e-6 ||
            fabs([actor verticalMotionDuration:@"jump-running"] - roster.runningJump) > 1e-6) return nil;
    }
    return [[HCastCharacter alloc] initWithCharacter:actor motion:motion];
}
- (id<HCharacterVisual>)directCharacterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                                        clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented {
    NSString *role = [appearance isEqual:@"player"] ? _patrol : appearance;
    id<SkeletalLocalGroundMotion> motion = [self motionForRole:role];
    SkeletalLocalCharacter *actor = [_pack characterForAppearance:role variant:clothVariant identity:identity presented:NO groundMotion:motion];
    if (!actor) return nil;
    [actor selectDirectPresentation];
    if (presented && ![actor beginDirectPresentation]) return nil;
    if ([role isEqual:_patrol]) {
        HCharacterRoster *roster = HCharacterRoster.shared;
        if (fabs([actor verticalMotionDuration:@"jump"] - roster.standingJump) > 1e-6 ||
            fabs([actor verticalMotionDuration:@"jump-running"] - roster.runningJump) > 1e-6) return nil;
    }
    [actor setVisible:presented];
    return [[HCastCharacter alloc] initWithCharacter:actor motion:motion];
}
@end
