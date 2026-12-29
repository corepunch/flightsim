#pragma once
#include <stdint.h>

// Each undirected crossing has two directed edges with the same exact cost
// and survey ID. Ordinary edges keep their float cost inline. The graph
// loader validates all endpoints (at most 200,000 nodes) before packing.
// This layout is private to memory, never used as a wire format.
typedef struct { int32_t identifier; float cost; } HWalkCrossing;
typedef struct {
    uint32_t to:27, lanes:4, hasCrossing:1;
    union { float directCost; uint32_t crossingIndex; };
} HWalkEdge;
_Static_assert(sizeof(HWalkEdge)==8 && sizeof(HWalkCrossing)==8,"Pedestrian adjacency layout");

static inline float HWalkCost(HWalkEdge edge,const HWalkCrossing *crossings) {
    return edge.hasCrossing ? crossings[edge.crossingIndex].cost : edge.directCost;
}
static inline int32_t HWalkCrossingID(HWalkEdge edge,const HWalkCrossing *crossings) {
    return edge.hasCrossing ? crossings[edge.crossingIndex].identifier : -1;
}

// A predecessor edge belongs to exactly one half-open adjacency range.
// Look it up only on the final path, including past isolated nodes.
static inline uint32_t HWalkOrigin(const uint32_t *offsets,uint32_t count,uint32_t edge) {
    uint32_t low=0,high=count;
    while(low+1<high) {
        uint32_t mid=low+(high-low)/2;
        if(offsets[mid]<=edge)low=mid;
        else high=mid;
    }
    return low;
}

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
