#pragma once
#import "BreachStudy.h"
#import "../Game/BreachRules.h"
#import "../../../Sources/World/BSPCollision.h"

@interface BreachCollision : NSObject
- (instancetype)initWithBSPFile:(NSData *)file;
#if BREACH_STUDY_ENABLED
- (instancetype)initWithStudySolids:(NSArray *)solids deck:(NSArray *)deck navigation:(NSArray *)navigation route:(NSDictionary *)route;
#endif
// Sweep a fragment through solid depot geometry in three dimensions.
- (BSPCollisionTrace)traceDebrisFrom:(simd_float3)from to:(simd_float3)to radius:(float)radius;
// The provider borrows this object's lifetime.
- (BreachWorld)world;
@end
