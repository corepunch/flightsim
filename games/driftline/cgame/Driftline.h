#pragma once

#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
#import <Metal/Metal.h>
#import "Input.h"
#import "../game/Driftline.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - Input

typedef struct {
    simd_float2 move, look;
    simd_float2 lookDelta;
    float throttle, pitch, yaw, roll;
    bool fire, boost, confirm, market, back, sell, help, chart;
    bool cycleWeapon;
} DInput;

simd_float3 DWeaponDirection(DWeapon weapon,int pellet,simd_quatf attitude);

static inline DInput DConsumeInput(DInput *pending) {
    DInput step = *pending;
    pending->lookDelta = 0;
    pending->confirm = pending->market = pending->back = pending->sell = false;
    pending->help = pending->chart = false;
    pending->cycleWeapon = false;
    return step;
}

// MARK: - Actors

typedef NS_ENUM(NSInteger, DActivity) { DOnFoot, DFlying, DDocked };

@interface DPerson : NSObject
@property (nonatomic, copy) NSString *identifier, *appearance, *role;
@property (nonatomic, copy, nullable) NSString *uniform;
@property (nonatomic) simd_float3 position;
@property (nonatomic) float yaw, speed;
@property (nonatomic) BOOL crew;
@property (nonatomic) NSInteger waypoint;
@property (nonatomic,copy) NSString *dutyRoom, *dutyDestination, *dutyState;
@property (nonatomic,copy,nullable) NSString *dutyTask; // exact authored crew-shifts task, independent from appearance
@property (nonatomic) NSUInteger dutyVisits;
@end

@interface DCraft : NSObject
// identifier is the ship fit/catalogue ID; instanceID identifies this
// particular flyable hull (dealer hulls of the same fit can be elsewhere).
@property (nonatomic, copy) NSString *identifier, *instanceID, *station, *slotID;
@property (nonatomic) simd_float3 position;
@property (nonatomic) simd_quatf orientation;
@property (nonatomic) ShipMoveState move;
@property (nonatomic) BOOL parked;
@end

@interface DBody : NSObject
@property (nonatomic, copy) NSString *identifier, *asset, *style, *name, *callsign, *role;
@property (nonatomic) simd_float3 position, velocity;
@property (nonatomic) float radius, speed;
@property (nonatomic, copy) NSArray *path;
@property (nonatomic) NSInteger pathIndex;
@property (nonatomic) BOOL station, beacon, traffic, pirate, canister, hostile;
@property (nonatomic) float hull, maxHull, fireCool;
@property (nonatomic, copy, nullable) NSString *prizeFit;
@property (nonatomic) BOOL drivesDown;
@property (nonatomic) simd_quatf disabledAttitude;
@property (nonatomic) int oreCapacity, oreLeft;
@property (nonatomic, copy) NSString *commodity;
@property (nonatomic) int tonnes;
// A player-jettisoned canister carries its actual original FIFO purchase receipts.
@property (nonatomic, copy, nullable) NSArray *acquisitionCosts;
@property (nonatomic) BOOL awaitsScoopSeparation;
// Exact live sector encounter identity, independent of a reusable callsign.
@property (nonatomic, copy, nullable) NSString *bountyContractID;
@end

@interface DShot : NSObject
@property (nonatomic) simd_float3 position, velocity;
@property (nonatomic) float life, damage;
@property (nonatomic) BOOL fromPlayer;
@property (nonatomic, copy) NSString *owner;
@end

// MARK: - World

@interface DWorld : NSObject
@property (nonatomic, readonly) DTrade *trade;
@property (nonatomic, readonly) DPerson *player;
@property (nonatomic, readonly) NSArray<DPerson *> *crew;
@property (nonatomic, readonly) NSArray<DCraft *> *craft;
@property (nonatomic, readonly) NSArray<DBody *> *bodies;
@property (nonatomic) DActivity activity;
@property (nonatomic, copy, nullable) NSString *dockedStation;
@property (nonatomic, copy, nullable) NSString *prompt;
@property (nonatomic, copy, nullable) NSString *toast;
@property (nonatomic, readonly) BOOL marketOpen;
@property (nonatomic, readonly) BOOL shipyardOpen;
@property (nonatomic, readonly) BOOL contractsOpen;
@property (nonatomic) BOOL helpOpen;
@property (nonatomic) NSInteger marketIndex;
@property (nonatomic, readonly) int marketLot; // zero selects the maximum available
- (int)marketUnitsForSale:(BOOL)selling;
@property (nonatomic) NSInteger shipyardIndex;
@property (nonatomic) NSInteger contractIndex;
@property (nonatomic, readonly) NSInteger cargoRevision;
@property (nonatomic) NSInteger navIndex;
@property (nonatomic) float lookYaw, lookPitch;
@property (nonatomic, readonly) simd_float3 cameraFocus;
@property (nonatomic, readonly) simd_quatf shipOrientation;
@property (nonatomic, readonly) simd_float3 marketTerminal;
@property (nonatomic, copy, readonly) NSString *interior;
// A local root position is only comparable within the same physical
// interior/spawn coordinate frame, even when the actor identity persists.
@property (nonatomic, readonly) NSUInteger interiorRevision;
@property (nonatomic, readonly) BOOL aboard;
@property (nonatomic, readonly) BOOL hangarVisible;
@property (nonatomic, readonly) BOOL parkingTransit;
- (BOOL)ownsCraft:(DCraft *)craft;
- (nullable DCraft *)availableCraft:(NSString *)fit atStation:(NSString *)station;
- (nullable NSString *)ownedCraftStation:(NSString *)fit;
- (nullable NSString *)shipyardStationForFit:(NSString *)fit;
- (simd_float3)localPositionForCraft:(DCraft *)craft;
- (simd_quatf)localOrientationForCraft:(DCraft *)craft;
- (simd_float3)boardingPointForCraft:(DCraft *)craft;
- (NSArray<DCraft *> *)parkedCraftAt:(NSString *)station;
@property (nonatomic, copy, readonly, nullable) NSString *flightPort;
- (simd_float4x4)sectorFromPort:(NSString *)station;
@property (nonatomic, readonly) BOOL scanActive;
@property (nonatomic, readonly) float scanProgress;
@property (nonatomic, readonly) int heat;
@property (nonatomic, readonly) NSArray<NSDictionary *> *contractBoard;
@property (nonatomic, copy, readonly) NSString *lastCue;
@property (nonatomic, readonly) NSInteger cueSerial;
@property (nonatomic, readonly) float toastAge;
@property (nonatomic, readonly) float settle;
@property (nonatomic, readonly) BOOL boosting;
@property (nonatomic, readonly) float flightThrottle;
@property (nonatomic, copy, readonly) NSString *lastDock;
@property (nonatomic, readonly) NSArray<DShot *> *shots;
@property (nonatomic, readonly) BOOL utilityMode;
@property (nonatomic, readonly) float actionProgress;
@property (nonatomic, readonly, nullable) DBody *utilityTarget;
@property (nonatomic, copy, readonly, nullable) NSString *recoveryStation;
@property (nonatomic, readonly) DBody *combatTarget;
@property (nonatomic, readonly) float hull;
@property (nonatomic, readonly) float maxHull;
@property (nonatomic, copy, readonly) NSString *dialogue;
@property (nonatomic, readonly) float dialogueAge;
- (instancetype)initWithTrade:(DTrade *)trade;
// The optional explicit directory is for isolated validated local previews
// and disposable native tests. Nil retains the existing release career.
- (nullable instancetype)initWithTrade:(DTrade *)trade saveDirectory:(nullable NSURL *)directory;
- (void)step:(float)dt input:(DInput)input;
// An owned instance or physically local dealership stock, never a remote unowned fit.
- (nullable DCraft *)craftNamed:(NSString *)identifier;
- (DBody *)bodyNamed:(NSString *)identifier;
- (DCraft *)nearestParkedShip;
- (DBody *)navTarget;
- (NSArray<DBody *> *)navStations;
- (NSArray<DBody *> *)radarContacts;
- (NSString *)zoneName;
// Named discoveries are simulation state; crossing a room does not operate its terminals.
- (BOOL)visitedRoom:(NSString *)room atInterior:(NSString *)interior;
- (NSDictionary *)corridorHint;
- (NSDictionary *)spreadHintForStation:(NSString *)station;
- (simd_float3)pullCameraFrom:(simd_float3)focus to:(simd_float3)desired radius:(float)radius;
- (void)save;
- (BOOL)loadCareer:(NSDictionary *)state;
- (NSDictionary *)careerState;
- (void)resetCareer;
- (void)cue:(NSString *)name;
@end

FOUNDATION_EXPORT NSArray<NSString *> *DCueNames(void);
FOUNDATION_EXPORT NSString *DCueForToast(NSString *toast);

FOUNDATION_EXPORT BOOL DInCorridor(simd_float3 point, simd_float3 entry, simd_float3 gate, float radius);
FOUNDATION_EXPORT void DStepTraffic(simd_float3 *position, simd_float3 *velocity, NSInteger *pathIndex,
                                    NSArray *path, float speed, float dt,
                                    const simd_float3 *hazards, const float *radii, int hazardCount);
FOUNDATION_EXPORT const float DCustomsScanRange;
FOUNDATION_EXPORT const float DCustomsScanSeconds;
FOUNDATION_EXPORT BOOL DCustomsScanTriggered(float patrolDistance, BOOL inLawfulCorridor, int contraband, int heat);
FOUNDATION_EXPORT float DCustomsScanAdvance(float progress, BOOL inRange, float dt);
FOUNDATION_EXPORT BOOL DLawfulDockRefused(int heat, BOOL lawful);
FOUNDATION_EXPORT BOOL DSegmentHits(simd_float3 p0, simd_float3 p1, simd_float3 center, float radius);
// Pure path selection; no directory creation or career access.
FOUNDATION_EXPORT NSURL * _Nullable DLocalPreviewSaveDirectory(NSURL * _Nullable applicationSupport, NSString * _Nullable bundleIdentifier);
FOUNDATION_EXPORT BOOL DCanScoop(float distance, float speed);
FOUNDATION_EXPORT int DRepairCost(float hull, float maxHull);
FOUNDATION_EXPORT int DRescueFee(int credits);
FOUNDATION_EXPORT float DRockImpactDamage(float speed);

// MARK: - Presentation

// Own the validated selected character pack for one live presentation.
// Only the immutable launch choice is shared by the process.
@class DPersonPlayback;
@interface DPeople : NSObject
- (BOOL)runtimeReady;
+ (BOOL)localPackRequested;
- (nullable SCNNode *)nodeForPerson:(DPerson *)person;
// A station visit owns actual nodes; a retired identity owns only its
// frozen logical playback. A compatibility capsule has no playback to keep.
+ (BOOL)retireNode:(SCNNode *)node playback:(DPersonPlayback * _Nullable * _Nonnull)playback;
- (nullable SCNNode *)nodeForPerson:(DPerson *)person restoringPlayback:(DPersonPlayback *)playback;
+ (BOOL)pose:(SCNNode *)node person:(DPerson *)person visible:(BOOL)visible
        interiorRevision:(NSUInteger)revision dt:(float)dt;
+ (nullable NSArray<SCNMaterial *> *)externalMaterialsForNode:(SCNNode *)node;
+ (NSInteger)footContactsForNode:(nullable SCNNode *)node;
+ (NSDictionary *)animationReceipt:(SCNNode *)node;
@end

@class WorldScene;
@interface DRenderer : NSObject
@property (nonatomic,readonly,nullable) NSString *stationLoadError;
@property (nonatomic,readonly) NSInteger playerFootContacts;
- (instancetype)initWithWorld:(DWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene device:(nullable id<MTLDevice>)device;
- (instancetype)initWithWorld:(DWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene device:(nullable id<MTLDevice>)device
                       characters:(DPeople *)characters;
- (void)sync:(float)dt viewport:(CGSize)viewport;
@end

@interface DHUD : SKScene <ScreenInput>
- (instancetype)initWithWorld:(DWorld *)world;
- (void)refresh;
@end

NS_ASSUME_NONNULL_END
