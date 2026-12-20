#ifndef BREACH_TACTICS_SHOT_H
#define BREACH_TACTICS_SHOT_H

#include <math.h>
#include <simd/simd.h>
#include <stdbool.h>

typedef struct {
    simd_float3 origin, travel;
    float duration, elapsed;
} BreachBullet;

static inline BreachBullet BreachBulletLaunch(simd_float3 origin, simd_float3 target, float missOffset) {
    simd_float3 travel=target-origin;
    if (missOffset!=0) {
        // Cross the target plane beside the body, then continue past it on the same line.
        const simd_float3 side={-travel.z,0,travel.x};
        travel+=missOffset*(simd_length_squared(side)>.0001f ? simd_normalize(side) : (simd_float3){1,0,0});
        travel+=1.35f*simd_normalize(travel);
    }
    // Slow the tracer for readability, even during a point-blank shot.
    const float duration=fminf(.30f,fmaxf(.12f,simd_length(travel)/26.f));
    return (BreachBullet){.origin=origin,.travel=travel,.duration=duration};
}

// Report arrival only on the frame that crosses the endpoint.
static inline bool BreachBulletAdvance(BreachBullet *bullet, float dt, simd_float3 *position) {
    const bool flying=bullet->elapsed<bullet->duration;
    if (dt>0 && isfinite(dt)) bullet->elapsed=fminf(bullet->elapsed+dt,bullet->duration);
    *position=bullet->origin+bullet->travel*(bullet->elapsed/bullet->duration);
    return flying && bullet->elapsed>=bullet->duration;
}

typedef enum { BreachShotIdle, BreachShotApproach, BreachShotHold, BreachShotReturn } BreachShotPhase;
typedef struct { BreachShotPhase phase; float elapsed, hold; } BreachShotClock;
typedef struct { float camera; bool fire, done; } BreachShotFrame;

static inline float BreachShotEase(float t) { return t*t*(3-2*t); }

// Advance at most one phase per frame. Even a hitch cannot skip the
// fully-framed shot or consume the hold on the same update as firing.
static inline BreachShotFrame BreachShotAdvance(BreachShotClock *shot,float dt) {
    const float approach=.38f, retreat=.44f;
    if (dt>0 && isfinite(dt)) shot->elapsed+=dt;
    switch (shot->phase) {
        case BreachShotApproach:
            if (shot->elapsed<approach) return (BreachShotFrame){BreachShotEase(shot->elapsed/approach),false,false};
            shot->phase=BreachShotHold; shot->elapsed=0;
            return (BreachShotFrame){1,true,false};
        case BreachShotHold:
            if (shot->elapsed>=shot->hold) { shot->phase=BreachShotReturn; shot->elapsed=0; }
            return (BreachShotFrame){1,false,false};
        case BreachShotReturn:
            if (shot->elapsed<retreat) return (BreachShotFrame){1-BreachShotEase(shot->elapsed/retreat),false,false};
            shot->phase=BreachShotIdle; shot->elapsed=0;
            return (BreachShotFrame){0,false,true};
        case BreachShotIdle:
            return (BreachShotFrame){0,false,false};
    }
    return (BreachShotFrame){0,false,false};
}
#endif
