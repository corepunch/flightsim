#import "HCharacterVisual.h"
#import "HCharacterAnimation.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"
#import <TargetConditionals.h>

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
- (void)setVisible:(BOOL)visible { [_character setVisible:visible]; }
- (BOOL)playAction:(HCharacterAction)action identity:(NSString *)identity player:(BOOL)player deltaTime:(float)dt {
    (void)identity; (void)player;
    return [_character applyRequest:HCharacterRequest(action) deltaTime:dt];
}
- (NSDictionary *)animationReceipt { return _character.animationReceipt; }
@end
#endif

@interface HBenchPreparedTake : NSObject
@property(nonatomic,strong) HBenchMotion *motion;
@property(nonatomic,strong) SkeletalSceneTake *take;
@end
@implementation HBenchPreparedTake
@end

@interface HStockBenchPreparation : NSObject <HBenchPreparation>
@property(atomic,strong) HBenchPreparedTake *result;
@end
@implementation HStockBenchPreparation
- (BOOL)pollMotion:(HBenchMotion **)motion take:(SkeletalSceneTake **)take {
    HBenchPreparedTake *result=self.result;
    if (!result) return NO;
    if (motion) *motion=result.motion;
    if (take) *take=result.take;
    return YES;
}
@end

@interface HBenchPreparationJob : NSObject
// Checked together under the job lock. The queued job never owns its lease.
@property(nonatomic,weak) HStockBenchPreparation *preparation;
@property(nonatomic) BOOL queued;
@end
@implementation HBenchPreparationJob
@end

@implementation HCharacterVisualLibrary {
    NSMutableDictionary<NSString *, HBenchPreparationJob *> *_benchJobs;
#if TARGET_OS_OSX
    SkeletalLocalPack *_pack;
#endif
}
- (instancetype)initWithError:(NSError **)error {
    if (!(self=[super init])) return nil;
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
            NSString *family=HAppearanceFamily(appearance);
            if (!valid || !family || ![_pack validateAppearance:appearance family:family
                requiredClips:_pack.comparisonOnly?@[]:RequiredActions(appearance)]) {
                valid=NO;
                break;
            }
        }
        if (!valid) {
            HInvalid(error,@"Invalid explicitly selected local character pack. No fallback cast was loaded.");
            return nil;
        }
    }
#endif
    return self;
}
- (dispatch_queue_t)benchPreparationQueue {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        queue=dispatch_queue_create("HarborDistrict.bench",DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}
- (id<HBenchPreparation>)prepareBenchTakeForAppearance:(NSString *)appearance {
    if (!_benchJobs) _benchJobs=[NSMutableDictionary dictionary];
    HBenchPreparationJob *job=_benchJobs[appearance];
    if (!job) _benchJobs[appearance]=job=[HBenchPreparationJob new];
    HStockBenchPreparation *preparation;
    @synchronized(job) {
        preparation=job.preparation;
        if (preparation) return preparation;
        preparation=[HStockBenchPreparation new];
        job.preparation=preparation;
        if (job.queued) return preparation;
        job.queued=YES;
    }
    dispatch_async(self.benchPreparationQueue,^{
        @autoreleasepool {
            HStockBenchPreparation *active;
            @synchronized(job) {
                active=job.preparation;
                job.queued=NO;
            }
            if (!active) return;
            HBenchPreparedTake *result=[HBenchPreparedTake new];
            HBenchMotion *motion=HBenchMotionForAppearance(appearance);
            if (motion) result.take=[HSkinnedPerson loadBenchTake:motion];
            if (result.take) result.motion=motion;
            active.result=result;
        }
    });
    return preparation;
}

- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant {
    return [self characterWithIdentity:identity appearance:appearance clothVariant:clothVariant presented:YES];
}
- (id<HCharacterVisual>)characterWithIdentity:(NSString *)identity appearance:(NSString *)appearance
                               clothVariant:(NSUInteger)clothVariant presented:(BOOL)presented {
#if TARGET_OS_OSX
    if (_localPackRequested)
        return [[HExternalCharacter alloc]initWithCharacter:
            [_pack characterForAppearance:appearance variant:clothVariant identity:identity targetHeight:HAppearanceHeight(appearance)]];
#endif
    // Each imported character retains its rig, materials and playback.
    // Release temporary SceneKit and motion objects before the next import.
    @autoreleasepool {
        return [HSkinnedPerson make:appearance clothVariant:clothVariant presented:presented];
    }
}
@end
