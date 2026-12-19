#pragma once
#import "BreachMonster.h"

// The imported bind pose is shared by all instances of a four-legged rig.
@interface BreachSpiderArt : NSObject
- (instancetype)initWithURL:(NSURL *)url;
@end

// Owns the cloned skeleton, planted contacts, and two-link IK.
@interface BreachArachnid : BreachMonster
@end

@interface BreachTitan : BreachArachnid
- (instancetype)initWithArt:(BreachSpiderArt *)art radius:(float)radius lightDirection:(simd_float3)direction;
@end
