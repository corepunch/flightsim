#pragma once
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - Character materials

// Configure a character's atlas once on its recipe, before cloning the rig.
void SkeletalConfigureCharacterMaterial(SCNMaterial *material);

// MARK: - Rig instances

// Clone a complete model hierarchy. All skins share geometry but bind to
// the instance's own bones. Returns nil for bones outside the hierarchy.
SCNNode * _Nullable SkeletalCloneRig(SCNNode * _Nullable root);
// Reuse a prepared mesh recipe when binding the clone's own bones.
SCNNode * _Nullable SkeletalCloneRigWithMeshGeometry(SCNNode *root, SCNNode *mesh, SCNGeometry *geometry);

// Copy just the mesh for a second material pass, following the same live joints.
SCNNode * _Nullable SkeletalCopyMesh(SCNNode * _Nullable source);

// MARK: - Clip playback

// The caller owns the clock. Elapsed seconds can be fractional, held or rewound.
typedef struct {
    NSInteger clip;
    NSTimeInterval elapsed;
} SkeletalFrame;

@interface SkeletalClip : NSObject
@property(nonatomic, readonly) NSTimeInterval duration;
// Shared clips are immutable. Each player's mutable clock and animation
// tracks belong to the instance, not to the registered source clip.
@property(nonatomic, readonly, copy, nullable) NSString *key;
@property(nonatomic, readonly) BOOL usesPlayerClock;
+ (nullable instancetype)clipFromNode:(nullable SCNNode *)node looping:(BOOL)looping blendDuration:(NSTimeInterval)duration;
@end

// Optional registration of authored SceneKit/USD clips. A game or asset
// pack owns its library, and recipes own any clips they use. The index
// itself does not keep retired clips or temporary imported scenes alive.
@interface SkeletalClipLibrary : NSObject
// Opt-in for diagnostics with pre-cooked, digest-matched manual USD tracks.
- (nullable instancetype)initWithStockTracksDirectory:(NSURL *)directory;
- (nullable SkeletalClip *)clipAtURL:(NSURL *)url armature:(NSString *)armature
                            looping:(BOOL)looping blendDuration:(NSTimeInterval)duration
                           trackKey:(nullable NSString *)trackKey usesPlayerClock:(BOOL)usesPlayerClock
                             error:(NSError * _Nullable * _Nullable)error;
@end

// Qualify an entire diagnostic take set against its model template before use.
BOOL SkeletalStockClipsFitArmature(NSArray<SkeletalClip *> *clips, SCNNode *armature);

@interface SkeletalPlayer : NSObject
// Takes over animation on the instance's armature. Clips can be shared by all instances.
- (nullable instancetype)initWithNode:(nullable SCNNode *)node clips:(NSDictionary<NSNumber *, SkeletalClip *> *)clips;
// Start a manual clock before the first live armature is needed.
- (nullable instancetype)initWithManualClips:(NSDictionary<NSNumber *, SkeletalClip *> *)clips;
// Register an immutable clip before its first sample on a manual player.
- (BOOL)registerManualClip:(SkeletalClip *)clip slot:(NSUInteger)slot;
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic, readonly, getter=isBlending) BOOL blending;
@property(nonatomic, readonly) BOOL usesStockTracks;
- (void)reset;
// Explicitly release/rebind the SceneKit armature while preserving every
// manually sampled track, outgoing weight and fade clock. Player-clock clips
// cannot be frozen by this API: their native elapsed time is not caller-owned.
- (BOOL)suspendManualPresentation;
- (BOOL)resumeManualPresentationOnNode:(SCNNode *)node;
- (void)applyFrame:(SkeletalFrame)frame;
// Use a separate fade clock when the sample follows a stride or action phase.
- (void)applyFrame:(SkeletalFrame)frame deltaTime:(NSTimeInterval)dt;
// Synchronize a fading clip without making it the new target.
- (void)sampleFrame:(SkeletalFrame)frame;
// Present once after the target and its outgoing gait samples have been set.
- (void)beginManualPoseUpdate;
- (void)endManualPoseUpdate;
- (NSArray<NSDictionary *> *)trackReceipt;
@end

NS_ASSUME_NONNULL_END
