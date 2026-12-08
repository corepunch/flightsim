#include "BreachSpiderGait.h"
#include <math.h>

static const simd_float3 Up = {0, 1, 0};
static const simd_float3 Ground = {1, 0, 1};
static const float SwingDuration = .17f;
static const float StepTrigger = .20f;
static const float UpperLength = .56f;
static const float LowerLength = 1.00f;

// Front left, rear right, front right, rear left. Each adjacent pair is a diagonal.
static const simd_float3 Stance[BreachSpiderLegCount] = {
    {-.72f, 0, .49f}, {.72f, 0, -.49f}, {.72f, 0, .49f}, {-.72f, 0, -.49f},
};

static float HeadingDelta(float target, float current) {
    return remainderf(target - current, 2 * (float)M_PI);
}

static void SetStance(BreachSpiderGait *gait, simd_float3 position, float yaw) {
    *gait = (BreachSpiderGait){.initialized = true, .position = position, .yaw = yaw};
    simd_quatf heading = simd_quaternion(yaw, Up);
    for (int i = 0; i < BreachSpiderLegCount; ++i)
        gait->feet[i].planted = position + simd_act(heading, Stance[i]);
}

static void LiftPair(BreachSpiderGait *gait, int pair, float yawRate) {
    // Lead with the actual travel so the gait works when backing up or strafing.
    // Keep new contacts inside the collision footprint on the flat depot floor.
    const simd_float3 lead = gait->velocity * SwingDuration;
    const float turn = fmaxf(-.28f, fminf(.28f, yawRate * SwingDuration));
    const simd_quatf heading = simd_quaternion(gait->yaw + turn, Up);
    for (int i = pair * 2; i < pair * 2 + 2; ++i) {
        simd_float3 offset = simd_act(heading, Stance[i]) + lead;
        gait->feet[i].landing = gait->position + offset / fmaxf(1, simd_length(offset) / .95f);
    }
    gait->pair = pair;
    gait->nextPair = 1 - pair;
    gait->swing = 0;
    gait->stepping = true;
}

static void AdvanceFeet(BreachSpiderGait *gait, simd_quatf heading, float yawRate, float dt) {
    if (gait->stepping) {
        gait->swing += dt / SwingDuration;
        if (gait->swing < 1) return;
        for (int i = gait->pair * 2; i < gait->pair * 2 + 2; ++i)
            gait->feet[i].planted = gait->feet[i].landing;
        gait->stepping = false;
    }
    for (int offset = 0; offset < 2; ++offset) {
        const int pair = (gait->nextPair + offset) % 2;
        for (int i = pair * 2; i < pair * 2 + 2; ++i) {
            const simd_float3 rest = gait->position + simd_act(heading, Stance[i]);
            if (simd_distance_squared(gait->feet[i].planted, rest) > StepTrigger * StepTrigger) {
                LiftPair(gait, pair, yawRate);
                return;
            }
        }
    }
}

static simd_float3 FootTarget(const BreachSpiderGait *gait, int leg) {
    const BreachSpiderFoot foot = gait->feet[leg];
    if (!gait->stepping || gait->pair != leg / 2) return foot.planted;
    const float t = gait->swing;
    const float ease = t * t * (3 - 2 * t);
    return simd_mix(foot.planted, foot.landing, ease) + Up * (.23f * sinf((float)M_PI * t));
}

// The law of cosines places the knee on the intersection of two spheres.
// An outward, upward pole chooses the intersection that gives each leg its arch.
static BreachSpiderLegPose SolveLeg(simd_float3 chassis, simd_float3 stance, simd_float3 target) {
    const simd_float3 hip = chassis + stance * (simd_float3){.50f, 0, .72f};
    simd_float3 delta = target - hip;
    const float maxReach = UpperLength + LowerLength - .001f;
    if (simd_length_squared(delta) > maxReach * maxReach) {
        // A sharp change of heading can overextend a planted leg during its
        // partner's swing. Pull in the foot on the contact plane.
        const simd_float3 level = delta * Ground;
        const float span = sqrtf(maxReach * maxReach - delta.y * delta.y);
        delta += simd_normalize(level) * span - level;
    }
    const float reach = simd_length(delta);
    const simd_float3 axis = delta / reach;
    const float along = (UpperLength * UpperLength - LowerLength * LowerLength + reach * reach) / (2 * reach);
    const float bend = sqrtf(fmaxf(0, UpperLength * UpperLength - along * along));
    const simd_float3 pole = {stance.x, .58f, stance.z * .37f};
    // The leg axis points down and the pole points out and up. Use a plane normal
    // built from the horizontal splay so the bend remains defined even at full reach.
    const simd_float3 span = simd_cross(Up, stance);
    const simd_float3 normal = simd_cross(axis, pole);
    const simd_float3 bendAxis = simd_normalize(simd_cross(
        simd_length_squared(normal) > .0001f ? normal : -span, axis));
    return (BreachSpiderLegPose){
        .hip = hip, .knee = hip + axis * along + bendAxis * bend, .foot = hip + delta,
    };
}

BreachSpiderPose BreachSpiderGaitUpdate(BreachSpiderGait *gait, simd_float3 position,
                                       float yaw, bool attacking, float dt) {
    const simd_float3 travel = position - gait->position;
    const bool reset = !gait->initialized || simd_length_squared(travel) > 1;
    if (reset) SetStance(gait, position, yaw);
    dt = fmaxf(0, fminf(dt, .15f));
    float yawRate = 0;
    if (!reset && dt > 0) {
        gait->velocity = simd_mix(gait->velocity, travel / dt, 1 - expf(-dt * 18));
        const float turn = HeadingDelta(yaw, gait->yaw) * (1 - expf(-dt * 16));
        gait->yaw = HeadingDelta(gait->yaw + turn, 0);
        yawRate = turn / dt;
    }
    gait->position = position;
    gait->crouch = simd_mix(gait->crouch, attacking ? 1.f : 0.f, 1 - expf(-dt * 11));
    const simd_quatf heading = simd_quaternion(gait->yaw, Up);
    AdvanceFeet(gait, heading, yawRate, dt);

    const float bounce = gait->stepping ? .035f * sinf((float)M_PI * gait->swing) : 0;
    BreachSpiderPose pose = {
        .yaw = gait->yaw, .chassis = {0, .86f + bounce - gait->crouch * .15f, gait->crouch * .09f},
    };
    const simd_quatf inverse = simd_inverse(heading);
    for (int i = 0; i < BreachSpiderLegCount; ++i) {
        const simd_float3 target = simd_act(inverse, FootTarget(gait, i) - position);
        pose.legs[i] = SolveLeg(pose.chassis, Stance[i], target);
    }
    return pose;
}
