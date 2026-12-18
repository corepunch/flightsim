#pragma once
#import "BreachActors.h"
#import "BreachActorShadow.h"

// Common world placement and floor shadows for native enemy rigs.
@interface BreachMonster : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) float radius;
- (instancetype)initWithName:(NSString *)name radius:(float)radius lightDirection:(simd_float3)direction;
- (SCNNode *)attachRig:(SCNNode *)templateNode;
- (void)applyArmorPaint:(SCNMaterial *)paint;
- (void)drawShadow:(const BreachShadowCapsule *)capsules count:(int)count yaw:(float)yaw;
@end
