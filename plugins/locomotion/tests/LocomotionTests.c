#include "../Locomotion.h"
#include <assert.h>
#include <math.h>

static void CheckTiming(void) {
    const float rate = LocomotionPlaybackRate(-6, 2, 2);
    assert(rate == 1.5f);
    assert(LocomotionPhaseAdvance(rate, 2, .5f, 3) == .5);
    assert(LocomotionPhaseAdvance(rate, 2, -.5f, 3) == 0);
    assert(LocomotionPhaseOffset(2, 2, .25, 4) == 1);
    assert(LocomotionPhaseOffset(2, 1, .5, 3) == 1.5);
}

static void CheckWaypoints(void) {
    simd_float3 point = {0}, corner = {2,0,0}, end = {2,1,0};
    float budget = 1.25f;
    LocomotionStep step = LocomotionAdvanceWaypoint(&point, corner, 2, .001f, &budget);
    assert(step.arrived && step.seconds == 1 && budget == .25f && simd_equal(point, corner));
    step = LocomotionAdvanceWaypoint(&point, corner, 2, .001f, &budget);
    assert(step.arrived && step.seconds == 0 && budget == .25f);
    step = LocomotionAdvanceWaypoint(&point, end, 2, .001f, &budget);
    assert(!step.arrived && point.y == .5f && step.seconds == .25f && budget == 0);
    budget = .25f;
    step = LocomotionAdvanceWaypoint(&point, end, 2, .001f, &budget);
    assert(step.arrived && simd_equal(point, end) && budget == 0);
}

static void CheckPairedGait(void) {
    const simd_float3 stance[] = {
        {-.6f, 0, .4f}, {.6f, 0, -.4f}, {-.6f, 0, -.4f},
        {.6f, 0, .4f}, {-.7f, 0, 0}, {.7f, 0, 0},
    };
    const LocomotionGaitConfig config = {
        .stance = stance, .legCount = 6,
        .swingDuration = .2f, .stepTrigger = .2f, .turnLeadLimit = .25f,
        .landingRadius = 1.2f, .swingHeight = .2f, .resetDistance = 1,
        .maximumDelta = .25f, .headingResponse = 16, .crouchResponse = 12,
        .chassis = {0, .8f, 0}, .crouchOffset = {0, -.15f, 0}, .hipScale = {.5f, 0, .5f},
        .bounceHeight = .02f, .upperLength = .55f, .lowerLength = .9f,
        .kneeHeight = .5f, .kneeDepthScale = .4f,
    };
    LocomotionGait gait = {0};
    LocomotionGaitConfig invalid = config;
    invalid.legCount = LocomotionMaxLegs + 2;
    LocomotionGaitUpdate(&gait, &invalid, (simd_float3){0}, 0, false, .1f);
    assert(!gait.initialized);
    LocomotionPose pose = LocomotionGaitUpdate(&gait, &config, (simd_float3){0}, 0, false, 0);
    assert(gait.initialized && !gait.stepping);
    for (int i = 0; i < config.legCount; ++i) {
        const LocomotionLegPose leg = pose.legs[i];
        assert(simd_distance(leg.foot, stance[i]) < .0001f);
        assert(fabsf(simd_distance(leg.hip, leg.knee) - config.upperLength) < .0001f);
        assert(fabsf(simd_distance(leg.knee, leg.foot) - config.lowerLength) < .0001f);
    }

    const simd_float3 position = {.3f, 0, 0};
    for (int pair = 0; pair < 3; ++pair) {
        LocomotionGaitUpdate(&gait, &config, position, 0, false, .2f);
        assert(gait.stepping && gait.pair == pair && gait.swing == 0);
    }
    LocomotionGaitUpdate(&gait, &config, position, 0, false, .2f);
    assert(!gait.stepping && gait.nextPair == 0);
    for (int i = 0; i < config.legCount; ++i)
        assert(simd_distance(gait.feet[i].planted, position + stance[i]) < .0001f);
}

int main(void) {
    CheckTiming();
    CheckWaypoints();
    CheckPairedGait();
    return 0;
}
