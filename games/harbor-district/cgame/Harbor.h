#pragma once

#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
#import "../../../plugins/city/native/CityNative.h"
#import "../../../sources/input/Input.h"
#if TARGET_OS_OSX
#import "../../../sources/common/Common.h"
#endif
#import "../../../plugins/vehicle-damage/VehicleDamage.h"
#import "../../../plugins/sandbox/Sandbox.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - Input

typedef struct {
    simd_float2 move, look, lookDelta;
    float gas, brake;
    bool interact, togglePhoto, shutter, jump;
} HarborInput;

// Host input translation stays in Harbor's adapter; the simulation only sees HarborInput.
HarborInput HInputFromControls(ControlState controls, InputAction actions, BOOL *wasFiring);
BOOL HInputToggleMap(ControlState controls, InputAction actions, BOOL open);

// Catch-up ticks keep held controls. Only the first tick sees taps and mouse motion.
static inline HarborInput HarborConsumeInput(HarborInput *pending) {
    HarborInput step = *pending;
    pending->lookDelta = 0;
    pending->interact = pending->togglePhoto = pending->shutter = pending->jump = false;
    return step;
}

// MARK: - Camera

typedef SandboxFollowCamera HarborFollowCamera;
typedef SandboxCameraFrame HarborCameraFrame;

HarborFollowCamera HarborFollowCameraMake(void);
void HarborFollowCameraWalk(HarborFollowCamera *camera, float dt);
void HarborFollowCameraFollowCar(HarborFollowCamera *camera, simd_float3 center);
void HarborFollowCameraEnter(HarborFollowCamera *camera, simd_float3 player, simd_float3 car,
                             bool seated, float *yaw, bool hasHeading, float heading, float dt);
HarborCameraFrame HarborFollowCameraFrame(HarborFollowCamera camera, simd_float3 player,
                                           simd_float3 forward, float pitch);
// Contract immediately against geometry; ease only a newly clear boom.
float HarborCameraRecoverScale(float current, float allowed, float dt);

// MARK: - Types

static inline simd_float2 HForward(float yaw) { return (simd_float2){sinf(yaw),-cosf(yaw)}; }
static inline float HBearing(simd_float2 v) { return atan2f(v.x,-v.y); }
static inline float HShortAngle(float a) { return atan2f(sinf(a),cosf(a)); }
static inline float HClamp(float v,float low,float high) { return fminf(high,fmaxf(low,v)); }
NSArray<NSURL *> *HDataDirectories(void);
NSURL *HDataDirectory(void);
@class HBusRun;
@class HServiceDock;
@interface HPatrol : NSObject <NSCopying>
@property(nonatomic,copy) NSArray<NSValue *> *route;
@property(nonatomic,nullable) HServiceDock *serviceDock;
@property(nonatomic,copy,nullable) NSData *heights; // optional absolute drivable elevations at each point
@property(nonatomic,copy,nullable) NSData *speedProfile; // optional posted m/s at each station
@property(nonatomic,readonly) float postedSpeed;
@property(nonatomic,copy,nullable) NSIndexSet *yieldSegments;
@property(nonatomic,readonly) BOOL yielding;
@property(nonatomic,copy,nullable) NSData *yieldScopes; // LCYieldScope; applies only at surveyed yields
- (BOOL)yieldsAt:(simd_float2)point toHeading:(simd_float2)heading;
- (float)remainingTripTimeFrom:(simd_float2)point; // NAN for legacy uniform speed
- (float)routeHeightNear:(simd_float2)point; // NAN for ordinary ground routes
@property(nonatomic) float speed;
@property(nonatomic) NSInteger next;
@property(nonatomic,nullable) NSNumber *flow; // finite directed lane route; includes native journey route indices
// Unseeded private detour preserves public source-lane right-of-way semantics.
@property(nonatomic,nullable) NSNumber *serviceSourceFlow;
@property(nonatomic) BOOL serviceReturning;
@property(nonatomic,nullable) NSNumber *journeyOrigin, *journeyDestination;
@property(nonatomic) float dwellUntil;
@property(nonatomic) NSUInteger journeyCount;
- (float)remainingFrom:(simd_float2)point maximum:(float)maximum;

@property(nonatomic,nullable) id<HSignal> crossing;
@property(nonatomic) BOOL waiting;
// A signal-bearing public-service circuit closes at its duplicate endpoint.
@property(nonatomic) BOOL circuit;
@property(nonatomic,readonly) BOOL lastLeg;
- (void)advance;
- (float)safeSpeedFrom:(simd_float2)point brake:(float)brake;
- (simd_float2)lookAheadFrom:(simd_float2)point metres:(float)metres;
// Preview several samples with a caller-owned waypoint, leaving the live patrol untouched.
- (simd_float2)lookAheadFrom:(simd_float2)point metres:(float)metres cursor:(NSInteger * _Nullable)cursor;
// Consume sorted distances as scratch. A private cursor keeps the patrol unchanged.
- (void)previewFrom:(simd_float2)point distances:(float *)distances count:(NSUInteger)count points:(simd_float2 *)points;
@end

@interface HCarModel : NSObject
@property(nonatomic,copy) NSString *identifier;
@property(nonatomic) float radius, height;
@property(nonatomic,readonly) float wheelbase, rearOffset, lift;
@property(nonatomic) simd_float2 halfSize, hinge;
@property(nonatomic) simd_float3 seat;
// Keep physics seat/lift separate from the fitted physical cushion.
@property(nonatomic) float seatCushion,doorAngle;
@property(nonatomic,readonly) float seatLift;
@property(nonatomic) simd_float2 doorHandle;
@property(nonatomic,copy) NSString *seatProfile,*entryProfile;
- (simd_float2)doorGripAtOpening:(float)opening;
- (simd_float3)center:(int)index;
+ (instancetype)sedan;
+ (nullable NSArray<HCarModel *> *)lineupIn:(NSURL *)directory error:(NSError **)error;
+ (nullable NSArray<HCarModel *> *)busesIn:(NSURL *)directory error:(NSError **)error;
@end
// A lightweight logical occupant travels with an ambient vehicle even
// while its mesh is culled. Materialized as HPerson only on exit.
@interface HVehicleOccupant : NSObject
@property(nonatomic,readonly,copy) NSString *identifier,*appearance;
- (instancetype)initWithIdentifier:(NSString *)identifier appearance:(NSString *)appearance;
@end

@interface HCar : NSObject <NSCopying>
@property(nonatomic,copy) NSString *identifier;
@property(nonatomic) simd_float2 position;
@property(nonatomic) float yaw,speed,steering;
@property(nonatomic) NSInteger style;
@property(nonatomic) HCarModel *model;
@property(nonatomic,nullable) NSNumber *travelHeight;
@property(nonatomic,nullable) HBusRun *bus;
@property(nonatomic) BOOL industrialDelivery; // assigned only to actual through-flow service drivers
@property(nonatomic,nullable) HPatrol *patrol;
@property(nonatomic,readonly,nullable) NSNumber *flow;
@property(nonatomic,strong,nullable) HVehicleOccupant *civilianDriver,*civilianPassenger;
@property(nonatomic) uint32_t damage;
@property(nonatomic) BOOL cityServiceRole; // opt-in stable appearance role, never inferred from paint
- (void)assignCivilianOccupants;
- (instancetype)initWithID:(NSString *)identifier position:(simd_float2)position yaw:(float)yaw style:(NSInteger)style model:(HCarModel *)model;
@end

typedef NS_ENUM(NSInteger, HActivity) { HActivityOnFoot, HActivityDriving, HActivityRiding };
typedef NS_ENUM(NSInteger, HGait) { HGaitIdle, HGaitWalk, HGaitRun };
typedef NS_ENUM(NSInteger, HReaction) { HReactionNone, HReactionBumped, HReactionTalking };
@class HWalkAgenda, HWalkNetwork;
@interface HPerson : NSObject
@property(nonatomic,copy) NSString *identifier, *appearance;
// Assigned once by the original logical resident network, never a gameplay input.
@property(nonatomic) NSUInteger clothVariant;
@property(nonatomic,copy,nullable) NSString *vehicleIdentifier;
@property(nonatomic) simd_float2 position;
@property(nonatomic) float yaw,speed,reactionElapsed,reactionDuration;
@property(nonatomic) float turnIntent; // Signed turn the controls still want.
@property(nonatomic,nullable) HPatrol *patrol;
@property(nonatomic,nullable) HWalkAgenda *agenda;
@property(nonatomic) HActivity activity;
@property(nonatomic) HGait gait;
@property(nonatomic) HReaction reaction;
@property(nonatomic,nullable) NSNumber *jumpElapsed,*swingAge,*restingYaw;
@property(nonatomic,readonly) BOOL jumpRunning;
// An ordinary park visit may own one fitted public bench during a licensed clip.
@property(nonatomic,nullable) NSNumber *benchProgress,*benchFloor,*benchFixture;
@property(nonatomic) BOOL benchInterrupted;
@property(nonatomic,weak,nullable) HPerson *benchObserver;
@property(nonatomic) BOOL bumpedByPlayerInContact;
// A scheduled city ride pins this same resident while boarding/riding/
// alighting; the presentation height is the measured stair/floor support.
@property(nonatomic) BOOL transitPilot;
@property(nonatomic,strong,nullable) NSNumber *transitLanding; // actual few-second door exit only
@property(nonatomic,nullable) NSNumber *transitHeight;
- (instancetype)initWithID:(NSString *)identifier position:(simd_float2)position yaw:(float)yaw appearance:(NSString *)appearance;
@end

// A proposed step remains on the verified walk graph. A transient blocker
// can pause it and provide the nearby hazard to look toward.
typedef BOOL (^HWalkTrafficCheck)(simd_float2 from, simd_float2 next, BOOL crossingStart, simd_float2 *hazard);

typedef NS_ENUM(NSInteger, HWalkPlace) { HWalkHome,HWalkShop,HWalkWork,HWalkPark,HWalkTransit,HWalkStreet };
// In-memory only, never raw save data. Keep the Objective-C aggregate return
// ABI identical for the walk implementation and the cold-agenda regression.
typedef struct {
    int32_t node,goal,home,work,kind;
    uint32_t trips;
    float arrival;
    BOOL pending,dwelling,visiting;
    int32_t commuteAddressPlusOne,commutePurpose;
    BOOL commuteEgress;
} HRemoteWalker;

@interface HWalkAgenda : NSObject
@property(nonatomic,readonly) NSUInteger completedTrips;
@property(nonatomic,readonly) HWalkPlace destination;
@property(nonatomic,readonly) float dwellUntil;
@property(nonatomic,readonly) NSInteger seed;
@property(nonatomic,readonly) BOOL plannedTransit;
- (void)follow:(HPerson *)person dt:(float)dt time:(float)time;
- (void)follow:(HPerson *)person dt:(float)dt time:(float)time traffic:(nullable HWalkTrafficCheck)traffic;
@end
// A dated ride on an already running coach, never a new schedule or traffic
// reservation. Ordinary tickets use the next stop; commuters may stay on
// that same service across actual intermediate calls to a signed workplace exit.
@interface HWalkTransitOffer : NSObject
@property(nonatomic,copy) NSString *vehicle;
@property(nonatomic,copy,nullable) NSString *serviceNumber;
@property(nonatomic,strong) NSNumber *origin,*destination;
@property(nonatomic,strong,nullable) NSNumber *alternateOrigin; // individually certified for this original coach and leg
- (BOOL)servesSameLegAs:(nullable HWalkTransitOffer *)other;
@property(nonatomic) float arrival,rideSeconds;
@property(nonatomic) NSInteger alightingIndex;
@property(nonatomic) BOOL commuteOnly;
@property(nonatomic,copy,nullable) float (^rideForecast)(void);
- (float)datedRideSeconds;
- (instancetype)datedAt:(float)time;
@end
@interface HWalkNetwork : NSObject
@property(nonatomic,readonly) NSIndexSet *reservedWalks;
@property(nonatomic,readonly) NSUInteger logicalCount;
- (nullable NSString *)appearanceForSeed:(NSNumber *)seed;
- (NSUInteger)clothVariantForSeed:(NSNumber *)seed;
- (nullable instancetype)initWithData:(NSDictionary *)data city:(id<HCity>)city;
- (void)populate:(NSMutableArray<HPerson *> *)people near:(simd_float2)point initial:(BOOL)initial time:(float)time;
// Plan a verified connector and ordinary walking trip for a displaced driver.
// The actor is not admitted into the active list until its exit animation ends.
// Exact authored off-through transit anchor whose target is the real sign.
// A shelter target or a nearby through waypoint must not stand in for it.
- (nullable NSNumber *)transitAnchorAtSign:(simd_float2)sign;
- (nullable NSNumber *)reservePadAtStop:(NSNumber *)stop;
- (nullable NSNumber *)availableLandingForStop:(NSNumber *)stop except:(HPerson *)rider;
- (nullable NSNumber *)waitingTransitPerson:(HPerson *)person sign:(simd_float2)sign time:(float)time;
// Diagnostic state independent of bus doors: 1 = en route, 2 = exact waiter,
// 3 = reached but not eligible (e.g. expired or blocked physical pose).
- (void)publishTransitLegs:(NSArray<HWalkTransitOffer *> *)legs;
- (void)publishCommuterLegs:(NSArray<HWalkTransitOffer *> *)legs;
- (nullable HWalkTransitOffer *)commuterLegFor:(HPerson *)person from:(NSArray<HWalkTransitOffer *> *)legs;
- (nullable NSNumber *)commuteAddressFor:(HPerson *)person;
- (void)updateTransitOffers:(NSArray<HWalkTransitOffer *> *)offers time:(float)time;
- (BOOL)transitPerson:(HPerson *)person acceptsLeg:(HWalkTransitOffer *)leg;
@property(nonatomic,readonly) NSUInteger scheduledTransitTrips,scheduledTransitArrivals;
- (simd_float2)transitAnchorPosition:(NSNumber *)node;
- (BOOL)resumeTransitPerson:(HPerson *)person node:(NSNumber *)node time:(float)time;
- (BOOL)routeDisplacedPerson:(HPerson *)person destination:(nullable NSValue *)destination
                        time:(float)time clear:(BOOL (^)(simd_float2 point))clear;
@end

@interface HGarageGate : NSObject <HCityGate>
@property(nonatomic) simd_float2 center,inward;
@property(nonatomic,readonly) simd_float2 across;
@property(nonatomic) float width,depth,lintel,floor,lift,maxHeight;
@property(nonatomic) BOOL restricted;
@property(nonatomic,readonly) float clearance;
- (BOOL)admits:(HCarModel *)model;
- (void)updateCars:(NSArray<HCar *> *)cars pedestrian:(nullable NSValue *)pedestrian dt:(float)dt;
- (BOOL)blocks:(simd_float2)point radius:(float)radius;
@end

// MARK: - Damage

typedef NS_ENUM(int, HDamageZone) {
    HDamageNose = 0, HDamageLeftFront = 3, HDamageRightFront = 6,
    HDamageTail = 9, HDamageLeftRear = 12, HDamageRightRear = 15,
    HDamageFrontLeftDoor = 18, HDamageFrontRightDoor = 21,
    HDamageRearLeftDoor = 24, HDamageRearRightDoor = 27,
};

static inline int HDamageAt(uint32_t damage, HDamageZone zone) { return (damage >> zone) & 7; }
static inline int HDamageRoof(uint32_t damage) { return damage >> 30; }
int HDamageHood(uint32_t damage);
float HDamagePillar(HCarModel *model);
uint32_t HDamageStrikeRoof(uint32_t damage, float deltaSpeed);
uint32_t HDamageStrike(uint32_t damage, simd_float2 point, simd_float2 normal, float deltaSpeed, HCarModel *model);

// MARK: - Data

// Maps, standalone tools and the app share validation and file selection.
@interface HSurvey : NSObject
@property(nonatomic,readonly) NSURL *directory;
@property(nonatomic,readonly) NSString *credit;
@property(nonatomic,readonly) simd_float2 spawn;
@property(nonatomic,readonly) float yaw;
@property(nonatomic,readonly) id<HCity> city;
@property(nonatomic,readonly) NSArray<HGarageGate *> *gates;
- (nullable instancetype)initWithDirectory:(nullable NSURL *)directory error:(NSError **)error;
- (nullable NSData *)missions:(NSError **)error;
@end
NSDictionary * _Nullable HDecodeLayout(NSData *data, NSError **error);
BOOL HGarageAccessRestricted(NSString * _Nullable access);
BOOL HNumber(id _Nullable value);
BOOL HBoolean(id _Nullable value);
BOOL HString(id _Nullable value);
BOOL HPoint(id _Nullable value, simd_float2 *outPoint);
BOOL HInvalid(NSError ** _Nullable error, NSString *description);

// MARK: - Checkpoint storage

BOOL HCheckpointInteger(id _Nullable value, NSUInteger maximum, NSUInteger * _Nullable out);
BOOL HCheckpointKeys(id _Nullable value, NSArray<NSString *> *required, NSArray<NSString *> *optional);
NSString * _Nullable HCheckpointIdentity(NSArray *definitions, NSString *map);
@interface HCheckpointStore : NSObject
@property(nonatomic,readonly) NSString *identity;
- (nullable instancetype)initWithIdentity:(NSString *)identity directory:(nullable NSURL *)directory;
- (nullable instancetype)initWithIdentity:(NSString *)identity directory:(nullable NSURL *)directory
                          strictDirectory:(BOOL)strict;
- (nullable NSDictionary *)read:(NSError **)error; // missing record is nil without an error
- (BOOL)write:(NSDictionary *)world error:(NSError **)error;
- (BOOL)clear:(NSError **)error;
@end

// MARK: - Mission

// Ground is the default playable terrain. Deck objectives must specify an
// absolute elevation and bounded arrival tolerance; the world resolves it.
typedef NS_ENUM(NSInteger,HQuestLayer){HQuestGround,HQuestDeck};
typedef struct {HQuestLayer layer;float elevation,tolerance;} HQuestSurface;
BOOL HQuestSurfaceDecode(NSDictionary *definition,HQuestSurface *surface);
typedef BOOL (^HQuestContact)(NSDictionary *zone);

typedef struct { NSInteger missionIndex, stepIndex; float stepBeganAt, deadline; } HarborMissionState;
static inline BOOL HExchanging(float phase) { return phase >= 2 && phase < 6; }
typedef struct {
    simd_float2 zone;
    float radius;
    bool hasZone, requiresVehicle, vehicle, stop;
} HarborArrival;

// Advance one event after the log resolves any alternative targets.
BOOL HarborMissionRecord(HarborMissionState *state, NSInteger stepCount, float time,
                         NSString *kind, NSString * _Nullable target, HarborArrival arrival,
                         NSString * _Nullable passenger, NSString *event,
                         NSString * _Nullable actor, simd_float2 position, BOOL driving,
                         float speed, NSSet<NSString *> * _Nullable actors);
BOOL HarborMissionPromptVisible(HarborMissionState state, float time);

@interface HMissionLog : NSObject <NSCopying>
@property(nonatomic,readonly) NSArray<NSDictionary *> *definitions;
@property(nonatomic,readonly,nullable) NSDictionary *mission,*step;
@property(nonatomic,readonly) NSInteger missionIndex, stepIndex;
- (instancetype)initWithDefinitions:(NSArray<NSDictionary *> *)definitions;
- (nullable NSString *)promptAt:(float)time;
@property(nonatomic,readonly) NSArray<NSDictionary *> *pending;
@property(nonatomic,readonly,nullable) NSDictionary *press;
@property(nonatomic,readonly,nullable) NSString *loadedCar;
@property(nonatomic,readonly) BOOL canFinish,fullDelivery;
- (nullable NSDictionary *)completedBoundary;
- (nullable HMissionLog *)restoredBoundary:(NSDictionary *)row time:(float)time error:(NSError **)error;
- (void)restartAt:(float)time;
- (void)finishAt:(float)time;
- (BOOL)retryIfExpiredAt:(float)time;
- (BOOL)record:(NSString *)kind actor:(nullable NSString *)actor position:(simd_float2)position driving:(BOOL)driving
         speed:(float)speed actors:(nullable NSSet<NSString *> *)actors time:(float)time permitsZone:(HQuestContact)permitsZone;
@end
NSArray<NSDictionary *> * _Nullable HDecodeMissions(NSData *data, NSSet<NSString *> *actors, NSSet<NSString *> *cars,
                                                     BOOL allowEmpty, NSError **error);

// MARK: - Motion

@interface HCharacterRole : NSObject
@property(nonatomic, readonly, copy) NSString *family, *rig;
@property(nonatomic, readonly, copy) NSArray<NSString *> *variants;
@end

@interface HCharacterRoster : NSObject
+ (nullable instancetype)shared;
@property(nonatomic, readonly, copy) NSString *directory, *manifestSHA256, *patrolFamily;
@property(nonatomic, readonly) NSArray<NSString *> *civilianCast;
@property(nonatomic, readonly) NSDictionary<NSString *, HCharacterRole *> *roles;
@property(nonatomic, readonly) double standingJump, runningJump;
@end
NSArray<NSString *> *HCivilianCast(void);
NSString * _Nullable HAppearanceFamily(NSString *appearance);
// Pinned private ground takes, as {directory, file, SHA256}.
NSDictionary<NSString *, NSString *> * _Nullable HGroundMotionPin(void);
@interface HBenchMotion : NSObject
@property(nonatomic, readonly) float frames,idleStart,idleEnd;
- (simd_float2)rootAtFrame:(float)frame;
@end
HBenchMotion * _Nullable HBenchMotionForAppearance(NSString *appearance);


// MARK: - Person

static const float HSwingContact = 0.14f, HSwingDuration = 0.39f;
HGait HGaitForSpeed(HGait gait, float speed);
// The same turn and acceleration intent is used on streets and local-world floors.
// Returns the signed turn still wanted, so the body can choose its steps.
float HPlayerWalkIntent(simd_float2 move,float maximumSpeed,float dt,float *yaw,float *speed);

@interface HPerson (Behavior)
- (void)enter:(HActivity)activity vehicle:(nullable NSString *)vehicle at:(simd_float2)point;
- (void)advanceJump:(BOOL)pressed dt:(float)dt;
- (void)startPatrol:(HPatrol *)path;
- (void)turnToward:(float)target dt:(float)dt;
- (void)react:(HReaction)reaction;
- (BOOL)advanceReaction:(float)dt facing:(simd_float2)point;
- (void)followObjective:(float)dt time:(float)time;
- (void)update:(float)dt near:(HPerson *)player time:(float)time;
- (void)update:(float)dt near:(HPerson *)player time:(float)time traffic:(nullable HWalkTrafficCheck)traffic;
- (float)jumpDuration;
- (float)jumpProgress;
- (BOOL)visibleFrom:(simd_float3)eye height:(float (NS_NOESCAPE ^)(void))height position:(simd_float3 *)position;
@end

// MARK: - Physics

// Start the solver before the suspension becomes visible, even at low speed.
enum { HCarFullContactMetres = 30, HCarLocalMetres = 42 };

typedef struct {
    float steering, drive, brake, clearance;
} HCarControls;

static inline HCarControls HControls(float steering, float drive, float brake) {
    return (HCarControls){steering, drive, brake, INFINITY};
}

@interface HCarRide : NSObject
@property(nonatomic) simd_float4x4 body;
- (simd_float4x4)wheel:(NSInteger)index;
@end

@interface HPhysicsDriver : NSObject
@property(nonatomic, copy) NSString *carID;
@property(nonatomic) simd_float3 seat;
@property(nonatomic) BOOL sittingDown;
@end

// A read-only view of the fleet and walkers for one synchronous physics step.
typedef struct {
    simd_float2 position, halfSize;
    __unsafe_unretained HCar *car;
    float level;
} HCarObstacle;

@interface HPhysicsStreet : NSObject
// Borrowed in fleet order for the synchronous step, before any car moves.
@property(nonatomic,assign,nullable) const HCarObstacle *obstacles;
@property(nonatomic, strong) id<HCity> city;
@property(nonatomic, copy, nullable) NSString *driving;
@property(nonatomic, copy, nullable) NSString *serviceVehicle; // additional bounded physical participation, not player input
@property(nonatomic, strong, nullable) NSNumber *level;
@property(nonatomic) simd_float2 playerPosition;
@property(nonatomic,copy,nullable) NSString *suspensionVehicle;
@property(nonatomic) NSUInteger maxChassis;
@end

@interface HPhysicsStrike : NSObject
@property(nonatomic) simd_float2 origin, direction;
@property(nonatomic) float reach;
// Existing simulation contact, not a guessed event from position or speed alone.
@property(nonatomic) float priorSpeed,normalLoss;
@property(nonatomic) BOOL newBarrier,otherVehicle,damageAdvanced;
@end

@interface HCarPhysics : NSObject
- (void)prepareForEntry;
@property(nonatomic, readonly, nullable) HPhysicsStrike *strike;
- (nullable HCarRide *)rideFor:(NSString *)identifier;
- (void)step:(NSArray<HCar *> *)cars dt:(float)dt driver:(nullable HPhysicsDriver *)driver
      street:(nullable HPhysicsStreet *)street gates:(NSArray<HGarageGate *> *)gates
    controls:(BOOL (^)(HCar *, HCarControls *))controls;
@end

typedef struct {
    const HCarObstacle * _Nullable cars;
    const simd_float2 * _Nullable walkers;
    NSUInteger carCount, walkerCount;
    __unsafe_unretained HCar * _Nullable driver;
    // Used only on maps with layered road itineraries. The broad phase
    // compares actual surfaces, not overlapping projected footprints.
    __unsafe_unretained id<HCity> _Nullable gradeCity;
    const float * _Nullable walkerLevels;
    float playerLevel;
} HTrafficSnapshot;

// A fixed-size hashed grid on the immutable per-tick snapshot. Hash collisions
// are filtered by the original cell; no alloc/ObjC access per actor pair.
enum { HTrafficBuckets = 2048 };
typedef struct {
    int carHeads[HTrafficBuckets], walkerHeads[HTrafficBuckets];
    const int *carLinks, *walkerLinks;
} HTrafficIndex;
void HIndexTraffic(HTrafficIndex *index,HTrafficSnapshot traffic,int *carLinks,int *walkerLinks);
HTrafficSnapshot HNearbyTraffic(const HTrafficIndex *index,HTrafficSnapshot traffic,HCar *car,
                               HCarObstacle *cars,simd_float2 *walkers);
BOOL HWalkTrafficHazard(const HTrafficIndex *index, HTrafficSnapshot traffic, simd_float2 from,
                        simd_float2 next, float level, BOOL crossingStart, simd_float2 *hazard);

@interface HCar (Physics)
- (BOOL)overlaps:(HCar *)other margin:(float)margin;
- (HCarControls)drive:(HarborInput)input dt:(float)dt;
- (nullable NSNumber *)signalLimitIn:(id<HCity>)city time:(float)time;
+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals;
+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals gradeCity:(nullable id<HCity>)city;
+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals
                                                gradeCity:(nullable id<HCity>)city laneStorage:(NSMutableData *)storage;
- (HCarControls)trafficControls:(float)dt player:(simd_float2)player traffic:(HTrafficSnapshot)traffic
                       approach:(nullable NSNumber *)approach;
@end

// MARK: - Transition

typedef NS_ENUM(NSInteger, HCarSide) { HCarSideLeft, HCarSideRight };
typedef NS_ENUM(NSInteger, HCarDirection) { HCarEntry, HCarExit };
typedef struct { simd_float2 offset; float opening, lift; } HCarSample;
typedef BOOL (^HCarClear)(simd_float2);

extern const float HVehicleSeatReferenceCushion;
NSArray<NSString *> *HVehicleEntryProfiles(void);
NSArray<NSString *> *HVehicleSeatProfiles(void);
NSString *HVehicleTake(NSString *base,NSString *profile);
NSString *HCarEntryTake(HCarSide side);
NSString *HCarExitTake(HCarSide side);
HDamageZone HCarDoorZone(HCarSide side);

@interface HCarPose : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic) HCarSide side;
@property(nonatomic) HCarDirection direction;
@property(nonatomic) HCarSample sample;
@property(nonatomic) float progress;
@property(nonatomic) BOOL seated;
@end

@interface HCarTracks : NSObject
+ (nullable NSArray<HCarTracks *> *)entryTracksWithError:(NSError **)error;
@property(nonatomic, readonly) HCarSide side;
@property(nonatomic, readonly) simd_float2 stance;
@property(nonatomic, readonly) HCarSample seat;
@property(nonatomic, readonly) NSUInteger frameCount;
- (HCarSample)frame:(NSUInteger)index;
- (HCarTracks *)fittedTo:(HCarModel *)model;
- (BOOL)doorClearOn:(HCar *)car free:(HCarClear)free;
@end

@interface HCarTransition : NSObject
@property(nonatomic, readonly, copy) NSString *identifier;
@property(nonatomic, readonly) HCarSide side;
@property(nonatomic, readonly) HCarDirection direction;
@property(nonatomic, readonly, nullable) NSNumber *progress;
@property(nonatomic, readonly) HCarSample sample;
@property(nonatomic, readonly) simd_float2 stance;
@property(nonatomic, readonly) BOOL onSeat, needsSuspension;
- (instancetype)initEntering:(NSString *)identifier route:(NSArray<NSValue *> *)route tracks:(HCarTracks *)tracks;
- (instancetype)initExiting:(NSString *)identifier tracks:(HCarTracks *)tracks;
- (BOOL)routeStillFitsCar:(HCar *)car;
- (void)step:(HPerson *)player car:(HCar *)car dt:(float)dt;
@end

@interface HCar (Transition)
- (simd_float2)worldPoint:(simd_float2)offset;
- (float)bodyDistanceTo:(simd_float2)point;
- (float)bodySignedDistanceTo:(simd_float2)point;
- (nullable NSArray<NSValue *> *)approachFrom:(simd_float2)start to:(simd_float2)stance clear:(HCarClear)clear;
@end

// MARK: - Transit

@interface HBusStop : NSObject
@property(nonatomic, readonly) simd_float2 sign, direction, doorLanePoint;
@property(nonatomic, readonly, nullable) NSString *roadName;
@property(nonatomic, readonly) float metres;
- (BOOL)reserves:(simd_float3)pose;
@end

@interface HBusRun : NSObject <NSCopying>
@property(class, nonatomic, readonly) float duration;
@property(nonatomic, readonly, copy) NSArray<HBusStop *> *stops;
@property(nonatomic, readonly) NSInteger next;
@property(nonatomic, readonly) float dwell, opening;
@property(nonatomic, readonly, nullable) NSString *serviceNumber,*serviceName;
@property(nonatomic, readonly, nullable) NSString *frontSignText,*sideSignText;
- (void)configureServiceNumber:(NSString *)number name:(NSString *)name city:(id<HCity>)city;
- (nullable instancetype)initWithRoute:(NSArray<NSValue *> *)route signs:(NSArray<NSValue *> *)signs model:(HCarModel *)model error:(NSError **)error;
- (void)startAtIndex:(NSInteger)index;
- (float)predictedArrivalAtStop:(NSInteger)stop path:(HPatrol *)path rear:(simd_float2)rear time:(float)time;
- (float)rideSecondsFrom:(NSInteger)a to:(NSInteger)b cruise:(float)speed;
- (float)forecastRideFrom:(NSInteger)a to:(NSInteger)b path:(HPatrol *)path boardingTime:(float)time;
- (float)estimatedArrivalAtStop:(NSInteger)stop path:(HPatrol *)path rear:(simd_float2)rear;
- (float)speedLimitFor:(HPatrol *)path rear:(simd_float2)rear nose:(simd_float2)nose speed:(float)speed dt:(float)dt;
@end

static inline BOOL HFootprintsInReach(simd_float2 delta,simd_float2 own,simd_float2 theirs,float margin) {
    float reach = simd_length(own) + simd_length(theirs) + margin;
    return simd_length_squared(delta) < reach * reach;
}
BOOL HFootprintsOverlap(simd_float2 first,float firstYaw,simd_float2 own,
                         simd_float2 second,float secondYaw,simd_float2 theirs,float margin);

// MARK: - World

typedef struct { bool flash, photoTaken; } HEffects;
@interface HWorld : NSObject
@property(nonatomic,readonly) id<HCity> city;
// A normal game session turns this on after loading real authored coaches.
- (BOOL)startScheduledPassengers;

@property(nonatomic) BOOL transitPassengerPilotEnabled;
@property(nonatomic) BOOL transitSchedulePilotEnabled; // bounded offers from the authored timetable
@property(nonatomic) BOOL transitBendConnectorsEnabled; // physically validated connectors only
@property(nonatomic,readonly) NSArray<NSDictionary *> *transitConnectorReview;
@property(nonatomic,readonly) NSArray<NSDictionary *> *transitBoardableLegs;
@property(nonatomic,readonly) NSUInteger transitBoardedCount,transitAlightedCount,transitMatchedWaits,transitRejectedGeometry,transitRejectedTime;
@property(nonatomic,readonly,nullable) NSString *transitPilotResident,*transitPilotBus;
@property(nonatomic,readonly) NSInteger transitPilotPhase;
@property(nonatomic,readonly) BOOL transitPilotFault;
@property(nonatomic,readonly) HCarPhysics *physics;
@property(nonatomic,readonly) NSArray<HGarageGate *> *gates;
@property(nonatomic,readonly) NSString *credit;
@property(nonatomic) HPerson *player;
// Replacing the cast explicitly controls its population until enabled again.
@property(nonatomic,copy) NSArray<HPerson *> *npcs;
@property(nonatomic) BOOL ambientPopulationEnabled;
@property(nonatomic,copy) NSArray<HCar *> *cars;
@property(nonatomic,readonly,nullable) HCar *currentCar;
@property(nonatomic,readonly,nullable) HCarTransition *carTransition;
@property(nonatomic,readonly,nullable) HCarPose *driverPose;
@property(nonatomic,readonly,nullable) HCarPose *civilianExitPose;
@property(nonatomic,readonly,nullable) NSString *occupiedCar, *lastCar, *targetID;
@property(nonatomic,readonly,nullable) NSValue *targetZone, *target;
@property(nonatomic,readonly) float targetZoneLevel; // NaN if no visible, valid world zone
@property(nonatomic,readonly) NSArray<NSValue *> *targets;
// Returns NaN unless the point is an already-visible objective.
- (float)heightForVisibleTarget:(simd_float2)point;
@property(nonatomic,readonly,nullable) NSString *missionPrompt;
@property(nonatomic,readonly) BOOL hasReachableMissionContact;
@property(nonatomic,readonly) BOOL carClue;
@property(nonatomic,readonly) float exchangePhase;
- (BOOL)shotReady:(float)aspect;
@property(nonatomic,readonly) NSSet<NSString *> *ridersInCurrentCar;
@property(nonatomic) float cameraYaw, cameraPitch;
@property(nonatomic) BOOL photoMode;
@property(nonatomic,readonly) float playerBase, elapsed;
@property(nonatomic,readonly) HarborFollowCamera followCamera;
@property(nonatomic,readonly) NSString *toast;
@property(nonatomic,readonly) HMissionLog *missions;
- (nullable instancetype)initWithDirectory:(nullable NSURL *)directory content:(nullable NSData *)content error:(NSError **)error;
- (nullable instancetype)initWithDirectory:(nullable NSURL *)directory content:(nullable NSData *)content
                              deferTraffic:(BOOL)defer error:(NSError **)error;
- (BOOL)startTraffic:(NSError **)error;
// Experimental city-service observation only; enable before startTraffic:.
// No traffic control, mission or save-state effects. Disabled by default.
- (BOOL)enableServiceResponsePilot;
@property(nonatomic,readonly) NSDictionary *serviceResponseReview;
@property(nonatomic,readonly) unsigned civicAlert;
@property(nonatomic) BOOL checkpointingEnabled;
- (nullable NSDictionary *)takeCompletedCheckpoint:(BOOL *)completed;
- (BOOL)restoreCompletedCheckpoint:(NSDictionary *)row error:(NSError **)error;
- (BOOL)installQuestPack:(NSData *)data error:(NSError **)error;
- (void)notice:(NSString *)message;
- (HEffects)tick:(HarborInput)input dt:(float)dt aspect:(float)aspect;
- (HCar *)parkedCar:(NSInteger)index generation:(NSInteger)generation;
- (BOOL)clear:(simd_float2)point radius:(float)radius;
- (NSSet<NSString *> *)photoTargets:(float)aspect;
@end

// MARK: - Guidance

// The city supplies ground heights and obstruction tests. This object owns
// the gameplay lens, final camera pose and world-space mission markers.
@class LCActorBatch;
@interface HGuidance : NSObject
- (instancetype)initWithCamera:(SCNNode *)camera parent:(SCNNode *)parent;
- (instancetype)initWithMetal;
@property(nonatomic,readonly) simd_float4x4 pose;
@property(nonatomic,readonly) float verticalFOV;
- (void)aimFrom:(simd_float3)eye target:(simd_float3)target floor:(float)floor fieldOfView:(float)fov;
- (void)updateMarkers:(float)dt actor:(simd_float3)actor hasActor:(BOOL)hasActor
                 zone:(simd_float3)zone hasZone:(BOOL)hasZone;
- (void)submitMarkers:(LCActorBatch *)batch envelope:(const simd_float3 * _Nullable)point;
@end

// MARK: - VehicleArt

typedef NS_ENUM(NSInteger, HVehiclePanel) {
    HVehiclePanelHood, HVehiclePanelFrontLeft, HVehiclePanelFrontRight,
    HVehiclePanelRearLeft, HVehiclePanelRearRight
};
typedef struct { simd_float3 center; simd_float2 extent; } HVehicleFloorPan;
typedef struct { uint32_t paint; NSInteger disc, livery, wear; } HVehicleFinish;

FOUNDATION_EXPORT HVehicleFinish HVehicleFinishForCar(HCar *car);
FOUNDATION_EXPORT uint32_t HVehicleLiveryPaint(NSInteger livery);
FOUNDATION_EXPORT CGColorRef HVehicleCreatePaintColor(uint32_t rgb) CF_RETURNS_RETAINED;

typedef NS_ENUM(uint8_t, HVehicleMetalSurface) {
    HVehicleMetalBody, HVehicleMetalIvory, HVehicleMetalWindow, HVehicleMetalRubber,
    HVehicleMetalMolding, HVehicleMetalChrome, HVehicleMetalInterior, HVehicleMetalEngine,
    HVehicleMetalUnderbody, HVehicleMetalFascia, HVehicleMetalTail, HVehicleMetalSpare,
    HVehicleMetalAmber, HVehicleMetalWheel, HVehicleMetalTransit,
    HVehicleMetalBeaconBase, HVehicleMetalBeaconCap
};
typedef struct {
    float p[3];
    int8_t n[4];
    __fp16 uv[2];
    uint8_t rgba[4];
} HVMetalVertex;

@interface HVehicleMetalPart : NSObject
@property(nonatomic, readonly) HVehicleMetalSurface surface;
@property(nonatomic, readonly) NSData *vertices, *indices;
@property(nonatomic, readonly) NSUInteger cabinStart;
@end

typedef struct { simd_float3 pivot, axis; float radians; } HVehicleMetalHinge;
typedef struct {
    uint32_t color, emission;
    float specular, gloss, alpha, reflection;
    BOOL doubleSided;
    simd_float4x4 panelData;
} HVehicleMetalMaterial;

@class HVehicleDent;
FOUNDATION_EXPORT id _Nullable HVehicleTransitSignImage(NSString *text, BOOL side);

@interface HVehicleMounted : NSObject
@property(nonatomic, readonly) SCNNode *near, *far;
@property(nonatomic, readonly) NSArray<SCNNode *> *wheels;
@property(nonatomic, readonly) HVehicleFinish finish;
@property(nonatomic, readonly, nullable) SCNNode *transitSigns; // fixed bus header, shared across both LODs
@end

@interface HVehicleArt : NSObject
@property(nonatomic, readonly) float radius, wheelbase, wheelWidth;
@property(nonatomic, readonly) NSInteger nearTrim, farTrim;
@property(nonatomic, readonly) HVehicleFloorPan floorPan;
@property(nonatomic, readonly) simd_float3 headLamp; // one positive-X lens socket
@property(nonatomic, readonly) NSData *shadowHullPositions, *shadowHullFaces;
@property(nonatomic, readonly) NSArray<HVehicleMetalPart *> *metalParts, *metalDistantParts;
@property(nonatomic, readonly) HVehicleMetalPart *metalNearWheel, *metalFarWheel;
@property(nonatomic, readonly) NSArray<HVehicleMetalPart *> *metalTransitParts, *metalBeaconParts;
@property(nonatomic, readonly) NSArray *metalReflectionFaces, *metalWheelImages, *metalSigns;
@property(nonatomic, readonly, nullable) id metalShade, metalDetail, metalRoad;
@property(nonatomic, readonly) simd_float3 metalRoof;
- (HVehicleMetalHinge)metalHinge:(HVehiclePanel)panel;
- (simd_float3)metalWheelCenter:(NSUInteger)wheel;
- (BOOL)metalTransitSide:(NSUInteger)face;
- (nullable id)metalTexture:(HVehicleMetalSurface)surface;
- (HVehicleMetalMaterial)metalMaterial:(HVehicleMetalSurface)surface finish:(HVehicleFinish)finish trimOnly:(BOOL)trimOnly;
- (nullable HVehicleDent *)metalDent:(uint32_t)damage model:(HCarModel *)model;
- (nullable instancetype)initWithModelURL:(NSURL *)model materials:(NSURL *)materials error:(NSError **)error;
- (HVehicleMounted *)mountOn:(SCNNode *)root finish:(HVehicleFinish)finish;
- (HVehicleMounted *)mountOn:(SCNNode *)root finish:(HVehicleFinish)finish lazyNear:(BOOL)lazyNear;
- (void)ensureNear:(HVehicleMounted *)mounted;
- (HVehicleMounted *)mountOn:(SCNNode *)root paint:(uint32_t)paint disc:(NSInteger)disc livery:(NSInteger)livery wear:(NSInteger)wear;
- (void)setDamage:(uint32_t)damage model:(HCarModel *)model on:(HVehicleMounted *)mounted departing:(void (^ _Nullable)(HVehiclePanel, SCNNode *))departing;
- (void)setOpening:(float)fraction forPanel:(HVehiclePanel)panel on:(HVehicleMounted *)mounted;
// The dark/light variants share geometry buffers but not electrical state.
- (void)setLampPower:(BOOL)powered on:(HVehicleMounted *)mounted;
- (void)setTransitDisplay:(HBusRun *)run on:(HVehicleMounted *)mounted;
- (void)repaint:(HVehicleMounted *)mounted to:(uint32_t)paint;
@end

@interface HVehicleArtLibrary : NSObject
- (void)applyNightLighting:(float)amount;
- (HVehicleArt *)required:(HCarModel *)model;
- (HVehicleArt *)requiredMetal:(HCarModel *)model;
- (void)prefetchMetal:(nullable HCarModel *)model;
- (nullable HVehicleArt *)loadDirectory:(NSURL *)directory profile:(HCarModel *)model error:(NSError **)error;
@end

// Draw data remains valid for the duration of the callback. Keep the NSData
// owners if a renderer carries the submission across frames.
typedef void (^HVehicleMetalDraw)(HVehicleMetalPart *part, NSData *vertices, NSData *indices,
    NSRange indexRange, simd_float4x4 transform, HVehicleMetalMaterial material,
    id _Nullable texture, id _Nullable detail, id _Nullable sign, BOOL powered);

@interface HVehicleMetalState : NSObject
@property(nonatomic, readonly) HVehicleArt *art;
@property(nonatomic) HVehicleFinish finish;
@property(nonatomic, readonly) uint32_t damage;
- (instancetype)initWithArt:(HVehicleArt *)art car:(HCar *)car;
- (void)setDamage:(uint32_t)damage;
- (void)drawsNear:(BOOL)near opening:(float)opening panel:(HVehiclePanel)panel powered:(BOOL)powered
             bus:(nullable HBusRun *)bus block:(HVehicleMetalDraw)draw;
// Panels detached by the current impact use the full-detail damaged shell.
- (void)drawDetachedPanel:(HVehiclePanel)panel block:(HVehicleMetalDraw)draw;
- (simd_float3)detachedPivot:(HVehiclePanel)panel;
- (HVehicleMetalState *)snapshotForDebris;
@end

// MARK: - VehicleDamage

FOUNDATION_EXPORT NSInteger HVehiclePanelLevel(HVehiclePanel panel, uint32_t damage);

@interface HPanelDebris : VehiclePanelDebris
- (void)launchPanel:(HVehiclePanel)panel node:(SCNNode *)node car:(HCar *)car chassis:(SCNNode *)chassis parent:(SCNNode *)parent;
- (void)launchMetalPanel:(HVehiclePanel)panel state:(HVehicleMetalState *)state car:(HCar *)car chassis:(simd_float4x4)chassis;
- (void)enumerateMetal:(void (^)(HVehicleMetalState *state, HVehiclePanel panel, simd_float4x4 transform, float opacity))block;
@end

@interface HVehicleDent : VehicleDent
- (instancetype)initWithDamage:(uint32_t)damage model:(HCarModel *)model crown:(float)crown stamps:(VehicleImpactStamps *)stamps tint:(CGColorRef)tint;
- (nullable id)metalDamageImageForSurface:(HVehicleMetalSurface)surface baseDetail:(nullable id)detail;
- (NSArray<SCNMaterial *> *)materialsFor:(SCNGeometry *)source;
@end

// MARK: - Renderer

typedef struct { simd_float4x4 pose; simd_float4 travel; } HCarGround;
HCarGround HFitCarGround(HCar *car, float wheelWidth, float contact, float (NS_NOESCAPE ^surface)(simd_float2));

@class WorldScene;

@class HCharacterVisualLibrary;
@protocol HCharacterVisualSource;
@interface HRenderer : NSObject
// Read-only native witness of the actual selected skin and sampled action.
- (nullable NSDictionary *)characterReceiptForIdentity:(NSString *)identity;
@property(nonatomic, readonly, nullable) SCNScene *scene;
@property(nonatomic, readonly) int playerFootContacts;
@property(nonatomic, readonly) float soundNight;
@property(nonatomic, readonly, nullable) SCNNode *camera;
@property(nonatomic, readonly) simd_float4x4 streetCamera;
@property(nonatomic, readonly) float streetVerticalFOV;
- (nullable instancetype)initWithWorld:(HWorld *)world scene:(nullable SCNScene *)scene camera:(nullable SCNNode *)camera
                       parent:(nullable SCNNode *)parent worldScene:(WorldScene *)worldScene;
- (nullable instancetype)initWithWorld:(HWorld *)world scene:(nullable SCNScene *)scene camera:(nullable SCNNode *)camera
                       parent:(nullable SCNNode *)parent worldScene:(WorldScene *)worldScene characters:(id<HCharacterVisualSource>)characters;
- (void)updateWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport;
// Submit one complete game frame. Diagnostics must use the same SceneKit transaction boundary.
- (void)publishWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport cameraPose:(const simd_float4x4 * _Nullable)cameraPose;
- (void)updateWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport cameraPose:(const simd_float4x4 * _Nullable)cameraPose;
- (simd_float3)followEye:(HarborCameraFrame)frame world:(HWorld *)world;
@end

// MARK: - Road guidance

// Presentation-only route cache. Caller supplies an already-visible target;
// it never receives a mission definition, hidden actor ID, or quest state.
@interface HNavigationGuide : NSObject
@property(nonatomic,readonly,nullable) HNavigationRoute *route;
@property(nonatomic,readonly,nullable) NSString *district;
@property(nonatomic,readonly) BOOL hasDestination,personal;
- (instancetype)initWithNavigation:(nullable id<HNavigation>)navigation;
- (void)updateFrom:(simd_float3)start yaw:(float)yaw driving:(BOOL)driving
                to:(simd_float3)destination active:(BOOL)active personal:(BOOL)personal;
@end

// MARK: - HUD

typedef struct {
    CGSize viewport;
    CGPoint position, parked, targets[3];
    int targetCount;
    unsigned civicAlert;
    float yaw, cameraYaw, elapsed;
    bool driving, hasParked, carClue, frontPage, photoMode, shotReady;
} HarborHUDFrame;

typedef NS_ENUM(NSInteger, HMapSymbol) { HMapPlayer,HMapObjective,HMapAlternative,HMapParked,HMapWaypoint };
SKShapeNode *HMapSymbolNode(HMapSymbol symbol);
NSString *HMapDistance(float metres);
@interface HMapRoute : SKNode
- (void)setRoadRoute:(nullable HNavigationRoute *)route personal:(BOOL)personal;
- (void)setPointsPerMetre:(CGFloat)scale;
@end

@interface HMapOverview : SKNode
@property(nonatomic,readonly,nullable) NSValue *waypoint; // CGPoint in world metres
@property(nonatomic,readonly) SKNode *chartRoot;
- (instancetype)initWithLow:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit;
- (void)setDistricts:(NSArray<NSDictionary *> *)districts;
- (void)setRoadRoute:(nullable HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested district:(nullable NSString *)district;
- (void)openAt:(CGPoint)player;
- (void)updateFrame:(HarborHUDFrame)frame safe:(CGRect)safe brief:(nullable NSString *)brief;
- (void)moveCursor:(CGPoint)delta; // screen points, north up
- (void)confirmWaypoint;
- (void)clearWaypoint;
- (void)zoom:(CGFloat)logScale at:(CGPoint)screen;
- (void)beginPan:(CGPoint)screen;
- (void)pan:(CGPoint)screen;
- (void)endPan;
- (void)setCheckpointResetAvailable:(BOOL)available;
- (void)confirmCheckpointRestart;
- (void)cancelCheckpointRestart;
- (BOOL)consumeCheckpointRestart;
- (void)checkpointResetFinished:(BOOL)success;
- (BOOL)click:(CGPoint)screen; // YES requests close
@end

@protocol HGameplayHUD <NSObject>
- (void)setEvidenceImage:(id)image;
@property(nonatomic) BOOL mapOpen;
@property(nonatomic,readonly,nullable) NSValue *waypoint;
- (void)setNavigationDistricts:(NSArray<NSDictionary *> *)districts;
- (void)setRoadRoute:(nullable HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested
             district:(nullable NSString *)district currentDistrict:(nullable NSString *)currentDistrict;
- (void)setCheckpointResetAvailable:(BOOL)available;
- (void)confirmCheckpointRestart;
- (BOOL)consumeCheckpointRestart;
- (void)checkpointResetFinished:(BOOL)success;
- (void)moveMapCursor:(CGPoint)delta;
- (void)confirmMapWaypoint;
- (void)clearMapWaypoint;
- (void)zoomMap:(CGFloat)logScale;
- (instancetype)initWithCity:(id<HCity>)city low:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit;
- (void)updateFrame:(HarborHUDFrame)frame message:(nullable NSString *)message prompt:(nullable NSString *)prompt;
- (void)shutter;
@end

@interface HHUD : SKScene <HGameplayHUD>
@property(nonatomic,nullable) SKTexture *evidence;
@property(nonatomic) BOOL mapOpen;
@end

#if TARGET_OS_OSX
@interface HPolygonChart : NSObject
- (nullable instancetype)initWithCity:(id<HCity>)city low:(CGPoint)low high:(CGPoint)high;
- (void)drawOn:(FXHUDCanvas *)canvas center:(CGPoint)worldCenter origin:(CGPoint)screenCenter
         scale:(CGFloat)scale yaw:(CGFloat)yaw bounds:(CGRect)bounds;
@end
void HPolygonSymbol(FXHUDCanvas *canvas,HMapSymbol symbol,CGPoint point,CGFloat angle,CGFloat scale);

@interface HPolygonMap : NSObject
@property(nonatomic,readonly,nullable) NSValue *waypoint; // CGPoint in world metres
@property(nonatomic,readonly) CGRect pane;
- (void)drawOn:(FXHUDCanvas *)canvas chart:(HPolygonChart *)chart;
- (instancetype)initWithLow:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit;
- (void)setDistricts:(NSArray<NSDictionary *> *)districts;
- (void)setRoadRoute:(nullable HNavigationRoute *)route personal:(BOOL)personal requested:(BOOL)requested district:(nullable NSString *)district;
- (void)openAt:(CGPoint)player;
- (void)updateFrame:(HarborHUDFrame)frame safe:(CGRect)safe brief:(nullable NSString *)brief;
- (void)moveCursor:(CGPoint)delta; // screen points, north up
- (void)confirmWaypoint;
- (void)clearWaypoint;
- (void)zoom:(CGFloat)logScale at:(CGPoint)screen;
- (void)beginPan:(CGPoint)screen;
- (void)pan:(CGPoint)screen;
- (void)endPan;
- (void)setCheckpointResetAvailable:(BOOL)available;
- (void)confirmCheckpointRestart;
- (void)cancelCheckpointRestart;
- (BOOL)consumeCheckpointRestart;
- (void)checkpointResetFinished:(BOOL)success;
- (BOOL)click:(CGPoint)screen; // YES requests close
@end

@interface HPolygonHUD : NSObject <HGameplayHUD,ScreenInput,FXPolygonHUD>
@property(nonatomic,readonly) CGSize size;
@property(nonatomic,readonly) CGRect pane;
@property(nonatomic) BOOL mapOpen;
@end
#endif

// MARK: - Sound

float HSoundApproach(float current,float target,float seconds,float constant);
float HSoundMotorRate(float speed,float accelerator,int diesel);
float HSoundPlayerGain(float speed,float accelerator);
float HSoundRoadGain(float speed);
float HSoundTrafficGain(float distance,float speed,float visibility);
float HSoundPan(float side,float distance);
float HSoundTownGain(float activeTraffic,float night,float shelter);
float HSoundWaterGain(float coast,float shelter);
float HSoundStepGain(float speed,int landing);
int HSoundHiddenFoot(float *phase,float metres,float speed,float dt,int grounded);
int HSoundFootContacts(double before,double after);

@interface HAudio : NSObject
- (void)setPaused:(BOOL)paused;
- (void)setEnabled:(BOOL)enabled;
- (void)playWhistle;
- (void)updateWorld:(HWorld *)world listener:(simd_float3)eye yaw:(float)yaw night:(float)night
             throttle:(float)throttle footContacts:(int)footContacts dt:(float)dt;
@end

// MARK: - Session

@interface HSession : NSObject
@property(nonatomic, readonly) HWorld *world;
@property(nonatomic, readonly) HCharacterVisualLibrary *characterLibrary;
@property(nonatomic, readonly) BOOL insideLocalInterior;
@property(nonatomic, readonly, nullable) SKScene *hud;
// Production simulation startup without presentation; callers tick HWorld,
// not the display session, and create a renderer only for actual evidence.
- (nullable instancetype)initSimulationWithMapDirectory:(nullable NSURL *)map;
- (nullable instancetype)initWithMapDirectory:(NSURL *)map scene:(nullable SCNScene *)scene camera:(nullable SCNNode *)camera
                              parent:(nullable SCNNode *)parent worldScene:(WorldScene *)worldScene;
- (nullable instancetype)initWithMapDirectory:(nullable NSURL *)map questPack:(nullable NSData *)pack checkpoints:(BOOL)enabled
                 checkpointDirectory:(nullable NSURL *)checkpointDirectory scene:(nullable SCNScene *)scene camera:(nullable SCNNode *)camera
                              parent:(nullable SCNNode *)parent worldScene:(WorldScene *)worldScene;
- (nullable instancetype)initWithMapDirectory:(nullable NSURL *)map questPack:(nullable NSData *)pack checkpoints:(BOOL)enabled
                 checkpointDirectory:(nullable NSURL *)checkpointDirectory scene:(nullable SCNScene *)scene camera:(nullable SCNNode *)camera
                              parent:(nullable SCNNode *)parent worldScene:(WorldScene *)worldScene hudClass:(Class)hudClass;
@property(nonatomic,readonly,nullable) id<HGameplayHUD> hudController;
- (BOOL)loadQuestPack:(NSData *)data;
- (void)setSoundEnabled:(BOOL)enabled;
- (void)tick:(float)dt input:(HarborInput)input viewport:(CGSize)viewport;
@end

NS_ASSUME_NONNULL_END

