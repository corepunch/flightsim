#pragma once
#import "World.h"
#import "WorldLighting.h"

// MARK: - Metal static surfaces
@interface BSPMetalWorld : NSObject <WorldMetalSurfaceRenderer, SCNNodeRendererDelegate>
- (instancetype)initWithFile:(NSData *)file scale:(float)scale patchGrid:(NSData *)grid
                      device:(id<MTLDevice>)device surfaces:(WorldSurfaceResolver)surfaces error:(NSError **)error;
@end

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
// Optional compile-time curve-grid certificate. Existing loading entry points
// remain the exact legacy fallback when no map-matched certificate exists.
- (instancetype)initWithFile:(NSData *)file unitsPerMeter:(float)scale
                materialFor:(BSPTextureMaterial)resolve directDocument:(NSData *)document
                  patchGrid:(NSData *)grid error:(NSError **)error;
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
@end
