#pragma once
#import "CityGround.h"
#import "CityRoutes.h"

NS_ASSUME_NONNULL_BEGIN

// Indices in the same survey cell and resident plan array used for rendering.
typedef struct { uint32_t cell,building; } LCWindowOwner;

// File kinds are validated as uint32_t before narrowing. Render variants
// come from a single byte. Preserve -1 for an unspecified bench finish.
typedef NS_ENUM(uint8_t, LCFixtureKind) {
    LCFixtureLamp, LCFixtureBin, LCFixtureBench, LCFixtureHydrant, LCFixtureMeter,
    LCFixtureNews, LCFixtureTree, LCFixturePost, LCFixtureStop, LCFixturePhone,
    LCFixturePalm, LCFixtureBollard, LCFixtureShelter,
    LCFixtureParasol, LCFixtureLounger, LCFixtureLoungerRaised, LCFixturePicnicTable,
    LCFixtureLifeRing, LCFixturePierLight, LCFixtureCrate, LCFixturePierBench, LCFixturePierBin,
    LCFixtureLaunchPier, LCFixtureLinerPier, LCFixtureContainer, LCFixtureGantry, LCFixtureDecoration, LCFixtureBush,
};
@interface LCFixture : NSObject
@property(nonatomic, readonly) LCFixtureKind kind;
@property(nonatomic, readonly) int8_t lamp, treeModel, seatFinish, containerVariant;
@property(nonatomic, readonly) BOOL backrest;
@property(nonatomic, readonly, nullable) NSString *decorationName;
@property(nonatomic, readonly, nullable) NSString *transitLabel; // real service IDs only; nil on ordinary/unserved fixtures
@property(nonatomic, readonly) simd_float3 position;
@property(nonatomic, readonly) simd_float2 canopy;
@property(nonatomic, readonly) float yaw, scale;
@end

@interface LCCitySolid : NSObject
/// Explicit immutable compatibility/export snapshots. Native collision
/// readers use the survey's typed polygon view rather than allocating these.
@property(nonatomic, readonly) NSData *points, *ends;
@property(nonatomic, readonly) simd_float2 low, high;
@property(nonatomic, readonly) float bottom, top;
- (nullable instancetype)initWithPoints:(NSData *)points ends:(NSData *)ends bottom:(float)bottom top:(float)top;
- (BOOL)blocks:(simd_float2)point radius:(float)radius;
@end

@interface LCCityMap : NSObject <HCity>
@property(nonatomic, readonly) NSURL *directory;
@property(nonatomic, readonly) NSArray<NSURL *> *roots;
@property(nonatomic, readonly) NSArray<LCGarage *> *garages;
@property(nonatomic, readonly, nullable) NSDictionary *elevatedRail;
@property(nonatomic, readonly) NSArray<NSDictionary *> *signals;
@property(nonatomic, readonly) LCRegionalPlans *architecture;
@property(nonatomic, readonly) LCTrafficRules *traffic;
@property(nonatomic, readonly) LCSurveyGrid grid;
@property(nonatomic, readonly) NSArray<LCCitySolid *> *buildings, *railSupports;
@property(nonatomic, readonly) NSArray<LCFixture *> *fixtures;
+ (nullable instancetype)open:(NSURL *)directory roots:(NSArray<NSURL *> *)roots layout:(NSData *)layout error:(NSError **)error;
- (simd_int2)cell:(simd_float2)point;
- (nullable NSNumber *)deck:(simd_float2)point;
- (NSArray<LCFixture *> *)streetlightsForKey:(NSInteger)key;
- (nullable LCMesh *)terrainMesh:(NSInteger)key detail:(BOOL)detail error:(NSError **)error;
- (nullable LCMesh *)bridgeGeometry:(NSInteger)key;
- (nullable LCMesh *)landmarkBridgeGeometry:(NSInteger)key detail:(BOOL)detail;
- (NSData *)tunnelLightsNear:(simd_float3)eye;
- (NSArray<LCFixture *> *)fixturesForKey:(NSInteger)key;
- (LCSignalCycle)signalCycle:(NSInteger)index;
- (BOOL)canFlyAt:(simd_float2)point height:(float)height;
- (NSSet<NSNumber *> *)facadeCellsNear:(simd_float2)point radius:(float)radius;
- (nullable LCBuildingDamage *)damageForKey:(NSInteger)key;
- (nullable LCMesh *)debrisAt:(float)time;
@property(nonatomic, readonly) NSInteger windowHitCount;
- (LCWindowOwner)windowHitOwner:(NSInteger)index;
- (simd_float3)windowHitPoint:(NSInteger)index;
- (float)windowHitTime:(NSInteger)index;
@end

NS_ASSUME_NONNULL_END
