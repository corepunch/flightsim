#pragma once

// Keep the airborne integrator in FlightSim. This adapter only translates the
// trainer's units and coordinates; there are no renderer/platform dependencies.
#include "../../../Sources/Shared/Shared.h"

typedef struct {
    float x, z, height, yaw, pitch, roll, speed, climbRate;
} HarborFlightReadout;

static inline ShipMoveState HarborFlightBegin(float x, float z, float height, float yaw,
                                              float pitch, float speed) {
    simd_quatf heading = simd_quaternion(-yaw, simd_make_float3(0, 1, 0));
    simd_quatf noseUp = simd_quaternion(pitch, simd_make_float3(1, 0, 0));
    simd_quatf orientation = simd_mul(heading, noseUp);
    // ShipMoveReset is for a launch in motion. Preserve the runway speed and
    // horizontal wheel velocity when the aircraft rotates off the ground.
    return (ShipMoveState){
        .origin = simd_make_float3(x, height, z),
        .velocity = QuatForward(heading) * speed,
        .orientation = orientation,
        .boostEnergy = 1,
    };
}

static inline HarborFlightReadout HarborFlightRead(ShipMoveState *s) {
    simd_float3 nose = QuatForward(s->orientation);
    simd_float3 right = QuatRight(s->orientation);
    simd_float3 up = QuatUp(s->orientation);
    return (HarborFlightReadout){
        .x = s->origin.x,
        .z = s->origin.z,
        .height = s->origin.y,
        .yaw = atan2f(nose.x, -nose.z),
        .pitch = asinf(clampf(nose.y, -1, 1)),
        .roll = atan2f(-right.y, up.y),
        .speed = hypotf(s->velocity.x, s->velocity.z),
        .climbRate = s->velocity.y,
    };
}

static inline void HarborFlightAdvance(ShipMoveState *s, float steer, float climb,
                                       float throttle, float dt) {
    const ShipParams trainer = {
        .maxSpeed = 41,
        .turnRate = 1,
        .pitchRate = 1.15f,
        .yawRate = .83f,
        .rollRate = 1.65f,
        .agility = 6.5f,
        .grip = 1.9f,
        .gravity = 9.81f,
        .stallSpeed = 17,
    };
    HarborFlightReadout v = HarborFlightRead(s);
    // Pilot assistance holds bounded angles, rather than letting a long stick
    // press turn into a loop or roll. ShipMove still integrates all motion.
    float pitch = clampf((.31f * climb - v.pitch) * 3.3f, -1, 1);
    float roll = clampf((.39f * steer - v.roll) * 3.6f, -1, 1);
    ShipMove(s, &trainer, (ShipInput){pitch, steer, roll, throttle, false}, dt);
}
