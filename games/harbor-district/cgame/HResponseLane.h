#pragma once
#include "HCityResponse.h"
#include <stddef.h>

/* Original Harbor fictional city actors only. These are immutable already
 * fitted directed THROUGH lane paths, never the navigation centreline.
 * The host supplies each actor's actual active flow and next station,
 * ground sample, and authorized gameplay role. No new path or pose is set. */
typedef struct { HResponsePoint point; float ground; } HResponseLanePoint;
typedef struct { const HResponseLanePoint *points; size_t count; } HResponseLane;
typedef struct {
    uint64_t identity;
    size_t flow, next;
    HResponseLanePoint position;
    bool eligible; /* active driver, dedicated in-game role; not livery */
} HResponseLaneActor;
typedef struct {
    float localRadius;     /* game-space local simulation radius */
    float forwardWindow;   /* bounded search along current itinerary */
    float objectiveRadius; /* acceptable horizontal neighbourhood */
} HResponseLanePolicy;
typedef struct {
    uint64_t identity;
    size_t flow, next;
    float fraction, metres;
    HResponsePoint checkpoint; /* PASSING point, not a proved curb stop */
} HResponseLaneMatch;

/* Resolve one actor on its existing unbroken forward path. No reverse,
 * endpoint wrap, flow switch, new spawn, or modification of patrol/physics.
 * False means defer the gameplay beat; out is left unchanged. */
bool HResponseLaneCheck(const HResponseLane *flows, size_t count,
                        HResponseLaneActor actor, HResponseLanePoint objective,
                        HResponseLanePolicy policy, HResponseLaneMatch *out);
bool HResponseLaneChoose(const HResponseLane *flows, size_t count,
                         const HResponseLaneActor *actors, size_t actorCount,
                         HResponseLanePoint objective, HResponseLanePolicy policy,
                         HResponseLaneMatch *out);
