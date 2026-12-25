#pragma once
#include <stdbool.h>
#include <math.h>

// The visual rig consumes the authoritative attack-active flag. Combat timing
// is owned by the game. A standalone art branch can verify the exact same
// 0.20 s impact / 0.48 s recovery before the generated tuning header is present.
#if __has_include("../game/BreachContactTiming.h")
#include "../game/BreachContactTiming.h"
#else
static const float BreachContactImpactSeconds = .20f;
static const float BreachContactDurationSeconds = .48f;
#endif

typedef struct { bool active; float elapsed; } BreachAttackMotionClock;
typedef struct { float anticipation, strike, progress; } BreachAttackMotionSample;

static inline float BreachMotionSmooth(float a,float b,float value) {
    const float t=fmaxf(0,fminf(1,(value-a)/(b-a)));
    return t*t*(3-2*t);
}

// At time zero all attack transforms are at rest. The planted forelegs hold
// charge until 60% of the time to impact. One contact stroke, never a loop,
// reaches maximum extension at exactly the logical strike then recovers.
static inline BreachAttackMotionSample BreachSampleContactMotion(BreachAttackMotionClock *clock,bool active,float dt) {
    if (!active) {
        *clock=(BreachAttackMotionClock){0};
        return (BreachAttackMotionSample){0};
    }
    if (!clock->active) *clock=(BreachAttackMotionClock){true,0};
    else clock->elapsed=fminf(BreachContactDurationSeconds,clock->elapsed+fmaxf(0,dt));
    const float t=clock->elapsed,impact=BreachContactImpactSeconds,wind=.60f*impact;
    return (BreachAttackMotionSample){
        BreachMotionSmooth(0,wind,t)*(1-BreachMotionSmooth(wind,impact,t)),
        BreachMotionSmooth(wind,impact,t)*(1-BreachMotionSmooth(impact,BreachContactDurationSeconds,t)),
        t/BreachContactDurationSeconds,
    };
}
