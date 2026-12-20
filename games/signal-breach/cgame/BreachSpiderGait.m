#include "BreachSpiderGait.h"

// Front left, rear right, front right, rear left. Each adjacent pair is a diagonal.
static const simd_float3 Stance[BreachSpiderLegCount] = {
    {-.72f, 0, .49f}, {.72f, 0, -.49f}, {.72f, 0, .49f}, {-.72f, 0, -.49f},
};

static const LocomotionGaitConfig TitanGait = {
    .stance = Stance, .legCount = BreachSpiderLegCount,
    .swingDuration = .17f, .stepTrigger = .20f, .turnLeadLimit = .28f,
    .landingRadius = .95f, .swingHeight = .23f,
    .resetDistance = 1, .maximumDelta = .15f, .velocityResponse = 18, .headingResponse = 16, .crouchResponse = 11,
    .chassis = {0, .86f, 0}, .crouchOffset = {0, -.15f, .09f}, .hipScale = {.50f, 0, .72f},
    .bounceHeight = .035f, .upperLength = .56f, .lowerLength = 1, .kneeHeight = .58f, .kneeDepthScale = .37f,
};

BreachSpiderPose BreachSpiderGaitUpdate(BreachSpiderGait *gait, simd_float3 position,
                                       float yaw, bool attacking, float dt) {
    return LocomotionGaitUpdate(gait, &TitanGait, position, yaw, attacking, dt);
}
