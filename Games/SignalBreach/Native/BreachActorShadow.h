#pragma once
#import <SceneKit/SceneKit.h>

enum { BreachShadowCapsuleCount = 9 };

typedef struct { simd_float3 start, end; float radius; } BreachShadowCapsule;
typedef NS_ENUM(NSInteger, BreachShadowStrength) { BreachShadowSoldier, BreachShadowMonster };

// Draws the union of an actor's projected body and limb volumes on the depot floor.
@interface BreachActorShadow : NSObject
- (instancetype)initWithParent:(SCNNode *)parent lightDirection:(simd_float3)direction
                      strength:(BreachShadowStrength)strength;
- (void)drawCapsules:(const BreachShadowCapsule *)capsules count:(int)count yaw:(float)yaw;
@end
