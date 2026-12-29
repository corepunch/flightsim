#ifndef BREACH_CONTACT_H
#define BREACH_CONTACT_H
#include <math.h>
#include <stdbool.h>
#include <stdint.h>

// Choreography contract shared with the insect rigs. Time is simulation time.
#include "BreachContactTiming.h"
enum { BreachContactIdle, BreachContactWindup, BreachContactRecover };
typedef struct { float elapsed; uint8_t phase,target,damage; } BreachContactClock;

// True only on the unique impact crossing, even if a single frame spans recovery.
static inline bool BreachContactAdvance(BreachContactClock *c,float dt) {
    if(c->phase==BreachContactIdle || !isfinite(dt) || dt<=0)return false;
    c->elapsed+=dt;
    bool impact=c->phase==BreachContactWindup && c->elapsed>=BreachContactImpactSeconds;
    if(impact)c->phase=BreachContactRecover;
    if(c->elapsed>=BreachContactDurationSeconds)c->phase=BreachContactIdle;
    return impact;
}
#endif
