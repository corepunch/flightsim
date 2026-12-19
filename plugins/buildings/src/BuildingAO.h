#pragma once
#include <simd/simd.h>
#include <math.h>

// Axis-aligned solids in the local frame of one room or elevation.
typedef struct { simd_float3 low, high; } HarborAOBox;

static const float HarborContactRadius = 0.72f;

// Project nearby solids onto the cosine-weighted hemisphere. For each
// azimuth the tangential slab gives an interval of elevations. Integrate
// sin²(elevation) analytically, keeping the strongest occluder per sector
// so meeting walls and overlapping trim cannot double-darken the contact.
static inline float HarborContactVisibility(simd_float3 point, simd_float3 normal,
                                            const HarborAOBox * _Nullable solids, int count) {
    const float radius = HarborContactRadius;
    const float radius2 = radius*radius;
    static const float invCos[] = {1.035276f,1.414214f,3.863703f,-3.863703f,-1.414214f,-1.035276f,
                                  -1.035276f,-1.414214f,-3.863703f,3.863703f,1.414214f,1.035276f};
    int up = fabsf(normal.x) > .5f ? 0 : fabsf(normal.y) > .5f ? 1 : 2;
    int x = (up+1)%3, y = (up+2)%3;
    float blocked[12] = {0};
    point += normal*0.003f;
    for (int i=0; i<count; ++i) {
        simd_float3 a = solids[i].low-point, b = solids[i].high-point;
        float bottom = normal[up] > 0 ? a[up] : -b[up];
        float top = normal[up] > 0 ? b[up] : -a[up];
        if (top <= 0 || bottom >= radius) continue;
        if (a[x] >= radius || b[x] <= -radius || a[y] >= radius || b[y] <= -radius) continue;
        bottom = fmaxf(0,bottom);
        for (int j=0; j<12; ++j) {
            float u = invCos[j], v = invCos[(j+9)%12];
            float near = fmaxf(0,fmaxf((u>0?a[x]:b[x])*u,(v>0?a[y]:b[y])*v));
            float far = fminf((u>0?b[x]:a[x])*u,(v>0?b[y]:a[y])*v);
            if (near >= far || near >= radius) continue;
            float high = fminf(top*top/(top*top+near*near),1-near*near/radius2);
            float low = fmaxf(bottom*bottom/(bottom*bottom+far*far),bottom*bottom/radius2);
            float fade = 1-(near*near+bottom*bottom)/radius2;
            blocked[j] = fmaxf(blocked[j],(high-low)*fmaxf(0,fade));
        }
    }
    float sum = 0;
    for (int j=0; j<12; ++j) sum += blocked[j];
    return 1-0.82f*sum/12;
}
