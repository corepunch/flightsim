#pragma once
#import "WorldLighting.h"
#import <SceneKit/SceneKit.h>

// Strict, optional Quake III sparse direct-only lightmap extension. All atlas
// coordinates index original 128² RGB tiles, not a second unrelated bake.
NS_ASSUME_NONNULL_BEGIN
@interface BSPDirectFixture : NSObject
- (nullable instancetype)initWithBSP:(NSData *)file document:(NSData *)document;
@property(nonatomic, readonly) WorldDirectFixture source;
@property(nonatomic, readonly) NSSet<NSNumber *> *faces;
@property(nonatomic, readonly) NSDictionary<NSNumber *,NSArray<NSArray<NSNumber *> *> *> *texels;
- (void)registerReceiver:(SCNNode *)node irradiance:(SCNMaterialProperty *)irradiance;
@property(nonatomic, readonly) NSArray<SCNNode *> *receivers;
- (nullable SCNMaterialProperty *)irradianceForReceiver:(SCNNode *)node;
@end
NS_ASSUME_NONNULL_END
