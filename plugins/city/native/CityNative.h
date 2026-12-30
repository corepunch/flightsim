#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct { simd_float4x4 pose; simd_float3 center; simd_float2 extent; } LCShadePan;

// MARK: - Shared simulation day clock
// Presentation and gameplay sample the same immutable settings using only
// simulation elapsed time; a review's fixed-hour override affects both.
typedef struct { double daySeconds; float initialHour,fixedHour; } HCityClock;
HCityClock HCityClockForRoots(NSArray<NSURL *> *roots);
float HCityClockHour(HCityClock clock,double simulationSeconds);
float LCCityHour(double simulationSeconds,double daySeconds,float initialHour);

// The same public designation goes on the original coach and its fitted stop board.
NS_INLINE NSString *LCCityServiceNumber(NSString *identifier) {
    if(identifier.length==1 && [identifier rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location==NSNotFound)
        return [@"0" stringByAppendingString:identifier];
    return identifier;
}

// MARK: - Traffic conflicts

typedef struct {
    NSUInteger first, second;
} LCTrafficConflict;

// Finds the sample pair below the given distance with the lowest sum of
// indices plus weighted squared separation. The preferred lane breaks ties.
BOOL LCTrafficFindConflict(const simd_float2 *a, NSUInteger aCount,
                           const simd_float2 *b, NSUInteger bCount, float distance,
                           float separationWeight, BOOL preferEarlierA, LCTrafficConflict *conflict);
// Ignore projected crossings between physically separated road surfaces.
BOOL LCTrafficFindConflictAtGrade(const simd_float2 *a, const float * _Nullable ay, NSUInteger aCount,
                                  const simd_float2 *b, const float * _Nullable by, NSUInteger bCount,
                                  float distance, float separationWeight, BOOL preferEarlierA, LCTrafficConflict *conflict);

// Supplemental right-of-way only when the predicted opposing crossing is on the
// surveyed lane. Existing on-ramps retain their unconditional yield semantics.
typedef struct {
    NSUInteger start, end;
    simd_float2 point, direction;
    float along, across;
} LCYieldScope;

// MARK: - Road guidance

// A road route for display, not a steering trajectory or a quest event.
// points contains native simd_float3 (x, elevation, z), exactly along the
// snapped, directed road graph. Access gaps are never rendered as road.
@interface HNavigationRoute : NSObject
@property(nonatomic,readonly) NSData *points;
@property(nonatomic,readonly) float metres, seconds, startAccess, goalAccess;
@property(nonatomic,readonly) float goalLevelDelta; // snapped road elevation minus requested level
@property(nonatomic,readonly) NSString *road;
@end
@protocol HNavigation <NSObject>
@property(nonatomic,readonly) NSArray<NSDictionary *> *districts; // {name,bounds:[x,z,x,z]}
- (nullable NSString *)districtAt:(simd_float2)point;
- (nullable HNavigationRoute *)routeFrom:(simd_float3)start yaw:(nullable NSNumber *)yaw to:(simd_float3)destination allowOtherDestinationLevel:(BOOL)allowOtherLevel;
@end

// MARK: - City queries

// Native clients see only points, paths and queries. The survey and indexes
// stay in the city plugin, shared with the authoring tools.
typedef struct { float x,y; } HRoutePoint;
static inline NSValue *HBox(simd_float2 p) {
    HRoutePoint value = {p.x,p.y};
    return [NSValue valueWithBytes:&value objCType:@encode(HRoutePoint)];
}
static inline simd_float2 HVec(NSValue *box) {
    HRoutePoint value = {0};
    [box getValue:&value size:sizeof(value)];
    return (simd_float2){value.x,value.y};
}
// Immutable surveyed route points. Retain one native float2 stream, not a
// pointer array of individually boxed coordinates. Existing NSArray clients
// can still request NSValue objects explicitly; simulation uses typed reads.
@interface HRoutePointPath : NSArray<NSValue *>
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (nullable instancetype)initWithPointData:(NSData *)data;
/// Point (not byte) range in a shared immutable native float2 store.
- (nullable instancetype)initWithPointStorage:(NSData *)storage range:(NSRange)range;
@property(nonatomic, readonly) NSData *pointStorage;
@property(nonatomic, readonly) NSRange pointRange;
- (simd_float2)pointAtIndex:(NSUInteger)index;
/// Explicit compatibility snapshot for a legacy mutable/actor-owned route.
/// Do not cache this on the surveyed path or use it for point queries.
- (NSArray<NSValue *> *)boxedPoints;
@end
static inline simd_float2 HRoutePointAt(NSArray<NSValue *> *path,NSUInteger index) {
    if ([path isKindOfClass:HRoutePointPath.class]) return [(HRoutePointPath *)path pointAtIndex:index];
    return HVec(path[index]);
}
typedef struct { simd_float2 center, half; float yaw; } HBarrier;
static inline NSValue *HBarrierValue(HBarrier b) {
    float fields[5] = {b.center.x,b.center.y,b.half.x,b.half.y,b.yaw};
    return [NSValue valueWithBytes:fields objCType:@encode(float[5])];
}
static inline HBarrier HBarrierUnbox(NSValue *box) {
    float f[5];
    [box getValue:f size:sizeof(f)];
    return (HBarrier){{f[0],f[1]},{f[2],f[3]},f[4]};
}
@protocol HCityGate <NSObject>
@property(nonatomic,readonly) float floor, lift;
@end
@protocol HSignal <NSObject>
- (BOOL)allowsWalkingAt:(float)time;
@optional
// Earliest legal entry at or after this simulation time (not time to clear).
- (float)nextWalkingTimeAt:(float)time;
@end
// An actual painted, unsignalized crossing on native ground or a local deck. The
// native map validates the exact lane stop point and the actual paint span;
// the game supplies live pedestrian occupancy, never a fake signal clock.
@interface LCLocalZebraApproach : NSObject
@property(nonatomic,readonly) NSInteger flow,stopSegment;
@property(nonatomic,readonly) float stopOffset,sight;
@property(nonatomic,readonly) simd_float2 stopPoint,normal;
@end
@interface LCLocalZebraCrossing : NSObject
@property(nonatomic,readonly) NSInteger walk;
@property(nonatomic,readonly) BOOL ground;
@property(nonatomic,readonly) simd_float2 first,last,direction,normal;
@property(nonatomic,readonly) float length,deckMin,deckMax,paintHalfWidth,level;
@property(nonatomic,readonly) NSArray<NSArray<NSValue *> *> *curbApproaches;
@property(nonatomic,readonly) NSArray<LCLocalZebraApproach *> *approaches;
@end

@protocol HCity <NSObject>
@property(nonatomic, readonly) simd_float2 low, high;
@property(nonatomic, readonly) BOOL hasSignals;
@property(nonatomic, readonly) NSInteger flowCount, walkCount, parkingCount;
- (NSArray<NSValue *> *)flowPoints:(NSInteger)index;
- (float)flowSpeed:(NSInteger)index;
- (float)flowSpacing:(NSInteger)index;
- (NSArray<NSValue *> *)walkPoints:(NSInteger)index;
- (nullable NSDictionary *)pedestrianNetwork;
- (nullable id<HSignal>)crossing:(NSInteger)index;
- (simd_float3)parkingPose:(NSInteger)index;
- (nullable NSString *)parkingModel:(NSInteger)index;
- (nullable NSNumber *)signalLimitForFlow:(NSInteger)flow segment:(NSInteger)segment frontOffset:(float)offset speed:(float)speed time:(float)time;
- (float)bed:(simd_float2)p;
// Strict physical surfaces for authored objectives: no fallback to retained
// relief in water/hidden cuts, nor to a different layer near the reference.
- (nullable NSNumber *)groundSurfaceAt:(simd_float2)p;
- (nullable NSNumber *)deckSurfaceAt:(simd_float2)p elevation:(float)elevation tolerance:(float)tolerance;
- (float)surface:(simd_float2)p from:(nullable NSNumber *)height;
- (BOOL)contains:(simd_float2)p margin:(float)margin;
- (BOOL)blocks:(simd_float2)p radius:(float)radius altitude:(float)altitude travelHeight:(nullable NSNumber *)height;
- (NSSet<NSValue *> *)barriersNear:(simd_float2)p radius:(float)radius level:(float)level;
- (float)cameraScale:(simd_float3)focus boom:(simd_float3)boom;
- (void)strike:(simd_float2)origin direction:(simd_float2)direction reach:(float)reach height:(float)height time:(float)time;
@optional
@property(nonatomic,readonly) NSArray<LCLocalZebraCrossing *> *localYieldCrossings;
// Spatial lookup contains the real crossing and its certified foot approaches.
- (NSArray<LCLocalZebraCrossing *> *)localYieldCrossingsAt:(simd_float2)point;
// Ground and existing road decks are unchanged. Only a foot actor can
// enter a station, one physical riser at a time; NAN is a blocked step.
- (float)pedestrianStepFrom:(simd_float2)from to:(simd_float2)to height:(float)height radius:(float)radius;
- (float)pedestrianSurface:(simd_float2)point from:(nullable NSNumber *)height;
// Predict travel for a schedule display/offer only. No signal/traffic state is modified.
- (float)forecastTravelForFlow:(NSInteger)flow fromStation:(float)at distance:(float)distance frontLead:(float)lead cruise:(float)cruise time:(float)time;
- (float)hourAtSimulationTime:(double)seconds;
@property(nonatomic,readonly,nullable) id<HNavigation> navigation;
// Optional independently fitted site cars follow the original public parking slots.
// Addresses remain stable across city edits; away windows affect streaming only.
@property(nonatomic,readonly,nullable) NSArray<NSDictionary *> *fittedParking;
// Additional validated finite routes indexed after legacy through flows.
@property(nonatomic, readonly, nullable) NSDictionary *vehicleTrips;
// Pre-fit optional curb geometry on existing directed ground flows; never a spawn.
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *serviceBays;
// Optional scheduled, finite closed service circuits, indexed after trips.
@property(nonatomic, readonly, nullable) NSArray<NSDictionary *> *busServices;
// Unseeded finite private service, appended after buses.
@property(nonatomic, readonly, nullable) NSDictionary *yardService;
@property(nonatomic, readonly) NSInteger throughFlowCount;
- (nullable NSArray<NSNumber *> *)flowSpawns:(NSInteger)flow;
// Optional absolute drivable surface elevations, one native float per route point.
@property(nonatomic, readonly) BOOL hasGradeTraffic;
- (nullable NSData *)flowHeights:(NSInteger)flow;
// Expanded, validated optional posted speed zones (native float m/s per point).
- (nullable NSData *)flowSpeedProfile:(NSInteger)flow;
- (nullable NSIndexSet *)flowYieldSegments:(NSInteger)flow;
- (nullable NSData *)flowYieldScopes:(NSInteger)flow; // packed LCYieldScope array
- (nullable NSDictionary *)roadInfoAt:(simd_float2)point heading:(simd_float2)heading level:(float)level;
// Cheap surveyed heightfield, not contact mesh generation. Only traffic
// separation uses this approximation; player contact still uses surface:.
- (float)trafficGround:(simd_float2)point;
// Opt in only when blocks:/surface: for walking never change with gameplay.
- (BOOL)staticWalkCollision;
// Exact generic HPR5 public bench. Contact may exclude only its own tested
// fixture; no building, rail or unrelated obstacle is ignored.
- (BOOL)hasPublicBench:(NSUInteger)index at:(simd_float3)center yaw:(float)yaw;
- (BOOL)publicBench:(NSUInteger)index clearAt:(simd_float2)p radius:(float)radius floor:(float)floor;
@required
@end
id<HCity> _Nullable HCityOpen(NSURL *directory, NSArray<NSURL *> *roots, NSData *layout, NSError **error);
NS_ASSUME_NONNULL_END

// MARK: - Presentation

@class SCNNode, SCNScene, WorldScene;
@protocol MTLDevice, MTLTexture;
NS_ASSUME_NONNULL_BEGIN
typedef LCShadePan HShadow;  // compatibility for the standalone route author
enum { HCityHeadlightCount=2 };
static inline NSValue *HVehicleShadow(simd_float4x4 pose,simd_float3 center,simd_float2 extent) {
    HShadow shadow = {pose,center,extent};
    return [NSValue valueWithBytes:&shadow objCType:@encode(char[sizeof(HShadow)])];
}
static inline HShadow HShadowValue(NSValue *value) {
    HShadow shadow;
    [value getValue:&shadow size:sizeof(shadow)];
    return shadow;
}
// Select the process-wide city budget before creating presentation assets.
// Tools without a game manifest keep the full range unless explicitly overridden.
float HCityConfigureView(NSDictionary * _Nullable presentation);
@protocol HCityPresentation <NSObject>
@property(nonatomic,readonly) float nightLighting,viewDistance;
// World-space direction of the current sun rays, or zero when shadows are off.
@property(nonatomic,readonly) simd_float3 shadowDirection;
- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom;
- (void)setHeadlightSockets:(const simd_float3 * _Nullable)points direction:(simd_float3)direction strength:(float)strength;
// Borrow a contiguous array of LCShadePan for the duration of this update.
- (void)updateCamera:(SCNNode *)camera viewport:(CGSize)size time:(float)time floorPans:(NSData *)pans;
- (void)updateCamera:(SCNNode *)camera viewport:(CGSize)size time:(float)time vehicles:(NSArray<NSValue *> *)vehicles;
@end
id<HCityPresentation> _Nullable HCityPresentationCreate(id<HCity> map, SCNScene *scene, SCNNode *parent, WorldScene *worldScene, NSArray *gates);
NSData * _Nullable HCityChartData(id<HCity> map);
BOOL HCityChartTriangles(NSData *data, simd_float2 span, CGRect window,
                         void (^draw)(uint32_t rgb, const simd_float2 *vertices, NSUInteger count));
BOOL HCityDrawChart(NSData *data, simd_float2 span, CGRect window, void (^ _Nullable draw)(uint32_t rgb, CGPathRef path));
BOOL HCityReadChart(id<HCity> map, void (^ _Nullable draw)(uint32_t rgb, CGPathRef path));
// MARK: - City view demand

// Read once for the lifetime of a presentation process. Short views also
// bound ordinary material rasters and shadow resolution. Land-cover samples,
// cropped images, model UVs and the immutable survey keep their source scale.
float LCCityViewDistance(void);
static inline BOOL LCCompactView(float metres) { return metres<=125; }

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

// A cell is 100 metres wide. The nearest point in an offset cell can
// touch the edge of the current one. Keep everything inside the fog end
// from *any* camera position in this cell, and one prefetch ring beyond.
static inline LCCityStreamDemand LCCityDemandForView(simd_int2 offset,float metres) {
    if(metres>=525)return LCCityStreamDemandAt(offset);
    simd_float2 d=simd_abs(__builtin_convertvector(offset,simd_float2));
    float cells=metres/100.f;
    float minDistance=simd_length_squared(simd_max((simd_float2){0},d-1));
    float adjacent=simd_length_squared(simd_max((simd_float2){0},d-2));
    if(minDistance>=cells*cells){
        if(adjacent>=cells*cells)return 0;
        // At the smallest setting even detail cells touch the outer
        // edge. Queue their detail together with the base for the next hop.
        return LCStreamPrefetchBase|(metres<=100 ? LCStreamPrefetchDetail : 0);
    }
    float detail=metres<=200?1:2;
    float axis=fmaxf(d.x,d.y);
    return LCStreamBase|(axis<=detail?LCStreamDetail:axis<=detail+1?LCStreamPrefetchDetail:0);
}

// MARK: - City transit motion

@class LCCityMap;
static inline simd_float3 LCAtHeight(simd_float2 p,float y) { return (simd_float3){p.x,y,p.y}; }
static inline simd_float2 LCJSONRenderPoint(NSArray *p) { return (simd_float2){[p[0] floatValue],[p[1] floatValue]}; }
static inline simd_float2 LCFloor2(simd_float2 v) { return (simd_float2){floorf(v.x),floorf(v.y)}; }

typedef struct { simd_float2 center, along, half; float underside; } LCRailCover;

@interface LCRailClearance : NSObject
- (instancetype)initWithCovers:(NSData *)covers;
- (simd_float3)fit:(simd_float3)focus boom:(simd_float3)boom;
@end

NSData *LCBuildFloorPanGrid(NSData *poses);
id<MTLTexture> LCNewFloorPanTexture(id<MTLDevice> device, NSData *grid);

typedef struct { simd_float2 center,travel; } RailTruckPose;

@interface LCRailTrack : NSObject
@property(nonatomic,readonly) NSData *pointsData,*stationData;
@property(nonatomic,readonly) float length;
- (instancetype)initWithPoints:(NSArray *)points halfGauge:(float)halfGauge;
- (simd_float2)point:(float)station;
- (simd_float2)head:(float)station side:(int)side;
- (RailTruckPose)truck:(float)station axleSpacing:(float)spacing;
@end

typedef struct {
    float pitch, axleSpacing, halfGauge, firstBogie, lastBogie;
} LCRailCoachMotion;

typedef struct {
    float speed, phase, spacing;
} LCRailSchedule;

typedef struct {
    simd_float2 center;
    float yaw;
    RailTruckPose trucks[2];
} LCRailCarPose;

LCRailSchedule LCRailScheduleForTrack(NSDictionary *track);
NSUInteger LCRailCarCount(LCRailTrack *path,LCRailSchedule schedule);
float LCRailLeadingStation(LCRailSchedule schedule,float time);
BOOL LCRailPose(LCRailTrack *path,LCRailCoachMotion shape,LCRailSchedule schedule,float leading,NSUInteger car,LCRailCarPose *pose);
BOOL LCGarageVisible(simd_float3 eye,simd_float3 origin);

// Local Metal pack, little-endian IEEE-754, with no pointer-sized fields.
// Sections follow the header in this order: parts, bindings, rail covers.
#define LC_METAL_MOTION_FILE @"motion.bin"
enum { LCMetalMotionMagic=0x4d4d434c, LCMetalMotionVersion=1 };
enum { LCMetalRailPart, LCMetalGarageShell, LCMetalGarageShutter };

typedef struct {
    uint32_t magic, version, partCount, bindingCount, coverCount, garageCount;
    LCRailCoachMotion coach;
    uint32_t reserved;
} LCMetalMotionHeader;

typedef struct { float inverse[4][3]; } LCMetalMotionPart;
typedef struct { uint32_t item; uint16_t index, kind; } LCMetalMotionBinding;

_Static_assert(sizeof(LCMetalMotionHeader)==48 && sizeof(LCMetalMotionPart)==48 &&
               sizeof(LCMetalMotionBinding)==8 && sizeof(LCRailCover)==32,"City motion pack ABI");

@interface LCMetalMotion : NSObject
- (nullable instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city gates:(NSArray<id<HCityGate>> *)gates;
- (void)updateEye:(simd_float3)eye time:(float)time;
- (BOOL)resolveItem:(uint32_t)index model:(simd_float4x4 *)model shutter:(simd_float2 *)shutter;
- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom;
@end
NS_ASSUME_NONNULL_END
