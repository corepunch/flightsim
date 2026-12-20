#pragma once
#import <SceneKit/SceneKit.h>

// MARK: - Actor rigs

// Bind the armor to the new actor's joints, preserving the skin's bone order.
SCNNode *BreachCloneRig(SCNNode *templateNode);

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
@property(nonatomic, readonly) NSTimeInterval shotDuration;
@property(nonatomic, readonly) BOOL keepsFallPose;
// Present one confirmed hit. A fatal hit latches the death pose until reset.
- (void)reactToHit:(BOOL)fatal;
- (instancetype)initWithArt:(BreachActorArt *)art height:(float)height color:(uint32_t)color soldier:(BOOL)soldier
             lightDirection:(simd_float3)direction;
@end
