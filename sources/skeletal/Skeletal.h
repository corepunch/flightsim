#pragma once
#import <SceneKit/SceneKit.h>

// MARK: - Rig instances

// Clone a complete model hierarchy. All skins share geometry but bind to
// the instance's own bones. Returns nil for bones outside the hierarchy.
SCNNode *SkeletalCloneRig(SCNNode *root);

// Copy just the mesh for a second material pass, following the same live joints.
SCNNode *SkeletalCopyMesh(SCNNode *source);

// MARK: - Clip playback

// The caller owns the clock. Elapsed seconds can be fractional, held or rewound.
typedef struct {
    NSInteger clip;
    NSTimeInterval elapsed;
} SkeletalFrame;

@interface SkeletalClip : NSObject
@property(nonatomic, readonly) NSTimeInterval duration;
// Optional settings for the clip library, set before sharing it between actors.
@property(nonatomic, copy) NSString *key;
@property(nonatomic) BOOL usesPlayerClock;
+ (instancetype)clipFromNode:(SCNNode *)node looping:(BOOL)looping blendDuration:(NSTimeInterval)duration;
@end

@interface SkeletalPlayer : NSObject
// Takes over animation on the instance's armature. Clips can be shared by all instances.
- (instancetype)initWithNode:(SCNNode *)node clips:(NSDictionary<NSNumber *, SkeletalClip *> *)clips;
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic, readonly, getter=isBlending) BOOL blending;
- (void)reset;
- (void)applyFrame:(SkeletalFrame)frame;
// Use a separate fade clock when the sample follows a stride or action phase.
- (void)applyFrame:(SkeletalFrame)frame deltaTime:(NSTimeInterval)dt;
// Synchronize a fading clip without making it the new target.
- (void)sampleFrame:(SkeletalFrame)frame;
@end
