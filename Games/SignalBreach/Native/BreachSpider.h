#pragma once
#import "BreachActors.h"

// The Titan's articulated SceneKit rig. It owns its gait for the life of the actor.
@interface BreachSpider : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithRadius:(float)radius color:(uint32_t)color lightDirection:(simd_float3)direction;
@end
