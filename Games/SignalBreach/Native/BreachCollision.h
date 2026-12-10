#pragma once
#import "../Game/BreachRules.h"
#import "../../../Sources/World/BSPCollision.h"

@interface BreachCollision : NSObject
- (instancetype)initWithBSPFile:(NSData *)file;
// Sweep a fragment through solid depot geometry in three dimensions.
- (BSPCollisionTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius;
// The provider borrows this object's lifetime.
- (BreachWorld)world;
@end
