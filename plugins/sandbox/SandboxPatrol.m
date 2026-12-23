#import "Sandbox.h"
#include "../locomotion/Locomotion.h"
#include <math.h>

void SandboxPatrolAdvance(SandboxPatrol *actor, const simd_float3 *route, int count,
                          float speed, float snap, float dt) {
    if (!actor || !route || count <= 0 || dt <= 0) {
        if (actor) actor->speed = 0;
        return;
    }
    int index = actor->waypoint % count;
    if (index < 0) index += count;
    simd_float3 target = route[index];
    simd_float3 delta = target - actor->position;
    delta.y = 0;
    float distance = simd_length(delta);
    if (distance < snap) {
        actor->waypoint = (index + 1) % count;
        actor->speed = 0;
        return;
    }
    simd_float3 direction = delta / distance;
    actor->speed = speed;
    actor->position += direction * speed * dt;
    actor->position.y = target.y;
    actor->yaw = atan2f(direction.x, direction.z);
}

int SandboxGaitSlot(float speed, float idleBelow, float runAbove) {
    float metres = fabsf(speed);
    if (metres < idleBelow) return 0;
    return metres > runAbove ? 2 : 1;
}

float SandboxGaitRate(float speed, float scale, int slot, float walkReference, float runReference) {
    if (slot <= 0) return 1;
    float reference = slot == 2 ? runReference : walkReference;
    return LocomotionPlaybackRate(speed, scale, reference);
}
