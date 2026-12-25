#ifndef FS_WORLD_TRIGGERS_H
#define FS_WORLD_TRIGGERS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// MARK: - World volumes
// Coordinates are map-local integers in one author-selected unit (e.g. mm).
// IDs are stable nonzero authored IDs, never pointers or array positions.
typedef struct { int32_t x,y,z; } WTPoint;
typedef struct { WTPoint min,max; } WTBox;
typedef struct {
    WTBox bounds;
    uint32_t id, target, teams, cooldownTicks, delayTicks;
    bool once;
    uint16_t priority; // Occupancy only: lower authored rank wins overlapping rooms.
} WTVolume;
typedef struct { uint32_t trigger,target,actor; uint64_t tick; } WTEvent;
typedef struct WTWorld WTWorld;
typedef void (*WTDispatch)(void *context, WTEvent event);

// Compile and own an immutable BVH and value records. targets must be sorted,
// unique, nonzero bound action-program IDs. Every volume must resolve at load.
WTWorld *WTWorldCreate(const WTVolume *volumes, size_t count,
                       const uint32_t *targets, size_t targetCount);
// Region-only world shares the identical validated value records/BVH but does
// not allocate activation, hit-sort or timer arrays. Use WTWorldTrackPoint;
// movement, timers and serialized trigger state intentionally are unavailable.
WTWorld *WTWorldCreateRegions(const WTVolume *regions,size_t count,const uint32_t *targets,size_t targetCount);
void WTWorldDestroy(WTWorld *world);
size_t WTWorldVolumeCount(const WTWorld *world);
uint64_t WTWorldTick(const WTWorld *world);

// Call only from the simulation, with the collision-resolved movement segment.
// A segment activates on entering the INTERIOR, including complete pass-through.
// Starting inside/on the entering boundary after a preceding segment is handled
// without per-actor occupancy storage. Merely touching or following a face
// does not enter. Commit order breaks ties between actors; along one segment
// dispatch order is physical entry, then stable ID. Team masks may overlap.
// A repeat trigger can have one queued activation; re-entry while pending or
// cooling down is ignored. Dispatch must not re-enter or destroy this world.
bool WTWorldMove(WTWorld *world,uint32_t actor,uint32_t teams,WTPoint from,WTPoint to,
                 uint64_t tick,WTDispatch dispatch,void *context);
bool WTWorldAdvance(WTWorld *world,uint64_t tick,WTDispatch dispatch,void *context);

// Stateful occupancy uses closed faces rather than swept entry. Pose updates
// publish only a change of target (0 = outside); adjacent source boxes may
// name the same room without duplicate entry. One four-byte contact per actor.
// Pure query: no timer queues, cooldowns or once flags are mutated. An
// occupancy adapter can use order-preserving coordinates (not distances).
typedef struct { uint32_t target; } WTContact;
bool WTWorldTrackPoint(const WTWorld *world,WTContact *previous,WTPoint point,
                       uint32_t actor,uint32_t teams,uint64_t tick,
                       WTDispatch dispatch,void *context);

// Portable little-endian snapshot, bound to the exact authored definitions.
// Includes current tick, consumed once triggers, cooldowns and queued actor IDs.
// Restore validates the entire record before changing live state.
size_t WTWorldSaveSize(const WTWorld *world);
bool WTWorldSave(const WTWorld *world,void *bytes,size_t size);
bool WTWorldRestore(WTWorld *world,const void *bytes,size_t size);

// MARK: - Linear movers
// One definition, one simulation pose: presentation, collision and navigation
// read WTMoverBounds. Coordinates use the same local units as trigger volumes.
typedef struct { WTBox closed; WTPoint travel; uint16_t duration; } WTMover;
typedef struct { uint16_t phase; int8_t direction; } WTMoverState;
typedef bool (*WTObstructed)(void *context, WTBox previous, WTBox next);
bool WTMoverValid(const WTMover *mover);
bool WTMoverBounds(const WTMover *mover, WTMoverState state, WTBox *result);
bool WTMoverSetGoal(const WTMover *mover, WTMoverState *state, bool open);
// Advance exactly one simulation tick. A blocked move holds its pose and
// retries next tick. The host can reverse or stop it; no implicit actor warp.
bool WTMoverStep(const WTMover *mover, WTMoverState *state,
                 WTObstructed obstructed, void *context);
// Swept actor/reference-point segment against a posed mover expanded by the
// caller's local hull. A zero hull is a sight/ray query. Tangency is clear.
typedef struct { double fraction; WTPoint normal; bool startSolid; } WTHit;
bool WTMoverHit(WTBox bounds, WTPoint from, WTPoint to,
                WTPoint hullMin, WTPoint hullMax, WTHit *hit);
bool WTMoverTrace(WTBox bounds, WTPoint from, WTPoint to,
                  WTPoint hullMin, WTPoint hullMax, double *fraction);

#endif
