#include "../Locomotion.h"
#include <math.h>

double LocomotionUnitPhase(double phase) { return phase - floor(phase); }

double LocomotionIdentityPhase(const char *identity) {
    // Stable across processes and visibility changes, unlike NSObject.hash.
    const uint8_t *bytes = (const uint8_t *)identity;
    uint64_t value = UINT64_C(14695981039346656037);
    for (; bytes && *bytes; ++bytes) { value ^= *bytes; value *= UINT64_C(1099511628211); }
    // Numeric ID suffixes leave adjacent residents clustered in the high
    // bits of FNV-1a. Mix all bits before mapping to the unit interval.
    // SplitMix64 finalizer, independent of the clip and display clock.
    value = (value ^ (value >> 30)) * UINT64_C(0xbf58476d1ce4e5b9);
    value = (value ^ (value >> 27)) * UINT64_C(0x94d049bb133111eb);
    value ^= value >> 31;
    return (double)(value >> 11) / 9007199254740992.0;
}

static long CrossedContacts(const double *contacts, int contactCount, double before, double after) {
    long count = 0;
    for (int i = 0; i < contactCount; ++i)
        count += (long)floor(after - contacts[i] + 1e-10) - (long)floor(before - contacts[i] + 1e-10);
    return count;
}

bool LocomotionStrideInit(LocomotionStride *stride, const char *identity, double scale) {
    if (!identity || !*identity || !isfinite(scale) || scale <= 0) return false;
    const double phase = LocomotionIdentityPhase(identity);
    *stride = (LocomotionStride){
        .scale = scale, .identityPhase = phase, .idlePhase = phase, .sourcePhase = phase,
        .previous = {.clock = LocomotionClockTime, .ground = true, .resting = true},
    };
    return true;
}

double LocomotionStridePhase(const LocomotionStride *stride, LocomotionStrideTiming timing) {
    return LocomotionUnitPhase(timing.stancePhase + stride->stridePhase / timing.stridesPerClip);
}

bool LocomotionStrideHolds(LocomotionStride *stride, LocomotionStrideRequest request, double *dt) {
    if (!dt || !isfinite(*dt) || *dt < 0) return false;
    const LocomotionStrideRequest previous = stride->previous;
    const bool settling = stride->began && previous.clock == LocomotionClockDistance &&
                          previous.ground && request.ground && previous.anchor == request.anchor &&
                          request.resting && request.clock == LocomotionClockTime;
    if (!settling) {
        stride->stationarySeconds = 0;
        return false;
    }
    // A speed still above numerical zero is actual slow locomotion, not a
    // stationary request. Do not lose that physical distance at a boundary.
    if (request.speed > 1e-5) {
        stride->stationarySeconds = 0;
        return true;
    }
    const double remaining = fmax(0, LocomotionTransitionSeconds - stride->stationarySeconds);
    stride->stationarySeconds += *dt;
    // The root may be moving slowly (or not at all). The actual distance
    // still owns phase. Retain the previous whole source gait until a
    // stand has physically persisted through one normal fade window.
    if (*dt < remaining) return true;
    // The part of this frame before the settling boundary kept the old pose.
    // Sample/fade idle only for the true elapsed duration after the boundary.
    *dt -= remaining;
    return false;
}

static bool AdvanceDistance(LocomotionStride *stride, LocomotionStrideRequest request, LocomotionStrideTiming t,
                            const double *contacts, int contactCount, double dt) {
    if (!t.looping || !isfinite(t.distanceMetresPerStride) || t.distanceMetresPerStride <= 0 ||
        !isfinite(t.stancePhase) || t.stancePhase < 0 || t.stancePhase >= 1 || contactCount < 0) return false;
    double last = -1;
    for (int i = 0; i < contactCount; ++i) {
        if (!isfinite(contacts[i]) || contacts[i] < 0 || contacts[i] >= 1 || contacts[i] <= last) return false;
        last = contacts[i];
    }
    const LocomotionClock clock = stride->previous.clock;
    // Initially seen moving residents need deterministic variation.
    // Starting after a genuine completed stand uses a measured
    // stance. A resumed stop during its fade retains the last
    // travelled phase instead of mirroring/jumping to one foot.
    if (!stride->hadDistance)
        stride->stridePhase = !stride->began || (clock == LocomotionClockTime && stride->idleElapsed == 0)
            ? stride->identityPhase : 0;
    else if (clock != LocomotionClockDistance &&
             (clock != LocomotionClockTime || stride->idleElapsed >= LocomotionTransitionSeconds))
        stride->stridePhase = 0;
    const double advance = request.speed * dt / (stride->scale * t.distanceMetresPerStride);
    if (!isfinite(advance) || advance > INT32_MAX / 4) return false;
    const double before = t.stancePhase + stride->stridePhase / t.stridesPerClip;
    stride->stridePhase += advance;
    const double after = t.stancePhase + stride->stridePhase / t.stridesPerClip;
    stride->footContacts = CrossedContacts(contacts, contactCount, before, after);
    stride->sourcePhase = LocomotionUnitPhase(after);
    stride->idleElapsed = 0;
    stride->hadDistance = true;
    return true;
}

bool LocomotionStrideAdvance(LocomotionStride *stride, LocomotionStrideRequest request, LocomotionStrideTiming t,
                             const double *contacts, int contactCount, double dt) {
    if (!isfinite(dt) || dt < 0 || !isfinite(request.progress) || !isfinite(request.speed) ||
        request.speed < 0 || request.progress < 0 || request.progress > 1 ||
        !isfinite(t.duration) || t.duration <= 0 || !t.stridesPerClip) return false;
    stride->footContacts = 0;
    stride->anchorChanged = stride->began && (request.anchor != stride->previous.anchor ||
                                              request.ground != stride->previous.ground);
    switch (request.clock) {
        case LocomotionClockDistance:
            if (!AdvanceDistance(stride, request, t, contacts, contactCount, dt)) return false;
            break;
        case LocomotionClockTime:
            if (!t.looping) return false;
            stride->idlePhase = LocomotionUnitPhase(stride->idlePhase + dt / t.duration);
            stride->idleElapsed += dt;
            stride->sourcePhase = stride->idlePhase;
            break;
        case LocomotionClockNormalized:
        case LocomotionClockHold:
            if (t.looping) return false;
            stride->sourcePhase = request.progress;
            stride->idleElapsed = 0;
            break;
        default: return false;
    }
    stride->previous = request;
    stride->began = true;
    return true;
}
