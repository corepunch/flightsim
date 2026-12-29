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

BreachSpiderPose BreachSpiderGaitUpdateBiased(BreachSpiderGait *gait, simd_float3 position,
                                               float yaw, bool attacking, float drop, float dt, simd_float3 bias) {
    // Lower the hips before solving both leg segments against the planted feet.
    LocomotionGaitConfig config = TitanGait;
    config.chassis += bias;
    // Even a foot tucked directly under the hip needs room for both links.
    const float minimum = config.lowerLength - config.upperLength + .01f;
    config.chassis.y = fmaxf(minimum, config.chassis.y - drop);
    config.crouchOffset.y = fmaxf(config.crouchOffset.y, minimum - config.chassis.y);
    return LocomotionGaitUpdate(gait, &config, position, yaw, attacking, dt);
}

BreachSpiderPose BreachSpiderGaitUpdate(BreachSpiderGait *gait, simd_float3 position,
                                      float yaw, bool attacking, float drop, float dt) {
    return BreachSpiderGaitUpdateBiased(gait, position, yaw, attacking, drop, dt, (simd_float3){0});
}
