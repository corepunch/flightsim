#ifndef LOCOMOTION_H
#define LOCOMOTION_H

#include <stdbool.h>
#include <simd/simd.h>

// MARK: - Animation timing

float LocomotionPlaybackRate(float speed, float scale, float referenceSpeed);
double LocomotionPhaseAdvance(float rate, double strides, float dt, double duration);
double LocomotionPhaseOffset(double phase, double strides, double leftStance, double duration);

// MARK: - Waypoints

typedef struct { float seconds; bool arrived; } LocomotionStep;

// Spend the frame budget up to one waypoint. On arrival, use the remaining
// seconds for the next segment. A waypoint within snapDistance costs no time.
LocomotionStep LocomotionAdvanceWaypoint(simd_float3 *position, simd_float3 target,
                                         float speed, float snapDistance, float *remaining);

// MARK: - Paired foot gait

enum { LocomotionMaxLegs = 8 };

typedef struct { simd_float3 planted, landing; } LocomotionFoot;
typedef struct {
    LocomotionFoot feet[LocomotionMaxLegs];
    simd_float3 position, velocity;
    float yaw, swing, crouch;
    int pair, nextPair;
    bool initialized, stepping;
} LocomotionGait;

typedef struct { simd_float3 hip, knee, foot; } LocomotionLegPose;
typedef struct {
    LocomotionLegPose legs[LocomotionMaxLegs];
    simd_float3 chassis;
    float yaw;
} LocomotionPose;

typedef struct {
    // An even count of legs, up to LocomotionMaxLegs. Consecutive legs swing together.
    const simd_float3 *stance;
    int legCount;
    float swingDuration, stepTrigger, turnLeadLimit, landingRadius, swingHeight;
    float resetDistance, maximumDelta, velocityResponse, headingResponse, crouchResponse;
    simd_float3 chassis, crouchOffset, hipScale;
    float bounceHeight, upperLength, lowerLength, kneeHeight, kneeDepthScale;
} LocomotionGaitConfig;

// State starts zeroed. Positions are in world space with Y up; the pose is body-local.
LocomotionPose LocomotionGaitUpdate(LocomotionGait *gait, const LocomotionGaitConfig *config,
                                    simd_float3 position, float yaw, bool crouch, float dt);

#endif
