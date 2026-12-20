#pragma once

#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
#import "../../../plugins/city/native/CityNative.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - Input

typedef struct {
    simd_float2 move, look, lookDelta;
    float gas, brake;
    bool interact, togglePhoto, shutter, jump;
} HarborInput;

// Catch-up ticks keep held controls. Only the first tick sees taps and mouse motion.
static inline HarborInput HarborConsumeInput(HarborInput *pending) {
    HarborInput step = *pending;
    pending->lookDelta = 0;
    pending->interact = pending->togglePhoto = pending->shutter = pending->jump = false;
    return step;
}

// MARK: - Camera

typedef struct {
    simd_float3 carCenter;
    simd_float3 approachPosition;
    float approachYaw;
    float blend;
    bool hasApproach;
    bool hasApproachYaw;
} HarborFollowCamera;

typedef struct {
    simd_float3 focus, boom, target;
    float fieldOfView;
} HarborCameraFrame;

HarborFollowCamera HarborFollowCameraMake(void);
void HarborFollowCameraWalk(HarborFollowCamera *camera, float dt);
void HarborFollowCameraFollowCar(HarborFollowCamera *camera, simd_float3 center);
void HarborFollowCameraEnter(HarborFollowCamera *camera, simd_float3 player, simd_float3 car,
                             bool seated, float *yaw, bool hasHeading, float heading, float dt);
HarborCameraFrame HarborFollowCameraFrame(HarborFollowCamera camera, simd_float3 player,
                                           simd_float3 forward, float pitch);

// MARK: - Types

static inline simd_float2 HForward(float yaw) { return (simd_float2){sinf(yaw),-cosf(yaw)}; }
static inline float HBearing(simd_float2 v) { return atan2f(v.x,-v.y); }
static inline float HShortAngle(float a) { return atan2f(sinf(a),cosf(a)); }
static inline float HClamp(float v,float low,float high) { return fminf(high,fmaxf(low,v)); }
NSArray<NSURL *> *HDataDirectories(void);
NSURL *HDataDirectory(void);
@class HBusRun;
@interface HPatrol : NSObject <NSCopying>
@property(nonatomic,copy) NSArray<NSValue *> *route;
@property(nonatomic) float speed;
@property(nonatomic) NSInteger next;
@property(nonatomic,nullable) NSNumber *flow;
@property(nonatomic,nullable) id<HSignal> crossing;
@property(nonatomic) BOOL waiting;
@property(nonatomic,readonly) BOOL lastLeg;
- (void)advance;
- (float)safeSpeedFrom:(simd_float2)point brake:(float)brake;
- (simd_float2)lookAheadFrom:(simd_float2)point metres:(float)metres;
@end

@interface HCarModel : NSObject
@property(nonatomic,copy) NSString *identifier;
@property(nonatomic) float radius, height;
@property(nonatomic,readonly) float wheelbase, rearOffset, lift;
@property(nonatomic) simd_float2 halfSize, hinge;
@property(nonatomic) simd_float3 seat;
- (simd_float3)center:(int)index;
+ (instancetype)sedan NS_SWIFT_NAME(sedanModel());
+ (nullable NSArray<HCarModel *> *)lineupIn:(NSURL *)directory error:(NSError **)error;
+ (nullable NSArray<HCarModel *> *)busesIn:(NSURL *)directory error:(NSError **)error;
@end
@interface HCar : NSObject <NSCopying>
@property(nonatomic,copy) NSString *identifier;
@property(nonatomic) simd_float2 position;
@property(nonatomic) float yaw,speed,steering;
@property(nonatomic) NSInteger style;
@property(nonatomic) HCarModel *model;
@property(nonatomic,nullable) NSNumber *travelHeight;
@property(nonatomic,nullable) HBusRun *bus;
@property(nonatomic,nullable) HPatrol *patrol;
@property(nonatomic,readonly,nullable) NSNumber *flow;
@property(nonatomic) uint32_t damage;
- (instancetype)initWithID:(NSString *)identifier position:(simd_float2)position yaw:(float)yaw style:(NSInteger)style model:(HCarModel *)model;
@end

typedef NS_ENUM(NSInteger, HActivity) { HActivityOnFoot, HActivityDriving, HActivityRiding };
typedef NS_ENUM(NSInteger, HGait) { HGaitIdle, HGaitWalk, HGaitRun };
typedef NS_ENUM(NSInteger, HReaction) { HReactionNone, HReactionBumped, HReactionTalking };
@interface HPerson : NSObject
@property(nonatomic,copy) NSString *identifier, *appearance;
@property(nonatomic,copy,nullable) NSString *vehicleIdentifier;
@property(nonatomic) simd_float2 position;
@property(nonatomic) float yaw,speed,reactionElapsed,reactionDuration;
@property(nonatomic,nullable) HPatrol *patrol;
@property(nonatomic) HActivity activity;
@property(nonatomic) HGait gait;
@property(nonatomic) HReaction reaction;
@property(nonatomic,nullable) NSNumber *jumpElapsed,*swingAge,*restingYaw;
@property(nonatomic) BOOL touchingPlayer;
- (instancetype)initWithID:(NSString *)identifier position:(simd_float2)position yaw:(float)yaw appearance:(NSString *)appearance;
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

// MARK: - Mission

typedef struct { NSInteger missionIndex, stepIndex; float stepBeganAt; } HarborMissionState;
typedef struct {
    simd_float2 zone;
    float radius;
    bool hasZone, requiresVehicle, vehicle, stop;
} HarborArrival;

// The decoder owns the step and the world owns its actors. Only the cursor
// and the prompt clock survive a call into the mission rules.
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
- (BOOL)record:(NSString *)kind actor:(nullable NSString *)actor position:(simd_float2)position driving:(BOOL)driving
         speed:(float)speed actors:(nullable NSSet<NSString *> *)actors time:(float)time;
@end
NSArray<NSDictionary *> * _Nullable HDecodeMissions(NSData *data, NSSet<NSString *> *actors, NSSet<NSString *> *cars,
                                                     BOOL allowEmpty, NSError **error);

// MARK: - Motion

@interface HMovement : NSObject
@property(nonatomic, readonly) NSString *take;
@property(nonatomic, readonly) float metresPerSecond;
@property(nonatomic, readonly) NSInteger strides;
@property(nonatomic, readonly) double leftStance;
- (double)offsetForPhase:(double)phase duration:(double)duration NS_SWIFT_NAME(offset(phase:duration:));
@end

@interface HMotionSet : NSObject
@property(nonatomic, readonly) NSString *idle;
@property(nonatomic, readonly) HMovement *walk;
@property(nonatomic, readonly) HMovement *run;
- (nullable HMovement *)movement:(NSString *)slot;
- (NSString *)slotForGait:(HGait)gait speed:(float)speed scale:(float)scale rate:(float *)rate
    NS_SWIFT_NAME(slot(gait:speed:scale:rate:));
@end

@interface HMotionLibrary : NSObject
@property(nonatomic, readonly) NSString *jump;
+ (nullable instancetype)load:(NSURL *)directory error:(NSError **)error NS_SWIFT_NAME(load(from:));
+ (nullable instancetype)decode:(NSData *)data error:(NSError **)error NS_SWIFT_NAME(decode(_:));
- (HMotionSet *)motions:(NSString *)appearance;
@end

// MARK: - Person

static const float HSwingContact = 0.14f, HSwingDuration = 0.39f;
HGait HGaitForSpeed(HGait gait, float speed);

@interface HPerson (Behavior)
- (void)enter:(HActivity)activity vehicle:(nullable NSString *)vehicle at:(simd_float2)point NS_SWIFT_NAME(enter(_:vehicle:at:));
- (void)advanceJump:(BOOL)pressed dt:(float)dt;
- (void)startPatrol:(HPatrol *)path NS_SWIFT_NAME(startPatrol(_:));
- (void)turnToward:(float)target dt:(float)dt;
- (void)react:(HReaction)reaction;
- (BOOL)advanceReaction:(float)dt facing:(simd_float2)point NS_SWIFT_NAME(advanceReaction(dt:facing:));
- (void)followObjective:(float)dt time:(float)time NS_SWIFT_NAME(followObjective(dt:time:));
- (void)update:(float)dt near:(HPerson *)player time:(float)time NS_SWIFT_NAME(update(dt:near:time:));
- (float)jumpHeight;
- (float)jumpProgress;
- (float)swingExtension;
- (BOOL)visibleFrom:(simd_float3)eye height:(float (NS_NOESCAPE ^)(void))height position:(simd_float3 *)position NS_SWIFT_NAME(visible(from:height:position:));
@end

// MARK: - Physics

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

@interface HPhysicsStreet : NSObject
@property(nonatomic, strong) id<HCity> city;
@property(nonatomic, copy, nullable) NSString *driving;
@property(nonatomic, strong, nullable) NSNumber *level;
@end

@interface HPhysicsStrike : NSObject
@property(nonatomic) simd_float2 origin, direction;
@property(nonatomic) float reach;
@end

@interface HCarPhysics : NSObject
@property(nonatomic, readonly, nullable) HPhysicsStrike *strike;
- (nullable HCarRide *)rideFor:(NSString *)identifier;
- (void)step:(NSArray<HCar *> *)cars dt:(float)dt driver:(nullable HPhysicsDriver *)driver
      street:(nullable HPhysicsStreet *)street gates:(NSArray<HGarageGate *> *)gates
    controls:(BOOL (^)(HCar *, HCarControls *))controls;
@end

@interface HCarObstacle : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic) simd_float2 position, halfSize;
@end

@interface HCar (Physics)
- (BOOL)overlaps:(HCar *)other margin:(float)margin;
- (HCarControls)drive:(HarborInput)input dt:(float)dt;
- (HCarObstacle *)obstacle;
- (nullable NSNumber *)signalLimitIn:(id<HCity>)city time:(float)time;
+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals;
- (HCarControls)trafficControls:(float)dt player:(simd_float2)player cars:(NSArray<HCarObstacle *> *)cars
                      playerCar:(nullable NSString *)playerCar walkers:(NSArray<NSValue *> *)walkers approach:(nullable NSNumber *)approach;
@end

// MARK: - Transition

typedef NS_ENUM(NSInteger, HCarSide) { HCarSideLeft, HCarSideRight };
typedef NS_ENUM(NSInteger, HCarDirection) { HCarEntry, HCarExit };
typedef struct { simd_float2 offset; float opening, lift; } HCarSample;
typedef BOOL (^HCarClear)(simd_float2);

NSString *HCarEntryTake(HCarSide side);
NSString *HCarExitTake(HCarSide side);
HDamageZone HCarDoorZone(HCarSide side);

@interface HCarPose : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic) HCarSide side;
@property(nonatomic) HCarDirection direction;
@property(nonatomic) HCarSample sample;
@property(nonatomic) float progress;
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
- (void)step:(HPerson *)player car:(HCar *)car dt:(float)dt;
@end

@interface HCar (Transition)
- (simd_float2)worldPoint:(simd_float2)offset;
- (float)bodyDistanceTo:(simd_float2)point;
- (nullable NSArray<NSValue *> *)approachFrom:(simd_float2)start to:(simd_float2)stance clear:(HCarClear)clear;
@end

// MARK: - Transit

@interface HBusStop : NSObject
@property(nonatomic, readonly) simd_float2 sign, direction;
@property(nonatomic, readonly) float metres;
- (BOOL)reserves:(simd_float3)pose;
@end

@interface HBusRun : NSObject <NSCopying>
@property(class, nonatomic, readonly) float duration;
@property(nonatomic, readonly, copy) NSArray<HBusStop *> *stops;
@property(nonatomic, readonly) NSInteger next;
@property(nonatomic, readonly) float dwell, opening;
- (nullable instancetype)initWithRoute:(NSArray<NSValue *> *)route signs:(NSArray<NSValue *> *)signs model:(HCarModel *)model error:(NSError **)error;
- (float)speedLimitFor:(HPatrol *)path rear:(simd_float2)rear nose:(simd_float2)nose speed:(float)speed dt:(float)dt;
@end

// MARK: - World

typedef struct { bool flash, photoTaken; } HEffects;
@interface HWorld : NSObject
@property(nonatomic,readonly) id<HCity> city;
@property(nonatomic,readonly) HCarPhysics *physics;
@property(nonatomic,readonly) NSArray<HGarageGate *> *gates;
@property(nonatomic,readonly) NSString *credit;
@property(nonatomic) HPerson *player;
@property(nonatomic,copy) NSArray<HPerson *> *npcs;
@property(nonatomic,copy) NSArray<HCar *> *cars;
@property(nonatomic,readonly,nullable) HCar *currentCar;
@property(nonatomic,readonly,nullable) HCarTransition *carTransition;
@property(nonatomic,readonly,nullable) HCarPose *driverPose;
@property(nonatomic,readonly,nullable) NSString *occupiedCar, *lastCar, *targetID;
@property(nonatomic,readonly,nullable) NSValue *targetZone, *target;
@property(nonatomic,readonly) NSSet<NSString *> *ridersInCurrentCar;
@property(nonatomic) float cameraYaw, cameraPitch;
@property(nonatomic) BOOL photoMode;
@property(nonatomic,readonly) float playerBase, elapsed;
@property(nonatomic,readonly) HarborFollowCamera followCamera;
@property(nonatomic,readonly) NSString *toast;
@property(nonatomic,readonly) HMissionLog *missions;
- (nullable instancetype)initWithDirectory:(nullable NSURL *)directory content:(nullable NSData *)content error:(NSError **)error;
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
@interface HGuidance : NSObject
- (instancetype)initWithCamera:(SCNNode *)camera parent:(SCNNode *)parent;
- (void)aimFrom:(simd_float3)eye target:(simd_float3)target floor:(float)floor fieldOfView:(float)fov
    NS_SWIFT_NAME(aim(from:target:floor:fieldOfView:));
- (void)updateMarkers:(float)dt actor:(simd_float3)actor hasActor:(BOOL)hasActor
                 zone:(simd_float3)zone hasZone:(BOOL)hasZone
    NS_SWIFT_NAME(updateMarkers(_:actor:hasActor:zone:hasZone:));
@end

// MARK: - People

@interface HSkinnedPerson : NSObject
@property(nonatomic, readonly) SCNNode *node, *skeleton;
+ (nullable instancetype)make:(NSString *)appearance NS_SWIFT_NAME(make(_:));
- (void)setVisible:(BOOL)visible;
- (void)apply:(nullable HPerson *)person driverTake:(nullable NSString *)take progress:(float)progress dt:(float)dt
    NS_SWIFT_NAME(apply(_:driverTake:progress:dt:));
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

@interface HVehicleMounted : NSObject
@property(nonatomic, readonly) SCNNode *near, *far;
@property(nonatomic, readonly) NSArray<SCNNode *> *wheels;
@property(nonatomic, readonly) HVehicleFinish finish;
@end

@interface HVehicleArt : NSObject
@property(nonatomic, readonly) float radius, wheelbase, wheelWidth;
@property(nonatomic, readonly) NSInteger nearTrim, farTrim;
@property(nonatomic, readonly) HVehicleFloorPan floorPan;
- (nullable instancetype)initWithModelURL:(NSURL *)model materials:(NSURL *)materials error:(NSError **)error NS_SWIFT_NAME(init(modelURL:materials:));
- (HVehicleMounted *)mountOn:(SCNNode *)root finish:(HVehicleFinish)finish NS_SWIFT_NAME(mount(on:finish:));
- (HVehicleMounted *)mountOn:(SCNNode *)root paint:(uint32_t)paint disc:(NSInteger)disc livery:(NSInteger)livery wear:(NSInteger)wear NS_SWIFT_NAME(mount(on:paint:disc:livery:wear:));
- (void)setDamage:(uint32_t)damage model:(HCarModel *)model on:(HVehicleMounted *)mounted departing:(void (^ _Nullable)(HVehiclePanel, SCNNode *))departing NS_SWIFT_NAME(setDamage(_:model:on:departing:));
- (void)setOpening:(float)fraction forPanel:(HVehiclePanel)panel on:(HVehicleMounted *)mounted NS_SWIFT_NAME(setOpening(_:for:on:));
- (void)repaint:(HVehicleMounted *)mounted to:(uint32_t)paint;
@end

@interface HVehicleArtLibrary : NSObject
- (HVehicleArt *)required:(HCarModel *)model;
- (nullable HVehicleArt *)loadDirectory:(NSURL *)directory profile:(HCarModel *)model error:(NSError **)error NS_SWIFT_NAME(load(directory:profile:));
@end

// MARK: - VehicleDamage

FOUNDATION_EXPORT NSInteger HVehiclePanelLevel(HVehiclePanel panel, uint32_t damage);
FOUNDATION_EXPORT SCNGeometrySource *HVehicleGlassCoordinates(const SCNVector3 *positions, const SCNVector3 *normals, NSUInteger count);
FOUNDATION_EXPORT CGContextRef HVehicleCanvas(size_t width, size_t height) CF_RETURNS_RETAINED;

@interface HPanelDebris : NSObject
- (void)launchPanel:(HVehiclePanel)panel node:(SCNNode *)node car:(HCar *)car chassis:(SCNNode *)chassis parent:(SCNNode *)parent;
- (void)update:(float)dt;
@end

@interface HImpactStamps : NSObject
- (instancetype)initWithMask:(CGImageRef)mask;
@property(nonatomic, readonly) CGImageRef scrape, crack;
@end

@interface HVehicleDent : NSObject
- (instancetype)initWithDamage:(uint32_t)damage model:(HCarModel *)model crown:(float)crown stamps:(HImpactStamps *)stamps tint:(CGColorRef)tint;
- (simd_float3)point:(simd_float3)point;
- (SCNGeometry *)bend:(SCNGeometry *)source positions:(NSArray<NSNumber *> *)positions normals:(NSArray<NSNumber *> *)normals;
- (NSArray<SCNMaterial *> *)materialsFor:(SCNGeometry *)source;
@end

// MARK: - Renderer

typedef struct { simd_float4x4 pose; simd_float4 travel; } HCarGround;
HCarGround HFitCarGround(HCar *car, float wheelWidth, float (NS_NOESCAPE ^surface)(simd_float2));

@class WorldScene;

@interface HRenderer : NSObject
@property(nonatomic, readonly) SCNScene *scene;
@property(nonatomic, readonly) SCNNode *camera;
- (nullable instancetype)initWithWorld:(HWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene
    NS_SWIFT_NAME(init(world:scene:camera:parent:worldScene:));
- (void)updateWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport NS_SWIFT_NAME(update(world:dt:viewport:));
- (void)updateWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport cameraPose:(const simd_float4x4 * _Nullable)cameraPose
    NS_SWIFT_NAME(update(world:dt:viewport:cameraPose:));
- (simd_float3)followEye:(HarborCameraFrame)frame world:(HWorld *)world NS_SWIFT_NAME(followEye(_:world:));
@end

// MARK: - HUD

typedef struct {
    CGSize viewport;
    CGPoint position, parked, target;
    float yaw, cameraYaw, elapsed;
    bool driving, hasParked, hasTarget, photoMode, shotReady;
} HarborHUDFrame;

@interface HHUD : SKScene
- (instancetype)initWithChart:(nullable CGImageRef)chart low:(CGPoint)low high:(CGPoint)high credit:(NSString *)credit;
- (void)updateFrame:(HarborHUDFrame)frame message:(nullable NSString *)message prompt:(nullable NSString *)prompt
    NS_SWIFT_NAME(update(_:message:prompt:));
- (void)shutter;
@end

// MARK: - Session

@interface HSession : NSObject
@property(nonatomic, readonly) SKScene *hud;
- (nullable instancetype)initWithMapDirectory:(NSURL *)map scene:(SCNScene *)scene camera:(SCNNode *)camera
                              parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene;
- (BOOL)loadQuestPack:(NSData *)data;
- (void)tick:(float)dt input:(HarborInput)input viewport:(CGSize)viewport;
@end

NS_ASSUME_NONNULL_END
