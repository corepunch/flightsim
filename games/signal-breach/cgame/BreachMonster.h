#pragma once
#import "BreachActors.h"

// Configure the shared low-resolution finish for a skinned enemy mesh.
void BreachPrepareEnemyArmor(SCNNode *armor);

// Common world placement for native enemy rigs.
@interface BreachMonster : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) SCNNode *body;
// Presentation aim anchor, independent of logical hits and health.
@property(nonatomic, readonly) SCNNode *aimNode;
@property(nonatomic, readonly) float radius;
// Sampled after the base pose. Recoil returns to zero, collapse settles at one.
@property(nonatomic, readonly) float recoil, collapse;
// Only on a confirmed artillery discharge, never on a cancelled lock.
- (void)releaseCast;
- (instancetype)initWithName:(NSString *)name radius:(float)radius;
- (void)attachRig:(SCNNode *)templateNode bodyNamed:(NSString *)name;
@end
