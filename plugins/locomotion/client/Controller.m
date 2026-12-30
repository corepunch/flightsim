#include "../Locomotion.h"
#include <math.h>
#include <string.h>

// Entry tests use the resolved motion and actual heel event. Contact and
// settling stay owned by the gait even if the upper body changes mid-stride.
enum { Moving = 1, Rotating = 2, Contact = 4, Settled = 8 };
enum { StopRoute = LocomotionMotionCount };

static const LocomotionTransition Edges[] = {
    // At rest or braking
    {Moving | Contact, 0, LocomotionWalking},
    {Moving, 0, LocomotionStarting},
    {Rotating, 0, LocomotionTurning},
    {Settled, 0, LocomotionIdle},
    // Walking or taking the first step
    {0, Moving, StopRoute},
    {Contact, 0, LocomotionWalking},
    // Turning
    {Moving | Contact, 0, LocomotionWalking},
    {Moving, 0, LocomotionStarting},
    {0, Rotating, LocomotionBraking},
    // Stop with or without a pivot
    {Rotating, 0, LocomotionTurning},
    {0, 0, LocomotionBraking}
};

static const LocomotionFlowNode Nodes[] = {
    [LocomotionIdle] = {0, 3, false},
    [LocomotionStarting] = {4, 2, false},
    [LocomotionWalking] = {4, 1, false},
    [LocomotionBraking] = {0, 4, false},
    [LocomotionTurning] = {6, 3, false},
    [StopRoute] = {9, 2, true}
};

static const LocomotionFlow GroundFlow = {
    Nodes, Edges, sizeof(Edges)/sizeof(Edges[0]), sizeof(Nodes)/sizeof(Nodes[0])
};

static void Blend(LocomotionHumanoidMotion *motion, uint8_t node, float dt) {
    static const float fade[] = {
        [LocomotionIdle] = .24f, [LocomotionStarting] = .15f, [LocomotionWalking] = .18f,
        [LocomotionBraking] = .14f, [LocomotionTurning] = .16f
    };
    if (node != motion->node) {
        // Preserve the actual mixture when another action interrupts a fade.
        memcpy(motion->from, motion->weights, sizeof(motion->from));
        motion->elapsed = 0;
        motion->node = node;
    }
    const float prior = motion->elapsed;
    motion->elapsed += dt;
    if (prior >= fade[node]) return;
    const float t = fminf(1, motion->elapsed / fade[node]);
    const float remaining = 1 - t * t * (3 - 2 * t);
    for (int i = 0; i < LocomotionMotionCount; ++i)
        motion->weights[i] = motion->from[i] * remaining;
    motion->weights[node] += 1 - remaining;
}

void LocomotionHumanoidAdvance(LocomotionHumanoidMotion *motion, const LocomotionBipedConfig *config,
                              const LocomotionBipedInput *input) {
    LocomotionBiped *gait = &motion->gait;
    const uint64_t contacts = gait->contactSequence;
    const float yaw = gait->yaw, dt = input->dt;
    const LocomotionUpdate update = LocomotionBipedAdvance(gait, config, input);
    if (update == LocomotionSkipped) return;
    if (update == LocomotionReset) {
        // Teleports, support changes and landings invalidate old motion cues.
        *motion = (LocomotionHumanoidMotion){.gait = *gait, .weights = {[LocomotionIdle] = 1},
                                              .elapsed = 1};
        return;
    }
    const float yawRate = remainderf(gait->yaw - yaw, 6.28318530718f) / dt;
    const bool moving = gait->speed > .1f;
    const bool rotating = fabsf(yawRate) > (motion->node == LocomotionTurning ? .14f : .28f);
    const bool settled = !gait->stepping && !gait->settling && motion->elapsed >= .18f;
    const uint32_t signals = (moving ? Moving : 0) | (rotating ? Rotating : 0) |
        (contacts != gait->contactSequence ? Contact : 0) | (settled ? Settled : 0);
    Blend(motion, LocomotionFlowSelect(&GroundFlow, motion->node, signals), dt);

    // Keep the approach direction through braking, including a sideways stop.
    if (moving) {
        const simd_float2 v = gait->velocity.xz;
        const float speed = simd_length(v);
        if (speed > .001f) motion->direction = v / speed;
    } else if (motion->weights[LocomotionIdle] == 1 || motion->weights[LocomotionTurning] == 1) {
        motion->direction = (simd_float2){0};
    }
    const float target = fmaxf(-1, fminf(1, yawRate / 3.2f));
    motion->turn += (target - motion->turn) * (1 - expf(-dt * 13));
    motion->breathingSeconds += dt;
    // The upper body's release and catch markers follow the shortened or
    // lengthened step. There is no independent animation clock to drift.
    const float contactsAt[] = {0, gait->toeEnd, LocomotionHeelStrike, 1};
    static const float accents[] = {0, .10f, .90f, 1};
    motion->stepPhase = gait->stepping ? LocomotionSyncPhase(gait->swing, contactsAt, accents, 4) : 0;
}
