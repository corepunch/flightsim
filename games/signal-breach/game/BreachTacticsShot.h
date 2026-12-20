#ifndef BREACH_TACTICS_SHOT_H
#define BREACH_TACTICS_SHOT_H

#include <math.h>
#include <stdbool.h>

typedef enum { BreachShotIdle, BreachShotApproach, BreachShotAim, BreachShotHold, BreachShotReturn } BreachShotPhase;
typedef struct { BreachShotPhase phase; float elapsed, hold; } BreachShotClock;
typedef struct { float camera; bool fire, done; } BreachShotFrame;

static inline float BreachShotEase(float t) { return t*t*(3-2*t); }

// Start the aim timer on arrival. A hitch during the approach cannot
// consume the pause, and firing always leaves the full impact hold.
static inline BreachShotFrame BreachShotAdvance(BreachShotClock *shot,float dt) {
    const float approach=.38f, aim=1.f, retreat=.44f;
    if (dt>0 && isfinite(dt)) shot->elapsed+=dt;
    switch (shot->phase) {
        case BreachShotApproach:
            if (shot->elapsed<approach) return (BreachShotFrame){BreachShotEase(shot->elapsed/approach),false,false};
            shot->phase=BreachShotAim; shot->elapsed=0;
            return (BreachShotFrame){1,false,false};
        case BreachShotAim:
            if (shot->elapsed<aim) return (BreachShotFrame){1,false,false};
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
