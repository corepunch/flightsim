#ifndef BREACH_TACTICS_PAN_H
#define BREACH_TACTICS_PAN_H

#include <math.h>

typedef struct { float position, velocity; } BreachPanAxis;

static inline float BreachPanBound(float p,float lo,float hi) { return fminf(hi,fmaxf(lo,p)); }

// Drag input is tracked in unrestricted camera space. Display only a bounded,
// increasingly resisted fraction of the distance beyond the map.
static inline float BreachPanRubber(float p,float lo,float hi,float reach) {
    const float edge=BreachPanBound(p,lo,hi), gap=p-edge;
    return edge+gap*reach/(reach+fabsf(gap));
}

static inline float BreachPanUnrubber(float p,float lo,float hi,float reach) {
    const float edge=BreachPanBound(p,lo,hi), gap=p-edge;
    return edge+gap*reach/fmaxf(reach*.025f,reach-fabsf(gap));
}

static inline BreachPanAxis BreachPanAdvance(BreachPanAxis a,float lo,float hi,float reach,float dt) {
    if (!isfinite(dt) || dt<=0) return a;
    dt=fminf(dt,.05f);
    const float edge=BreachPanBound(a.position,lo,hi), gap=a.position-edge;
    if (gap!=0) {
        // Critically damped return: an outward flick yields before coming back
        // without oscillating or snapping to the edge.
        const float k=16, b=a.velocity+k*gap, decay=expf(-k*dt);
        const float next=(gap+b*dt)*decay;
        if (next*gap<=0 || fabsf(next)<.003f) return (BreachPanAxis){edge,0};
        a.position=edge+next;
        a.velocity=(a.velocity-k*b*dt)*decay;
    } else {
        const float friction=7.6f, decay=expf(-friction*dt);
        a.position+=a.velocity*(1-decay)/friction;
        a.velocity*=decay;
        if (fabsf(a.velocity)<.015f) a.velocity=0;
    }
    const float cap=reach*.96f;
    if (a.position<lo-cap) return (BreachPanAxis){lo-cap,0};
    if (a.position>hi+cap) return (BreachPanAxis){hi+cap,0};
    return a;
}

#endif
