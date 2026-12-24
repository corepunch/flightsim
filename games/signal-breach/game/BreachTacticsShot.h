#ifndef BREACH_TACTICS_SHOT_H
#define BREACH_TACTICS_SHOT_H

#include <float.h>
#include <math.h>
#include <simd/simd.h>
#include <stdbool.h>

typedef struct {
    simd_float3 origin, travel, wallNormal;
    float duration, elapsed;
    bool wallImpact;
} BreachBullet;

static inline float BreachBulletDuration(simd_float3 travel) {
    return fmaxf(FLT_EPSILON,simd_length(travel)/26.f);
}

static inline BreachBullet BreachBulletLaunch(simd_float3 origin, simd_float3 target, float missOffset) {
    simd_float3 travel=target-origin;
    if (missOffset!=0) {
        // Cross the target plane beside the body, then continue past it on the same line.
        const simd_float3 side={-travel.z,0,travel.x};
        travel+=missOffset*(simd_length_squared(side)>.0001f ? simd_normalize(side) : (simd_float3){1,0,0});
        // The scenery query and an unobstructed tracer share the same endpoint.
        travel=simd_normalize(travel)*fmaxf(32.f,simd_length(travel)+12.f);
    }
    return (BreachBullet){.origin=origin,.travel=travel,.duration=BreachBulletDuration(travel)};
}

static inline void BreachBulletWallImpact(BreachBullet *bullet, simd_float3 endpoint, simd_float3 normal) {
    bullet->travel=endpoint-bullet->origin;
    bullet->duration=BreachBulletDuration(bullet->travel);
    bullet->wallNormal=normal;
    bullet->wallImpact=true;
}

// Report arrival only on the frame that crosses the endpoint.
static inline bool BreachBulletAdvance(BreachBullet *bullet, float dt, simd_float3 *position) {
    const bool flying=bullet->elapsed<bullet->duration;
    if (dt>0 && isfinite(dt)) bullet->elapsed=fminf(bullet->elapsed+dt,bullet->duration);
    *position=bullet->origin+bullet->travel*(bullet->elapsed/bullet->duration);
    return flying && bullet->elapsed>=bullet->duration;
}

// MARK: - Shot timing

enum { BreachBurstCount=3 };
static const float BreachBurstInterval=.10f;
typedef enum { BreachShotIdle, BreachShotAim, BreachShotBurst, BreachShotHold } BreachShotPhase;
typedef struct { BreachShotPhase phase; float elapsed, hold; int fired; } BreachShotClock;

// Emit at most one round per frame so a stall never merges haptic pulses.
static inline bool BreachShotAdvance(BreachShotClock *shot,float dt) {
    if (shot->phase==BreachShotIdle || !(dt>0) || !isfinite(dt)) return false;
    shot->elapsed+=dt;
    if (shot->phase==BreachShotAim && shot->elapsed>=.5f) {
        shot->phase=BreachShotBurst;
        shot->fired=1;
        shot->elapsed=0;
        return true;
    }
    if (shot->phase==BreachShotBurst && shot->elapsed>=BreachBurstInterval) {
        shot->elapsed-=BreachBurstInterval;
        if (shot->elapsed>=BreachBurstInterval) shot->elapsed=0;
        if (++shot->fired==BreachBurstCount) {
            shot->phase=BreachShotHold;
            shot->elapsed=0;
        }
        return true;
    }
    if (shot->phase==BreachShotHold && shot->elapsed>=shot->hold) *shot=(BreachShotClock){0};
    return false;
}
#endif
