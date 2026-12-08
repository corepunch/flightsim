#pragma once
#include <stdbool.h>
#include <simd/simd.h>

enum { BreachSpiderLegCount = 4 };

// Feet are stored in world space so the stance survives body translation and yaw.
// Distances are in units of the Titan's collision radius.
typedef struct { simd_float3 planted, landing; } BreachSpiderFoot;
typedef struct {
    BreachSpiderFoot feet[BreachSpiderLegCount];
    simd_float3 position, velocity;
    float yaw, swing, crouch;
    int pair, nextPair;
    bool initialized, stepping;
} BreachSpiderGait;

// The rig consumes body-local joint positions and the filtered world heading.
typedef struct { simd_float3 hip, knee, foot; } BreachSpiderLegPose;
typedef struct {
    BreachSpiderLegPose legs[BreachSpiderLegCount];
    simd_float3 chassis;
    float yaw;
} BreachSpiderPose;

BreachSpiderPose BreachSpiderGaitUpdate(BreachSpiderGait *gait, simd_float3 position,
                                       float yaw, bool attacking, float dt);
