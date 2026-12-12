#include "../Sources/Racing/Input/GamepadSteering.h"
#include "../Sources/Racing/Car/SteeringModel.h"
#include <assert.h>
#include <stdio.h>

static int near(float a, float b) { return fabsf(a - b) < 1e-5f * fmaxf(1, fmaxf(fabsf(a), fabsf(b))); }

int main(void) {
    assert(RaceGamepadSteering(.08f) == 0 && RaceGamepadSteering(-.08f) == 0);
    assert(RaceGamepadSteering(NAN) == 0);
    assert(RaceGamepadSteering(1) == 1 && RaceGamepadSteering(-1) == -1);
    assert(RaceGamepadSteering(.5f) < .16f);
    float last = 0;
    for (int sample = 0; sample <= 100; sample++) {
        float axis = sample / 100.f;
        float steer = RaceGamepadSteering(axis);
        assert(steer >= last && steer <= 1);
        assert(steer == -RaceGamepadSteering(-axis));
        last = steer;
    }
    assert(near(RaceSteeringAdvance(0, 1, .1f), .5f));
    assert(near(RaceSteeringAdvance(.5f, -1, .1f), 0));
    assert(near(RaceSteeringAdvance(.1f, 1, 0), .1f));
    assert(near(RaceSteeringRackAngle(1, .5f, 0), .5f));
    assert(RaceSteeringRackAngle(1, .5f, 60) < RaceSteeringRackAngle(1, .5f, 20));
    assert(RaceSteeringWheelAngle(0, 3, 1) == 0);
    for (int i = 1; i <= 62; i++) {
        float rack = i * .01f, wheelbase = 2.04f, offset = .94f;
        float right = RaceSteeringCurvature(rack, wheelbase);
        float inner = RaceSteeringWheelAngle(right, wheelbase, offset);
        float outer = RaceSteeringWheelAngle(right, wheelbase, -offset);
        assert(inner > rack && outer < rack && outer > 0);
        assert(near(outer, -RaceSteeringWheelAngle(-right, wheelbase, offset)));
        assert(near(inner, -RaceSteeringWheelAngle(-right, wheelbase, -offset)));
        assert(near(1 / right, wheelbase / tanf(inner) + offset));
        assert(near(1 / right, wheelbase / tanf(outer) - offset));
    }
    printf("Steering curve, rack rate and Ackermann geometry passed; half stick = %.3f.\n",
           RaceGamepadSteering(.5f));
}
