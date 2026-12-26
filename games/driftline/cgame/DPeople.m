#import "Driftline.h"
#import "SkeletalSceneMotion.h"
#import "SkeletalLocalCharacterPack.h"
#import "Sandbox.h"
#import <TargetConditionals.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

static NSURL *DPeopleDirectory(void) {
    return [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"games/driftline/data/people" isDirectory:YES];
}

static NSDictionary *DLookManifest(void) {
    static NSDictionary *manifest;
    static dispatch_once_t once;
    dispatch_once(&once,^{ manifest=FSJSON([DPeopleDirectory() URLByAppendingPathComponent:@"motions.json"]); });
    return [manifest[@"version"] intValue]==2 ? manifest : nil;
}

static NSArray<NSString *> *DSlots(void) {
    static NSArray *slots;
    static dispatch_once_t once;
    dispatch_once(&once,^{slots=@[@"idle",@"walk",@"run"];});
    return slots;
}
static float DRunThreshold(NSString *family) {
    // Same physical gait policy for either visual backend.
    return [family isEqual:@"female"] ? 1.65f : 2.8f;
}

@interface DClipRecipe : NSObject
@property(nonatomic,strong) SCNNode *model;
@property(nonatomic,strong) NSDictionary<NSNumber *, SkeletalClip *> *clips;
@property(nonatomic,strong) NSDictionary<NSString *,NSDictionary *> *timing;
@property(nonatomic) float scale, runAt;
@end
@implementation DClipRecipe @end

@interface DPersonPlayback : NSObject
@property(nonatomic,strong) SkeletalScenePlayback *stockMotion;
@property(nonatomic,copy) NSString *identity, *appearanceKey;
#if TARGET_OS_OSX
@property(nonatomic,strong) SkeletalLocalCharacter *localCharacter;
#endif
@property(nonatomic) float runAt;
@property(nonatomic) simd_float3 previousPosition;
@property(nonatomic,weak) DPerson *previousPerson;
@property(nonatomic) BOOL hasPosition;
@property(nonatomic) NSUInteger interiorRevision;
@property(nonatomic) double sampleTravelMetres;
@end
@implementation DPersonPlayback @end

static NSMutableDictionary<NSString *,DClipRecipe *> *DRecipes;
static void DPrepareStockRecipes(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{DRecipes=[NSMutableDictionary dictionary];});
}
#if TARGET_OS_OSX
// Immutable launch choice only; no process-owned local assets.
static NSString *DRequestedPackPath(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        path=[([NSUserDefaults.standardUserDefaults stringForKey:@"DriftlineCharacterPack"] ?:
                NSProcessInfo.processInfo.environment[@"DRIFTLINE_LOCAL_CHARACTER_PACK"]) copy];
    });
    return path;
}
#endif

// Playback belongs to the actual presentation node. The wrapper's retained
// skin/skeleton is a descendant, not the wrapper itself. A process-global
// weak-key table can defer lengthy value release until a future lookup.
static char DPlaybackKey;
static void DSetPlayback(SCNNode *node,DPersonPlayback *playback) {
    objc_setAssociatedObject(node,&DPlaybackKey,playback,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static DPersonPlayback *DPlaybackForNode(SCNNode *node) {
    return node?objc_getAssociatedObject(node,&DPlaybackKey):nil;
}

static NSString *DGaitDigest(NSData *data) {
    if (!data || !data.length || data.length>UINT32_MAX) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    NSMutableString *out=[NSMutableString stringWithCapacity:64];
    for (NSUInteger i=0;i<sizeof(hash);++i) [out appendFormat:@"%02x",hash[i]];
    return out;
}

// A uniform is an appearance recipe, not an NPC role, route or actor id.
// The versioned authored duty table explicitly supplies this key separately
// from the stock appearance and family. The local manifest maps it to models.
static NSString *DAppearanceKey(NSString *appearance, NSString *uniform) {
    return uniform.length ? [NSString stringWithFormat:@"%@-%@",appearance,uniform] : appearance;
}

static SkeletalClip *DLoadClip(NSURL *url) {
    static SkeletalClipLibrary *library;
    static dispatch_once_t once;
    dispatch_once(&once,^{library=[SkeletalClipLibrary new];});
    return [library clipAtURL:url armature:@"Armature" looping:YES
                blendDuration:SkeletalMotionTransitionSeconds trackKey:nil usesPlayerClock:NO error:NULL];
}

// The unchanged independently authored USD release pack had actual measured
// speed metadata already. Its separate measured stance table records real
// source contacts and multi-stride clips, without changing pinned assets.
static NSDictionary *DStockTiming(NSString *family,NSString *semantic,NSDictionary *source,
                                 NSURL *url,SkeletalClip *clip) {
    NSDictionary *manifest=FSJSON(FSURL(@"maps",@"crew-gait-timing",@"json"));
    NSDictionary *row=manifest[@"families"][family][semantic];
    for (NSString *key in @[@"duration",@"declaredMetresPerSecond",@"leftStance",@"strides"])
        if (![row[key] isKindOfClass:NSNumber.class]) return nil;
    double duration=[row[@"duration"] doubleValue],rate=[row[@"declaredMetresPerSecond"] doubleValue];
    double stance=[row[@"leftStance"] doubleValue];
    NSInteger strides=[row[@"strides"] integerValue];
    NSArray *contacts=row[@"contacts"];
    if (![manifest[@"version"] isEqual:@1] || ![row[@"take"] isEqual:source[@"take"]] ||
        !isfinite(duration) || fabs(duration-clip.duration)>1e-4 ||
        !isfinite(rate) || rate<=0 || fabs(rate-[source[@"metresPerSecond"] doubleValue])>1e-5 ||
        strides<=0 || strides>16 || !isfinite(stance) || stance<0 || stance>=1 ||
        ![contacts isKindOfClass:NSArray.class] || contacts.count!=2*(NSUInteger)strides ||
        ![row[@"clipSHA256"] isEqual:DGaitDigest([NSData dataWithContentsOfURL:url])]) return nil;
    double previous=-1;
    for (NSNumber *contact in contacts) {
        if (![contact isKindOfClass:NSNumber.class]) return nil;
        double p=contact.doubleValue;
        if (!isfinite(p) || p<=previous || p<0 || p>=1) return nil;
        previous=p;
    }
    return row;
}

static DClipRecipe *DRecipe(NSString *appearance) {
    DPrepareStockRecipes();
    if (DRecipes[appearance]) return DRecipes[appearance];
    NSURL *dir=DPeopleDirectory();
    NSDictionary *manifest=DLookManifest(),*look=manifest[@"appearances"][appearance];
    NSString *familyKey=look[@"family"];
    NSDictionary *family=manifest[@"families"][familyKey];
    if (!look || !family) return nil;
    DClipRecipe *recipe=[DClipRecipe new];
    NSError *error=nil;
    recipe.model=[SCNScene sceneWithURL:[dir URLByAppendingPathComponent:[appearance stringByAppendingPathExtension:@"usdz"]]
                                options:nil error:&error].rootNode;
    __block BOOL bound=NO;
    [recipe.model enumerateChildNodesUsingBlock:^(SCNNode *part,BOOL *stop) {
        if (part.skinner && part.skinner.bones.count==[manifest[@"jointCount"] unsignedIntegerValue]) {
            bound=YES;
            SCNGeometry *mesh=part.skinner.baseGeometry ?: part.geometry;
            for (SCNMaterial *material in mesh.materials) {
                SkeletalConfigureCharacterMaterial(material);
                material.diffuse.mipFilter=material.diffuse.minificationFilter=material.diffuse.magnificationFilter=SCNFilterModeLinear;
                material.diffuse.maxAnisotropy=4;
            }
        }
    }];
    NSMutableDictionary *clips=[NSMutableDictionary dictionary],*timing=[NSMutableDictionary dictionary];
    NSArray *slots=DSlots();
    for (NSUInteger i=0;i<slots.count;i++) {
        NSDictionary *source=family[slots[i]];
        NSString *take=source[@"take"];
        if (!take.length) return nil;
        NSURL *url=[dir URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]];
        SkeletalClip *clip=DLoadClip(url);
        if (!clip || clip.duration<=.1) { NSLog(@"Missing crew gait %@ for %@",take,appearance);return nil; }
        clips[@(i)]=clip;
        if (i) {
            NSDictionary *row=DStockTiming(familyKey,slots[i],source,url,clip);
            if (!row) { NSLog(@"Driftline invalid measured gait metadata: %@",take);return nil; }
            timing[slots[i]]=row;
        }
    }
    recipe.clips=clips.copy;
    recipe.timing=timing.copy;
    recipe.scale=[look[@"height"] floatValue]/1.88f;
    recipe.runAt=DRunThreshold(familyKey);
    if (bound && recipe.model && clips.count==3 && recipe.scale>0) DRecipes[appearance]=recipe;
    else NSLog(@"Independent crew rig did not bind: %@ (%@)",appearance,error);
    return DRecipes[appearance];
}

static SkeletalMotionTiming DTiming(DClipRecipe *recipe,NSString *semantic,SkeletalClip *clip) {
    NSDictionary *row=recipe.timing[semantic];
    NSUInteger strides=row ? [row[@"strides"] unsignedIntegerValue] : 1;
    return (SkeletalMotionTiming){clip.duration,row ? [row[@"declaredMetresPerSecond"] doubleValue]*clip.duration/strides : 0,
                                  [row[@"leftStance"] doubleValue],strides,YES};
}

static SCNNode *DStockRig(DClipRecipe *recipe) {
    if (!recipe) return nil;
    SCNNode *node=SkeletalCloneRig(recipe.model);
    node.simdScale=(simd_float3){recipe.scale,recipe.scale,recipe.scale};
    return node;
}
static SCNNode *DStockNode(NSString *appearance,NSString *identity) {
    DClipRecipe *recipe=DRecipe(appearance);
    SCNNode *node=DStockRig(recipe);
    SCNNode *skeleton=[node childNodeWithName:@"Armature" recursively:YES];
    if (!skeleton) return nil;
    NSMutableDictionary *takes=[NSMutableDictionary dictionary];
    for (NSUInteger slot=0;slot<DSlots().count;slot++) {
        NSString *semantic=DSlots()[slot];SkeletalClip *clip=recipe.clips[@(slot)];
        SkeletalSceneTake *take=[[SkeletalSceneTake alloc]initWithSlot:slot clip:clip
            timing:DTiming(recipe,semantic,clip) contactPhases:recipe.timing[semantic][@"contacts"]?:@[]];
        if (!take) return nil;
        takes[semantic]=take;
    }
    DPersonPlayback *playback=[DPersonPlayback new];
    playback.stockMotion=[[SkeletalScenePlayback alloc]initWithArmature:skeleton takes:takes scale:recipe.scale];
    playback.identity=identity;
    playback.appearanceKey=appearance;
    playback.runAt=recipe.runAt;
    if (!playback.stockMotion) return nil;
    DSetPlayback(node,playback);
    return node;
}

static BOOL DApply(DPersonPlayback *playback,float speed,double dt) {
    if (!playback || !isfinite(speed) || speed<0 || !isfinite(dt) || dt<0) return NO;
    NSInteger slot=SandboxGaitSlot(speed,.14f,playback.runAt);
    NSString *semantic=DSlots()[slot];
    SkeletalMotionRequest request={semantic,slot?SkeletalMotionClockDistance:SkeletalMotionClockTime,0,YES,slot==0,0,speed};
#if TARGET_OS_OSX
    if (playback.localCharacter) return [playback.localCharacter applyRequest:request deltaTime:dt];
#endif
    return [playback.stockMotion applyRequest:request identity:playback.identity deltaTime:dt];
}

@implementation DPeople {
#if TARGET_OS_OSX
    SkeletalLocalPack *_localPack;
    BOOL _localValid;
#endif
}
+ (BOOL)localPackRequested {
#if TARGET_OS_OSX
    return DRequestedPackPath().length>0;
#else
    return NO;
#endif
}
- (instancetype)init {
    if (!(self=[super init])) return nil;
#if TARGET_OS_OSX
    if (DPeople.localPackRequested) {
        _localPack=[[SkeletalLocalPack alloc]initWithURL:[NSURL fileURLWithPath:DRequestedPackPath()]];
        NSDictionary *looks=DLookManifest()[@"appearances"];
        NSDictionary *interiors=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"))[@"interiors"];
        _localValid=_localPack && !_localPack.comparisonOnly && looks.count && interiors.count;
        NSMutableDictionary *required=[NSMutableDictionary dictionary];
        if (looks[@"player"][@"family"]) required[@"player"]=looks[@"player"][@"family"];
        else _localValid=NO;
        for (NSString *interior in interiors) {
            for (NSDictionary *row in interiors[interior][@"crew"]) {
                NSString *look=row[@"appearance"],*uniform=row[@"uniform"];
                if (![look isKindOfClass:NSString.class] || ![uniform isKindOfClass:NSString.class] ||
                    !uniform.length) { _localValid=NO; continue; }
                NSString *family=looks[look][@"family"];
                if (![family isKindOfClass:NSString.class] || !family.length) { _localValid=NO;continue; }
                required[DAppearanceKey(look,uniform)]=family;
            }
        }
        // Every actual authored duty must resolve before we load a game.
        // Dormant optional profiles may also exist in the manifest, but
        // there is no stock model substitution for any selected identity.
        for (NSString *key in required)
            if (![_localPack validateAppearance:key family:required[key] requiredClips:@[]]) {
                NSLog(@"Driftline local character pack: missing or mismatched appearance %@",key);
                _localValid=NO;
            }
        if (!_localValid) _localPack=nil;
    }
#endif
    return self;
}
- (BOOL)runtimeReady {
#if TARGET_OS_OSX
    if (DPeople.localPackRequested) return _localValid;
#endif
    DPrepareStockRecipes();
    for (NSString *appearance in DLookManifest()[@"appearances"])
        if (!DRecipe(appearance)) return NO;
    return DRecipes.count>0;
}

- (SCNNode *)nodeForPerson:(DPerson *)person {
    SCNNode *node=nil;
#if TARGET_OS_OSX
    if (DPeople.localPackRequested) {
        if (!_localValid) return nil;
        NSDictionary *look=DLookManifest()[@"appearances"][person.appearance];
        if (!look[@"family"] || !person.identifier.length) return nil;
        NSString *key=DAppearanceKey(person.appearance,person.uniform);
        if (![_localPack validateAppearance:key family:look[@"family"] requiredClips:@[]]) return nil;
        SkeletalLocalCharacter *character=[_localPack characterForAppearance:key variant:0
                                    identity:person.identifier targetHeight:[look[@"height"] doubleValue]];
        if (!character) return nil;
        // The game owns one stable physics-facing root; the shared skin
        // backend owns the child. No strong playback-to-map-key cycle.
        node=[SCNNode node];[node addChildNode:character.node];
        DPersonPlayback *playback=[DPersonPlayback new];playback.localCharacter=character;
        playback.identity=person.identifier;playback.appearanceKey=key;
        playback.runAt=DRunThreshold(look[@"family"]);
        DSetPlayback(node,playback);
    } else
#endif
    node=DStockNode(person.appearance,person.identifier);
    if (node && !DApply(DPlaybackForNode(node),0,0)) return nil;
    return node;
}
+ (BOOL)retireNode:(SCNNode *)node playback:(DPersonPlayback **)outPlayback {
    *outPlayback=nil;
    DPersonPlayback *playback=DPlaybackForNode(node);
    if (!playback) return YES;
#if TARGET_OS_OSX
    if (playback.localCharacter) {
        if (![playback.localCharacter suspendPresentation]) return NO;
    } else
#endif
    if (![playback.stockMotion suspendPresentation]) return NO;
    // The logical object is now free of the SceneKit hierarchy, material
    // instances and native animation players. Transfer its ownership away
    // from the obsolete scene root, without changing its sampled phase.
    DSetPlayback(node,nil);
    *outPlayback=playback;
    return YES;
}
- (SCNNode *)nodeForPerson:(DPerson *)person restoringPlayback:(DPersonPlayback *)playback {
    if (!playback || ![playback.identity isEqual:person.identifier]) return nil;
    SCNNode *node=nil;
#if TARGET_OS_OSX
    if (playback.localCharacter) {
        NSString *key=DAppearanceKey(person.appearance,person.uniform);
        if (!_localValid || ![key isEqual:playback.appearanceKey] || ![playback.localCharacter resumePresentation]) return nil;
        node=[SCNNode node];[node addChildNode:playback.localCharacter.node];
    } else
#endif
    {
        if (![playback.appearanceKey isEqual:person.appearance]) return nil;
        node=DStockRig(DRecipe(person.appearance));
        SCNNode *skeleton=[node childNodeWithName:@"Armature" recursively:YES];
        if (!skeleton || ![playback.stockMotion resumePresentationOnArmature:skeleton]) return nil;
    }
    DSetPlayback(node,playback);
    // Intentionally do not initialize an idle clock here: the next real
    // pose request advances the existing logical timeline and revision just
    // as when the old hidden node was reused.
    return node;
}
+ (BOOL)pose:(SCNNode *)node person:(DPerson *)person visible:(BOOL)visible
        interiorRevision:(NSUInteger)revision dt:(float)dt {
    // Both character providers author toes/nose toward +Z. The walking
    // controller's yaw is atan2(x,z); it is not the ship's -Z nose axis.
    // Place the world root once, without changing joint transforms or gait time.
    node.simdPosition=person.position;
    node.simdOrientation=SkeletalModelFacing(SandboxWalkForward(person.yaw).xz);
    DPersonPlayback *playback=DPlaybackForNode(node);
    if (!playback) return NO;
    float travel=0;
    if (visible && playback.hasPosition && playback.previousPerson==person &&
        playback.interiorRevision==revision && dt>0) {
        simd_float3 delta=person.position-playback.previousPosition;
        travel=hypotf(delta.x,delta.z);
    }
    // Board/airlock/disembark may retain the actor and visible node while
    // changing the spawn coordinate frame. Do not count that reset as
    // locomotion. The timeline and the current whole source model survive.
    playback.previousPerson=person;
    playback.previousPosition=person.position;
    playback.interiorRevision=revision;
    playback.hasPosition=visible;
    playback.sampleTravelMetres=travel;
    float speed=dt>0?travel/dt:0;
#if TARGET_OS_OSX
    [playback.localCharacter setVisible:visible];
#endif
    [playback.stockMotion setVisible:visible];
    return DApply(playback,speed,dt);
}
+ (NSArray<SCNMaterial *> *)externalMaterialsForNode:(SCNNode *)node {
#if TARGET_OS_OSX
    return DPlaybackForNode(node).localCharacter.materials;
#else
    return nil;
#endif
}
+ (NSInteger)footContactsForNode:(SCNNode *)node {
    if (!node) return 0;
    DPersonPlayback *playback=DPlaybackForNode(node);
#if TARGET_OS_OSX
    if (playback.localCharacter) return playback.localCharacter.footContacts;
#endif
    return playback.stockMotion.footContacts;
}
+ (NSDictionary *)animationReceipt:(SCNNode *)node {
    DPersonPlayback *playback=DPlaybackForNode(node);
    if (!playback) return @{};
    NSDictionary *receipt=playback.stockMotion.animationReceipt;
#if TARGET_OS_OSX
    if (playback.localCharacter) receipt=playback.localCharacter.animationReceipt;
#endif
    NSMutableDictionary *result=[receipt mutableCopy];
    if (!result) return @{};
    result[@"interiorRevision"]=@(playback.interiorRevision);
    result[@"sampleTravelMetres"]=@(playback.sampleTravelMetres);
    return result;
}
@end
