#pragma once

// MARK: - Static building vertices (native, little-endian Metal stream)
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <float.h>

// All sections use the same metre grid. A vertex shared between sections
// must quantize identically even if those sections have different origins.
enum { MeshBuildingUnits = 256 };
typedef struct {
    int16_t xyz[3];
    uint16_t uv[2];
    int8_t normal[3];
    uint8_t reserved[3];
    // Roof selectors, painted RGBA, and pane dimensions can exceed UNORM.
    float color[4];
} MeshBuildingVertex;

typedef struct {
    MeshBuildingVertex vertex;
    int16_t tile[2];
} MeshTiledBuildingVertex;

_Static_assert(sizeof(MeshBuildingVertex)==32 && offsetof(MeshBuildingVertex,uv)==6 &&
               offsetof(MeshBuildingVertex,normal)==10 && offsetof(MeshBuildingVertex,color)==16 &&
               sizeof(MeshTiledBuildingVertex)==36, "Building stream ABI");

// The first UV channel is UNORM16. Preserve signed repeats and integer
// shader codes in an optional second channel, added BEFORE interpolation.
static inline bool MeshPackBuildingVertex(MeshBuildingVertex *out, int16_t *tile,
                                          const float origin[3], const float v[8], const float color[4]) {
    *out = (MeshBuildingVertex){0};
    for (unsigned j=0;j<3;j++) {
        float q=roundf(v[j]*MeshBuildingUnits)-origin[j]*MeshBuildingUnits;
        // Normalization can overshoot unity by one float ULP. Its nearest
        // SNORM value is still exactly representable, without saturation.
        if (!isfinite(q) || fabsf(q)>INT16_MAX || !isfinite(v[j+3]) || fabsf(v[j+3])>1+FLT_EPSILON) return false;
        out->xyz[j]=(int16_t)q;
        out->normal[j]=(int8_t)roundf(v[j+3]*127);
    }
    for (unsigned j=0;j<2;j++) {
        float u=v[j+6], base=tile ? floorf(u) : 0;
        if (!isfinite(u) || fabsf(base)>INT16_MAX || u-base<0 || u-base>1) return false;
        if (tile) tile[j]=(int16_t)base;
        unsigned fraction=(unsigned)roundf((u-base)*UINT16_MAX);
        // Rounding just below an integer must not select the next bay.
        if (fraction==UINT16_MAX && (tile || u<1)) fraction--;
        float decoded=base+(float)fraction/UINT16_MAX;
        if (floorf(decoded)!=floorf(u) || fabsf(decoded-u)>0.000016f) return false;
        out->uv[j]=(uint16_t)fraction;
    }
    for (unsigned j=0;j<4;j++) out->color[j]=color[j];
    return true;
}
