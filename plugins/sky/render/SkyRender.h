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
