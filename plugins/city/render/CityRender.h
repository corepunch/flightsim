#pragma once
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#include "CityWeather.h"
#import "../native/CityNative.h"

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSColor LCPaint;
#else
#import <UIKit/UIKit.h>
typedef UIColor LCPaint;
#endif

LCPaint *LCCityPaint(uint32_t rgb, CGFloat alpha);
SCNMaterial *LCCityMaterial(uint32_t rgb, BOOL flat);
CGImageRef LCCityImageAtURL(NSURL *url, NSUInteger tilePixels) CF_RETURNS_RETAINED;
id LCCityImage(NSArray<NSURL *> *roots, NSString *path, NSUInteger tilePixels);
id LCCityTileSource(NSArray<NSURL *> *roots, NSString *path);
void LCSurfaceTile(SCNMaterial *material, simd_float2 metresPerUV);
NSArray<SCNGeometry *> *LCPropModels(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes);
NSArray<SCNGeometry *> *LCPropModelsOnDevice(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes,id<MTLDevice> device);
// Own one per presentation, on its scene thread, not per prop or per world file.
@interface LCStreetPropCatalog : NSObject
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots;
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots device:(id<MTLDevice>)device;
- (SCNGeometry *)geometryNamed:(NSString *)name;
- (void)setLampIntensity:(float)value;
@end
// A canopy calculation needs only the primary HPR vertex bounds.
float LCPropTop(NSArray<NSURL *> *roots,NSString *path);
float LCStreetTreeTop(NSArray<NSURL *> *roots,NSUInteger variant);
@interface LCPlantCatalog : NSObject
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots;
- (SCNGeometry *)plant:(NSUInteger)variant bush:(BOOL)bush;
- (SCNGeometry *)distantTree:(NSUInteger)variant;
- (void)setNight:(float)night;
@end
SCNGeometrySource *LCVertexAO(NSData *visibility);

@interface LCVehicleOcclusion : NSObject
- (SCNMaterial *)receiverForSurface:(SCNMaterial *)material;
- (void)bind:(NSMutableArray<SCNMaterial *> *)palette slots:(NSArray<NSNumber *> *)slots;
- (void)shadeRail:(NSData *)covers;
- (void)update:(NSData *)poses;
@end

static inline simd_float2 LCCeil2(simd_float2 v) { return (simd_float2){ceilf(v.x),ceilf(v.y)}; }
static inline simd_float4 LCFloor4(simd_float4 v) { return (simd_float4){floorf(v.x),floorf(v.y),floorf(v.z),floorf(v.w)}; }

@interface LCStreetFinishes : NSObject
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots low:(simd_float2)low landCover:(id)landCover;
- (SCNMaterial *)finish:(NSString *)name deck:(SCNMaterial *)deck cast:(SCNMaterial *)cast;
@end

SCNMaterial *LCArchitecturePhoto(NSString *name,BOOL tiled);
SCNMaterial *LCRoomMaterial(void);
SCNMaterial *LCParkingLetter(SCNMaterial *lettering);

@class LCCityMap;
// Only indexed access resolves a slot. Published geometry owns the result.
typedef SCNMaterial *(^LCMaterialRecipe)(NSArray<SCNMaterial *> *slots, NSUInteger index);
@interface LCMaterialSlots : NSArray<SCNMaterial *>
- (instancetype)initWithCount:(NSUInteger)count resolve:(LCMaterialRecipe)resolve;
// Resolve identity before construction so overlays can share a live copy
// even after its unlit source leaves the autorelease pool.
@property(nonatomic,copy) NSUInteger (^canonicalSlot)(NSUInteger index);
@property(nonatomic,copy) void (^didResolve)(SCNMaterial *material);
@end
LCMaterialSlots *LCCityPalette(LCCityMap *city,id landCover);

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
@class LCMeshBatch, LCGarage;

void LCRenderMember(LCMeshBatch *batch,simd_float3 a,simd_float3 b,float half,NSInteger slot,BOOL capped);

// MARK: - Signal presentation

@interface LCSignalRenderer : NSObject
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent street:(NSArray<SCNMaterial *> *)street device:(id<MTLDevice>)device;
- (void)update:(float)time;
- (void)setFogStart:(float)start end:(float)end exponent:(float)exponent;
@end

#ifdef LC_METAL_COOK
@class LCCityScenery, RCCookMaterials;

@interface LCSignalRenderer (LCMetalCook)
- (NSArray<SCNMaterial *> *)prepareForMetalCook;
@end
BOOL LCMetalCookSignalBank(SCNNode *node, uint32_t *junction, int8_t *stage);

@interface LCMetalSignalCook : NSObject
- (instancetype)initWithScenery:(LCCityScenery *)scenery materials:(RCCookMaterials *)materials;
- (void)recordNode:(SCNNode *)node item:(uint32_t)item;
- (void)writeToDirectory:(NSString *)directory;
@end
#endif

@interface LCCityScenery : NSObject <WorldRenderer>
@property(nonatomic,readonly) float viewDistance;
@property(nonatomic,readonly) LCSignalRenderer *signals;
@property(nonatomic,readonly) LCPlantCatalog *plants;
@property(nonatomic,readonly) LCStreetPropCatalog *streetProps;
@property(nonatomic,readonly) NSArray<SCNMaterial *> *palette;
@property(nonatomic,readonly) BOOL buildingsReady;
@property(nonatomic,readonly) LCVehicleOcclusion *vehicleOcclusion;
- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages;
- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages device:(id<MTLDevice>)device;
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

@class LCFixture;
NSString *LCStreetLampModel(LCFixture *fixture);
@interface LCStreetLighting : NSObject
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent props:(LCStreetPropCatalog *)props;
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
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette;
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette device:(id<MTLDevice>)device;
@end

// A pattern emits one sample of a track, support row or station. The
// compact view keeps ranges of samples and evaluates them on section load.
// A pattern must emit the same members on every invocation. Use the supplied
// builder and keep captures independent of the scene and assembly.
typedef void (^LCRailPattern)(LCRailSteelwork *steel,float sample);
@interface LCRailAssembly : NSObject
- (instancetype)initStreaming:(BOOL)streaming;
- (void)sweepFrom:(float)start to:(float)limit step:(float)step build:(LCRailPattern)pattern;
// Transfers the coverage and, in full view, the complete member list.
- (LCRailSteelwork *)finish;
- (void)mountAround:(simd_float2)eye distance:(float)distance parent:(SCNNode *)root
            palette:(NSArray<SCNMaterial *> *)palette device:(id<MTLDevice>)device;
@end

NSArray<SCNMaterial *> *LCRailPalette(NSArray<NSURL *> *roots,NSArray<SCNMaterial *> *city);
SCNMaterial *LCRailNameplate(NSString *name);
void LCRailStationBuild(NSDictionary *station,float height,LCRailSteelwork *steel,LCMeshBatch *signs);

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
- (instancetype)initWithSurvey:(NSDictionary *)survey roots:(NSArray<NSURL *> *)roots
                       palette:(NSArray<SCNMaterial *> *)palette art:(LCRailCoach *)art device:(id<MTLDevice>)device;
- (void)update:(float)time;
- (void)update:(float)time eye:(simd_float2)eye;
@end

void LCRailBuildSurvey(LCRailAssembly *assembly,NSDictionary *survey,NSArray<LCRailTrack *> *paths,SCNNode *parent);

// Palette-construction scope only. One native texture per exact quantized
// paint recipe; callers own separate mutable material-property wrappers.
@class LCPhotoRecord;
@interface LCNightWindowMasks : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
- (instancetype)initWithDevice:(id<MTLDevice>)device illuminated:(BOOL)illuminated;
- (SCNMaterialProperty *)propertyForRecord:(LCPhotoRecord *)record fittedGrid:(NSDictionary *)grid;
@end

// MARK: - City motion

@interface LCCityGarage (MotionCook)
- (SCNNode *)shutterNode;
@end

@interface LCElevatedRail (MotionCook)
- (LCRailCoachMotion)coachMotion;
- (void)enumerateCoachAnchors:(void (^)(SCNNode *body,SCNNode *frontTruck,SCNNode *rearTruck))visit;
@end

@protocol LCCityMotionSource <NSObject>
- (LCElevatedRail *)motionRail;
- (NSArray<LCCityGarage *> *)motionGarages;
@end

@interface LCMetalMotionCook : NSObject
- (instancetype)initWithPresentation:(id<HCityPresentation>)presentation city:(LCCityMap *)city;
- (BOOL)recordNode:(SCNNode *)node item:(uint32_t)index;
- (BOOL)writeToDirectory:(NSString *)directory;
@end

// MARK: - City daylight
// Lighting and weather are shared by the live renderer and the offline cooker.
@interface LCCityLighting : NSObject {
    SCNScene *_scene;
    SCNNode *_ambient,*_sun,*_fill;
    simd_float3 _horizonRGB,_overcastHorizonRGB;
    LCDayState _day;
    LCWeatherState _weather;
}
- (instancetype)initWithCity:(LCCityMap *)city scene:(SCNScene *)scene parent:(SCNNode *)parent
                    skyTile:(NSURL * __autoreleasing *)skyTile;
- (BOOL)updateClock:(float)time initial:(BOOL)initial;
@property(nonatomic,readonly) float nightLighting,viewDistance,shadowOpacity;
@property(nonatomic,readonly) simd_float3 shadowDirection;
@end

// MARK: - Offline city authoring
@interface LCCityAuthoring : LCCityLighting <HCityPresentation,LCCityMotionSource>
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent scene:(SCNScene *)scene
                  worldScene:(WorldScene *)worldScene gates:(NSArray<id<HCityGate>> *)gates;
@end
