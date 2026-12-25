#pragma once
#import <Foundation/Foundation.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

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

// Short-lived package input. Its immutable source bytes are the sole basis for
// survey identity. Its read-only decoded dictionary is shared by game validation
// and the plugin's cold builder, and is never retained by a city/client.
@interface HCityLayoutInput : NSObject
@property(nonatomic,readonly) NSData *bytes;
- (instancetype)initWithData:(NSData *)data;
- (nullable NSDictionary *)dictionaryWithError:(NSError **)error;
@end

// Physical published entrance, not a loaded interior or a game-specific action.
@interface HCityPublicDoor : NSObject
@property(nonatomic,readonly) NSString *identifier,*name;
@property(nonatomic,readonly) simd_float2 door,inward,stance;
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
@property(nonatomic,readonly) NSArray<HCityPublicDoor *> *publicDoors;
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
id<HCity> _Nullable HCityOpenLayout(NSURL *directory, NSArray<NSURL *> *roots, HCityLayoutInput *layout, NSError **error);
NS_ASSUME_NONNULL_END

// MARK: - Presentation

#import <SceneKit/SceneKit.h>
@class WorldScene;
NS_ASSUME_NONNULL_BEGIN
typedef struct { simd_float4x4 pose; simd_float3 center; simd_float2 extent; } HShadow;
static inline NSValue *HVehicleShadow(simd_float4x4 pose,simd_float3 center,simd_float2 extent) {
    HShadow shadow = {pose,center,extent};
    return [NSValue valueWithBytes:&shadow objCType:@encode(char[sizeof(HShadow)])];
}
static inline HShadow HShadowValue(NSValue *value) {
    HShadow shadow;
    [value getValue:&shadow size:sizeof(shadow)];
    return shadow;
}
@protocol HCityPresentation <NSObject>
@property(nonatomic,readonly) float nightLighting;
- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom;
- (void)updateCamera:(SCNNode *)camera viewport:(CGSize)size time:(float)time vehicles:(NSArray<NSValue *> *)vehicles;
@end
id<HCityPresentation> _Nullable HCityPresentationCreate(id<HCity> map, SCNScene *scene, SCNNode *parent, WorldScene *worldScene, NSArray *gates);
CGImageRef _Nullable HCityChart(id<HCity> map);
NS_ASSUME_NONNULL_END
