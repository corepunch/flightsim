#include "../Locomotion.h"
#include <math.h>

// MARK: - Direction blend and committed turns

static const float TurnRate = 1.40f;
static const float PivotEntry = 1.25f;
static const float HalfTurn = 2.40f;
static const float StopTime = 0.30f;
static const float StickDeadzone = 0.20f;

static float Wrap(float angle) {
    return remainderf(angle, 2 * (float)M_PI);
}

static void SelectCycle(LocomotionSteer *state, const LocomotionSteerClip *clips,
                        uint8_t count, float error) {
    int best = -1, other = -1;
    float bestGap = 10, otherGap = 10;
    for (uint8_t i = 0; i < count; ++i) {
        if (!clips[i].loop || clips[i].idle) continue;
        float gap = fabsf(Wrap(clips[i].direction - error));
        if (gap < bestGap) {
            otherGap = bestGap;
            other = best;
            bestGap = gap;
            best = i;
        } else if (gap < otherGap) {
            otherGap = gap;
            other = i;
        }
    }
    if (best < 0) return;
    state->clip = (uint8_t)best;
    state->neighbor = other < 0 ? (uint8_t)best : (uint8_t)other;
    state->weight = other < 0 || other == best || bestGap + otherGap == 0 ? 0
        : bestGap / (bestGap + otherGap);
}

static bool BeginPivot(LocomotionSteer *state, const LocomotionSteerClip *clips,
                       uint8_t count, float error) {
    float want = copysignf(fabsf(error) > HalfTurn ? (float)M_PI : (float)M_PI_2, error);
    int best = -1;
    float bestGap = 10;
    for (uint8_t i = 0; i < count; ++i) {
        if (clips[i].loop || clips[i].turn == 0) continue;
        float gap = fabsf(Wrap(clips[i].turn - want));
        if (gap < bestGap) {
            bestGap = gap;
            best = i;
        }
    }
    if (best < 0 || bestGap > 0.2f) return false;
    state->clip = (uint8_t)best;
    state->neighbor = (uint8_t)best;
    state->weight = 0;
    state->speed = 1;
    state->phase = 0;
    state->release = 0;
    state->held = 1;
    return true;
}

void LocomotionSteerAdvance(LocomotionSteer *state, const LocomotionSteerClip *clips,
                            uint8_t count, uint8_t idleClip, float stickX, float stickZ,
                            float dt, float duration) {
    if (!state || !clips || !count || idleClip >= count || !(dt > 0) || !isfinite(dt) ||
        !isfinite(stickX) || !isfinite(stickZ) || !isfinite(state->heading) || !isfinite(state->phase))
        return;
    if (!(duration > 0) || !isfinite(duration)) duration = dt;
    bool opened = false;
    if (state->held == 2) {
        // The final posed frame has been shown. Commit its authored facing.
        state->heading = Wrap(state->heading + clips[state->clip].turn);
        state->held = 0;
        state->phase = 0;
        state->weight = 0;
        opened = true;
    } else if (state->held == 1) {
        state->phase += dt / duration;
        state->weight = 0;
        state->speed = 1;
        state->release = 0;
        state->neighbor = state->clip;
        if (state->phase >= 1) {
            state->phase = 1;
            state->held = 2;
        }
        return;
    }
    if (state->clip >= count) state->clip = idleClip;

    float magnitude = hypotf(stickX, stickZ);
    if (magnitude <= StickDeadzone) {
        if (state->clip != idleClip && clips[state->clip].loop && !clips[state->clip].idle) {
            state->release += dt;
            float blend = state->release / StopTime;
            if (blend > 1) blend = 1;
            state->speed = 1 - blend;
            state->neighbor = idleClip;
            state->weight = blend;
            state->phase = state->phase + dt / duration;
            state->phase -= floorf(state->phase);
            if (blend >= 1) {
                state->clip = idleClip;
                state->neighbor = idleClip;
                state->weight = 0;
                state->phase = 0;
                state->speed = 0;
                state->release = 0;
            }
            return;
        }
        state->clip = idleClip;
        state->neighbor = idleClip;
        state->weight = 0;
        state->speed = 0;
        state->release = 0;
        state->phase = state->phase + dt / duration;
        state->phase -= floorf(state->phase);
        return;
    }

    uint8_t previous = state->clip;
    float desired = atan2f(stickX, stickZ);
    float error = Wrap(desired - state->heading);
    if (fabsf(error) > PivotEntry && BeginPivot(state, clips, count, error)) return;

    float step = TurnRate * dt;
    float delta = Wrap(desired - state->heading);
    state->heading = fabsf(delta) <= step ? Wrap(desired) : Wrap(state->heading + copysignf(step, delta));
    error = Wrap(desired - state->heading);
    if (error <= -(float)M_PI) error = (float)M_PI;
    SelectCycle(state, clips, count, error);
    state->speed = 1;
    state->release = 0;
    if (opened || previous == idleClip || !clips[previous].loop) state->phase = 0;
    else {
        state->phase = state->phase + dt / duration;
        state->phase -= floorf(state->phase);
    }
}
