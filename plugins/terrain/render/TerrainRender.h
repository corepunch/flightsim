#pragma once
#import "Render.h"

// MARK: - Heightmap terrain

// Builds an aerial map from its metadata, elevation rasters and textures.
SCNNode *TerrainMapNode(NSURL *metadata, NSURL *buildingTextures, BOOL trees, float fogEnd, simd_float3 sun, id<MTLDevice> device);

// Loads a cutout atlas for map trees with an interpolated base-to-tip vertex color.
SCNMaterial *TerrainMapTreeMaterial(NSURL *sprite, id<MTLDevice> device);

// MARK: - ProceduralTerrain

// A landscape evaluated on the GPU: geometry-clipmap rings of one shared grid follow
// the camera and sample a texture clipmap of the ground (a lit image and a height map,
// one window per power-of-two spacing) that compute kernels bake from the procedural
// surface in plugins/terrain/shaders/Terrain*.metal (height, cover: water, roads, villages,
// fields, forest, rock; and lighting) as the windows scroll. The cloud sky is marched
// into a quarter-size screen texture each frame and spread over a dome. Forests stand
// as trees on lattice rings of their own: one triangle each far off, ray-cast spires and
// crowns near the camera. A level only switches it on.
@interface ProceduralTerrain : NSObject <FlightTerrainRenderer>

// Compiles TerrainCommon.metal and Terrain.metal from the directory (nil on failure).
+ (id<MTLLibrary>)libraryWithDevice:(id<MTLDevice>)device shaderDirectory:(NSURL *)directory;

// cells: vertices per ring edge, a multiple of 4 up to 252; more is finer and costlier.
// treeCells: tree slots per edge of the near tree ring (5 m apart), up to 256; the three far rings
// (5, 10 and 20 m apart) have twice as many; 0 draws none.
// mapTexels: texels per edge of each ground map level, a power of two from 256 to 2048; the
// finest level is a metre per texel, so 1024 holds a kilometre around the camera at full detail.
// fixedTerrain compares world-centred maps baked at 8 m per texel with a coarser tree
// lattice of cutout cards. It keeps the geometry clipmap, lighting and sky.
- (instancetype)initWithLibrary:(id<MTLLibrary>)library cells:(NSUInteger)cells treeCells:(NSUInteger)treeCells
                      mapTexels:(NSUInteger)mapTexels hdr:(BOOL)hdr fixedTerrain:(BOOL)fixedTerrain;

@property (nonatomic, readonly) SCNNode *node;        // the clipmap rings
@property (nonatomic, readonly) SCNNode *skyNode;     // the dome; follows the camera
@property (nonatomic) simd_float3 sunDirection;       // toward the sun
@property (nonatomic) LevelEnvironment environment;   // fog colour and range
- (void)setSatelliteImage:(NSURL *)image width:(float)width;

// Recentres the rings and the ground maps on the camera, picks the finest ring for its
// height and takes its view for the sky. viewport is the drawable size in pixels.
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time;
// Encodes the frame's map scrolling and sky march on the queue the scene renders from;
// call after updateForCamera and before the scene is drawn.
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue;
- (NSString *)stats;

@end
