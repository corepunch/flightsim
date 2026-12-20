#include "../Locomotion.h"
#include <math.h>

// MARK: - Animation timing

float LocomotionPlaybackRate(float speed, float scale, float referenceSpeed) {
    return fabsf(speed) / (scale * referenceSpeed);
}

double LocomotionPhaseAdvance(float rate, double strides, float dt, double duration) {
    return (double)rate * strides * fmaxf(0, dt) / duration;
}

double LocomotionPhaseOffset(double phase, double strides, double leftStance, double duration) {
    return fmod(leftStance + phase / strides, 1) * duration;
}

// MARK: - Waypoints

LocomotionStep LocomotionAdvanceWaypoint(simd_float3 *position, simd_float3 target,
                                         float speed, float snapDistance, float *remaining) {
    simd_float3 delta = target - *position;
    float distance = simd_length(delta);
    if (distance <= snapDistance) {
        *position = target;
        return (LocomotionStep){0, true};
    }
    if (*remaining <= 0 || speed <= 0) return (LocomotionStep){0, false};
    float duration = distance / speed;
    float spent = fminf(*remaining, duration);
    bool arrived = *remaining >= duration;
    if (arrived) *position = target;
    else *position += delta * (spent / duration);
    *remaining -= spent;
    return (LocomotionStep){spent, arrived};
}

// MARK: - Paired foot gait

static const simd_float3 Up = {0, 1, 0};
static const simd_float3 Ground = {1, 0, 1};

static const float Pi = 3.14159265358979323846f;

static float HeadingDelta(float target, float current) {
    return remainderf(target - current, 2 * Pi);
}

static void SetStance(LocomotionGait *gait, const LocomotionGaitConfig *config, simd_float3 position, float yaw) {
    *gait = (LocomotionGait){.initialized = true, .position = position, .yaw = yaw};
    simd_quatf heading = simd_quaternion(yaw, Up);
    for (int i = 0; i < config->legCount; ++i)
        gait->feet[i].planted = position + simd_act(heading, config->stance[i]);
}

static void LiftPair(LocomotionGait *gait, const LocomotionGaitConfig *config, int pair, float yawRate) {
    // Project the body travel through the swing and keep landing contacts inside its footprint.
    const simd_float3 lead = gait->velocity * config->swingDuration;
    const float turn = fmaxf(-config->turnLeadLimit, fminf(config->turnLeadLimit, yawRate * config->swingDuration));
    const simd_quatf heading = simd_quaternion(gait->yaw + turn, Up);
    for (int i = pair * 2; i < pair * 2 + 2; ++i) {
        simd_float3 offset = simd_act(heading, config->stance[i]) + lead;
        gait->feet[i].landing = gait->position + offset / fmaxf(1, simd_length(offset) / config->landingRadius);
    }
    gait->pair = pair;
    gait->nextPair = (pair + 1) % (config->legCount / 2);
    gait->swing = 0;
    gait->stepping = true;
}

static void AdvanceFeet(LocomotionGait *gait, const LocomotionGaitConfig *config, simd_quatf heading, float yawRate, float dt) {
    if (gait->stepping) {
        gait->swing += dt / config->swingDuration;
        if (gait->swing < 1) return;
        for (int i = gait->pair * 2; i < gait->pair * 2 + 2; ++i)
            gait->feet[i].planted = gait->feet[i].landing;
        gait->stepping = false;
    }
    const int pairs = config->legCount / 2;
    for (int offset = 0; offset < pairs; ++offset) {
        const int pair = (gait->nextPair + offset) % pairs;
        for (int i = pair * 2; i < pair * 2 + 2; ++i) {
            const simd_float3 rest = gait->position + simd_act(heading, config->stance[i]);
            if (simd_distance_squared(gait->feet[i].planted, rest) > config->stepTrigger * config->stepTrigger) {
                LiftPair(gait, config, pair, yawRate);
                return;
            }
        }
    }
}

static simd_float3 FootTarget(const LocomotionGait *gait, const LocomotionGaitConfig *config, int leg) {
    const LocomotionFoot foot = gait->feet[leg];
    if (!gait->stepping || gait->pair != leg / 2) return foot.planted;
    const float t = gait->swing;
    const float ease = t * t * (3 - 2 * t);
    return simd_mix(foot.planted, foot.landing, ease) + Up * (config->swingHeight * sinf(Pi * t));
}

// The law of cosines places the knee on the intersection of two spheres.
// An outward, upward pole chooses the intersection that gives each leg its arch.
static LocomotionLegPose SolveLeg(const LocomotionGaitConfig *config, simd_float3 chassis, simd_float3 stance, simd_float3 target) {
    const simd_float3 hip = chassis + stance * config->hipScale;
    simd_float3 delta = target - hip;
    const float maxReach = config->upperLength + config->lowerLength - .001f;
    if (simd_length_squared(delta) > maxReach * maxReach) {
        // A sharp change of heading can overextend a planted leg during its
        // partner's swing. Pull in the foot on the contact plane.
        const simd_float3 level = delta * Ground;
        const float span = sqrtf(maxReach * maxReach - delta.y * delta.y);
        delta += simd_normalize(level) * span - level;
    }
    const float reach = simd_length(delta);
    const simd_float3 axis = delta / reach;
    const float along = (config->upperLength * config->upperLength - config->lowerLength * config->lowerLength + reach * reach) / (2 * reach);
    const float bend = sqrtf(fmaxf(0, config->upperLength * config->upperLength - along * along));
    const simd_float3 pole = {stance.x, config->kneeHeight, stance.z * config->kneeDepthScale};
    // The leg axis points down and the pole points out and up. Use a plane normal
    // built from the horizontal splay so the bend remains defined even at full reach.
    const simd_float3 span = simd_cross(Up, stance);
    const simd_float3 normal = simd_cross(axis, pole);
    const simd_float3 bendAxis = simd_normalize(simd_cross(
        simd_length_squared(normal) > .0001f ? normal : -span, axis));
    return (LocomotionLegPose){
        .hip = hip, .knee = hip + axis * along + bendAxis * bend, .foot = hip + delta,
    };
}

LocomotionPose LocomotionGaitUpdate(LocomotionGait *gait, const LocomotionGaitConfig *config,
                                    simd_float3 position, float yaw, bool crouch, float dt) {
    if (!config->stance || config->legCount < 2 || config->legCount > LocomotionMaxLegs ||
        config->legCount % 2 != 0 || config->swingDuration <= 0 || config->landingRadius <= 0)
        return (LocomotionPose){0};
    const simd_float3 travel = position - gait->position;
    const bool reset = !gait->initialized || simd_length_squared(travel) > config->resetDistance * config->resetDistance;
    if (reset) SetStance(gait, config, position, yaw);
    dt = fmaxf(0, fminf(dt, config->maximumDelta));
    float yawRate = 0;
    if (!reset && dt > 0) {
        gait->velocity = simd_mix(gait->velocity, travel / dt, 1 - expf(-dt * config->velocityResponse));
        const float turn = HeadingDelta(yaw, gait->yaw) * (1 - expf(-dt * config->headingResponse));
        gait->yaw = HeadingDelta(gait->yaw + turn, 0);
        yawRate = turn / dt;
    }
    gait->position = position;
    gait->crouch = simd_mix(gait->crouch, crouch ? 1.f : 0.f, 1 - expf(-dt * config->crouchResponse));
    const simd_quatf heading = simd_quaternion(gait->yaw, Up);
    AdvanceFeet(gait, config, heading, yawRate, dt);

    const float bounce = gait->stepping ? config->bounceHeight * sinf(Pi * gait->swing) : 0;
    LocomotionPose pose = {
        .yaw = gait->yaw,
        .chassis = config->chassis + Up * bounce + config->crouchOffset * gait->crouch,
    };
    const simd_quatf inverse = simd_inverse(heading);
    for (int i = 0; i < config->legCount; ++i) {
        const simd_float3 target = simd_act(inverse, FootTarget(gait, config, i) - position);
        pose.legs[i] = SolveLeg(config, pose.chassis, config->stance[i], target);
    }
    return pose;
}
