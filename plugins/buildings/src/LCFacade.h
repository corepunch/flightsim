#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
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

/// Nominal dimensions in metres. Advance through different projections even
/// when adjacent shops use the same print. Photo marks own their exact span.
typedef struct { float width, height, depth; } LCMarqueeSize;
static inline LCMarqueeSize LCMarqueeDimensions(uint32_t mixedSeed, uint32_t ordinal) {
    float variation = (float)((mixedSeed >> 8) & 255u) / 255.f;
    float height = (float)((mixedSeed >> 16) & 255u) / 255.f;
    float width = (float)(mixedSeed >> 24) / 255.f;
    switch ((mixedSeed + ordinal) % 4u) {
        case 0: return (LCMarqueeSize){10.f+5.f*width, 1.20f+0.16f*height, 2.10f+0.30f*variation};
        case 1: return (LCMarqueeSize){6.f+2.f*width, 0.84f+0.14f*height, 1.06f+0.22f*variation};
        case 2: return (LCMarqueeSize){7.5f+2.5f*width, 1.02f+0.15f*height, 1.55f+0.30f*variation};
        default: return (LCMarqueeSize){4.f+1.5f*width, 0.60f+0.16f*height, 0.48f+0.24f*variation};
    }
}
