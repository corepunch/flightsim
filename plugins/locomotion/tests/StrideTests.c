#include "../Locomotion.h"
#include <assert.h>
#include <math.h>

static const LocomotionStrideTiming Walk = {1, 1, .25, 1, true}, Idle = {3, 0, 0, 1, true};
static const LocomotionStrideRequest Stand = {.clock = LocomotionClockTime, .ground = true, .resting = true};
static const LocomotionStrideRequest Stroll = {.clock = LocomotionClockDistance, .ground = true, .speed = 1};
static const double Contacts[] = {.25, .75};

static bool Step(LocomotionStride *stride, LocomotionStrideRequest request, LocomotionStrideTiming timing, double dt) {
    return LocomotionStrideAdvance(stride, request, timing, Contacts, 2, dt);
}

static void CheckIdentity(void) {
    LocomotionStride a, b;
    assert(LocomotionStrideInit(&a, "resident-1", 1) && LocomotionStrideInit(&b, "resident-2", 1));
    assert(a.sourcePhase == LocomotionIdentityPhase("resident-1") && a.sourcePhase != b.sourcePhase);
    assert(!LocomotionStrideInit(&a, "", 1) && !LocomotionStrideInit(&a, "x", 0) && !LocomotionStrideInit(&a, NULL, 1));
}

// Phase and contacts depend on distance, not on how frames divide the time.
static void CheckFramePartition(void) {
    LocomotionStride whole, parts;
    LocomotionStrideInit(&whole, "same", 1);
    LocomotionStrideInit(&parts, "same", 1);
    assert(Step(&whole, Stand, Idle, .7) && Step(&parts, Stand, Idle, .7));
    long contacts = 0;
    for (int i = 0; i < 60; ++i) {
        assert(Step(&parts, Stroll, Walk, 1. / 60));
        contacts += parts.footContacts;
    }
    assert(Step(&whole, Stroll, Walk, 1));
    assert(fabs(whole.stridePhase - parts.stridePhase) < 1e-12 && contacts == whole.footContacts && contacts == 2);
    assert(fabs(whole.stridePhase - 1) < 1e-12 && fabs(LocomotionStridePhase(&whole, Walk) - .25) < 1e-12);
}

static void CheckBriefStop(void) {
    LocomotionStride stride;
    LocomotionStrideInit(&stride, "pulse", 1);
    assert(Step(&stride, Stroll, Walk, .2));
    double dt = .1;
    assert(LocomotionStrideHolds(&stride, Stand, &dt) && dt == .1);
    // The second frame crosses the window and keeps only the time after it.
    assert(!LocomotionStrideHolds(&stride, Stand, &dt) && fabs(dt - .06) < 1e-12);
    LocomotionStrideRequest creep = Stand;
    creep.speed = .1f;
    assert(LocomotionStrideHolds(&stride, creep, &dt) && stride.stationarySeconds == 0);
}

static void CheckRejection(void) {
    LocomotionStride stride;
    LocomotionStrideInit(&stride, "x", 1);
    const double reversed[] = {.75, .25};
    LocomotionStrideRequest held = {.clock = LocomotionClockHold, .progress = .4f};
    assert(!LocomotionStrideAdvance(&stride, Stroll, Walk, reversed, 2, .1));
    assert(!LocomotionStrideAdvance(&stride, Stroll, Walk, NULL, -1, .1));
    assert(!Step(&stride, Stroll, Idle, .1) && !Step(&stride, held, Walk, .1) && !Step(&stride, Stand, Idle, -1));
    assert(!stride.began);
    LocomotionStrideTiming action = Idle;
    action.looping = false;
    assert(Step(&stride, held, action, .1) && stride.sourcePhase == .4f);
}

int main(void) {
    CheckIdentity();
    CheckFramePartition();
    CheckBriefStop();
    CheckRejection();
    return 0;
}
