#pragma once
#import "../native/CityNative.h"
#import "../../buildings/src/LCBuilding.h"

#include "CityGroundStorage.h"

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

typedef struct { NSInteger stages; float offset, clearance; } LCSignalCycle;
typedef NS_ENUM(NSInteger, LCSignalAspect) { LCSignalRed, LCSignalAmber, LCSignalGreen, LCSignalWalk };
LCSignalAspect LCSignalAspectAt(LCSignalCycle cycle, NSInteger stage, float time);
float LCSignalPeriod(LCSignalCycle cycle);
float LCSignalLimit(LCSignalCycle cycle, NSInteger stage, float stop, float front, float speed, float time);

@interface LCCitySolid : NSObject
/// Explicit immutable compatibility/export snapshots. Native collision
/// readers use the survey's typed polygon view rather than allocating these.
@property(nonatomic, readonly) NSData *points, *ends;
@property(nonatomic, readonly) simd_float2 low, high;
@property(nonatomic, readonly) float bottom, top;
- (nullable instancetype)initWithPoints:(NSData *)points ends:(NSData *)ends bottom:(float)bottom top:(float)top;
- (BOOL)blocks:(simd_float2)point radius:(float)radius;
@end

// The renderer and the walking contact use the same station fits and rise.
#define LCRailMezzanine 4.66f
#define LCRailStreetBase .13f
enum { LCRailStreetSteps = 24 };
NSDictionary * _Nullable LCRailStationAccess(NSDictionary *station,float height);
@interface LCRailWalkway : NSObject
@property(nonatomic,readonly) simd_float2 low,high;
- (nullable instancetype)initWithStation:(NSDictionary *)station height:(float)height;
// NAN means no supported contact. Ground-level transit can pass under
// high landings, but cannot select them without walking a connected step.
- (float)floorAt:(simd_float2)point ground:(float)ground reference:(float)reference radius:(float)radius;
@end

@class LCTrafficRules;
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

typedef struct { NSData *__unsafe_unretained data; const uint8_t *bytes; NSUInteger offset, length; BOOL failed; } LCCityReader;
static inline LCCityReader LCCityRead(NSData *data) {
    return (LCCityReader){data, data.bytes, 0, data.length, NO};
}
static inline const void * _Nullable LCCityTake(LCCityReader *r, NSUInteger length) {
    if (r->failed || length > r->length - r->offset) { r->failed = YES; return NULL; }
    const void *bytes = r->bytes + r->offset;
    r->offset += length;
    return bytes;
}
#define LC_CITY_READ(name, type) \
    static inline type LCCity##name(LCCityReader *r) { \
        type value = 0; const void *bytes = LCCityTake(r, sizeof(value)); \
        if (bytes) memcpy(&value, bytes, sizeof(value)); \
        return value; \
    }
LC_CITY_READ(Byte, uint8_t)
LC_CITY_READ(Short, uint16_t)
LC_CITY_READ(Word, uint32_t)
LC_CITY_READ(Float, float)
#undef LC_CITY_READ
static inline simd_float2 LCCityPoint(LCCityReader *r) {
    float x = LCCityFloat(r), z = LCCityFloat(r);
    return (simd_float2){x, z};
}
static inline simd_float2 LCXZ(simd_float3 v) { return (simd_float2){v.x,v.z}; }
static inline float LCCross2(simd_float2 a, simd_float2 b) { return a.x*b.y-a.y*b.x; }
static inline BOOL LCInside(simd_float2 point, simd_float2 low, simd_float2 high) {
    return point.x >= low.x && point.x <= high.x && point.y >= low.y && point.y <= high.y;
}
static inline BOOL LCCityCorrupt(NSError * _Nullable * _Nullable error) {
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
    return NO;
}

typedef struct { simd_float3 a, b, c; } LCCityTriangle;
static inline float LCTriangleHeight(LCCityTriangle face, simd_float2 point) {
    simd_float2 u = LCXZ(face.b-face.a), v = LCXZ(face.c-face.a), d = point-LCXZ(face.a);
    float det = LCCross2(u,v);
    if (fabsf(det) <= 0.000001f) return NAN;
    float s = LCCross2(d,v)/det, t = LCCross2(u,d)/det;
    if (s < -0.00001f || t < -0.00001f || s+t > 1.00001f) return NAN;
    return face.a.y+(face.b.y-face.a.y)*s+(face.c.y-face.a.y)*t;
}

@class LCRoadSign;
@interface LCTerrainPlan : NSObject
@property(nonatomic, readonly) simd_float2 low, high;
@property(nonatomic, readonly) LCSurveyGrid grid;
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (simd_int2)cell:(simd_float2)point;
- (float)relief:(simd_float2)point;
- (float)bed:(simd_float2)point;
- (nullable NSNumber *)playableGroundAt:(simd_float2)point;
- (NSArray<LCRoadSign *> *)signsForKey:(NSInteger)key;
- (nullable LCMesh *)mesh:(NSInteger)key detail:(BOOL)detail error:(NSError **)error;
@end

/// Visual continuation of open water on the map perimeter. Never fed to collision.
LCMesh * _Nullable LCCoastHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high);
/// Visual continuation of the surveyed dry edge; never used by collision.
LCMesh * _Nullable LCLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high);
NSDictionary * _Nullable LCIndustrialHorizonRecipe(id _Nullable data,simd_float2 low,simd_float2 high);
LCMesh * _Nullable LCIndustrialLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high,NSDictionary * _Nullable recipe);
LCMesh * _Nullable LCIndustrialHorizonBuildings(LCMesh *terrain,simd_float2 low,simd_float2 high,NSDictionary * _Nullable recipe);
/// Optional visual-only dry residential landscape, no ground/collision records.
NSDictionary * _Nullable LCWoodlandHorizonRecipe(id _Nullable data,simd_float2 low,simd_float2 high);
LCMesh * _Nullable LCWoodlandLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high,NSDictionary * _Nullable industrial,NSDictionary * _Nullable woodland);
NSArray<NSArray<NSNumber *> *> *LCWoodlandHorizonTrees(LCMesh *terrain,LCMesh * _Nullable land,simd_float2 low,simd_float2 high,NSDictionary * _Nullable recipe);

static inline float LCJSONFloat(id _Nullable value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        ? [value floatValue] : NAN;
}
static inline BOOL LCJSONPoint(id _Nullable value, simd_float2 *point) {
    if (![value isKindOfClass:NSArray.class] || [value count]!=2) return NO;
    *point = (simd_float2){LCJSONFloat(value[0]),LCJSONFloat(value[1])};
    return isfinite(point->x) && isfinite(point->y);
}
id _Nullable LCReadCityJSON(NSURL *directory, NSString *name, NSError * _Nullable * _Nullable error);
@interface LCCityNavigation : NSObject <HNavigation>
- (nullable instancetype)initWithJSON:(id)json limit:(simd_float2)limit error:(NSError **)error;
@end

@interface LCCityRoutes : NSObject
@property(nonatomic, readonly) NSArray<NSArray<NSValue *> *> *flows, *walks;
@property(nonatomic,readonly,nullable) id<HNavigation> navigation;
@property(nonatomic, readonly, nullable) NSDictionary *pedestrianNetwork;
@property(nonatomic, readonly) NSInteger throughCount;
@property(nonatomic, readonly, nullable) NSDictionary *vehicleTrips;
// Pre-fit optional curb geometry on existing directed ground flows; never a spawn.
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *serviceBays;
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *busServices;
@property(nonatomic, readonly, nullable) NSDictionary *yardService;
@property(nonatomic, readonly) NSArray<NSDictionary *> *signals;
@property(nonatomic, readonly) NSArray<NSValue *> *parked;
@property(nonatomic, readonly, nullable) NSArray<NSString *> *parkedModels;
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *fittedParking;
- (nullable instancetype)initWithDirectory:(NSURL *)directory limit:(simd_float2)limit error:(NSError **)error;
- (float)speed:(NSInteger)flow;
- (float)spacing:(NSInteger)flow;
- (nullable NSArray<NSNumber *> *)spawns:(NSInteger)flow;
@property(nonatomic, readonly) BOOL hasGradeTraffic;
- (nullable NSData *)heights:(NSInteger)flow;
- (nullable NSData *)speedProfile:(NSInteger)flow;
- (nullable NSIndexSet *)yieldSegments:(NSInteger)flow;
- (nullable NSData *)yieldScopes:(NSInteger)flow; // packed LCYieldScope array
- (nullable id<HSignal>)crossing:(NSInteger)walk;
- (LCSignalCycle)cycle:(NSInteger)signal;
- (float)forecastTravelForFlow:(NSInteger)flow fromStation:(float)at distance:(float)distance frontLead:(float)lead cruise:(float)cruise time:(float)time;
- (nullable NSNumber *)limitForFlow:(NSInteger)flow segment:(NSInteger)segment frontOffset:(float)offset speed:(float)speed time:(float)time;
@end

// Reserved city material holes: keep all existing palette indices stable.
enum { LCMeshManholeA=74, LCMeshManholeB=76, LCMeshStormDrain=77, LCMeshCourtTape=83,
       LCMeshYardRepair=84, LCMeshYardDust=85, LCMeshYardWhitePaint=86, LCMeshYardYellowPaint=87 };
static inline BOOL LCRoadStampIsHardware(NSInteger slot) {
    return slot==LCMeshManholeA || slot==LCMeshManholeB || slot==LCMeshStormDrain;
}
static inline BOOL LCRoadStampIsYard(NSInteger slot) { return slot>=LCMeshYardRepair && slot<=LCMeshYardYellowPaint; }
static inline BOOL LCRoadStampIsRepair(NSInteger slot) { return slot==46 || slot==LCMeshYardRepair; }
typedef struct { simd_float2 center,u,v,low,high; uint8_t slot; } LCRoadStamp;
static inline BOOL LCRoadStampApplies(uint8_t slot) { return slot == 1; }
static inline BOOL LCRoadStampAppliesTo(uint8_t detail,uint8_t surface) {
    // Yard-only packed details cannot become a public road or hardware
    // stamp. Likewise, old road film never expands onto a private lot.
    if(!LCRoadStampIsYard(detail))return LCRoadStampApplies(surface);
    if(detail==LCMeshYardRepair)return surface==LCMeshAsphaltLot;
    return surface==LCMeshAsphaltLot || surface==LCMeshGroundConcrete;
}
BOOL LCRoadStampRead(LCCityReader *reader, LCRoadStamp *stamp);
BOOL LCRoadStampDecode(NSData *data, LCRoadStamp *stamp);
void LCRoadStampDraw(LCRoadStamp stamp, LCCityTriangle triangle, LCMeshBatch *batch, float (^light)(simd_float2));
// A cooked cable joins the actual transformer pole insulators.
typedef struct { simd_float3 a,b; } LCUtilityCable;
float LCUtilitySag(float horizontal);
simd_float3 LCUtilityPoint(LCUtilityCable cable,float t);
void LCUtilityDraw(LCMeshBatch *batch,LCUtilityCable cable);
void LCCityMember(LCMeshBatch *batch, simd_float3 a, simd_float3 b, float half, int slot, BOOL capped);
// Reuse the native road-glyph atlas on fixed architectural sign panels.
void LCRoadLabel(LCMeshBatch *batch,simd_float3 center,simd_float3 right,simd_float3 normal,
                 NSString *line,float width,float height);

// MARK: - Transport structures
// Deck coordinates are metres on the surveyed straight, level carriageway.
// Tower fractions (0..1) identify the two main cable saddles along its axis.
typedef struct {
    simd_float2 start,end;
    float deckLevel,width,towerNear,towerFar,foundation;
} LCSuspensionBridge;
typedef struct {
    simd_float2 center,along,right;
    float halfAlong,halfAcross,bottom,top;
} LCSuspensionSolid;
// Sign gantries use the same oriented infrastructure collision boxes.
typedef LCSuspensionSolid LCTransportSolid;
@interface LCWayfinding : NSObject
@property(nonatomic,readonly) simd_float3 center;
@property(nonatomic,readonly) simd_float2 travel;
@property(nonatomic,readonly) float width,offset;
@property(nonatomic,readonly) NSArray<NSNumber *> *bases;
+ (nullable instancetype)read:(id)record;
- (void)draw:(LCMeshBatch *)batch;
- (void)solids:(void (^)(LCTransportSolid solid))emit;
@end
NSData * _Nullable LCWayfindingPaintRead(id record);
void LCWayfindingPaintDraw(LCMeshBatch *batch,NSData *faces);

BOOL LCSuspensionValid(LCSuspensionBridge bridge);
float LCSuspensionHeight(LCSuspensionBridge bridge);
// Foundation, shaft, overhead arch and anchor bounds keep the road clear.
void LCSuspensionSolids(LCSuspensionBridge bridge,void (^add)(LCSuspensionSolid));
// Every piece belongs to exactly one streamed cell; negative key draws all.
void LCSuspensionDraw(LCMeshBatch *batch,LCSuspensionBridge bridge,NSInteger key,
                      NSInteger (^ _Nullable keyAt)(simd_float2),BOOL detail);
// Fascia and service trim only; the survey owns the cut, deck and clearance.
void LCTunnelPortalDraw(LCMeshBatch *batch,simd_float3 mouth,simd_float2 inward,
                        float width,float clearance,NSString * _Nullable name);
void LCTunnelWallDetails(LCMeshBatch *batch,simd_float3 startFloor,simd_float3 endFloor,
                         simd_float2 startRight,simd_float2 endRight,float width,float clearance,float distance);

@interface LCRoadFace : NSObject
@property(nonatomic, readonly) simd_float2 target;
@property(nonatomic, readonly) simd_float3 right, normal;
@property(nonatomic, readonly) NSInteger kind, sections;
@property(nonatomic, readonly) NSString *label;
@property(nonatomic, readonly) float height;
+ (nullable instancetype)read:(LCCityReader *)reader pole:(simd_float2)pole extended:(BOOL)extended reach:(float)reach;
+ (instancetype)signalAt:(simd_float2)position travel:(simd_float2)travel stage:(NSInteger)stage;
- (LCRoadFace *)alignedWith:(simd_float2)arm;
- (void)draw:(LCMeshBatch *)batch center:(simd_float3)center maxWidth:(float)maxWidth;
@end

@interface LCRoadSign : NSObject
@property(nonatomic, readonly) simd_float3 base;
@property(nonatomic, readonly, nullable) LCRoadFace *streetlight;
+ (nullable instancetype)read:(LCCityReader *)reader extended:(BOOL)extended;
- (void)draw:(LCMeshBatch *)batch;
@end

typedef struct { LCCityTriangle triangle; uint8_t slot; } LCGroundFace;
// Synchronous read-only view. A cooked tile holds only packed faces; geometry
// tools may still provide arbitrary, non-grid native triangles without loss.
typedef struct {
    const LCGroundFace * _Nullable native;
    const LCGroundCellFace * _Nullable packed;
    NSUInteger count;
    simd_float2 origin;
} LCGroundFaceView;
static inline LCGroundFaceView LCGroundNativeView(NSData *data) {
    return (LCGroundFaceView){.native=data.bytes,.count=data.length/sizeof(LCGroundFace)};
}
static inline simd_float3 LCGroundCellPosition(LCGroundCellPoint p,simd_float2 o) {
    return (simd_float3){LCGroundCellAxis(p.x,o.x),p.y,LCGroundCellAxis(p.z,o.y)};
}
static inline LCCityTriangle LCGroundCellTriangle(const LCGroundCellFace *f,simd_float2 o) {
    return (LCCityTriangle){LCGroundCellPosition(f->p[0],o),LCGroundCellPosition(f->p[1],o),LCGroundCellPosition(f->p[2],o)};
}
static inline uint8_t LCGroundViewSlot(LCGroundFaceView v,NSUInteger i) {
    return v.packed?v.packed[i].slot:v.native[i].slot;
}
static inline LCCityTriangle LCGroundViewTriangle(LCGroundFaceView v,NSUInteger i) {
    return v.packed?LCGroundCellTriangle(v.packed+i,v.origin):v.native[i].triangle;
}
typedef struct { simd_float3 start,end; } LCCurbEdge;
typedef struct { simd_float2 start, delta, across, sidewalks; float scale, lanes; BOOL aisle; } LCRoadAxis;
BOOL LCRoadAxisRead(LCCityReader *reader, BOOL hasSidewalks, LCRoadAxis *axis);
BOOL LCRoadAxisDecode(NSData *data, BOOL hasSidewalks, LCRoadAxis *axis);
float LCRoadAxisStation(LCRoadAxis axis, simd_float2 point);
float LCRoadAxisLateral(LCRoadAxis axis, simd_float2 point);
float LCRoadAxisWalkWidth(LCRoadAxis axis, simd_float2 point);
simd_float2 LCRoadAxisWalk(LCRoadAxis axis, simd_float2 point);
simd_float2 LCRoadStripHeading(simd_float2 delta);
BOOL LCTerrainRaised(uint8_t slot);
BOOL LCFootwaySlot(uint8_t slot);
void LCTerrainWalkVertex(LCMeshBatch *batch, simd_float3 point, simd_float3 normal, simd_float2 uv,
                         float light, float lawn, float verge, float width);

@interface LCCurbEdges : NSObject
@property(nonatomic, readonly) NSData *edges;
- (void)addFrom:(simd_float3)a to:(simd_float3)b origin:(simd_float2)origin;
/// The raised/unraised boundary. A grid edge and the shorter contour
/// edges that share it cancel, so a curb is not drawn through the pavement.
+ (NSData *)boundaryFromRaisedFaces:(NSData *)faces origin:(simd_float2)origin;
+ (NSData *)boundaryFromRaisedView:(LCGroundFaceView)faces origin:(simd_float2)origin;
@end

@interface LCFootwayEdges : NSObject
- (instancetype)initWithFaces:(NSData *)faces trails:(nullable NSIndexSet *)trails useCurbs:(BOOL)useCurbs;
- (instancetype)initWithFaceView:(LCGroundFaceView)faces trails:(nullable NSIndexSet *)trails useCurbs:(BOOL)useCurbs;
+ (NSIndexSet *)trailsInFaces:(NSData *)faces inRoad:(BOOL (^)(simd_float2))inRoad;
+ (NSIndexSet *)trailsInFaceView:(LCGroundFaceView)faces inRoad:(BOOL (^)(simd_float2))inRoad;
- (BOOL)bordersGroundFrom:(simd_float2)a to:(simd_float2)b;
- (BOOL)bordersPathFrom:(simd_float2)a to:(simd_float2)b;
- (simd_float2)depths:(simd_float2)p onVerge:(BOOL)onVerge;
- (BOOL)curbAt:(simd_float2)p origin:(simd_float2 *)origin heading:(simd_float2 *)heading;
- (void)draw:(LCCityTriangle)triangle emit:(void (^)(simd_float3,simd_float3,simd_float3))emit;
@end

typedef struct { simd_float3 point; float u; } LCTrailVertex;
simd_float2 LCTrailUV(LCTrailVertex vertex, simd_float2 heading);
@interface LCTrailStrip : NSObject
- (instancetype)initWithBanks:(LCFootwayEdges *)banks;
- (void)draw:(LCCityTriangle)triangle emit:(void (^)(LCTrailVertex,LCTrailVertex,LCTrailVertex,simd_float2,BOOL))emit;
@end

typedef struct {
    simd_float2 center, tangent;
    float halfWidth;
    int8_t direction;
    uint8_t limit, lanes;
    BOOL restricted;
    uint16_t nameIndex;
    float level; // NAN in legacy TRF2 samples
} LCTrafficSample;
static inline BOOL LCTrafficWrongWay(LCTrafficSample sample, simd_float2 velocity) {
    return sample.direction*simd_dot(velocity,sample.tangent)<-1;
}
@interface LCTrafficRules : NSObject
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (BOOL)roadAt:(simd_float2)point heading:(simd_float2)heading sample:(LCTrafficSample *)sample;
- (BOOL)roadAt:(simd_float2)point heading:(simd_float2)heading level:(float)level sample:(LCTrafficSample *)sample;
- (NSString *)nameForSample:(LCTrafficSample)sample;
@end

NS_ASSUME_NONNULL_END
