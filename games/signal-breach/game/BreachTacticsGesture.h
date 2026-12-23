#ifndef BREACH_TACTICS_GESTURE_H
#define BREACH_TACTICS_GESTURE_H

#include <math.h>
#include <stdbool.h>
#include "BreachTactics.h"

typedef enum {
    BreachFacingNone=-1, BreachFacingSouth, BreachFacingSouthEast, BreachFacingEast, BreachFacingNorthEast,
    BreachFacingNorth, BreachFacingNorthWest, BreachFacingWest, BreachFacingSouthWest, BreachFacingCount,
} BreachTacticsFacing;

// SceneKit yaw starts at +Z and turns toward +X.
static const float BreachFacingStep=6.283185307179586f/BreachFacingCount;
static inline float BreachFacingYaw(BreachTacticsFacing facing) {
    return facing*BreachFacingStep;
}

static inline BreachTacticsFacing BreachFacingForYaw(float yaw) {
    const int sector=(int)roundf(yaw/BreachFacingStep);
    return (BreachTacticsFacing)((sector%BreachFacingCount+BreachFacingCount)%BreachFacingCount);
}

// An unsteered move keeps the final walking heading, including through a lift.
static inline BreachTacticsFacing BreachRouteFacing(BreachTacticsCell start,const BreachTacticsCell *path,int count) {
    for (int i=count-1;i>=0;i--) {
        BreachTacticsCell from=i ? path[i-1] : start;
        int dx=path[i].x-from.x, dz=path[i].z-from.z;
        if (dx || dz) return BreachFacingForYaw(atan2f(dx,dz));
    }
    return BreachFacingNone;
}

// The board origin is the centre of cell (0,0). Leave hits outside the
// map out of range so the tile lookup can reject them.
static inline BreachTacticsCell BreachCellAtDeckPoint(const BreachTacticsMap *map,float x,float z,int level) {
    return (BreachTacticsCell){(int)floorf((x-map->originX)/BreachTacticsCellMeters+.5f),
                               (int)floorf((z-map->originZ)/BreachTacticsCellMeters+.5f),level};
}

// Resolve the drag in the projected +X/+Z basis, not in screen axes. Grid
// directions stay usable when the camera rotates or foreshortens the deck.
static inline BreachTacticsFacing BreachFacingFromDrag(float dx,float dy,float xx,float xy,float zx,float zy,
                                                       BreachTacticsFacing previous) {
    const float det=xx*zy-xy*zx;
    if (hypotf(dx,dy)<8 || !isfinite(det) || fabsf(det)<.001f) return BreachFacingNone;
    const float x=(dx*zy-dy*zx)/det, z=(xx*dy-xy*dx)/det;
    if (!isfinite(x) || !isfinite(z)) return BreachFacingNone;
    const float yaw=atan2f(x,z), sector=yaw/BreachFacingStep;
    // Keep a small margin past either edge to avoid buzzing on a boundary.
    if (previous!=BreachFacingNone && fabsf(remainderf(sector-previous,BreachFacingCount))<.58f)
        return previous;
    return BreachFacingForYaw(yaw);
}

// Carry partial strides through corners. A long frame produces at most one tap.
static inline bool BreachFootstepAdvance(float *phase,float walkingSeconds,float interval) {
    if (!(interval>0) || !isfinite(interval) || !(walkingSeconds>0) || !isfinite(walkingSeconds)) return false;
    *phase+=walkingSeconds;
    if (*phase<interval) return false;
    *phase=fmodf(*phase,interval);
    return true;
}

static const float BreachZoomFarthest=1.815f;
static const float BreachZoomClosest=BreachZoomFarthest*.5f;
static const float BreachZoomDefault=BreachZoomFarthest*.75f;

static inline float BreachZoomDistanceScale(float current,float pinchLog) {
    if (!isfinite(pinchLog)) return current;
    // Spreading fingers zooms in. Clamp each event to accommodate a coalesced gesture.
    float distance=current*expf(-fminf(1,fmaxf(-1,pinchLog)));
    return fminf(BreachZoomFarthest,fmaxf(BreachZoomClosest,distance));
}

static inline float BreachOrbitYaw(float yaw,float clockwiseRadians) {
    if (!isfinite(clockwiseRadians) || clockwiseRadians==0) return yaw;
    return remainderf(yaw+clockwiseRadians,6.283185307179586f);
}

// Keep the last view during hidden movement. Let a distant enemy come into
// frame before playing even a stationary shot, then track its walking pace.
typedef struct { int unit; bool wait; } BreachCameraFollow;
static inline BreachCameraFollow BreachCameraSubject(int selected,const BreachTacticsEnemyAction *enemy,
                                                     bool visible,float distance) {
    if (!enemy) return (BreachCameraFollow){.unit=selected};
    if (!visible) return (BreachCameraFollow){.unit=-1};
    return (BreachCameraFollow){.unit=enemy->unit,.wait=distance>BreachTacticsCellMeters};
}

// Portrait selection keeps the marine centered. Board selection shows more of the route ahead.
static inline float BreachCameraFollowZ(float unitZ,bool fromPortrait) {
    return fromPortrait ? unitZ : unitZ-2.8f;
}

// Follow from the current view with no frame-zero displacement. Exponential
// damping gives the same pan over a given time at different refresh rates.
static inline float BreachCameraFollowBlend(float dt) {
    return isfinite(dt) && dt>0 ? -expm1f(-dt*6.f) : 0;
}

typedef enum { BreachHoldIdle, BreachHoldWaiting, BreachHoldPan, BreachHoldReady } BreachHoldPhase;
typedef struct {
    BreachHoldPhase phase;
    float age;
    int unit, target; // An empty destination has target -1.
    BreachTacticsCell cell;
    BreachTacticsFacing arrival;
} BreachBoardHold;

static inline BreachBoardHold BreachHoldBegin(const BreachTactics *game,int unit,BreachTacticsCell cell) {
    const int target=BreachTacticsUnitAt(game,cell);
    BreachTacticsCell path[BreachTacticsMaxAP];
    const int count=target<0 ? BreachTacticsPath(game,unit,cell,path) : 0;
    const bool valid=target>=0 ? BreachTacticsCanAttack(game,unit,target) : count>0;
    return (BreachBoardHold){.phase=valid ? BreachHoldWaiting : BreachHoldPan,
                            .unit=unit,.target=target,.cell=cell,
                            .arrival=count>0 ? BreachRouteFacing(game->units[unit].cell,path,count) : BreachFacingNone};
}

static inline float BreachHoldProgress(BreachBoardHold hold) {
    if (hold.phase==BreachHoldReady) return 1;
    return hold.phase==BreachHoldWaiting ? fminf(1,hold.age/.34f) : 0;
}

static inline bool BreachHoldAdvance(BreachBoardHold *hold,float dt) {
    if (hold->phase!=BreachHoldWaiting || !isfinite(dt) || dt<=0) return false;
    hold->age+=dt;
    if (BreachHoldProgress(*hold)<1) return false;
    hold->phase=BreachHoldReady;
    return true;
}

static inline void BreachHoldDrag(BreachBoardHold *hold,float distance) {
    // Only a completed move hold can turn into an arrival-facing drag.
    if (distance>=8 && (hold->phase==BreachHoldWaiting ||
                        (hold->phase==BreachHoldReady && hold->target>=0))) hold->phase=BreachHoldPan;
}

static inline bool BreachHoldCommits(BreachBoardHold hold,bool inside) {
    return hold.phase==BreachHoldReady && inside;
}

#endif
