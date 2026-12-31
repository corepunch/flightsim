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

// MARK: - Motion controllers

// Each node owns an ordered span of edges. A conduit routes immediately and
// never becomes the playing node. Masks can include destination entry tests.
enum { LocomotionFlowMaxNodes = 64 };
typedef struct { uint16_t first; uint8_t count; bool conduit; } LocomotionFlowNode;
typedef struct { uint32_t required, blocked; uint8_t target; } LocomotionTransition;
typedef struct {
    const LocomotionFlowNode *nodes;
    const LocomotionTransition *transitions;
    uint16_t transitionCount;
    uint8_t nodeCount;
} LocomotionFlow;

// No enabled route leaves the current node playing.
uint8_t LocomotionFlowSelect(const LocomotionFlow *flow, uint8_t current, uint32_t signals);
// Both tracks have count ordered markers including 0 and 1. Coincident
// markers are allowed. Returns NaN on an invalid track or phase.
float LocomotionSyncPhase(float phase, const float *source, const float *target, uint8_t count);
// Blend scalar pose channels (for example local angles about known axes).
// Weight and per-channel mask are in [0,1]. Apply layers in stack order.
typedef enum { LocomotionOverride, LocomotionAdditive } LocomotionBlendMode;
void LocomotionBlendLayer(float *pose, const float *values, const float *mask,
                          uint16_t count, float weight, LocomotionBlendMode mode);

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

// MARK: - Two-link leg

typedef struct {
    LocomotionLegPose pose;
    simd_float3 bend;
    bool reached;
} LocomotionLegSolution;

LocomotionLegSolution LocomotionSolveLeg(simd_float3 hip, simd_float3 target,
                                        float upperLength, float lowerLength,
                                        simd_float3 bend, simd_float3 previousBend);

// MARK: - Biped foot gait

enum { LocomotionBipedFeet = 2, LocomotionOutsolePoints = 6 };
enum { LocomotionNoPivot, LocomotionHeelPivot, LocomotionToePivot };

typedef struct {
    simd_float3 hip, sole, ankleFromSole, bend;
    simd_float3 heel, ball;
    // Optional (forward, up) outline relative to sole. Zero for a flat foot.
    simd_float2 outsole[LocomotionOutsolePoints];
    float upperLength, lowerLength;
} LocomotionBipedLeg;

typedef struct {
    LocomotionBipedLeg legs[LocomotionBipedFeet];
    float strideLength, stanceFraction, swingDuration, swingHeight;
    float stepTrigger, settleDistance, turnTrigger, turnSettle, turnLeadLimit;
    float resetDistance, maximumDelta, maxStepHeight;
    simd_float3 pelvisPivot;
    float pelvisDrop, pelvisRise, pelvisSway, pelvisBob, pelvisYaw;
} LocomotionBipedConfig;

typedef struct {
    simd_float3 point, normal;
    uint64_t id;
} LocomotionSupport;

typedef bool (*LocomotionSupportQuery)(void *context, simd_float3 candidate, float yaw,
                                      uint64_t supportID, LocomotionSupport *support);

typedef struct {
    simd_float3 position;
    float yaw, dt;
    bool grounded;
    uint64_t supportID;
    LocomotionSupportQuery query;
    void *context;
} LocomotionBipedInput;

typedef struct {
    simd_float3 position, normal, forward;
    // A flat lock fixes the whole shoe. A rolling shoe fixes only its pivot.
    bool planted;
    uint8_t pivot;
} LocomotionSole;

static inline bool LocomotionSoleSupported(LocomotionSole sole) {
    return sole.planted || sole.pivot != LocomotionNoPivot;
}

typedef struct {
    LocomotionSole sole;
    simd_float3 bend;
} LocomotionBipedFoot;

typedef struct {
    LocomotionBipedFoot feet[LocomotionBipedFeet];
    LocomotionSole landing, swingOrigin;
    simd_float3 position, velocity, swingTangent;
    uint64_t supportID, contactSequence;
    float yaw, swing, phase, speed, stepDuration, retargetPhase;
    float leftLoad, lateralShift, forwardShift, supportHeight, trunkLean;
    float liftHeight, landHeight, strideSwing;
    float pushOff, heelRise, riseWindow, toeEnd, grade;
    uint8_t swingFoot, nextFoot, contactFoot, probes;
    bool initialized, stepping, settling, miss, retargeted, touchedDown;
} LocomotionBiped;

typedef struct {
    LocomotionSole soles[LocomotionBipedFeet];
    LocomotionLegPose legs[LocomotionBipedFeet];
    simd_float3 pelvisOffset;
    // World-space load centre and ground projection of the torso/pelvis proxy.
    simd_float3 contacts[LocomotionBipedFeet];
    simd_float3 supportPoint, balancePoint;
    float leftLoad, trunkLean;
    float phase, speed, pelvisYaw;
    bool valid, slip;
} LocomotionBipedPose;

static inline unsigned LocomotionBipedSupportMask(const LocomotionBipedPose *pose) {
    return LocomotionSoleSupported(pose->soles[0]) | (LocomotionSoleSupported(pose->soles[1]) << 1);
}

// Start with zeroed state and distinct left [0] and right [1] rig offsets relative
// to the resolved root with +Z forward. Inputs and outputs are in Y-up metres.
// A grounded input with no query explicitly supplies a plane at position.y.
// Phase is in [0, 1), with the left step starting at 0 and the right at .5.
LocomotionBipedConfig LocomotionBipedDefaults(void);
extern const float LocomotionHeelStrike;
typedef enum { LocomotionSkipped, LocomotionReset, LocomotionAdvanced } LocomotionUpdate;
LocomotionUpdate LocomotionBipedAdvance(LocomotionBiped *state, const LocomotionBipedConfig *config,
                                         const LocomotionBipedInput *input);
LocomotionBipedPose LocomotionBipedEvaluate(const LocomotionBiped *state,
                                           const LocomotionBipedConfig *config);

// MARK: - Authored motion foot planting

// Heights are above the corresponding resting joint, in leg lengths.
// Speeds are leg lengths per second. Index zero is the left leg.
enum { LocomotionPlantAnkle, LocomotionPlantToe, LocomotionPlantMarkers };
enum { LocomotionPlantProbeCount = 15 };
typedef struct { float height, speed; } LocomotionPlantMarker;
typedef struct { float ankleHeight, toeHeight, speed; } LocomotionPlantLimits;

// Bind offsets down the chain, starting at the pelvis. Probe XYZ is
// relative to the ankle. W is the fraction following the toe hinge.
typedef struct {
    simd_float3 hip, knee, ankle, toe;
    simd_float4 probes[LocomotionPlantProbeCount];
    float upperLength, lowerLength;
    uint8_t count, heel, ball;
} LocomotionPlantLeg;
bool LocomotionPlantCalibrate(LocomotionPlantLeg *leg, simd_float3 hip, simd_float3 knee,
                              simd_float3 ankle, simd_float3 toe, const simd_float4 *points,
                              uint32_t count);

// Absolute changes from world bind rotations, before skinning. The
// caller supplies the actor's travel in hips and removes it once on output.
typedef struct { simd_quatf upper, lower, foot, toe; } LocomotionPlantRotation;
typedef struct {
    simd_float3 hips;
    simd_quatf pelvis;
    LocomotionPlantRotation legs[2];
} LocomotionPlantPose;
// A resting shoe further than this from its posed stance takes one step back
// under the body. Distance and height are leg lengths. Zero seconds disables it.
typedef struct { float distance, turn, height, seconds; } LocomotionPlantStep;
extern const LocomotionPlantStep LocomotionPlantStepDefaults;
typedef struct {
    LocomotionPlantMarker curves[2][LocomotionPlantMarkers];
    LocomotionPlantLimits limits;
    LocomotionPlantStep step;
    float dt, floorY;
    float pivot;    // Share of the pose turning on the spot, from zero to one.
    bool grounded;
    uint64_t supportID;
    LocomotionSupportQuery query;
    void *context;
} LocomotionPlantInput;

typedef struct {
    simd_float3 anchor;
    float weight;
    bool active;
} LocomotionPlantLock;
typedef struct { simd_quatf foot, toe; } LocomotionPlantShoe;
typedef struct {
    LocomotionPlantLock locks[LocomotionPlantMarkers];
    simd_float3 offset, bend, last, stepOffset;
    simd_float3 heel;                   // Posed heel of the last tick, before planting.
    LocomotionPlantShoe shoe;           // Solved rotations of the last tick.
    float turn, pace, lift, air, step, stepTurn, stepLift;
    uint64_t surface;
    bool stepping, placed, lost, struck;  // Struck: the heel lock began as a heel strike.
    // The requested contact could not be maintained on the queried ground.
    bool valid, blocked;
} LocomotionPlantFoot;
typedef struct {
    LocomotionPlantFoot feet[2];
    simd_float3 previousHips;
    float hipsDelta;
    bool initialized;
} LocomotionPlantState;

// Zero state on a new timeline. The pose must be fresh FK each tick.
// A missing support releases that leg. No root path or bone lengths change.
// Returns false without editing the pose on invalid input or a paused
// tick after initialization. Reuse the last solved pose while paused.
bool LocomotionPlantApply(LocomotionPlantState *state, const LocomotionPlantLeg legs[2],
                          const LocomotionPlantInput *input, LocomotionPlantPose *pose);

// MARK: - Compact grounded motion clips

enum { LocomotionClipMaximum = 16, LocomotionClipJoints = 96 };
typedef struct {
    const uint8_t *name, *names, *frames;
    uint32_t stride;
    uint16_t ticks;
    uint8_t nameLength, repeats, joints, channels;
    LocomotionPlantLimits limits;
} LocomotionClip;
typedef struct {
    LocomotionClip clips[LocomotionClipMaximum];
    uint8_t count;
} LocomotionClipBank;
// The caller owns the immutable little-endian LCP2 bytes for the bank's
// lifetime. Clips share the same bytes across all actor instances.
bool LocomotionClipBankRead(LocomotionClipBank *bank, const void *bytes, size_t length);
const LocomotionClip *LocomotionClipFind(const LocomotionClipBank *bank, const char *name);
// Map a named target joint to the clip rotation channel, or return -1.
int LocomotionClipChannel(const LocomotionClip *clip, const char *joint);
// Tick can include the endpoint. Rotations are XYZW signed normalized 16-bit.
bool LocomotionClipFrame(const LocomotionClip *clip, uint16_t tick, float root[5],
                         simd_quatf *rotations, uint8_t capacity,
                         LocomotionPlantMarker markers[2][2]);

// MARK: - Clip-driven ground movement

// One idle, forward gaits and in-place pivots from a clip bank. Roles, speeds,
// strides and turns are measured from the takes, so clip names carry no meaning.
// A "Trajectory" channel holds the authored turn that gameplay replaces.
enum { LocomotionGroundGaits = 6, LocomotionGroundPivots = 8 };
typedef struct {
    const LocomotionClipBank *bank;
    float speed[LocomotionGroundGaits], stride[LocomotionGroundGaits];
    float turn[LocomotionGroundPivots];
    uint8_t gaits[LocomotionGroundGaits], pivots[LocomotionGroundPivots];
    uint8_t gaitCount, pivotCount, idle, heading;
    uint8_t support[LocomotionGroundPivots];    // The foot each pivot sets down last.
} LocomotionGroundSet;
// Gaits must share their contact phase. All clips must share one channel map.
bool LocomotionGroundBind(LocomotionGroundSet *set, const LocomotionClipBank *bank);

typedef struct {
    float speed;   // Resolved travel in leg lengths per second.
    float yaw;     // Resolved facing.
    float turn;    // Signed turn still wanted, zero when unknown.
    float dt;
} LocomotionGroundInput;
typedef struct {
    float phase, idleTick, speed, yaw, pitch, roll;
    float pivotTick, pivotHeading, pivotDone, pivotWeight;
    float lag;          // Add to the resolved yaw for the body's own facing.
    uint8_t pivot;
    uint8_t contacts;   // Gait footfalls in the latest advance.
    bool pivoting, initialized;
} LocomotionGround;
void LocomotionGroundAdvance(LocomotionGround *state, const LocomotionGroundSet *set,
                             const LocomotionGroundInput *input);

typedef struct {
    simd_float3 hips;       // Displacement from the bind pelvis, in leg lengths.
    simd_quatf lean;        // Acceleration and cornering lean for the trunk.
    LocomotionPlantMarker markers[2][LocomotionPlantMarkers];
    LocomotionPlantLimits limits;
    float pivot;            // Pass to the plant solver.
} LocomotionGroundPose;
// Blend the current takes. Rotations use the bank's channel order.
bool LocomotionGroundSample(const LocomotionGround *state, const LocomotionGroundSet *set,
                            LocomotionGroundPose *pose, simd_quatf *rotations, uint8_t capacity);

// MARK: - Stick steering over authored cycles

typedef struct {
    float direction, turn;
    uint8_t loop, idle;
} LocomotionSteerClip;
typedef struct {
    float heading, phase, release, weight, speed;
    uint8_t clip, neighbor, held;
} LocomotionSteer;
// `held` is 1 while a one-shot turn is playing and 2 on its final posed
// frame. The next advance commits `turn` into `heading`. Loop changes keep
// `phase`. Releasing the stick blends into `idleClip` over a short stop.
void LocomotionSteerAdvance(LocomotionSteer *state, const LocomotionSteerClip *clips,
                            uint8_t count, uint8_t idleClip, float stickX, float stickZ,
                            float dt, float duration);

// MARK: - Procedural humanoid

typedef struct {
    int16_t hips, spine, chest, head;
    int16_t upperLeg[2], lowerLeg[2], foot[2], toe[2], upperArm[2], lowerArm[2];
} LocomotionHumanoidJoints;

typedef struct {
    LocomotionBipedConfig config;
    LocomotionHumanoidJoints joints;
    uint16_t jointCount;
    float floorY;
} LocomotionHumanoid;

enum {
    LocomotionIdle, LocomotionStarting, LocomotionWalking, LocomotionBraking,
    LocomotionTurning, LocomotionMotionCount
};
typedef struct {
    LocomotionBiped gait;
    double breathingSeconds;
    simd_float2 direction;
    float weights[LocomotionMotionCount], from[LocomotionMotionCount];
    float elapsed, turn, stepPhase;
    uint8_t node;
} LocomotionHumanoidMotion;

// Rigid T-pose with +X left, +Y up, +Z forward and left limb at index zero.
// Matrices are a packed array of simd_double4x4 values in parent-first order.
bool LocomotionHumanoidInitialize(LocomotionHumanoid *humanoid, LocomotionHumanoidJoints joints,
                                  const void *bindWorld, const int16_t *parents,
                                  uint16_t jointCount, float floorY);

// Advance contacts and controller signals even when the pose is culled.
void LocomotionHumanoidAdvance(LocomotionHumanoidMotion *motion, const LocomotionBipedConfig *config,
                              const LocomotionBipedInput *input);
// The output uses the actor's model frame, with Y zero at the support floor.
// Output storage must be distinct from bindWorld. Neither buffer requires alignment.
bool LocomotionHumanoidEvaluate(const LocomotionHumanoid *humanoid, const void *bindWorld,
                                const int16_t *parents, const LocomotionHumanoidMotion *motion,
                                void *posedWorld);

#endif
