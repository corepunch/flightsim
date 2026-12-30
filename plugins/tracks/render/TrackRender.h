#pragma once

#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import "../Tracks.h"
#import "../../procedural/Procedural.h"
#import "../../../sources/world/World.h"

NS_ASSUME_NONNULL_BEGIN

@class MeshBuilder;

// MARK: - Track World

// The circuit and its surrounding city attach as one replaceable world.
@interface RaceTrackWorld : NSObject <WorldRenderer>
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
+ (MeshBuilder *)courseMesh:(TrackPath *)path shelteredRows:(nullable NSMutableData *)rowsUnderCover;
+ (nullable TextureSet *)courseTexture:(NSUInteger)slot path:(TrackPath *)path;
+ (SCNNode *)buildTrackNodePath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask;
+ (SCNNode *)collisionNodeForPath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask;
+ (SCNMaterial *)hullMaterialTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (SCNMaterial *)neon:(simd_float3)color intensity:(CGFloat)intensity;
@end
extern const NSInteger TrackMeshBuilderHeadlightReceiverMask;

// MARK: - Track Textures

@interface ProceduralTextures (TrackTextures)
+ (TextureSet *)deck:(DeckPattern)pattern theme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)apronBoostTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)wall:(WallPattern)pattern theme:(TrackTheme)theme seed:(uint64_t)seed label:(NSString *)label;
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
// Builds the city around a sampled track.
@interface CityScenery : NSObject
+ (SCNNode *)buildPath:(TrackPath *)path;
@end

// MARK: - Metal course
// The native course and its resolve share depth with the scene-managed racers.
@protocol TrackCourseRenderer <WorldRenderer>
- (void)beginRaceWithRain:(float)intensity;
- (void)advanceRain:(float)dt track:(TrackPath *)track sections:(const TrackSection *)sections distance:(float)s;
@end
id<TrackCourseRenderer> _Nullable TrackMetalWorld(TrackPath *path, TrackTheme theme, UIImage *sky,
                                             id<MTLCommandQueue> queue, SCNNode *root);

NS_ASSUME_NONNULL_END
