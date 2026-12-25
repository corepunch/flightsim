#pragma once

#import <Foundation/Foundation.h>
#import <simd/simd.h>
#import "World.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - On-foot movement

typedef struct {
    simd_float3 wish;
    float speed;
    float yaw;
    bool moving;
} SandboxWalk;

typedef struct {
    simd_float3 mins, maxs;
    float stepHeight;
} SandboxHull;

// Sandbox game yaw is measured from +Z. This is the same direction used
// by camera-relative movement, interactions, and walking characters.
static inline simd_float3 SandboxWalkForward(float yaw) {
    return (simd_float3){sinf(yaw),0,cosf(yaw)};
}
SandboxWalk SandboxWalkWish(float lookYaw, simd_float2 move, float walkSpeed, float runSpeed, float runAt);
simd_float3 SandboxClampBounds(simd_float3 point, simd_float3 mins, simd_float3 maxs, float radius);
simd_float3 SandboxSlideMove(id<WorldCollisionV1> _Nullable collision, simd_float3 start, simd_float3 end,
                             SandboxHull hull);
simd_float3 SandboxStickToFloor(id<WorldCollisionV1> _Nullable collision, simd_float3 position,
                                SandboxHull hull, float probeUp, float probeDown);
simd_float3 SandboxPullCamera(id<WorldCollisionV1> _Nullable collision, simd_float3 focus,
                              simd_float3 desired, float radius);

// MARK: - Follow camera

typedef struct {
    simd_float3 vehicleCenter;
    simd_float3 approachPosition;
    float approachYaw;
    float blend;
    bool hasApproach;
    bool hasApproachYaw;
} SandboxFollowCamera;

typedef struct {
    simd_float3 focus, boom, target;
    float fieldOfView;
} SandboxCameraFrame;

typedef struct {
    float duration;
    float walkFocusHeight, vehicleFocusDrop;
    float walkDistance, vehicleDistanceAdd;
    float walkBoomHeight, vehicleBoomAdd;
    float walkLookAhead, vehicleLookAheadAdd;
    float walkFieldOfView, vehicleFieldOfViewAdd;
} SandboxCameraProfile;

SandboxCameraProfile SandboxHarborCameraProfile(void);
SandboxFollowCamera SandboxFollowCameraMake(void);
void SandboxFollowCameraWalk(SandboxFollowCamera *camera, float dt, float duration);
void SandboxFollowCameraFollowVehicle(SandboxFollowCamera *camera, simd_float3 center);
void SandboxFollowCameraEnter(SandboxFollowCamera *camera, simd_float3 player, simd_float3 vehicle,
                              bool seated, float *yaw, bool hasHeading, float heading, float dt, float duration);
SandboxCameraFrame SandboxFollowCameraFrame(SandboxFollowCamera camera, simd_float3 player,
                                            simd_float3 forward, float pitch, SandboxCameraProfile profile);

// MARK: - Proximity

typedef struct {
    simd_float3 position;
    float radius;
    int priority;
    int index;
} SandboxHint;

int SandboxNearestHint(const SandboxHint *hints, int count, simd_float3 point);

// MARK: - Patrol and gait

typedef struct {
    simd_float3 position;
    float yaw;
    float speed;
    int waypoint;
} SandboxPatrol;

void SandboxPatrolAdvance(SandboxPatrol *actor, const simd_float3 *route, int count,
                          float speed, float snap, float dt);
int SandboxGaitSlot(float speed, float idleBelow, float runAbove);
float SandboxGaitRate(float speed, float scale, int slot, float walkReference, float runReference);

// MARK: - Wanted heat

typedef struct {
    int level;
    int bounty;
    float cool;
} SandboxHeat;

SandboxHeat SandboxHeatMake(void);
int SandboxHeatClamp(int level);
void SandboxHeatRaise(SandboxHeat *heat, int amount, int bounty);
void SandboxHeatClear(SandboxHeat *heat);
bool SandboxHeatCool(SandboxHeat *heat, float dt, float secondsPerStar);

NS_ASSUME_NONNULL_END
