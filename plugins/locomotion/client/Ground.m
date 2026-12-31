#include "../Locomotion.h"
#include <math.h>
#include <string.h>

// MARK: - Clip roles

static const float Pi = 3.14159265358979323846f;
static const float TickRate = 60;

static float Read(const LocomotionClip *clip, unsigned tick, unsigned index) {
    float value;
    memcpy(&value, clip->frames + (size_t)tick*clip->stride + 4*index, sizeof(value));
    return value;
}

// Decode only the authored facing. Pivots search it every frame.
static float Facing(const LocomotionClip *clip, unsigned tick, unsigned channel) {
    int16_t q[4];
    memcpy(q, clip->frames + (size_t)tick*clip->stride + 20 + 8*channel, sizeof(q));
    return 2*atan2f(q[1], q[3]);
}

static float FacingStep(const LocomotionClip *clip, unsigned tick, unsigned channel) {
    return remainderf(Facing(clip, tick+1, channel) - Facing(clip, tick, channel), 2*Pi);
}

static uint8_t LastFoot(const LocomotionClip *clip) {
    simd_quatf q[LocomotionClipJoints];
    LocomotionPlantMarker m[2][2];
    float root[5];
    for (int t = clip->ticks; t >= 0; --t) {
        if (!LocomotionClipFrame(clip, (uint16_t)t, root, q, LocomotionClipJoints, m)) break;
        for (uint8_t i = 0; i < 2; ++i)
            if (fminf(m[i][0].height/clip->limits.ankleHeight, m[i][1].height/clip->limits.toeHeight) > 1.5f) return i;
    }
    return 0;
}

static bool SameChannels(const LocomotionClip *a, const LocomotionClip *b) {
    if (a->joints != b->joints || a->channels != b->channels) return false;
    size_t length = 0;
    for (unsigned i = 0; i < a->joints; ++i) length += a->names[length] + 2;
    return !memcmp(a->names, b->names, length);
}

bool LocomotionGroundBind(LocomotionGroundSet *set, const LocomotionClipBank *bank) {
    if (!set || !bank || !bank->count) return false;
    LocomotionGroundSet result = {.bank = bank};
    const int heading = LocomotionClipChannel(&bank->clips[0], "Trajectory");
    if (heading < 0) return false;
    result.heading = (uint8_t)heading;
    bool idle = false;
    for (uint8_t i = 0; i < bank->count; ++i) {
        const LocomotionClip *clip = &bank->clips[i];
        if (!SameChannels(clip, &bank->clips[0])) return false;
        float turn = 0;
        for (unsigned t = 0; t < clip->ticks; ++t) turn += FacingStep(clip, t, result.heading);
        const float stride = Read(clip, clip->ticks, 1);
        if (fabsf(turn) > .3f) {
            if (result.pivotCount == LocomotionGroundPivots) return false;
            result.turn[result.pivotCount] = turn;
            result.support[result.pivotCount] = LastFoot(clip);
            result.pivots[result.pivotCount++] = i;
        } else if (stride > .5f) {
            if (result.gaitCount == LocomotionGroundGaits) return false;
            const float speed = stride*TickRate/clip->ticks;
            int k = result.gaitCount++;
            for (; k && result.speed[k-1] > speed; --k) {
                result.speed[k] = result.speed[k-1];
                result.stride[k] = result.stride[k-1];
                result.gaits[k] = result.gaits[k-1];
            }
            result.speed[k] = speed;
            result.stride[k] = stride;
            result.gaits[k] = i;
        } else {
            if (idle) return false;
            idle = true;
            result.idle = i;
        }
    }
    if (!idle || !result.gaitCount) return false;
    *set = result;
    return true;
}

// MARK: - Gait mix

// Standing is a gait with no stride. Between it and the slowest walk the steps
// shorten at a constant cadence, so a stop finishes its last step in time.
typedef struct { int low, high; float weight, stride; } GaitMix;

static GaitMix Mix(const LocomotionGroundSet *set, float speed) {
    const int last = set->gaitCount - 1;
    if (speed >= set->speed[last]) return (GaitMix){last, last, 0, set->stride[last]};
    int high = 0;
    while (set->speed[high] <= speed) ++high;
    const float from = high ? set->speed[high-1] : 0, base = high ? set->stride[high-1] : 0;
    const float weight = (speed - from)/(set->speed[high] - from);
    return (GaitMix){high-1, high, weight, base + weight*(set->stride[high] - base)};
}

// MARK: - Movement state

static const float SpeedResponse = 30;     // Leg lengths per second squared.
static const float Gravity = 10.5f;        // The same units.
static const float PivotEntry = .60f, PivotSpeed = 1.8f, PivotRate = 1.35f;

static float Approach(float value, float target, float step) {
    return value + fmaxf(-step, fminf(step, target - value));
}

// Controls turn faster than feet can. The body keeps the take's own turn, scaled
// to the angle wanted, and `lag` holds how far it still trails the resolved yaw.
static void AdvancePivot(LocomotionGround *s, const LocomotionGroundSet *set,
                         const LocomotionGroundInput *in, float turned) {
    const bool rests = in->speed < PivotSpeed;
    s->pivotDone += turned;
    if (!s->pivoting && rests && s->pivotWeight < .02f && fabsf(in->turn) > PivotEntry) {
        // The first tick has already turned the actor by its share.
        const float total = in->turn + turned;
        int best = -1;
        float gap = INFINITY;
        for (int i = 0; i < set->pivotCount; ++i) {
            const float g = fabsf(set->turn[i] - total);
            if (g < gap) { gap = g; best = i; }
        }
        if (best >= 0 && set->turn[best]*total > 0) {
            s->pivoting = true;
            s->pivot = (uint8_t)best;
            s->pivotDone = turned - s->lag;
            s->pivotTick = s->pivotHeading = 0;
        }
    }
    if (s->pivoting) {
        const LocomotionClip *clip = &set->bank->clips[set->pivots[s->pivot]];
        const float turn = set->turn[s->pivot];
        const float end = fminf(clip->ticks, s->pivotTick + PivotRate*TickRate*in->dt);
        while (s->pivotTick < end) {
            const unsigned tick = (unsigned)s->pivotTick;
            const float next = fminf(tick + 1, end);
            s->pivotHeading += (next - s->pivotTick)*FacingStep(clip, tick, set->heading);
            s->pivotTick = next;
        }
        // New stick input rescales the rest of the take, within its direction.
        const float total = s->pivotDone + in->turn;
        s->lag = s->pivotHeading/turn*total - s->pivotDone;
        if (!rests || total*turn < 0 || s->pivotTick >= clip->ticks) s->pivoting = false;
    } else s->lag *= expf(-14*in->dt);
    // A raised running foot needs longer to come down into the pivot.
    s->pivotWeight = Approach(s->pivotWeight, s->pivoting, in->dt/(s->pivoting ? .08f + .02f*s->speed : .16f));
}

void LocomotionGroundAdvance(LocomotionGround *s, const LocomotionGroundSet *set,
                             const LocomotionGroundInput *in) {
    if (!s || !set || !set->gaitCount || !in || !(in->dt >= 0) || !(in->speed >= 0) ||
        !isfinite(in->dt + in->speed + in->yaw + in->turn)) return;
    s->contacts = 0;
    if (!s->initialized) {
        *s = (LocomotionGround){.initialized = true, .yaw = in->yaw, .speed = in->speed, .phase = .08f};
        return;
    }
    if (in->dt == 0) return;
    const float turned = remainderf(in->yaw - s->yaw, 2*Pi), before = s->speed;
    s->yaw = in->yaw;
    // The left foot supports the first step from rest.
    if (before < .05f && in->speed >= .05f) s->phase = .08f;
    s->speed = Approach(before, in->speed, SpeedResponse*in->dt);
    if (s->speed > .05f) {
        const float phase = s->phase + in->dt*s->speed/Mix(set, s->speed).stride;
        s->contacts = (uint8_t)fminf(2, floorf(2*phase) - floorf(2*s->phase));
        s->phase = phase - floorf(phase);
    }
    const float ticks = set->bank->clips[set->idle].ticks;
    s->idleTick = fmodf(s->idleTick + TickRate*in->dt, ticks);
    const bool pivoted = s->pivoting;
    AdvancePivot(s, set, in, turned);
    // Walk out of a turn on the foot it set down last.
    if (pivoted && !s->pivoting && s->pivotTick >= set->bank->clips[set->pivots[s->pivot]].ticks)
        s->phase = set->support[s->pivot] ? .58f : .08f;

    const float drive = (s->speed - before)/(in->dt*Gravity), corner = s->speed*turned/(in->dt*Gravity);
    const float ease = 1 - expf(-11*in->dt);
    s->pitch += ease*(fmaxf(-.24f, fminf(.17f, .16f*drive)) - s->pitch);
    s->roll += ease*(fmaxf(-.26f, fminf(.26f, -.16f*corner)) - s->roll);
}

// MARK: - Pose blending

typedef struct {
    LocomotionGroundPose *pose;
    simd_quatf *rotations;
    uint8_t capacity;
    float total, contact;
} Blend;

// `contact` is this tick's say in the footfalls, separate from the pose.
static bool AddTick(Blend *b, const LocomotionClip *clip, unsigned tick, float weight, float contact) {
    if (weight <= 0) return true;
    simd_quatf q[LocomotionClipJoints];
    LocomotionPlantMarker markers[2][2];
    float root[5];
    if (!LocomotionClipFrame(clip, (uint16_t)tick, root, q, LocomotionClipJoints, markers)) return false;
    b->total += weight;
    const float t = weight/b->total;
    LocomotionGroundPose *p = b->pose;
    p->hips = simd_mix(p->hips, (simd_float3){root[2], root[3], root[4]}, t);
    for (unsigned i = 0; i < clip->channels; ++i)
        b->rotations[i] = t == 1 ? q[i] : simd_slerp(b->rotations[i], q[i], t);
    if (contact > 0) {
        b->contact += contact;
        const float c = contact/b->contact;
        for (int i = 0; i < 2; ++i) for (int k = 0; k < 2; ++k) {
            p->markers[i][k].height += c*(markers[i][k].height - p->markers[i][k].height);
            p->markers[i][k].speed += c*(markers[i][k].speed - p->markers[i][k].speed);
        }
    }
    p->limits.ankleHeight += t*(clip->limits.ankleHeight - p->limits.ankleHeight);
    p->limits.toeHeight += t*(clip->limits.toeHeight - p->limits.toeHeight);
    p->limits.speed += t*(clip->limits.speed - p->limits.speed);
    return true;
}

static bool AddClip(Blend *b, const LocomotionClip *clip, float tick, float weight, bool steps) {
    const unsigned low = (unsigned)fminf(clip->ticks - 1, fmaxf(0, floorf(tick)));
    const float part = fminf(1, tick - low);
    const float early = weight*(1 - part), late = weight*part;
    return AddTick(b, clip, low, early, steps ? early : 0) && AddTick(b, clip, low+1, late, steps ? late : 0);
}

bool LocomotionGroundSample(const LocomotionGround *s, const LocomotionGroundSet *set,
                            LocomotionGroundPose *pose, simd_quatf *rotations, uint8_t capacity) {
    if (!s || !set || !set->gaitCount || !pose || !rotations || capacity < set->bank->clips[0].channels) return false;
    *pose = (LocomotionGroundPose){0};
    Blend b = {pose, rotations, capacity, 0, 0};
    const LocomotionClip *clips = set->bank->clips;
    const float pivot = s->pivotWeight*s->pivotWeight*(3 - 2*s->pivotWeight);
    const GaitMix mix = Mix(set, s->speed);
    const int parts[2] = {mix.low, mix.high};
    const float weights[2] = {1 - mix.weight, mix.low == mix.high ? 0 : mix.weight};
    for (int i = 0; i < 2; ++i) {
        const LocomotionClip *clip = &clips[parts[i] < 0 ? set->idle : set->gaits[parts[i]]];
        const float tick = parts[i] < 0 ? s->idleTick : s->phase*clip->ticks;
        // Standing keeps both feet down whatever the take fidgets. A slow walk
        // keeps the walk's own footfalls, so shorter steps still clear the floor.
        const bool steps = parts[i] >= 0 && s->speed > .05f;
        if (!AddClip(&b, clip, tick, (1 - pivot)*weights[i], steps)) return false;
    }
    if (pivot > 0 && !AddClip(&b, &clips[set->pivots[s->pivot]], s->pivotTick, pivot, true)) return false;
    pose->pivot = pivot;
    pose->lean = simd_mul(simd_quaternion(s->pitch, (simd_float3){1, 0, 0}),
                          simd_quaternion(s->roll, (simd_float3){0, 0, 1}));
    return true;
}
