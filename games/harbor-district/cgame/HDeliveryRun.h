#pragma once
#include <stdbool.h>
#include <stdint.h>

/* Original fictional Harbor game pilot. A host-owned active vehicle follows
 * its separately validated finite service route; this only gates its speed,
 * dwell, ownership and continuous handoff to the original traffic route. */
typedef enum {
    HDeliveryIdle=0, HDeliveryApproach, HDeliveryEntryWait,
    HDeliveryInbound, HDeliveryDwell, HDeliveryOutbound,
    HDeliveryExitWait, HDeliveryRejoining, HDeliveryReadyResume
} HDeliveryPhase;

typedef struct {
    unsigned sourceFlow,sourceBegin,sourceRejoin;
    float entryHold,entryFirst,entryLast,apronStop,
          exitHold,exitFirst,exitLast,rejoin,privateSpeed,dwellSeconds;
} HDeliveryPlan;

typedef struct {
    uint64_t owner;  /* unique nonzero logical handle; host retains exact string identity */
    HDeliveryPhase phase;
    float progress,dwellElapsed;
} HDeliveryRun;

/* No searching/spawning: a real, active, unowned cargo driver on the exact
 * source flow and approaching the authored splice. The host checks model,
 * driver/mission/stream/player/reservation/level/heading and route identity
 * with existing game data, then supplies measured rear progress at splice. */
typedef struct {
    uint64_t owner;
    unsigned flow;
    float sourceOffset,lateralError,headingDot;
    bool eligible,groundLevel;
} HDeliveryCandidate;

typedef struct {
    uint64_t owner;
    float progress, speed, poseError;
    bool validPose, sameLayer; /* actual route segment/height, no global snap */
    bool bodyAtCheckpoint;     /* actual whole vehicle clear of crossing/apron */
    bool sidewalkClear, downstreamClear; /* fresh same-layer game snapshot */
    bool continuousRejoin;     /* actual rear pose + heading on original lane */
} HDeliveryObservation;

bool HDeliveryPlanValid(HDeliveryPlan p);
bool HDeliveryBegin(HDeliveryRun *r,HDeliveryPlan p,HDeliveryCandidate c);
float HDeliveryStep(HDeliveryRun *r,HDeliveryPlan p,HDeliveryObservation o,float dt);
/* Reservation held until host has atomically restored exact source flow
 * and monotonic continuation index, without altering pose / ownership. */
bool HDeliveryComplete(HDeliveryRun *r,uint64_t owner,bool routeRestored);
