#pragma once

#include <math.h>

// Steering intent is positive right, angles are in radians, speed is m/s.
// Keep one speed envelope and one actuator for both human and AI controls.
static inline float RaceSteeringAdvance(float current, float target, float dt) {
    float step = 5 * fmaxf(0, dt);
    target = fmaxf(-1, fminf(1, target));
    return current + fmaxf(-step, fminf(step, target - current));
}

static inline float RaceSteeringRackAngle(float intent, float lockRadians, float speed) {
    float limit = fmaxf(.08f, 1 / (1 + fabsf(speed) / 12));
    return lockRadians * fmaxf(-1, fminf(1, intent)) * limit;
}

static inline float RaceSteeringCurvature(float rackRadians, float wheelbase) {
    return wheelbase > .01f ? tanf(rackRadians) / wheelbase : 0;
}

// Ackermann: R is measured from the midpoint of the rear axle, so the
// front tire at lateral offset x follows radius R-x instead of R.
static inline float RaceSteeringWheelAngle(float curvature, float wheelbase, float wheelX) {
    return atanf(wheelbase * curvature / fmaxf(.01f, 1 - wheelX * curvature));
}
