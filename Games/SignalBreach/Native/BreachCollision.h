#pragma once
#import "BreachStudy.h"
#import "../Game/BreachRules.h"
#import "../../../Sources/World/World.h"

@interface BreachCollision : NSObject
- (instancetype)initWithCollision:(id<WorldCollisionV1>)collision;
#if BREACH_STUDY_ENABLED
- (instancetype)initWithStudySolids:(NSArray *)solids deck:(NSArray *)deck navigation:(NSArray *)navigation route:(NSDictionary *)route;
#endif
// Sweep a fragment through solid depot geometry in three dimensions.
- (WorldTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius;
// The provider borrows this object's lifetime.
- (BreachWorld)world;
@end
