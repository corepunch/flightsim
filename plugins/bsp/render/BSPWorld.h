#pragma once
#import "World.h"
#import "WorldLighting.h"

// Loads the static world model from an IBSP v38 or v46 file, with baked RGB lightmaps.
// The game resolves a texture name and supplies the diffuse image's pixel size.
// Return nil to omit a surface, for instance when richer prop models cover it.
typedef SCNMaterial *(^BSPTextureMaterial)(NSString *name, CGSize *pixelSize);
@interface BSPWorld : NSObject <WorldRenderer, WorldBakedDirectLightingV1>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) BOOL hasAuthoredMaterialCoordinates;
@property(nonatomic, readonly) NSInteger bspVersion;
- (instancetype)initWithURL:(NSURL *)url unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve error:(NSError **)error;
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve error:(NSError **)error;
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve directDocument:(NSData *)document error:(NSError **)error;
// Authored vertex lighting is an explicit render-only Q3 policy: no atlas,
// no baked direct fixture, original host palette materials remain bound.
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve lighting:(WorldRenderLighting)lighting
             directDocument:(NSData *)document error:(NSError **)error;
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve lighting:(WorldRenderLighting)lighting
             directDocument:(NSData *)document authoredVertexDocument:(NSData *)authored error:(NSError **)error;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end
