#import "SkeletalSceneMotion.h"
#import <math.h>

@implementation SkeletalSceneTake
- (instancetype)initWithSlot:(NSUInteger)slot clip:(SkeletalClip *)clip timing:(SkeletalMotionTiming)timing
                 contactPhases:(NSArray<NSNumber *> *)contacts {
    if (!clip || !isfinite(timing.duration) || timing.duration<=0 ||
        timing.duration!=clip.duration || !timing.stridesPerClip ||
        ![contacts isKindOfClass:NSArray.class]) return nil;
    if (timing.distanceMetresPerStride>0 &&
        (!timing.looping || !isfinite(timing.distanceMetresPerStride) ||
         !isfinite(timing.stancePhase) || timing.stancePhase<0 || timing.stancePhase>=1)) return nil;
    double previous=-1;
    for (NSNumber *contact in contacts) {
        if (![contact isKindOfClass:NSNumber.class]) return nil;
        double phase=contact.doubleValue;
        if (!isfinite(phase) || phase<=previous || phase<0 || phase>=1) return nil;
        previous=phase;
    }
    if ((self=[super init])) {
        _slot=slot;_clip=clip;_timing=timing;_contacts=contacts.copy;
    }
    return self;
}
@end

@implementation SkeletalScenePlayback {
    SCNNode *_armature;
    NSDictionary<NSString *,SkeletalSceneTake *> *_takes;
    NSMutableDictionary<NSString *,SkeletalSceneTake *> *_resolvedTakes;
    SkeletalSceneTakeResolver _resolveTake;
    SkeletalPlayer *_player;
    SkeletalMotionTimeline *_timeline;
    NSString *_semantic;
    double _scale;
    NSInteger _previousAnchor;
    BOOL _began;
}
- (instancetype)initWithArmature:(SCNNode *)armature takes:(NSDictionary<NSString *,SkeletalSceneTake *> *)takes
                                 scale:(double)scale {
    if (!takes.count || !isfinite(scale) || scale<=0) return nil;
    NSMutableDictionary *clips=[NSMutableDictionary dictionary];
    for (NSString *semantic in takes) {
        SkeletalSceneTake *take=takes[semantic];
        if (![semantic isKindOfClass:NSString.class] || !semantic.length ||
            ![take isKindOfClass:SkeletalSceneTake.class] || clips[@(take.slot)]) return nil;
        clips[@(take.slot)]=take.clip;
    }
    SkeletalPlayer *player=armature ? [[SkeletalPlayer alloc]initWithNode:armature clips:clips]
                                   : [[SkeletalPlayer alloc]initWithManualClips:clips];
    if (!player) return nil;
    if ((self=[super init])) {
        _armature=armature;
        _takes=takes.copy;
        _player=player;
        _scale=scale;
    }
    return self;
}
- (instancetype)initWithManualTakeResolver:(SkeletalSceneTakeResolver)resolver scale:(double)scale {
    return [self initWithManualTakeResolver:resolver preloadedClips:@{} scale:scale];
}
- (instancetype)initWithManualTakeResolver:(SkeletalSceneTakeResolver)resolver
                              preloadedClips:(NSDictionary<NSNumber *,SkeletalClip *> *)clips
                                       scale:(double)scale {
    if (!resolver || !isfinite(scale) || scale<=0) return nil;
    if ((self=[super init])) {
        _resolvedTakes=[NSMutableDictionary dictionary];
        _takes=_resolvedTakes;
        _resolveTake=[resolver copy];
        _player=[[SkeletalPlayer alloc]initWithManualClips:clips ?: @{}];
        if (!_player) return nil;
        _scale=scale;
    }
    return self;
}
- (BOOL)applyRequest:(SkeletalMotionRequest)request identity:(NSString *)identity deltaTime:(double)dt {
    if (!_timeline || ![_identity isEqual:identity]) {
        _timeline=[[SkeletalMotionTimeline alloc]initWithIdentity:identity scale:_scale];
        _identity=identity.copy;
    }
    if (!_timeline) return NO;
    request=[_timeline resolveRequest:request deltaTime:&dt];
    NSString *semantic=request.semantic;
    SkeletalSceneTake *take=semantic?_takes[semantic]:nil;
    if (!take && semantic.length && _resolveTake) {
        take=_resolveTake(semantic);
        if (!take || ![_player registerManualClip:take.clip slot:take.slot]) return NO;
        _resolvedTakes[semantic]=take;
    }
    if (!take || ![_timeline advance:request timing:take.timing contactPhases:take.contacts deltaTime:dt]) return NO;
    BOOL typedPose=_player.usesStockTracks;
    if (typedPose) [_player beginManualPoseUpdate];
    // Do not crossfade different physical anchor frames (door, seat, ground).
    if (_began && request.anchor!=_previousAnchor) [_player reset];
    _previousAnchor=request.anchor;_began=YES;_semantic=semantic.copy;
    [_player applyFrame:(SkeletalFrame){take.slot,_timeline.sourcePhase*take.clip.duration} deltaTime:dt];
    // All fading distance-clock takes share the current travelled stance
    // phase, not a second wall clock. Non-gait finite takes remain explicit.
    if (take.timing.distanceMetresPerStride>0 && _player.isBlending && !_player.paused) {
        for (SkeletalSceneTake *other in _takes.allValues) {
            if (other==take || other.timing.distanceMetresPerStride<=0) continue;
            [_player sampleFrame:(SkeletalFrame){other.slot,[_timeline phaseForTiming:other.timing]*other.clip.duration}];
        }
    }
    if (typedPose) [_player endManualPoseUpdate];
    return YES;
}
- (NSInteger)footContacts { return _timeline.footContacts; }
- (void)setVisible:(BOOL)visible { _player.paused=!visible; }
- (BOOL)suspendPresentation {
    if (!_armature || ![_player suspendManualPresentation]) return NO;
    _armature=nil;
    return YES;
}
- (BOOL)resumePresentationOnArmature:(SCNNode *)armature {
    if (_armature || ![_player resumeManualPresentationOnNode:armature]) return NO;
    _armature=armature;
    return YES;
}
- (NSDictionary *)animationReceipt {
    return @{@"provider":@"stock",@"semantic":_semantic?:@"",@"phase":@(_timeline.sourcePhase),
        @"transitioning":@(_player.isBlending),@"footContacts":@(_timeline.footContacts),@"tracks":_player.trackReceipt};
}
@end
