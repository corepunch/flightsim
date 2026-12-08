#pragma once
#import "BreachActors.h"

// The imported, validated bind pose is shared by all Titan instances.
@interface BreachSpiderArt : NSObject
- (instancetype)initWithURL:(NSURL *)url;
@end

// Each Titan drives the bones of its own skinned mesh from the gait solver.
@interface BreachSpider : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithArt:(BreachSpiderArt *)art radius:(float)radius lightDirection:(simd_float3)direction;
@end
