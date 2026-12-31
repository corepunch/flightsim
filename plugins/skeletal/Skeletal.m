#import "Skeletal.h"
#import "SkeletalStockTracks.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>

// MARK: - Character materials

void SkeletalConfigureCharacterMaterial(SCNMaterial *material) {
    // The atlas already contains painted highlights. Both ambient and
    // directional light must modulate its color, even on imported USD skins.
    material.lightingModelName = SCNLightingModelLambert;
    material.locksAmbientWithDiffuse = YES;
    material.specular.intensity = 0;
    material.reflective.intensity = 0;
    material.emission.intensity = 0;
    material.selfIllumination.intensity = 0;
}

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

@interface SkeletalStockClipData : NSObject {
@public
    SkeletalStockTracks tracks;
}
- (instancetype)initWithURL:(NSURL *)url source:(NSURL *)source;
@end

@implementation SkeletalStockClipData {
    NSData *_bytes;
}
- (instancetype)initWithURL:(NSURL *)url source:(NSURL *)source {
    if (!(self = [super init])) return nil;
    _bytes = [NSData dataWithContentsOfURL:url];
    if (!_bytes) return nil;
    NSData *archive = [NSData dataWithContentsOfURL:source options:NSDataReadingMappedIfSafe error:NULL];
    if (!archive.length || archive.length > UINT32_MAX) return nil;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(archive.bytes, (CC_LONG)archive.length, digest);
    return SkeletalStockTracksOpen(&tracks, _bytes.bytes, _bytes.length, digest) ? self : nil;
}
@end

@interface SkeletalClip ()
@property(nonatomic, copy) SCNAnimation *animation;
@property(nonatomic, strong) SkeletalStockClipData *stockClip;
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

- (NSTimeInterval)duration {
    return _stockClip ? SkeletalStockTracksDuration(&_stockClip->tracks) : _animation.duration;
}
@end

static NSArray *ClipFileGeneration(NSURL *url, NSError **error) {
    struct stat identity;
    if (stat(url.fileSystemRepresentation,&identity)!=0) {
        if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:@{NSURLErrorKey:url}];
        return nil;
    }
    // Keep the source URL too: a scene can resolve relative references
    // using its path even if a hard link shares the same file inode.
    return @[url.URLByResolvingSymlinksInPath.URLByStandardizingPath.absoluteString,
             @(identity.st_dev),@(identity.st_ino),@(identity.st_size),
             @(identity.st_mtimespec.tv_sec),@(identity.st_mtimespec.tv_nsec),
             @(identity.st_ctimespec.tv_sec),@(identity.st_ctimespec.tv_nsec)];
}

@implementation SkeletalClipLibrary {
    NSMapTable<NSArray *,SkeletalClip *> *_clips;
    NSURL *_stockTracksDirectory;
    NSUInteger _insertions;
}
- (instancetype)init {
    if ((self=[super init])) _clips=[NSMapTable strongToWeakObjectsMapTable];
    return self;
}
- (instancetype)initWithStockTracksDirectory:(NSURL *)directory {
    if (!directory.isFileURL) return nil;
    if ((self = [self init])) _stockTracksDirectory = [directory copy];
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
    NSArray *sourceGeneration = ClipFileGeneration(url, error);
    if (!sourceGeneration) return nil;
    NSURL *tracks = nil;
    NSArray *tracksGeneration = nil;
    if (_stockTracksDirectory) {
        if (usesPlayerClock || ![url.pathExtension isEqual:@"usdz"] || ![armature isEqual:@"Armature"]) {
            if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{NSURLErrorKey:url}];
            return nil;
        }
        NSString *name = [url.lastPathComponent.stringByDeletingPathExtension stringByAppendingPathExtension:@"skl"];
        tracks = [_stockTracksDirectory URLByAppendingPathComponent:name];
        tracksGeneration = ClipFileGeneration(tracks, error);
        if (!tracksGeneration) return nil;
    }
    NSArray *key = @[sourceGeneration, tracksGeneration ?: NSNull.null,
                     armature, @(looping), @(duration), trackKey ?: NSNull.null, @(usesPlayerClock)];
    @synchronized(self) {
        SkeletalClip *clip=[_clips objectForKey:key];
        if (clip) return clip;
        NSError *failure=nil;
        @autoreleasepool {
            if (tracks) {
                SkeletalStockClipData *stock = [[SkeletalStockClipData alloc] initWithURL:tracks source:url];
                if (stock) {
                    clip = [SkeletalClip new];
                    clip.stockClip = stock;
                    clip.looping = looping;
                    clip.blendDuration = duration;
                }
            } else {
                // The temporary imported scene is released after extracting the clip.
                NSDictionary *options=@{SCNSceneSourceAnimationImportPolicyKey:SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
                SCNScene *scene=[SCNScene sceneWithURL:url options:options error:&failure];
                SCNNode *rig=[scene.rootNode childNodeWithName:armature recursively:YES];
                clip=[SkeletalClip clipFromNode:rig looping:looping blendDuration:duration];
            }
            if (clip) {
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

// MARK: - Stock pose binding

enum { StockPoseClipLimit = 64 };

@interface StockPoseBinding : NSObject
@property(nonatomic, strong) NSArray<SCNNode *> *joints;
@property(nonatomic, strong) NSData *restTransforms;
@end

@implementation StockPoseBinding
@end

static SCNNode *OnlyJointChild(SCNNode *parent, NSString *name) {
    SCNNode *match = nil;
    for (SCNNode *child in parent.childNodes) {
        if (![child.name isEqual:name]) continue;
        if (match) return nil;
        match = child;
    }
    return match;
}

static BOOL CanWriteJoint(SCNNode *joint) {
    if (!joint || joint.animationKeys.count || joint.constraints.count || joint.physicsBody) return NO;
    simd_float4x4 pivot = joint.simdPivot;
    for (unsigned i = 0; i < 4; ++i) {
        if (!simd_equal(pivot.columns[i], matrix_identity_float4x4.columns[i])) return NO;
    }
    simd_float4x4 transform = joint.simdTransform;
    simd_float3 scale = joint.simdScale;
    for (unsigned i = 0; i < 3; ++i) {
        if (!isfinite(scale[i]) || fabsf(scale[i] - 1) > 1e-4f) return NO;
    }
    for (unsigned i = 0; i < 4; ++i) {
        for (unsigned j = 0; j < 4; ++j) if (!isfinite(transform.columns[i][j])) return NO;
    }
    return YES;
}

static StockPoseBinding *BindStockJoints(SCNNode *armature, const SkeletalStockTracks *clip) {
    NSMutableArray<SCNNode *> *joints = [NSMutableArray arrayWithCapacity:clip->jointCount];
    NSMutableData *storage = [NSMutableData dataWithLength:clip->jointCount * sizeof(simd_float4x4)];
    simd_float4x4 *rest = storage.mutableBytes;
    for (uint32_t joint = 0; joint < clip->jointCount; ++joint) {
        const char *path = SkeletalStockTracksJointPath(clip, joint);
        const char *slash = strrchr(path, '/');
        NSString *name = [NSString stringWithUTF8String:slash ? slash + 1 : path];
        uint32_t parent = SkeletalStockTracksJointParent(clip, joint);
        SCNNode *node = OnlyJointChild(parent == UINT32_MAX ? armature : joints[parent], name);
        if (!CanWriteJoint(node)) return nil;
        [joints addObject:node];
        rest[joint] = node.simdTransform;
    }
    StockPoseBinding *binding = [StockPoseBinding new];
    binding.joints = joints;
    binding.restTransforms = storage;
    return binding;
}

static const SkeletalStockTracks *StockClipLayout(NSArray<SkeletalClip *> *clips) {
    SkeletalStockClipData *first = clips.firstObject.stockClip;
    if (!first || clips.count > StockPoseClipLimit) return NULL;
    const SkeletalStockTracks *base = &first->tracks;
    for (SkeletalClip *clip in clips) {
        SkeletalStockClipData *data = clip.stockClip;
        if (!data || data->tracks.jointCount != base->jointCount) return NULL;
        const SkeletalStockTracks *other = &data->tracks;
        for (uint32_t joint = 0; joint < base->jointCount; ++joint) {
            if (SkeletalStockTracksJointParent(base, joint) != SkeletalStockTracksJointParent(other, joint) ||
                strcmp(SkeletalStockTracksJointPath(base, joint), SkeletalStockTracksJointPath(other, joint))) return NULL;
        }
    }
    return base;
}

BOOL SkeletalStockClipsFitArmature(NSArray<SkeletalClip *> *clips, SCNNode *armature) {
    const SkeletalStockTracks *layout = StockClipLayout(clips);
    return layout && armature && BindStockJoints(armature, layout) != nil;
}

// Each rig owns its players. Keep the outgoing contributions across interrupted fades.
@interface SkeletalTrack : NSObject
@property(nonatomic, strong) SCNAnimationPlayer *player;
@property(nonatomic, copy) NSString *key;
@property(nonatomic) CGFloat startWeight, weight;
@property(nonatomic) NSTimeInterval suspendedOffset;
@end
@implementation SkeletalTrack
@end

typedef struct {
    const SkeletalStockTracks *clip;
    SkeletalStockTracksFrame frame;
    float weight;
} StockPoseSample;

static simd_float4x4 StockJointPose(const StockPoseSample *samples, NSUInteger count, uint32_t joint, simd_float4x4 rest) {
    // SceneKit applies each player in attachment order, starting at the
    // joint's rest pose. Partial weights remain absolute through interruptions.
    simd_float3 position = rest.columns[3].xyz;
    simd_quatf orientation = simd_quaternion(0.f, 0.f, 0.f, 1.f);
    if (samples[0].weight < 1.f) orientation = simd_normalize(simd_quaternion(rest));
    for (NSUInteger i = 0; i < count; ++i) {
        const StockPoseSample *sample = &samples[i];
        float translation[3], rotation[4];
        SkeletalStockTracksSampleFrame(sample->clip, &sample->frame, joint, translation, rotation);
        simd_float3 nextPosition = {translation[0], translation[1], translation[2]};
        simd_quatf nextOrientation = simd_quaternion(rotation[0], rotation[1], rotation[2], rotation[3]);
        if (sample->weight >= 1.f) {
            position = nextPosition;
            orientation = nextOrientation;
        } else {
            position += (nextPosition - position) * sample->weight;
            orientation = simd_slerp(orientation, nextOrientation, sample->weight);
        }
    }
    simd_float4x4 transform = simd_matrix4x4(orientation);
    transform.columns[3] = (simd_float4){position.x, position.y, position.z, 1};
    return transform;
}

@implementation SkeletalPlayer {
    SCNNode *_node;
    NSDictionary<NSNumber *, SkeletalClip *> *_clips;
    NSMutableDictionary<NSNumber *, SkeletalClip *> *_manualClips;
    NSMutableDictionary<NSNumber *, SkeletalTrack *> *_tracks;
    NSNumber *_target;
    NSTimeInterval _fadeTime;
    NSMutableArray<NSNumber *> *_suspendedTrackOrder;
    NSMutableArray<NSNumber *> *_stockTrackOrder;
    StockPoseBinding *_stockJointBinding;
    const SkeletalStockTracks *_stockLayout; // Borrowed from an owned clip.
    BOOL _batchingPose;
    BOOL _stockPoseDirty;
}

- (instancetype)initWithNode:(SCNNode *)node clips:(NSDictionary<NSNumber *, SkeletalClip *> *)clips {
    if (!node) return nil;
    for (SkeletalClip *clip in clips.objectEnumerator) {
        if (!clip.stockClip) continue;
        if (!(self = [self initWithManualClips:clips]) || ![self resumeManualPresentationOnNode:node]) return nil;
        return self;
    }
    if ((self = [super init])) {
        _node = node;
        _clips = [clips copy];
        _tracks = [NSMutableDictionary dictionary];
        [_node removeAllAnimations];
    }
    return self;
}

- (instancetype)initWithManualClips:(NSDictionary<NSNumber *,SkeletalClip *> *)clips {
    NSUInteger stockCount = 0;
    for (SkeletalClip *clip in clips.objectEnumerator) {
        if (clip.usesPlayerClock) return nil;
        if (clip.stockClip) ++stockCount;
    }
    if (stockCount && (stockCount != clips.count || stockCount > StockPoseClipLimit)) return nil;
    if ((self = [super init])) {
        _tracks = [NSMutableDictionary dictionary];
        if (stockCount) {
            // Complete stock sets cannot grow. All instances can keep the
            // recipe's immutable slot table while owning their playback state.
            _clips = [clips copy];
            _stockTrackOrder = [NSMutableArray array];
        } else {
            _manualClips = [clips mutableCopy];
            _clips = _manualClips;
            _suspendedTrackOrder = [NSMutableArray array];
        }
    }
    return self;
}

- (BOOL)registerManualClip:(SkeletalClip *)clip slot:(NSUInteger)slot {
    if (!clip || clip.usesPlayerClock) return NO;
    if (_stockTrackOrder) return _clips[@(slot)] == clip;
    if (!_manualClips) return NO;
    SkeletalClip *registered=_manualClips[@(slot)];
    if (registered) return registered==clip;
    // The complete stock joint layout is fixed before the first binding.
    // Only the SceneKit player can discover additional authored clips.
    if (clip.stockClip) return NO;
    _manualClips[@(slot)] = clip;
    return YES;
}

- (void)setPaused:(BOOL)paused {
    if (_paused == paused) return;
    _paused = paused;
    if (_stockTrackOrder) return;
    for (NSNumber *slot in _tracks) _tracks[slot].player.paused = paused;
}

- (BOOL)isBlending { return _tracks.count > 1; }
- (BOOL)usesStockTracks { return _stockTrackOrder != nil; }

- (void)writeStockPose:(const StockPoseSample *)samples count:(NSUInteger)count {
    const simd_float4x4 *rest = _stockJointBinding.restTransforms.bytes;
    BOOL transaction = !SCNTransaction.disableActions;
    if (transaction) {
        [SCNTransaction begin];
        SCNTransaction.disableActions = YES;
    }
    uint32_t index = 0;
    for (SCNNode *joint in _stockJointBinding.joints) {
        joint.simdTransform = count ? StockJointPose(samples, count, index, rest[index]) : rest[index];
        ++index;
    }
    if (transaction) [SCNTransaction commit];
}

- (void)updateStockPose {
    if (!_stockJointBinding || _batchingPose || !_stockPoseDirty) return;
    StockPoseSample samples[StockPoseClipLimit];
    NSUInteger count = 0;
    for (NSNumber *slot in _stockTrackOrder) {
        SkeletalTrack *track = _tracks[slot];
        float weight = (float)track.weight;
        if (weight <= 0) continue;
        SkeletalStockClipData *data = _clips[slot].stockClip;
        StockPoseSample sample = {.clip = &data->tracks, .weight = weight};
        if (SkeletalStockTracksPrepareFrame(sample.clip, track.suspendedOffset, false, &sample.frame)) {
            samples[count++] = sample;
        }
    }
    [self writeStockPose:samples count:count];
    _stockPoseDirty = NO;
}

- (void)beginManualPoseUpdate { _batchingPose = YES; }
- (void)endManualPoseUpdate {
    _batchingPose = NO;
    [self updateStockPose];
}

- (void)reset {
    if (_stockJointBinding && _tracks.count) {
        if (_batchingPose) _stockPoseDirty = YES;
        else {
            [self writeStockPose:NULL count:0];
            _stockPoseDirty = NO;
        }
    }
    for (NSNumber *slot in _tracks) [_node removeAnimationForKey:_tracks[slot].key];
    [_tracks removeAllObjects];
    _target = nil;
    [_suspendedTrackOrder removeAllObjects];
    [_stockTrackOrder removeAllObjects];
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
    if (_stockTrackOrder) {
        if (_node.animationKeys.count) return NO;
        [self writeStockPose:NULL count:0];
        _stockJointBinding = nil;
        _node = nil;
        return YES;
    }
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
    if (!node || _node) return NO;
    if (_stockTrackOrder) {
        if (!_stockLayout) _stockLayout = StockClipLayout(_clips.allValues);
        if (!_stockLayout) return NO;
        _stockJointBinding = BindStockJoints(node, _stockLayout);
        if (!_stockJointBinding) return NO;
        _node = node;
        [_node removeAllAnimations];
        _stockPoseDirty = _tracks.count > 0;
        [self updateStockPose];
        return YES;
    }
    if (!_suspendedTrackOrder) return NO;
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
    if (_stockTrackOrder) {
        [_stockTrackOrder addObject:slot];
        _stockPoseDirty = YES;
    }
    else if (_node) track.player = [self installTrack:track clip:clip weight:track.weight];
    else [_suspendedTrackOrder addObject:slot];
    _tracks[slot] = track;
}

- (BOOL)sampleTrack:(SkeletalFrame)frame {
    SkeletalTrack *track = _tracks[@(frame.clip)];
    if (!track || !isfinite(frame.elapsed) || _paused) return NO;
    SkeletalClip *clip = _clips[@(frame.clip)];
    if (clip.usesPlayerClock) return NO;
    NSTimeInterval elapsed = MAX(0, frame.elapsed);
    NSTimeInterval offset = clip.looping ? fmod(elapsed, clip.duration) : MIN(elapsed, clip.duration);
    if (_stockTrackOrder) {
        if (offset == track.suspendedOffset) return NO;
        _stockPoseDirty = YES;
        track.suspendedOffset = offset;
    } else if (_node) track.player.animation.timeOffset = offset;
    else track.suspendedOffset = offset;
    return YES;
}

- (void)sampleFrame:(SkeletalFrame)frame {
    if ([self sampleTrack:frame] && _stockTrackOrder) [self updateStockPose];
}

- (void)blendAtTime:(NSTimeInterval)time smooth:(BOOL)smooth {
    if (!self.isBlending) return;
    NSTimeInterval duration = _clips[_target].blendDuration;
    if (time >= duration) {
        if (_stockTrackOrder) _stockPoseDirty = YES;
        for (NSNumber *slot in _tracks.allKeys) {
            if ([slot isEqual:_target]) continue;
            [_node removeAnimationForKey:_tracks[slot].key];
            [_tracks removeObjectForKey:slot];
            [_suspendedTrackOrder removeObject:slot];
            [_stockTrackOrder removeObject:slot];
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
        CGFloat weight = track.startWeight * (1 - t) + ([slot isEqual:_target] ? t : 0);
        if (_stockTrackOrder && weight != track.weight) _stockPoseDirty = YES;
        track.weight = weight;
        track.player.blendFactor = track.weight;
    }
}

- (void)applyFrame:(SkeletalFrame)frame {
    NSNumber *slot = @(frame.clip);
    if (!_clips[slot] || !isfinite(frame.elapsed)) return;
    if (![_target isEqual:slot]) [self transitionTo:slot];
    [self blendAtTime:MAX(0, frame.elapsed) smooth:NO];
    [self sampleTrack:frame];
    if (_stockTrackOrder) [self updateStockPose];
}

- (void)applyFrame:(SkeletalFrame)frame deltaTime:(NSTimeInterval)dt {
    NSNumber *slot = @(frame.clip);
    if (!_clips[slot] || !isfinite(frame.elapsed) || !isfinite(dt)) return;
    if (![_target isEqual:slot]) [self transitionTo:slot];
    _fadeTime += MAX(0, dt);
    [self blendAtTime:_fadeTime smooth:YES];
    [self sampleTrack:frame];
    if (_stockTrackOrder) [self updateStockPose];
}

- (NSArray<NSDictionary *> *)trackReceipt {
    NSMutableArray *receipt = [NSMutableArray array];
    if (!_node) return receipt;
    if (_stockTrackOrder) {
        for (NSNumber *slot in _stockTrackOrder) {
            SkeletalTrack *track = _tracks[slot];
            [receipt addObject:@{@"key":track.key, @"elapsed":@(track.suspendedOffset),
                @"duration":@(_clips[slot].duration), @"weight":@(track.weight), @"speed":@0}];
        }
    } else for (NSString *key in _node.animationKeys) {
        SCNAnimationPlayer *track = [_node animationPlayerForKey:key];
        if (track) [receipt addObject:@{@"key":key, @"elapsed":@(track.animation.timeOffset),
            @"duration":@(track.animation.duration), @"weight":@(track.blendFactor), @"speed":@(track.speed)}];
    }
    return receipt;
}
@end
