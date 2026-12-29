#pragma once
#import "World.h"
#import "WorldLighting.h"

// One authored spotlight whose direct-only contribution was separately baked.
// Only actual opaque matte receivers use a normalized forward lighting pass;
// other illumination, models, and emitters retain their existing materials.
NS_ASSUME_NONNULL_BEGIN
@interface WorldDirectShadow : NSObject
- (nullable instancetype)initWithRenderer:(id<WorldRenderer, WorldBakedDirectLightingV1>)renderer
                                   parent:(SCNNode *)parent;
@property(nonatomic, readonly, getter=isActive) BOOL active;
- (void)updateCasters:(NSArray<SCNNode *> *)actors;
- (void)invalidate;
@end
NS_ASSUME_NONNULL_END
