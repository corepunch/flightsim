#pragma once
#include <stdint.h>

// In-memory only. Nodes are bounded at 200,000 and all four lane bits
// are retained; crossing and path cost stay full precision. Never serialize
// this implementation-defined bit-field layout or take its member address.
typedef struct { uint32_t to:28, lanes:4; int32_t crossing; float cost; } HWalkEdge;
_Static_assert(sizeof(HWalkEdge)==12,"Packed immutable pedestrian adjacency edge");

// A bus stop only reaches nodes within a 215 m walk. Each group of 32 nodes
// stores a reachability mask and an offset into the packed centimetres.
// Dense rows use the original uint16_t array whenever it is no larger.
// The graph reader caps nodes at 200,000 and all finite costs at 215 m.
#include <stddef.h>
#include <math.h>
typedef struct { uint32_t mask, first; } HWalkAccessGroup;
_Static_assert(sizeof(HWalkAccessGroup)==8,"Pedestrian access group layout");

static inline size_t HWalkAccessBytes(const float *distance, size_t count) {
    size_t reached=0;
    for (size_t i=0;i<count;++i) reached+=isfinite(distance[i])!=0;
    size_t dense=count*sizeof(uint16_t);
    size_t sparse=((count+31)/32)*sizeof(HWalkAccessGroup)+reached*sizeof(uint16_t);
    return sparse<dense ? sparse : dense;
}

// The caller supplies exactly HWalkAccessBytes(distance,count) bytes.
static inline void HWalkStoreAccess(void *storage,size_t bytes,const float *distance,size_t count) {
    if (bytes==count*sizeof(uint16_t)) {
        uint16_t *cm=storage;
        for (size_t i=0;i<count;++i)
            cm[i]=isfinite(distance[i]) ? (uint16_t)ceilf(distance[i]*100.f) : UINT16_MAX;
        return;
    }
    HWalkAccessGroup *groups=storage;
    uint16_t *cm=(uint16_t *)(groups+(count+31)/32);
    uint32_t used=0;
    for (size_t i=0;i<count;++i) {
        HWalkAccessGroup *group=groups+i/32;
        if (!(i%32)) *group=(HWalkAccessGroup){0,used};
        if (!isfinite(distance[i])) continue;
        group->mask|=UINT32_C(1)<<(i%32);
        cm[used++]=(uint16_t)ceilf(distance[i]*100.f);
    }
}

static inline uint16_t HWalkAccessAt(const void *storage,size_t bytes,size_t count,size_t node) {
    if (!storage || node>=count) return UINT16_MAX;
    if (bytes==count*sizeof(uint16_t)) return ((const uint16_t *)storage)[node];
    const HWalkAccessGroup *groups=storage;
    HWalkAccessGroup group=groups[node/32];
    uint32_t bit=UINT32_C(1)<<(node%32);
    if (!(group.mask&bit)) return UINT16_MAX;
    const uint16_t *cm=(const uint16_t *)(groups+(count+31)/32);
    return cm[group.first+__builtin_popcount(group.mask&(bit-1))];
}
