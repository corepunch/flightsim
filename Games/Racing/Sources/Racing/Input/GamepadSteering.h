#pragma once

#include <math.h>

// Map stick travel to driver intent. Speed and wheel travel belong to the rack.
static inline float RaceSteeringAxis(float axis, float exponent) {
    if (!isfinite(axis)) return 0;
    float magnitude = fmaxf(0, fminf(1, (fabsf(axis) - .08f) / .92f));
    return magnitude > 0 ? copysignf(powf(magnitude, exponent), axis) : 0;
}

static inline float RaceGamepadSteering(float axis) {
    return RaceSteeringAxis(axis, 2.45f);
}
