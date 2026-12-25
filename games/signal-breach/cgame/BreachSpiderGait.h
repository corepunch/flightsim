#pragma once
#include "../../../plugins/locomotion/Locomotion.h"

enum { BreachSpiderLegCount = 4 };

// Positions are in units of the Titan's collision radius.
typedef LocomotionGait BreachSpiderGait;
typedef LocomotionLegPose BreachSpiderLegPose;
typedef LocomotionPose BreachSpiderPose;

BreachSpiderPose BreachSpiderGaitUpdate(BreachSpiderGait *gait, simd_float3 position,
                                       float yaw, bool attacking, float drop, float dt);

BreachSpiderPose BreachSpiderGaitUpdateBiased(BreachSpiderGait *gait, simd_float3 position,
                                              float yaw, bool attacking, float drop, float dt,
                                              simd_float3 chassisBias);
