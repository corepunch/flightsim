#include "../cgame/BreachSpiderGait.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static void CheckPose(BreachSpiderGait gait, BreachSpiderPose pose) {
    const simd_quatf heading = simd_quaternion(pose.yaw, (simd_float3){0, 1, 0});
    for (int i = 0; i < BreachSpiderLegCount; ++i) {
        const BreachSpiderLegPose leg = pose.legs[i];
        assert(fabsf(simd_distance(leg.hip, leg.knee) - .56f) < .0001f);
        assert(fabsf(simd_distance(leg.knee, leg.foot) - 1.f) < .0001f);
        const simd_float3 contact = gait.position + simd_act(heading, leg.foot);
        if (gait.stepping && gait.pair == i / 2)
            assert(contact.y >= -.0001f);
        else
            assert(simd_distance(contact, gait.feet[i].planted) < .0001f);
    }
}

static void CheckTravel(float dt, simd_float3 velocity, float turnRate) {
    BreachSpiderGait gait = {0};
    simd_float3 position = {0, 0, 0};
    float yaw = 0;
    BreachSpiderGaitUpdate(&gait, position, yaw, false, 0, 0);
    int lifts[2] = {0};
    int previousPair = -1;
    for (float time = 0; time < 3; time += dt) {
        position += velocity * dt;
        yaw += turnRate * dt;
        const BreachSpiderPose pose = BreachSpiderGaitUpdate(&gait, position, yaw, false, 0, dt);
        CheckPose(gait, pose);
        if (gait.stepping && gait.swing == 0) {
            assert(gait.pair != previousPair);
            previousPair = gait.pair;
            ++lifts[gait.pair];
        }
    }
    assert(lifts[0] > 1 && lifts[1] > 1);
    for (float time = 0; time < 1; time += dt) {
        const BreachSpiderPose pose = BreachSpiderGaitUpdate(&gait, position, yaw, false, 0, dt);
        CheckPose(gait, pose);
    }
    assert(!gait.stepping);

    // The Titan lowers its chassis for a windup while its contacts stay planted.
    const float height = BreachSpiderGaitUpdate(&gait, position, yaw, false, 0, dt).chassis.y;
    BreachSpiderPose attack;
    for (int frame = 0; frame < 10; ++frame) {
        attack = BreachSpiderGaitUpdate(&gait, position, yaw, true, 0, dt);
        CheckPose(gait, attack);
    }
    assert(attack.chassis.y < height - .08f && !gait.stepping);

    for (int frame = 1; frame <= 30; ++frame) {
        const float drop = .53f * frame / 30;
        const BreachSpiderPose fallen = BreachSpiderGaitUpdate(&gait, position, yaw, false, drop, dt);
        CheckPose(gait, fallen);
        assert(fallen.chassis.y <= fmaxf(.45f, height - drop) + .001f);
    }

    position += (simd_float3){100, 0, -50};
    const BreachSpiderPose reset = BreachSpiderGaitUpdate(&gait, position, 2, false, 0, dt);
    CheckPose(gait, reset);
    assert(!gait.stepping && reset.yaw == 2);
}

int main(void) {
    CheckTravel(1.f / 60, (simd_float3){0, 0, 2.85f / 1.22f}, 0);
    CheckTravel(1.f / 30, (simd_float3){-1.6f, 0, -1.6f}, 0);
    CheckTravel(1.f / 120, 0, 2.2f);
    puts("Signal Breach spider gait checks passed");
    return 0;
}
