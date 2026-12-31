#ifndef LOCOMOTION_H
#define LOCOMOTION_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <simd/simd.h>

// MARK: - Animation timing

float LocomotionPlaybackRate(float speed, float scale, float referenceSpeed);

// MARK: - Stride timing

// One simulation-driven clock for a character's idle, gait cycles and actions.
// Distance requests advance by measured travel, so a planted foot keeps pace
// with the ground. A stride is one left/right gait cycle.
typedef long LocomotionClock;
enum {
    LocomotionClockTime,
    LocomotionClockDistance,
    LocomotionClockNormalized,
    LocomotionClockHold
};

// All ordinary locomotion handoffs use one physical settling/blend window.
// A one-tick route pause must not restart an authored gait cycle.
static const double LocomotionTransitionSeconds = .14;

typedef struct {
    LocomotionClock clock;
    long anchor;
    bool ground, resting;
    float progress, speed;
} LocomotionStrideRequest;

typedef struct {
    double duration;
    double distanceMetresPerStride;
    double stancePhase;
    unsigned long stridesPerClip;
    bool looping;
} LocomotionStrideTiming;

typedef struct {
    double scale, identityPhase, idlePhase, idleElapsed;
    double sourcePhase, stridePhase, stationarySeconds;
    long footContacts;
    LocomotionStrideRequest previous;
    bool began, hadDistance, anchorChanged;
} LocomotionStride;

double LocomotionUnitPhase(double phase);
// A stable phase in [0,1) so a crowd does not walk in step.
double LocomotionIdentityPhase(const char *identity);
bool LocomotionStrideInit(LocomotionStride *stride, const char *identity, double scale);
// True while a brief stop should keep the previous gait at the requested speed.
// When a stop crosses the settling window, dt keeps only the time after it.
bool LocomotionStrideHolds(LocomotionStride *stride, LocomotionStrideRequest request, double *dt);
// Contacts are increasing clip phases in [0,1). Only the distance clock reads
// them; a negative count marks an invalid list.
bool LocomotionStrideAdvance(LocomotionStride *stride, LocomotionStrideRequest request, LocomotionStrideTiming timing,
                             const double *contacts, int contactCount, double dt);
double LocomotionStridePhase(const LocomotionStride *stride, LocomotionStrideTiming timing);

// MARK: - Sole placement

// Contact weight while blending into a clip that does or does not stay planted.
double LocomotionContactWeight(double from, bool planted, double blend);
// Lowest sole vertex in packed XYZ positions, or zero without sole vertices.
float LocomotionSoleHeight(const float *positions, const uint16_t *soles, size_t count);
// Vertical offset that stands the sole on the actor plane. Raised soles follow
// the contact weight so flight stays airborne; soles never sink below the plane.
float LocomotionSoleOffset(float soleHeight, double contactWeight, double scale);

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
