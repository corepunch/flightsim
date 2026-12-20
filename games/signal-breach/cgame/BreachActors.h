#pragma once
#import "Skeletal.h"

// MARK: - Marine playback

typedef NS_ENUM(NSInteger, BreachActorPose) {
    BreachPoseNone = -1, BreachPoseIdle, BreachPoseMove, BreachPoseAttack,
    BreachPoseReady, BreachPoseHit, BreachPoseDeath,
};

// The sampled clip is the reaction clock. Once another action takes over,
// returning to ready cannot resume a stale reaction for a frame.
NS_INLINE SkeletalFrame BreachPoseAdvance(SkeletalFrame frame, BreachActorPose pose, BOOL hit,
                                         NSTimeInterval hitDuration, NSTimeInterval dt) {
    if (pose == BreachPoseReady || pose == BreachPoseIdle) {
        if (hit) return (SkeletalFrame){.clip=BreachPoseHit};
        if (frame.clip == BreachPoseHit && frame.elapsed < hitDuration)
            return (SkeletalFrame){BreachPoseHit, MIN(frame.elapsed + dt, hitDuration)};
    }
    return (SkeletalFrame){pose, frame.clip == pose ? frame.elapsed + dt : 0};
}

// MARK: - Actor rigs

@interface BreachActorArt : NSObject
- (instancetype)initWithName:(NSString *)name;
// A second mesh on the same skeleton can share all of the base actor's clips.
- (instancetype)initWithName:(NSString *)name armor:(NSString *)armor motions:(BreachActorArt *)motions;
@property(nonatomic, readonly) BOOL ready;
@property(nonatomic, readonly) SCNNode *templateNode;

@end

// Local actor views consume the arena's position and animation cues each frame.
@protocol BreachActorView <NSObject>
@property(nonatomic, readonly) SCNNode *node;
- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt;
@end

// Configure the shared low-resolution finish for a skinned enemy mesh.
void BreachPrepareEnemyArmor(SCNNode *armor);

@interface BreachActor : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) SCNNode *muzzle;
@property(nonatomic, readonly) SCNNode *groundRing;
@property(nonatomic, readonly) BOOL rigged;
@property(nonatomic, readonly) NSTimeInterval shotDuration, stepInterval;
@property(nonatomic, readonly) BOOL keepsFallPose;
// Present one confirmed hit. A fatal hit latches the death pose until reset.
- (void)reactToHit:(BOOL)fatal;
- (instancetype)initWithArt:(BreachActorArt *)art height:(float)height color:(uint32_t)color soldier:(BOOL)soldier;
@end
