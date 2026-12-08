#pragma once
#import "BreachMonster.h"

@interface BreachRollingArt : NSObject
- (instancetype)initWithURL:(NSURL *)url;
@end

// Rolls around actual travel and keeps its posed shell tangent to the floor.
@interface BreachRollingMonster : BreachMonster
@end

@interface BreachRoller : BreachRollingMonster
- (instancetype)initWithArt:(BreachRollingArt *)art radius:(float)radius lightDirection:(simd_float3)direction;
@end
