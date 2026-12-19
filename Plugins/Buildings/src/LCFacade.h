#pragma once
#include <math.h>
#include <stdbool.h>
#include <simd/simd.h>

/// The ground floor and the upper bands must end at the supplied roof datum.
typedef struct {
    float street, upper;
    int upperCount;
} LCStoreys;

static inline LCStoreys LCLayoutStoreys(float height, int floors, float street) {
    if (floors <= 1) return (LCStoreys){height, 0, 0};
    return (LCStoreys){street, (height-street)/(floors-1), floors-1};
}

/// Rectangle in wall metres. Horizontal edges increase along the wall.
typedef struct { float l, r, b, t; } LCPanel;
typedef struct { LCPanel left, right, foot, head; } LCRemnants;

static inline bool LCPanelValid(LCPanel p) { return p.l < p.r && p.b < p.t; }
static inline LCPanel LCOverlap(LCPanel p, LCPanel q) {
    return (LCPanel){fmaxf(p.l,q.l),fminf(p.r,q.r),fmaxf(p.b,q.b),fminf(p.t,q.t)};
}

/// Full-height piers allow another opening to follow along the same wall.
static inline LCRemnants LCCutPanel(LCPanel wall, LCPanel hole) {
    LCPanel h = LCOverlap(wall,hole);
    if (!LCPanelValid(h)) return (LCRemnants){.right=wall};
    return (LCRemnants){
        {wall.l,h.l,wall.b,wall.t}, {h.r,wall.r,wall.b,wall.t},
        {h.l,h.r,wall.b,h.b}, {h.l,h.r,h.t,wall.t}
    };
}

/// Front is the depth at the sign. Limit the rise to the space below the
/// next opening, including when a short fascia meets a tall canopy.
typedef struct { float back, front, depth; } LCHood;
static inline LCHood LCMarqueeRoof(float top, float depth, float rise, float nose, float ceiling) {
    return (LCHood){ fminf(ceiling,top+rise), fminf(ceiling,top+nose), depth };
}
