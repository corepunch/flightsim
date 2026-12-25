#pragma once
#import "Render.h"

// MARK: - SpaceSky

// A vertex-coloured nebula mesh with shader stars and an analytic planet.
// The sky and dust follow the camera. A small cube map lights the scene.
@interface SpaceSky : NSObject <FlightSkyRenderer>

// With `hdr` the sun and stars are written as scene-linear light, many times brighter
// than white, for the post-process technique to bloom and map to the display; without
// it the sky keeps everything inside the display range itself.
- (instancetype)initWithDevice:(id<MTLDevice>)device seed:(uint32_t)seed hdr:(BOOL)hdr;

@property (nonatomic, readonly) SCNNode *node;
@property (nonatomic, readonly) BOOL hdr;
@property (nonatomic, readonly) simd_float3 sunDirection;    // toward the sun
@property (nonatomic, readonly) simd_float3 planetDirection;
@property (nonatomic, readonly) NSArray<PlatformImage *> *lightingEnvironment;

// Infinite field of dust streaks that wraps around the camera.
- (SCNNode *)makeDustNode;
- (void)updateDust:(SCNNode *)dust cameraPosition:(simd_float3)cameraPosition velocity:(simd_float3)velocity;

@end

// MARK: - Mirrored horizon background

typedef struct { simd_float3 clear,overcast; } HorizonSkyColors;

// Reads and checks the small authored manifest + adjacent PNG without
// creating a bitmap or a graphics device. Resource selection is independent
// of the weather clock and the city implementation.
BOOL HorizonTileAssetRead(NSURL *manifest, NSURL **tile, HorizonSkyColors *colors, NSError **error);
NSURL *HorizonTileSkyShaderURL(void);

// Reusable world-space background, independent of Harbor weather, city, and survey.
@interface HorizonTileSky : NSObject
@property(nonatomic,readonly) SCNNode *node;
@property(nonatomic,readonly) id<MTLTexture> tile;
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device tileURL:(NSURL *)tile shaderURL:(NSURL *)shader error:(NSError **)error;
- (void)setClearHorizon:(simd_float3)clear overcastHorizon:(simd_float3)overcast;
- (void)setColorScale:(simd_float3)scale horizonLift:(simd_float3)lift cloudCover:(float)clouds;
- (void)trackCamera:(SCNNode *)camera;
@end
