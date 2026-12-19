#pragma once
#include <simd/simd.h>
#include <math.h>

// Each volume shares the transform of a visible rail member.
typedef struct {
    simd_float3 center, half;
    simd_float3x3 worldToMember;
} HarborRailOccluder;

static const float HarborRailContactRadius = 0.94f;

static inline float HarborRailVisibility(simd_float3 p, simd_float3 n,
                                         const HarborRailOccluder * _Nullable members, int count) {
    static const simd_float3 samples[] = {
        { .22361f,  .00000f, .97468f}, {-.28558f,  .26162f, .92195f},
        { .04371f, -.49809f, .86603f}, { .35996f,  .46950f, .80623f},
        {-.66057f, -.11684f, .74162f}, { .62575f, -.39805f, .67082f},
        {-.20930f,  .77858f, .59161f}, {-.39916f, -.76855f, .50000f},
        { .86601f,  .31627f, .38730f}, {-.90094f,  .37190f, .22361f},
    };
    const float radius = HarborRailContactRadius;
    simd_float3 tangent = simd_normalize(simd_cross(n, fabsf(n.y) < .94f
        ? (simd_float3){0,1,0} : (simd_float3){1,0,0}));
    simd_float3 bitangent = simd_cross(n,tangent);
    simd_float3 origin = p+n*.004f;
    simd_float3 rays[10];
    float reach[10];
    for (int j=0; j<10; ++j) {
        simd_float3 s = samples[j];
        rays[j] = tangent*s.x+bitangent*s.y+n*s.z;
        // Include the opaque street plane underneath the column footings.
        reach[j] = rays[j].y < -.0001f
            ? fminf(radius, fmaxf(.001f,-origin.y/rays[j].y)) : radius;
    }
    for (int i=0; i<count; ++i) {
        const HarborRailOccluder box = members[i];
        simd_float3 offset = simd_mul(box.worldToMember,origin-box.center);
        simd_float3 separation = simd_max(simd_max(offset,-offset)-box.half,(simd_float3){0,0,0});
        if (simd_length_squared(separation)>=radius*radius) continue;
        simd_float3 lo = -box.half-offset, hi = box.half-offset;
        for (int j=0; j<10; ++j) {
            simd_float3 d = simd_mul(box.worldToMember,rays[j]);
            // A parallel ray uses an epsilon of the same sign. The slab
            // interval still rejects points outside that axis of the box.
            simd_float3 inverse = 1/(simd_float3){
                copysignf(fmaxf(fabsf(d.x),.000001f),d.x),
                copysignf(fmaxf(fabsf(d.y),.000001f),d.y),
                copysignf(fmaxf(fabsf(d.z),.000001f),d.z)
            };
            simd_float3 a = lo*inverse, b = hi*inverse;
            float entry = fmaxf(.001f,simd_reduce_max(simd_min(a,b)));
            if (entry<reach[j] && entry<simd_reduce_min(simd_max(a,b))) reach[j] = entry;
        }
    }
    float blocked = 0;
    for (int j=0; j<10; ++j) {
        float weight = 1-reach[j]/radius;
        blocked += weight*weight;
    }
    // The diffuse sky occupies the upper hemisphere. Only a small
    // indirect fill reaches faces that look straight down.
    float sky = .5f*(1+simd_clamp(n.y,-1.f,1.f));
    return (.20f+.80f*sky)*(1-.076f*blocked);
}
