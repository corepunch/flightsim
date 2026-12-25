#pragma once
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#include "CityWeather.h"

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSColor LCPaint;
#else
#import <UIKit/UIKit.h>
typedef UIColor LCPaint;
#endif

typedef struct { simd_float2 center, along, half; float underside; } LCRailCover;
typedef struct { simd_float4x4 pose; simd_float3 center; simd_float2 extent; } LCShadePan;

LCPaint *LCCityPaint(uint32_t rgb, CGFloat alpha);
SCNMaterial *LCCityMaterial(uint32_t rgb, BOOL flat);
CGImageRef LCCityImageAtURL(NSURL *url, NSUInteger tilePixels) CF_RETURNS_RETAINED;
id LCCityImage(NSArray<NSURL *> *roots, NSString *path, NSUInteger tilePixels);
void LCSurfaceTile(SCNMaterial *material, simd_float2 metresPerUV);
NSArray<SCNGeometry *> *LCPropModels(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes);
SCNGeometry *LCStreetProp(NSArray<NSURL *> *roots,NSString *name);
SCNGeometry *LCStreetTree(NSArray<NSURL *> *roots,NSUInteger variant);
SCNGeometry *LCStreetBush(NSArray<NSURL *> *roots,NSUInteger variant);
SCNGeometrySource *LCVertexAO(NSData *visibility);

@interface LCRailClearance : NSObject
- (instancetype)initWithCovers:(NSData *)covers;
- (simd_float3)fit:(simd_float3)focus boom:(simd_float3)boom;
@end

@interface LCVehicleOcclusion : NSObject
- (void)bind:(NSMutableArray<SCNMaterial *> *)palette slots:(NSArray<NSNumber *> *)slots;
- (void)shadeRail:(NSData *)covers;
- (void)update:(NSData *)poses;
@end

static inline simd_float2 LCFloor2(simd_float2 v) { return (simd_float2){floorf(v.x),floorf(v.y)}; }
static inline simd_float2 LCCeil2(simd_float2 v) { return (simd_float2){ceilf(v.x),ceilf(v.y)}; }
static inline simd_float4 LCFloor4(simd_float4 v) { return (simd_float4){floorf(v.x),floorf(v.y),floorf(v.z),floorf(v.w)}; }

NSDictionary<NSString *,SCNMaterial *> *LCStreetMaterials(NSArray<NSURL *> *roots,simd_float2 low,id landCover,
                                                            SCNMaterial *deck,SCNMaterial *cast);

SCNMaterial *LCArchitecturePhoto(NSString *name,BOOL tiled);
SCNMaterial *LCRoomMaterial(void);
SCNMaterial *LCParkingLetter(SCNMaterial *lettering);

@class LCCityMap;
NSMutableArray<SCNMaterial *> *LCCityPalette(LCCityMap *city,id landCover);

#import "../native/CityNative.h"

typedef float (^LCPanelShade)(simd_float3 point,simd_float3 normal);
@interface LCGaragePanelMesh : NSObject
- (instancetype)initWithStep:(float)step shade:(LCPanelShade)shade;
- (void)panel:(simd_float3)origin across:(simd_float3)across up:(simd_float3)up material:(SCNMaterial *)material;
- (void)box:(simd_float3)center size:(simd_float3)size surfaces:(NSArray<SCNMaterial *> *)surfaces exteriorHalfWidth:(float)width;
- (SCNNode *)node;
@end

@class LCGarage;
@interface LCCityGarage : NSObject
@property(nonatomic,readonly) SCNNode *root;
- (instancetype)initWithBay:(LCGarage *)bay gate:(id<HCityGate>)gate parkingLetter:(SCNMaterial *)letter;
- (void)updateEye:(simd_float3)eye;
@end

#import "../../../sources/world/World.h"
@class LCMeshBatch, LCMesh, LCGarage;

static inline simd_float3 LCAtHeight(simd_float2 p,float y) { return (simd_float3){p.x,y,p.y}; }
static inline simd_float2 LCJSONRenderPoint(NSArray *p) { return (simd_float2){[p[0] floatValue],[p[1] floatValue]}; }
void LCRenderMember(LCMeshBatch *batch,simd_float3 a,simd_float3 b,float half,NSInteger slot,BOOL capped);

// Physical map/collision does not use this visual demand window. Base and
// detail are the existing scene rings; prefetch is their one-cell halo.
typedef NS_OPTIONS(uint8_t, LCCityStreamDemand) {
    LCStreamBase=1, LCStreamDetail=2, LCStreamPrefetchBase=4, LCStreamPrefetchDetail=8,
};
static inline LCCityStreamDemand LCCityStreamDemandAt(simd_int2 offset) {
    simd_float2 d=__builtin_convertvector(offset,simd_float2);
    float radius=simd_length_squared(d);
    float next=simd_length_squared(simd_max((simd_float2){0},simd_abs(d)-1));
    if(radius>43) return next<=43 ? LCStreamPrefetchBase : 0;
    if(radius<=8) return LCStreamBase|LCStreamDetail;
    return LCStreamBase|(next<=8 ? LCStreamPrefetchDetail : 0);
}

@interface LCCityScenery : NSObject <WorldRenderer>
@property(nonatomic,readonly) NSArray<SCNMaterial *> *palette;
@property(nonatomic,readonly) BOOL buildingsReady;
@property(nonatomic,readonly) LCVehicleOcclusion *vehicleOcclusion;
- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages;
- (void)updateSignals:(float)time;
- (void)updateNight:(float)street reflection:(float)reflection windows:(float)windows;
@end

// MARK: - Time of day
typedef struct { simd_float3 scale,horizonLift; } LCSkyGrade;
typedef struct {
    float hour,ambient,sun,fill,street,reflection,windows;
    simd_float3 ambientColor,sunColor,fillColor;
    LCSkyGrade sky;
    float fogStart,fogEnd,fogExponent,sunPitch,sunYaw,fillYaw;
} LCDayState;
LCDayState LCCityDayState(float hour);
LCDayState LCCityWeatherDayState(LCDayState day,LCWeatherState weather);
simd_float3 LCGradeSkyColor(LCSkyGrade grade,simd_float3 rgb,float horizonWeight);

// Retains the actual photographed panoramas. Blend/grade steps are small,
// coalesced and computed off the renderer thread; clear day remains original.
// Returned appearance is the one actually installed so fog/lighting follows
// the photograph, not an asynchronous request still being built.
typedef struct { LCSkyGrade grade; LCWeatherState weather; } LCSkyAppearance;

// Prepared display-referred RGBA8 panorama. The CGImage and weather blend
// source share the same immutable bytes; this owner never resamples or
// duplicates them. The generic photo initializer below remains available to
// callers that already own an arbitrary CGImage.
@interface LCPreparedSkyRaster : NSObject
@property(nonatomic,readonly) NSData *pixels;
@property(nonatomic,readonly) id image;
@property(nonatomic,readonly) size_t width,height;
- (instancetype)initWithRGBA:(NSData *)pixels width:(size_t)width height:(size_t)height;
@end
LCPreparedSkyRaster *LCCityPrepareSky(CGImageRef upper,BOOL clearStyle,LCPaint **horizonColor,simd_float3 *horizonRGB);

@interface LCPhotoSky : NSObject
- (instancetype)initWithPhoto:(CGImageRef)photo;
- (instancetype)initWithPhoto:(CGImageRef)photo overcast:(CGImageRef)overcast;
- (instancetype)initWithRaster:(LCPreparedSkyRaster *)clear overcast:(LCPreparedSkyRaster *)overcast;
- (LCSkyAppearance)applyAppearance:(LCSkyAppearance)appearance toScene:(SCNScene *)scene initial:(BOOL)initial;
- (LCSkyGrade)apply:(LCSkyGrade)grade toScene:(SCNScene *)scene initial:(BOOL)initial;
@end

@class LCFixture;
NSString *LCStreetLampModel(LCFixture *fixture);
@interface LCStreetLighting : NSObject
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent;
- (void)updateEye:(simd_float3)eye time:(float)time strength:(float)strength;
@end

NSArray<SCNMaterial *> *LCBuildingLightPalette(NSArray<SCNMaterial *> *materials,LCCityMap *city);

typedef NS_ENUM(NSInteger,LCRailFinish) {
    LCRailSleeper,LCRailConcrete,LCRailGirder,LCRailGreen,LCRailCream,LCRailRoof,LCRailBoards,
    LCRailTactile,LCRailTile,LCRailWall,LCRailDiffuser,LCRailTread
};
@interface LCRailSteelwork : NSObject
@property(nonatomic,readonly) NSData *covers;
- (void)repeat:(NSUInteger)count translation:(simd_float3)translation build:(void (^)(void))build;
- (void)box:(simd_float3)center along:(simd_float3)forward size:(simd_float3)size
       slot:(LCRailFinish)slot divisions:(simd_int3)divisions capped:(BOOL)capped overhead:(BOOL)overhead;
- (void)beam:(simd_float3)a to:(simd_float3)b width:(float)width depth:(float)depth
        slot:(LCRailFinish)slot segments:(int)segments capped:(BOOL)capped overhead:(BOOL)overhead;
- (void)strip:(simd_float3)a to:(simd_float3)b startAcross:(simd_float3)startAcross endAcross:(simd_float3)endAcross
        width:(float)width depth:(float)depth overhead:(BOOL)overhead;
- (void)visitSections:(void (NS_NOESCAPE ^)(int64_t key,LCMesh *mesh))visit;
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette;
@end

NSArray<SCNMaterial *> *LCRailPalette(NSArray<NSURL *> *roots,NSArray<SCNMaterial *> *city);
SCNMaterial *LCRailNameplate(NSString *name);
void LCRailStationBuild(NSDictionary *station,float height,LCRailSteelwork *steel,LCMeshBatch *signs);
@class LCRailTrack;
// The offline cook and live reference must use exactly the same geometry producer.
LCRailSteelwork *LCRailBuildStatic(NSDictionary *survey,NSArray<LCRailTrack *> *paths,
    void (NS_NOESCAPE ^sign)(NSString *name, LCMesh *mesh));

@interface LCRailCoach : NSObject
@property(nonatomic,readonly) float pitch, axleSpacing, halfGauge, firstBogie, lastBogie;
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots error:(NSError **)error;
- (SCNNode *)mountWithTrucks:(NSArray<SCNNode *> **)trucks;
@end

@interface LCElevatedRail : NSObject
@property(nonatomic,readonly) SCNNode *root;
@property(nonatomic,readonly) NSData *covers;
@property(nonatomic,readonly) LCRailClearance *cameraClearance;
- (instancetype)initWithSurvey:(NSDictionary *)survey roots:(NSArray<NSURL *> *)roots
                       palette:(NSArray<SCNMaterial *> *)palette art:(LCRailCoach *)art;
// Disposable QA injection: only the final immutable visual section provider differs.
- (instancetype)initWithSurvey:(NSDictionary *)survey roots:(NSArray<NSURL *> *)roots
                       palette:(NSArray<SCNMaterial *> *)palette art:(LCRailCoach *)art
                    staticNode:(SCNNode *(NS_NOESCAPE ^)(LCRailSteelwork *,NSArray<SCNMaterial *> *))makeStatic;
- (void)update:(float)time;
@end

typedef struct { simd_float2 center,travel; } RailTruckPose;

@interface LCRailTrack : NSObject
@property(nonatomic,readonly) NSData *pointsData,*stationData;
@property(nonatomic,readonly) float length;
- (instancetype)initWithPoints:(NSArray *)points halfGauge:(float)halfGauge;
- (simd_float2)point:(float)station;
- (simd_float2)head:(float)station side:(int)side;
- (RailTruckPose)truck:(float)station axleSpacing:(float)spacing;
@end
