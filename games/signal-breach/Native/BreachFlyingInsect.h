#pragma once
#import "BreachMonster.h"

typedef enum { BreachScout, BreachSentry } BreachEnemyKind;

// A validated bind pose for the Scout's wings or the Sentry's wings and covers.
@interface BreachInsectArt : NSObject
- (instancetype)initWithURL:(NSURL *)url kind:(BreachEnemyKind)kind;
@end

// Owns a flyer’s hover, bank, and wing timing.
@interface BreachFlyingInsect : BreachMonster
@end

@interface BreachDragonfly : BreachFlyingInsect
- (instancetype)initWithArt:(BreachInsectArt *)art radius:(float)radius lightDirection:(simd_float3)direction;
@end

@interface BreachBeetle : BreachFlyingInsect
- (instancetype)initWithArt:(BreachInsectArt *)art radius:(float)radius lightDirection:(simd_float3)direction;
@end
