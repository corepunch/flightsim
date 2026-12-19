#pragma once
#import "../Game/BreachRules.h"
#import "../../../Sources/World/World.h"

@interface BreachCollision : NSObject
- (instancetype)initWithCollision:(id<WorldCollisionV1>)collision;
// Sweep a fragment through solid depot geometry in three dimensions.
- (WorldTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius;
// The provider borrows this object's lifetime.
- (BreachWorld)world;
@end
