#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "WorldLighting.h"

// Dynamic flyable hulls cannot be duplicated in the baked station BSP. Give
// their actual mesh corners Q3 lightgrid irradiance in the same station frame
// as the baked static prop colours. The original exterior geometry/material
// graph is retained and exactly restored when leaving the local BSP.
@interface DHullGridLight : NSObject
- (instancetype)initWithModel:(SCNNode *)model;
- (void)updateWithWorld:(id<WorldIlluminationV1>)world localTransform:(simd_float4x4)transform dt:(float)dt;
- (void)restoreExterior;
@property(nonatomic,readonly) BOOL active;
@property(nonatomic,readonly) NSUInteger vertexCount;
@property(nonatomic,readonly) NSUInteger probeCount;
@property(nonatomic,readonly) NSUInteger revision;
@end
