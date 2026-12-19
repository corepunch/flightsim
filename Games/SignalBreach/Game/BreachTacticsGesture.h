#ifndef BREACH_TACTICS_GESTURE_H
#define BREACH_TACTICS_GESTURE_H

#include <math.h>
#include <stdbool.h>

typedef enum {
    BreachFacingNone=-1, BreachFacingSouth, BreachFacingEast, BreachFacingNorth, BreachFacingWest,
} BreachTacticsFacing;

// Resolve the drag in the projected +X/+Z basis, not in screen axes. Grid
// directions stay usable when the camera rotates or foreshortens the deck.
static inline BreachTacticsFacing BreachFacingFromDrag(float dx,float dy,float xx,float xy,float zx,float zy) {
    const float det=xx*zy-xy*zx;
    if (hypotf(dx,dy)<8 || !isfinite(det) || fabsf(det)<.001f) return BreachFacingNone;
    const float x=(dx*zy-dy*zx)/det, z=(xx*dy-xy*dx)/det;
    if (!isfinite(x) || !isfinite(z)) return BreachFacingNone;
    return fabsf(x)>fabsf(z) ? (x>0?BreachFacingEast:BreachFacingWest) :
                              (z>0?BreachFacingSouth:BreachFacingNorth);
}

static inline float BreachZoomDistanceScale(float current,float pinchLog) {
    if (!isfinite(pinchLog)) return current;
    // Spreading fingers zooms in. Clamp each event to accommodate a coalesced gesture.
    return fminf(1.65f,fmaxf(.62f,current*expf(-fminf(1,fmaxf(-1,pinchLog)))));
}

static inline float BreachOrbitYaw(float yaw,float clockwiseRadians) {
    if (!isfinite(clockwiseRadians) || clockwiseRadians==0) return yaw;
    return remainderf(yaw+clockwiseRadians,6.283185307179586f);
}

// Follow from the current view with no frame-zero displacement. Exponential
// damping gives the same pan over a given time at different refresh rates.
static inline float BreachCameraFollowBlend(float dt) {
    return isfinite(dt) && dt>0 ? -expm1f(-dt*6.f) : 0;
}

typedef enum { BreachHoldIdle, BreachHoldWaiting, BreachHoldPan, BreachHoldFacing } BreachHoldPhase;
typedef struct { BreachHoldPhase phase; float age; } BreachBoardHold;

static inline bool BreachHoldAdvance(BreachBoardHold *hold,float dt) {
    if (hold->phase!=BreachHoldWaiting || !isfinite(dt) || dt<=0) return false;
    hold->age+=dt;
    if (hold->age<.34f) return false;
    hold->phase=BreachHoldFacing;
    return true;
}

static inline void BreachHoldDrag(BreachBoardHold *hold,float distance) {
    if (hold->phase==BreachHoldWaiting && distance>=8) hold->phase=BreachHoldPan;
}

static inline bool BreachHoldCommits(BreachBoardHold hold,bool inside) {
    return hold.phase==BreachHoldFacing && inside;
}

#endif
