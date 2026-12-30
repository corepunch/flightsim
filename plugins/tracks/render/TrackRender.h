#pragma once

#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import "../Tracks.h"
#import "../../procedural/Procedural.h"
#import "../../../sources/world/World.h"

NS_ASSUME_NONNULL_BEGIN

@class MeshBuilder, MeshShadowHull, TrackSurfaceBaker;

// MARK: - Track World

// The circuit and its surrounding city attach as one replaceable world.
@protocol TrackWorldRenderer <WorldRenderer>
@property(nonatomic, readonly, nullable) SCNMaterial *startSignal;
@end

@interface RaceTrackWorld : NSObject <TrackWorldRenderer>
@property(nonatomic, readonly, nullable) SCNMaterial *startSignal;
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithTrack:(TrackPath *)track;
@end

enum {
    CourseWallSlot = DeckPatternStart + 1,
    CourseGutterSlot = CourseWallSlot + WallPatternLabel + 1,
    CourseHullSlot,
    CourseBellySlot,
    CourseTunnelWallSlot,
    CourseTunnelLightSlot,
    CourseApronBoostSlot,
    CourseSlotCount
};

// MARK: - TrackMeshBuilder
// Builds track geometry, collision shapes and materials.
@interface TrackMeshBuilder : NSObject
// Optional output contains the first vertex index (uint32_t) of each covered deck pair.
+ (MeshBuilder *)courseMesh:(TrackPath *)path shelteredRows:(nullable NSMutableData *)rowsUnderCover
                 shadowEnds:(nullable NSMutableData *)shadowEnds;
+ (nullable TextureSet *)courseTexture:(NSUInteger)slot path:(TrackPath *)path surfaces:(TrackSurfaceBaker *)surfaces;
+ (SCNNode *)buildTrackNodePath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask;
+ (SCNNode *)collisionNodeForPath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask;
+ (SCNMaterial *)hullMaterialTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (SCNMaterial *)neon:(simd_float3)color intensity:(CGFloat)intensity;
@end
extern const NSInteger TrackMeshBuilderHeadlightReceiverMask;

// MARK: - Track Textures

// Own the decoded tiles only while building one track's materials.
@interface TrackSurfaceBaker : NSObject
- (instancetype)initWithTrack:(TrackDefinition *)track;
- (TextureSet *)deck:(DeckPattern)pattern apron:(BOOL)apron;
- (TextureSet *)kerb;
- (TextureSet *)wall:(WallPattern)pattern label:(NSString *)label;
@end

@interface ProceduralTextures (TrackTextures)
+ (TextureSet *)hullTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)bellyTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)tunnelWallTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)tunnelLightTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)facadeVariant:(NSInteger)variant theme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)cityFloorTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (UIImage *)skyTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (UIImage *)raceReflections:(TrackTheme)theme;
@end

// MARK: - CityScenery
// Temporary, ordered by span. Each roadside pair shares its rendered
// shaft and arm transforms with the static volume bake.
enum { TrackShadowSpanSections = 4 };
typedef struct {
    NSUInteger span;
    simd_float4x4 spars[4];
} TrackLampPair;

// Builds the city around a sampled track.
@interface CityScenery : NSObject
+ (SCNNode *)buildPath:(TrackPath *)path lampPairs:(nullable NSMutableData *)pairs startSignal:(nullable SCNMaterial *)signal;
@end

// MARK: - Stencil shadows
// The same half-size depth and stencil attachments serve the circuit and cars.
enum { TrackShadowReach = 135, TrackShadowExtrusion = 200 };
static const MTLPixelFormat TrackShadowFormat = MTLPixelFormatDepth32Float_Stencil8;
@interface TrackVolumes : NSObject
- (nullable instancetype)initWithLibrary:(id<MTLLibrary>)library sun:(simd_float3)sun
                                    mesh:(MeshBuilder *)mesh ends:(NSData *)ends lampPairs:(NSData *)pairs;
- (void)registerHull:(MeshShadowHull *)hull node:(SCNNode *)node;
- (BOOL)prepare:(MTLRenderPassDescriptor *)pass;
- (void)markDeck:(id<MTLRenderCommandEncoder>)encoder;
- (void)encode:(id<MTLRenderCommandEncoder>)encoder commands:(id<MTLCommandBuffer>)commands
           eye:(simd_float3)eye;
@end

// MARK: - Metal course
// The native course and its resolve share depth with the scene-managed racers.
@protocol TrackCourseRenderer <TrackWorldRenderer>
- (void)registerHull:(MeshShadowHull *)hull node:(SCNNode *)node;
- (void)beginRaceWithRain:(float)intensity;
- (void)advanceRain:(float)dt track:(TrackPath *)track sections:(const TrackSection *)sections distance:(float)s;
@end
id<TrackCourseRenderer> _Nullable TrackMetalWorld(TrackPath *path, TrackTheme theme, UIImage *sky,
                                             id<MTLCommandQueue> queue, SCNNode *root);

NS_ASSUME_NONNULL_END
