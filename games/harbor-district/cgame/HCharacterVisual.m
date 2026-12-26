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

@implementation HCharacterVisualLibrary {
    NSMapTable<NSString *, HBenchTakeWaiter> *_benchTakes;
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
- (HBenchTakeWaiter)prepareBenchTake:(HBenchMotion *)motion {
    if (!_benchTakes) _benchTakes=[NSMapTable strongToWeakObjectsMapTable];
    HBenchTakeWaiter existing=[_benchTakes objectForKey:motion.take];
    if (existing) return existing;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        queue=dispatch_queue_create("HarborDistrict.bench",DISPATCH_QUEUE_SERIAL);
    });
    dispatch_group_t ready=dispatch_group_create();
    __block SkeletalSceneTake *take;
    BOOL trace=[NSProcessInfo.processInfo.environment[@"HARBOR_BENCH_RESIDENCY_TRACE"] isEqual:@"1"];
    NSString *name=motion.take;
    dispatch_group_async(ready,queue,^{
        @autoreleasepool {
            CFAbsoluteTime start=trace ? CFAbsoluteTimeGetCurrent() : 0;
            take=[HSkinnedPerson loadBenchTake:motion];
            if (trace) printf("BENCH-WARM %s load_ms=%.3f loaded=%d\n",name.UTF8String,
                              1000*(CFAbsoluteTimeGetCurrent()-start),take!=nil);
        }
    });
    HBenchTakeWaiter waiter=[^{
        CFAbsoluteTime start=trace ? CFAbsoluteTimeGetCurrent() : 0;
        dispatch_group_wait(ready,DISPATCH_TIME_FOREVER);
        if (trace) printf("BENCH-CLAIM %s wait_ms=%.3f loaded=%d\n",name.UTF8String,
                          1000*(CFAbsoluteTimeGetCurrent()-start),take!=nil);
        return take;
    } copy];
    [_benchTakes setObject:waiter forKey:motion.take];
    return waiter;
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
