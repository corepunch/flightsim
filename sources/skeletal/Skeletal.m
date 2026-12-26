#import "Skeletal.h"
#import <sys/stat.h>

// MARK: - Rig instances

// USDZ rigs without an animation can keep the template's bones after -clone.
// Match by position in the copied hierarchy, independent of joint names.
static void MapRigNodes(SCNNode *source, SCNNode *clone, NSMapTable<SCNNode *, SCNNode *> *copies) {
    [copies setObject:clone forKey:source];
    NSArray<SCNNode *> *children = clone.childNodes;
    NSUInteger index = 0;
    for (SCNNode *child in source.childNodes) MapRigNodes(child, children[index++], copies);
}

static SCNSkinner *BindSkin(SCNSkinner *source, SCNGeometry *geometry, NSArray<SCNNode *> *bones, SCNNode *skeleton) {
    SCNSkinner *skin = [SCNSkinner skinnerWithBaseGeometry:geometry
                                                   bones:bones boneInverseBindTransforms:source.boneInverseBindTransforms
                                             boneWeights:source.boneWeights boneIndices:source.boneIndices];
    skin.baseGeometryBindTransform = source.baseGeometryBindTransform;
    skin.skeleton = skeleton;
    return skin;
}

SCNNode *SkeletalCopyMesh(SCNNode *source) {
    SCNSkinner *skin = source.skinner;
    SCNGeometry *mesh = [skin.baseGeometry ?: source.geometry copy];
    if (!mesh) return nil;
    SCNNode *copy = [SCNNode nodeWithGeometry:mesh];
    if (skin) copy.skinner = BindSkin(skin, mesh, skin.bones, skin.skeleton);
    return copy;
}

static SCNSkinner *CloneSkin(SCNNode *mesh, NSMapTable<SCNNode *, SCNNode *> *copies, SCNGeometry *geometry) {
    SCNSkinner *source = mesh.skinner;
    NSMutableArray<SCNNode *> *bones = [NSMutableArray arrayWithCapacity:source.bones.count];
    for (SCNNode *bone in source.bones) {
        SCNNode *copy = [copies objectForKey:bone];
        if (!copy) return nil;
        [bones addObject:copy];
    }
    SCNNode *skeleton = source.skeleton ? [copies objectForKey:source.skeleton] : nil;
    if (source.skeleton && !skeleton) return nil;
    return BindSkin(source, geometry, bones, skeleton);
}

static SCNNode *CloneRig(SCNNode *root, SCNNode *templateMesh, SCNGeometry *replacement) {
    if (!root) return nil;
    SCNNode *rig = [root clone];
    NSMapTable *copies = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality
                                              valueOptions:NSPointerFunctionsStrongMemory];
    MapRigNodes(root, rig, copies);
    BOOL found = templateMesh == nil;
    for (SCNNode *mesh in copies) {
        SCNSkinner *source = mesh.skinner;
        if (!source) continue;
        BOOL replace = mesh == templateMesh;
        SCNGeometry *geometry = replace ? replacement : (source.baseGeometry ?: mesh.geometry);
        SCNSkinner *skin = CloneSkin(mesh, copies, geometry);
        if (!skin) return nil;
        SCNNode *copy = [copies objectForKey:mesh];
        if (replace) {
            copy.geometry = geometry;
            found = YES;
        }
        copy.skinner = skin;
    }
    return found ? rig : nil;
}

SCNNode *SkeletalCloneRig(SCNNode *root) {
    return CloneRig(root, nil, nil);
}

SCNNode *SkeletalCloneRigWithMeshGeometry(SCNNode *root, SCNNode *mesh, SCNGeometry *geometry) {
    return mesh && geometry ? CloneRig(root, mesh, geometry) : nil;
}

// MARK: - Clip playback

@interface SkeletalClip ()
@property(nonatomic, copy) SCNAnimation *animation;
@property(nonatomic, readwrite, copy, nullable) NSString *key;
@property(nonatomic, readwrite) BOOL usesPlayerClock;
@property(nonatomic) BOOL looping;
@property(nonatomic) NSTimeInterval blendDuration;
@end

@implementation SkeletalClip
+ (instancetype)clipFromNode:(SCNNode *)node looping:(BOOL)looping blendDuration:(NSTimeInterval)duration {
    NSString *key = node.animationKeys.firstObject;
    SCNAnimation *source = key ? [node animationPlayerForKey:key].animation : nil;
    if (!source || !isfinite(source.duration) || source.duration <= 0) return nil;
    SkeletalClip *clip = [self new];
    clip.animation = source;
    clip.looping = looping;
    clip.blendDuration = duration;
    return clip;
}

- (NSTimeInterval)duration { return _animation.duration; }
@end

// Scope the index to one import. The returned animation owns its canonical
// arrays and boxes; the index cannot pin a retired clip or a source scene.
static id SharedClipKey(id key, NSMutableDictionary<NSData *, id> *keys) {
    if (![key isKindOfClass:NSValue.class]) return key;
    NSValue *value = key;
    const char *encoding = value.objCType;
    const char *const encodings[] = {@encode(float), @encode(double), @encode(SCNVector3), @encode(SCNVector4)};
    const NSUInteger sizes[] = {sizeof(float), sizeof(double), sizeof(SCNVector3), sizeof(SCNVector4)};
    uint8_t bytes[1 + sizeof(SCNVector4)] = {0};
    for (NSUInteger i = 0; i < sizeof(sizes) / sizeof(sizes[0]); ++i) {
        if (strcmp(encoding, encodings[i])) continue;
        bytes[0] = (uint8_t)i;
        [value getValue:bytes + 1 size:sizes[i]];
        // Bit equality deliberately distinguishes signed zero and preserves
        // quaternion signs and the source scalar or vector encoding.
        NSData *signature = [NSData dataWithBytes:bytes length:1 + sizes[i]];
        id existing = keys[signature];
        if (existing) return existing;
        keys[signature] = key;
        return key;
    }
    return key;
}

static NSArray *SharedClipArray(NSArray *source, NSMutableDictionary<NSData *, id> *keys,
                               NSMutableArray<NSArray *> *arrays, BOOL *changed) {
    if (!source.count) return source;
    NSMutableArray *shared = nil;
    NSUInteger index = 0;
    for (id key in source) {
        @autoreleasepool {
            id canonical = SharedClipKey(key, keys);
            if (canonical != key && !shared) shared = [source mutableCopy];
            if (shared) shared[index] = canonical;
        }
        ++index;
    }
    NSArray *result = shared ? [shared copy] : source;
    for (NSArray *candidate in arrays) {
        if (candidate == result) return result;
        if (candidate.count != result.count) continue;
        NSUInteger i = 0;
        while (i < result.count && candidate[i] == result[i]) ++i;
        if (i == result.count) {
            *changed = YES;
            return candidate;
        }
    }
    [arrays addObject:result];
    if (shared) *changed = YES;
    return result;
}

static CAAnimation *CopyWithSharedKeys(CAAnimation *source, NSMutableDictionary<NSData *, id> *keys,
                                     NSMutableArray<NSArray *> *times, NSMutableArray<NSArray *> *values) {
    if (source.delegate || source.animationEvents.count) return nil;
    if ([source isMemberOfClass:CAAnimationGroup.class]) {
        CAAnimationGroup *group = (CAAnimationGroup *)source;
        NSMutableArray<CAAnimation *> *children = [NSMutableArray arrayWithCapacity:group.animations.count];
        BOOL changed = NO;
        for (CAAnimation *animation in group.animations) {
            CAAnimation *child = CopyWithSharedKeys(animation, keys, times, values);
            if (!child) return nil;
            [children addObject:child];
            changed |= child != animation;
        }
        if (!changed) return group;
        CAAnimationGroup *copy = [group copy];
        copy.animations = children;
        return copy;
    }
    if (![source isMemberOfClass:CAKeyframeAnimation.class]) return nil;
    CAKeyframeAnimation *track = (CAKeyframeAnimation *)source;
    BOOL changed = NO;
    NSArray<NSNumber *> *keyTimes = SharedClipArray(track.keyTimes, keys, times, &changed);
    NSArray *keyValues = SharedClipArray(track.values, keys, values, &changed);
    if (!changed) return track;
    CAKeyframeAnimation *copy = [track copy];
    copy.keyTimes = keyTimes;
    copy.values = keyValues;
    return copy;
}

static SCNAnimation *ShareImportedClipKeys(SCNAnimation *source) {
    if (source.animationDidStart || source.animationDidStop || source.animationEvents.count) return nil;
    CAAnimation *bridge = [CAAnimation animationWithSCNAnimation:source];
    if (![bridge isMemberOfClass:CAAnimationGroup.class]) return nil;
    CAAnimation *shared = CopyWithSharedKeys(bridge, [NSMutableDictionary dictionary],
                                           [NSMutableArray array], [NSMutableArray array]);
    if (!shared || shared == bridge) return nil;
    SCNAnimation *result = [SCNAnimation animationWithCAAnimation:shared];
    // The top-level CA beginTime is absolute, whereas SCN startDelay is
    // relative. Carry the original SceneKit playback envelope through.
    result.duration = source.duration;
    result.keyPath = source.keyPath;
    result.timingFunction = source.timingFunction;
    result.startDelay = source.startDelay;
    result.timeOffset = source.timeOffset;
    result.repeatCount = source.repeatCount;
    result.autoreverses = source.autoreverses;
    result.blendInDuration = source.blendInDuration;
    result.blendOutDuration = source.blendOutDuration;
    result.removedOnCompletion = source.removedOnCompletion;
    result.appliedOnCompletion = source.appliedOnCompletion;
    result.fillsForward = source.fillsForward;
    result.fillsBackward = source.fillsBackward;
    result.usesSceneTimeBase = source.usesSceneTimeBase;
    result.additive = source.additive;
    result.cumulative = source.cumulative;
    return result;
}

static void ClipPayload(CAAnimation *animation, NSHashTable *arrays, NSHashTable *boxes,
                        NSUInteger *tracks, NSUInteger *boxRefs, NSMutableSet *encodings) {
    if ([animation isKindOfClass:CAAnimationGroup.class]) {
        for (CAAnimation *child in [(CAAnimationGroup *)animation animations])
            ClipPayload(child, arrays, boxes, tracks, boxRefs, encodings);
    }
    if (![animation isKindOfClass:CAKeyframeAnimation.class]) return;
    CAKeyframeAnimation *track = (CAKeyframeAnimation *)animation;
    ++*tracks;
    for (NSArray *keys in @[track.keyTimes ?: @[], track.values ?: @[]]) {
        if (keys.count) [arrays addObject:keys];
        for (id key in keys) {
            [boxes addObject:key];
            ++*boxRefs;
            if ([key isKindOfClass:NSValue.class]) [encodings addObject:@([(NSValue *)key objCType])];
        }
    }
}

static void InspectClipPayload(NSURL *url, SCNAnimation *animation, BOOL optimized) {
    NSHashTable *arrays = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *boxes = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableSet *encodings = [NSMutableSet set];
    NSUInteger tracks = 0, boxRefs = 0;
    CAAnimation *bridge = [CAAnimation animationWithSCNAnimation:animation];
    ClipPayload(bridge, arrays, boxes, &tracks, &boxRefs, encodings);
    printf("clip-payload %s optimized=%d graph=%s tracks=%lu arrays=%lu boxRefs=%lu identities=%lu encodings=%s\n",
           url.lastPathComponent.UTF8String, optimized, NSStringFromClass(bridge.class).UTF8String,
           (unsigned long)tracks, (unsigned long)arrays.count, (unsigned long)boxRefs,
           (unsigned long)boxes.count, [[encodings.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","].UTF8String);
}

@implementation SkeletalClipLibrary {
    NSMapTable<NSArray *,SkeletalClip *> *_clips;
    NSUInteger _insertions;
}
- (instancetype)init {
    if ((self=[super init])) _clips=[NSMapTable strongToWeakObjectsMapTable];
    return self;
}
- (SkeletalClip *)clipAtURL:(NSURL *)url armature:(NSString *)armature
                    looping:(BOOL)looping blendDuration:(NSTimeInterval)duration
                   trackKey:(NSString *)trackKey usesPlayerClock:(BOOL)usesPlayerClock
                     error:(NSError **)error {
    if (!url.fileURL || !armature.length || !isfinite(duration) || duration<0) {
        if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
        return nil;
    }
    // Same import is reusable only for the same source generation and
    // complete playback variant. Do not mix track keys or clock semantics.
    struct stat identity;
    if (stat(url.fileSystemRepresentation,&identity)!=0) {
        if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:@{NSURLErrorKey:url}];
        return nil;
    }
    // Keep the source URL too: a scene can resolve relative references
    // using its path even if a hard link shares the same file inode.
    NSArray *key=@[url.URLByResolvingSymlinksInPath.URLByStandardizingPath.absoluteString,
                   @(identity.st_dev),@(identity.st_ino),@(identity.st_size),
                   @(identity.st_mtimespec.tv_sec),@(identity.st_mtimespec.tv_nsec),
                   @(identity.st_ctimespec.tv_sec),@(identity.st_ctimespec.tv_nsec),
                   armature,@(looping),@(duration),trackKey?:NSNull.null,@(usesPlayerClock)];
    @synchronized(self) {
        SkeletalClip *clip=[_clips objectForKey:key];
        if (clip) return clip;
        NSError *failure=nil;
        // The temporary imported scene (geometry, nodes and source
        // animation players) is not part of the retained clip library.
        @autoreleasepool {
            NSDictionary *options=@{SCNSceneSourceAnimationImportPolicyKey:SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
            SCNScene *scene=[SCNScene sceneWithURL:url options:options error:&failure];
            SCNNode *rig=[scene.rootNode childNodeWithName:armature recursively:YES];
            clip=[SkeletalClip clipFromNode:rig looping:looping blendDuration:duration];
            if (clip) {
                SCNAnimation *shared = getenv("SKELETAL_229_CONTROL") ? nil : ShareImportedClipKeys(clip.animation);
                if (shared) clip.animation = shared;
                if (getenv("SKELETAL_229_INSPECT")) InspectClipPayload(url, clip.animation, shared != nil);
                clip.key=trackKey;
                clip.usesPlayerClock=usesPlayerClock;
            }
        }
        if (!clip) {
            if (error) *error=failure?:[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{NSURLErrorKey:url}];
            return nil;
        }
        // Keep only live registrations when transient/source variants
        // have been retired. The index owns no clips.
        if (++_insertions==64) {
            NSMapTable *live=[NSMapTable strongToWeakObjectsMapTable];
            for (NSArray *registered in _clips) {
                SkeletalClip *active=[_clips objectForKey:registered];
                if (active) [live setObject:active forKey:registered];
            }
            _clips=live;
            _insertions=0;
        }
        [_clips setObject:clip forKey:key];
        return clip;
    }
}
@end

// Each rig owns its players. Keep the outgoing contributions across interrupted fades.
@interface SkeletalTrack : NSObject
@property(nonatomic, strong) SCNAnimationPlayer *player;
@property(nonatomic, copy) NSString *key;
@property(nonatomic) CGFloat startWeight, weight;
@property(nonatomic) NSTimeInterval suspendedOffset;
@end
@implementation SkeletalTrack
@end

@implementation SkeletalPlayer {
    SCNNode *_node;
    NSDictionary<NSNumber *, SkeletalClip *> *_clips;
    NSMutableDictionary<NSNumber *, SkeletalTrack *> *_tracks;
    NSNumber *_target;
    NSTimeInterval _fadeTime;
    NSMutableArray<NSNumber *> *_suspendedTrackOrder;
}

- (instancetype)initWithNode:(SCNNode *)node clips:(NSDictionary<NSNumber *, SkeletalClip *> *)clips {
    if (!node) return nil;
    if ((self = [super init])) {
        _node = node;
        _clips = [clips copy];
        _tracks = [NSMutableDictionary dictionary];
        [_node removeAllAnimations];
    }
    return self;
}

- (instancetype)initWithManualClips:(NSDictionary<NSNumber *,SkeletalClip *> *)clips {
    for (SkeletalClip *clip in clips.allValues) if (clip.usesPlayerClock) return nil;
    if ((self = [super init])) {
        _clips = [clips copy];
        _tracks = [NSMutableDictionary dictionary];
        _suspendedTrackOrder = [NSMutableArray array];
    }
    return self;
}

- (void)setPaused:(BOOL)paused {
    if (_paused == paused) return;
    _paused = paused;
    for (NSNumber *slot in _tracks) _tracks[slot].player.paused = paused;
}

- (BOOL)isBlending { return _tracks.count > 1; }

- (void)reset {
    for (NSNumber *slot in _tracks) [_node removeAnimationForKey:_tracks[slot].key];
    [_tracks removeAllObjects];
    _target = nil;
    [_suspendedTrackOrder removeAllObjects];
}

- (SCNAnimationPlayer *)installTrack:(SkeletalTrack *)track clip:(SkeletalClip *)clip weight:(CGFloat)weight {
    SCNAnimation *animation = [clip.animation copy];
    animation.usesSceneTimeBase = NO;
    animation.repeatCount = clip.usesPlayerClock && clip.looping ? INFINITY : 0;
    animation.fillsForward = YES;
    animation.removedOnCompletion = NO;
    animation.blendInDuration = animation.blendOutDuration = 0;
    SCNAnimationPlayer *player=[SCNAnimationPlayer animationPlayerWithAnimation:animation];
    player.speed = clip.usesPlayerClock ? 1 : 0;
    player.blendFactor = weight;
    [_node addAnimationPlayer:player forKey:track.key];
    [player play];
    player.paused = _paused;
    return player;
}

- (BOOL)suspendManualPresentation {
    if (!_node || _suspendedTrackOrder) return NO;
    // Validate the entire manual track set before changing any owner. A
    // SceneKit-driven clock or an independently attached track cannot be
    // represented by the explicit elapsed/weight state below.
    NSMutableDictionary<NSString *,NSNumber *> *slots=[NSMutableDictionary dictionary];
    for (NSNumber *slot in _tracks) {
        SkeletalTrack *track=_tracks[slot];
        if (_clips[slot].usesPlayerClock || !track.player || !track.key.length || slots[track.key] ||
            !isfinite(track.player.animation.timeOffset) || !isfinite(track.player.blendFactor)) return NO;
        slots[track.key]=slot;
    }
    NSMutableArray<NSNumber *> *order=[NSMutableArray arrayWithCapacity:_tracks.count];
    for (NSString *key in _node.animationKeys) {
        NSNumber *slot=slots[key];
        if (!slot) return NO;
        [order addObject:slot];
    }
    if (order.count!=_tracks.count) return NO;
    for (NSNumber *slot in order) {
        SkeletalTrack *track=_tracks[slot];
        track.suspendedOffset=track.player.animation.timeOffset;
        [_node removeAnimationForKey:track.key];
        track.player=nil;
    }
    _suspendedTrackOrder=order;
    _node=nil;
    return YES;
}

- (BOOL)resumeManualPresentationOnNode:(SCNNode *)node {
    if (!node || _node || !_suspendedTrackOrder) return NO;
    _node=node;
    [_node removeAllAnimations];
    // Rebind the same manual samples and weights; neither the target nor its
    // fade elapsed time changes while its station is not resident.
    for (NSNumber *slot in _suspendedTrackOrder) {
        SkeletalTrack *track=_tracks[slot];
        track.player=[self installTrack:track clip:_clips[slot] weight:track.weight];
        track.player.animation.timeOffset=track.suspendedOffset;
    }
    _suspendedTrackOrder=nil;
    return YES;
}

- (void)transitionTo:(NSNumber *)slot {
    _target = slot;
    _fadeTime = 0;
    for (NSNumber *playing in _tracks) {
        SkeletalTrack *track = _tracks[playing];
        // Reuse the authored blend state. SceneKit can round the value
        // exposed by its player, and detached tracks have no player to read.
        track.startWeight = track.weight;
    }
    if (_tracks[slot]) return;

    SkeletalClip *clip = _clips[slot];
    SkeletalTrack *track = [SkeletalTrack new];
    track.key = clip.key ?: [@"skeletal." stringByAppendingString:slot.stringValue];
    track.weight = _tracks.count ? 0 : 1;
    track.suspendedOffset = clip.animation.timeOffset;
    if (_node) track.player = [self installTrack:track clip:clip weight:track.weight];
    else [_suspendedTrackOrder addObject:slot];
    _tracks[slot] = track;
}

- (void)sampleFrame:(SkeletalFrame)frame {
    SkeletalTrack *track = _tracks[@(frame.clip)];
    if (!track || !isfinite(frame.elapsed) || _paused) return;
    SkeletalClip *clip = _clips[@(frame.clip)];
    if (clip.usesPlayerClock) return;
    NSTimeInterval elapsed = MAX(0, frame.elapsed);
    NSTimeInterval offset = clip.looping ? fmod(elapsed, clip.duration) : MIN(elapsed, clip.duration);
    if (_node) track.player.animation.timeOffset = offset;
    else track.suspendedOffset = offset;
}

- (void)blendAtTime:(NSTimeInterval)time smooth:(BOOL)smooth {
    if (!self.isBlending) return;
    NSTimeInterval duration = _clips[_target].blendDuration;
    if (time >= duration) {
        for (NSNumber *slot in _tracks.allKeys) {
            if ([slot isEqual:_target]) continue;
            [_node removeAnimationForKey:_tracks[slot].key];
            [_tracks removeObjectForKey:slot];
            [_suspendedTrackOrder removeObject:slot];
        }
        SkeletalTrack *target = _tracks[_target];
        target.weight = 1;
        target.player.blendFactor = target.weight;
        return;
    }
    CGFloat t = time / duration;
    if (smooth) t = t * t * (3 - 2 * t);
    for (NSNumber *slot in _tracks) {
        SkeletalTrack *track = _tracks[slot];
        track.weight = track.startWeight * (1 - t) + ([slot isEqual:_target] ? t : 0);
        track.player.blendFactor = track.weight;
    }
}

- (void)applyFrame:(SkeletalFrame)frame {
    NSNumber *slot = @(frame.clip);
    if (!_clips[slot] || !isfinite(frame.elapsed)) return;
    if (![_target isEqual:slot]) [self transitionTo:slot];
    [self blendAtTime:MAX(0, frame.elapsed) smooth:NO];
    [self sampleFrame:frame];
}

- (void)applyFrame:(SkeletalFrame)frame deltaTime:(NSTimeInterval)dt {
    NSNumber *slot = @(frame.clip);
    if (!_clips[slot] || !isfinite(frame.elapsed) || !isfinite(dt)) return;
    if (![_target isEqual:slot]) [self transitionTo:slot];
    _fadeTime += MAX(0, dt);
    [self blendAtTime:_fadeTime smooth:YES];
    [self sampleFrame:frame];
}
@end
