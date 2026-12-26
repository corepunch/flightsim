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
- (BOOL)applyRequest:(SkeletalMotionRequest)request identity:(NSString *)identity deltaTime:(double)dt {
    if (!_timeline || ![_identity isEqual:identity]) {
        _timeline=[[SkeletalMotionTimeline alloc]initWithIdentity:identity scale:_scale];
        _identity=identity.copy;
    }
    if (!_timeline) return NO;
    request=[_timeline resolveRequest:request deltaTime:&dt];
    NSString *semantic=request.semantic;
    SkeletalSceneTake *take=semantic?_takes[semantic]:nil;
    if (!take || ![_timeline advance:request timing:take.timing contactPhases:take.contacts deltaTime:dt]) return NO;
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
    return YES;
}
- (BOOL)setTake:(SkeletalSceneTake *)take forSemantic:(NSString *)semantic {
    if (!semantic.length) return NO;
    SkeletalSceneTake *previous=_takes[semantic];
    if (previous==take) return YES;
    if (previous && take && previous.slot!=take.slot) return NO;
    NSUInteger slot=previous ? previous.slot : take.slot;
    if (!previous) {
        for (SkeletalSceneTake *entry in _takes.allValues)
            if (entry.slot==slot) return NO;
    }
    if (![_player setClip:take.clip atSlot:slot]) return NO;
    NSMutableDictionary *takes=_takes.mutableCopy;
    takes[semantic]=take;
    _takes=takes;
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
    NSMutableArray *tracks=[NSMutableArray array];
    for (NSString *key in _armature.animationKeys) {
        SCNAnimationPlayer *track=[_armature animationPlayerForKey:key];
        if (track) [tracks addObject:@{@"key":key,@"elapsed":@(track.animation.timeOffset),
            @"duration":@(track.animation.duration),@"weight":@(track.blendFactor),@"speed":@(track.speed)}];
    }
    return @{@"provider":@"stock",@"semantic":_semantic?:@"",@"phase":@(_timeline.sourcePhase),
        @"transitioning":@(_player.isBlending),@"footContacts":@(_timeline.footContacts),@"tracks":tracks};
}
@end
