#ifndef H_NEIGHBORHOOD_CAST_H
#define H_NEIGHBORHOOD_CAST_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// Stable logical resident origins, never current actor/camera positions.
// One origin per 3.8m cell, as selected by the immutable footway network.
typedef struct { uint32_t node; float x,z; } HCastSeed;
typedef struct { uint32_t order,index,node; } HCastOrder;
typedef struct { int32_t x,z,cmX,cmZ; } HCastSite;
static inline uint32_t HCastMix(uint32_t x) {
    x^=x>>16; x*=0x7feb352dU; x^=x>>15; x*=0x846ca68bU; return x^(x>>16);
}
static inline int HCastCompare(const void *a,const void *b) {
    const HCastOrder *x=a,*y=b;
    if(x->order!=y->order)return x->order<y->order?-1:1;
    return x->node==y->node?0:x->node<y->node?-1:1;
}
static inline size_t HCastCell(int32_t x,int32_t z,size_t mask) {
    return HCastMix((uint32_t)x ^ HCastMix((uint32_t)z+0x9e3779b9U))&mask;
}
static inline uint32_t HCastLookup(const uint32_t *table,size_t mask,const HCastSite *site,int32_t x,int32_t z,size_t *empty) {
    size_t i=HCastCell(x,z,mask);
    while(table[i]) {
        uint32_t j=table[i]-1;
        if(site[j].x==x && site[j].z==z)return table[i];
        i=(i+1)&mask;
    }
    if(empty)*empty=i;
    return 0;
}
// Penalize a repeated full silhouette most strongly within conversational
// distance. A softer 24m neighborhood discourages duplicates entering the
// same close view, without changing the route, cap or any resident state.
static inline uint32_t HCastPenalty(int64_t d2) {
    if(d2>=2400LL*2400)return 0;
    // Integer centimetres make score and ties stable across processors.
    uint32_t soft=1+(uint32_t)(2400LL*2400/(d2>2500?d2:2500));
    return soft+(d2<900LL*900?1000000U:0);
}
static inline int HAssignNeighborhoodCast(const HCastSeed *seeds,size_t n,float lowX,float lowZ,unsigned count,uint8_t *cast) {
    if(!n)return 1;
    if(!count || count>254 || n>UINT32_MAX/2)return 0;
    size_t cap=2;while(cap<n*2)cap*=2;
    uint32_t *table=calloc(cap,sizeof(*table));
    HCastOrder *order=malloc(n*sizeof(*order));
    HCastSite *site=malloc(n*sizeof(*site));
    if(!table||!order||!site){free(table);free(order);free(site);return 0;}
    memset(cast,255,n);
    for(size_t i=0;i<n;++i) {
        HCastSeed p=seeds[i];
        site[i]=(HCastSite){(int32_t)floorf((p.x-lowX)/3.8f),(int32_t)floorf((p.z-lowZ)/3.8f),
                           (int32_t)lroundf(p.x*100),(int32_t)lroundf(p.z*100)};
        order[i]=(HCastOrder){HCastMix(p.node^0x8e3938e5U),(uint32_t)i,p.node};
        size_t slot=0;
        if(HCastLookup(table,cap-1,site,site[i].x,site[i].z,&slot)){
            free(table);free(order);free(site);return 0; // source violated unique origin cell
        }
        table[slot]=(uint32_t)i+1;
    }
    qsort(order,n,sizeof(*order),HCastCompare);
    // Greedy seeded order, then two strict local-improvement sweeps. The
    // cost is an undirected pair objective; every accepted replacement
    // reduces it. Never reshuffle an existing live or retired actor.
    for(unsigned pass=0;pass<3;++pass)for(size_t k=0;k<n;++k) {
        size_t i=order[pass==1?n-1-k:k].index;
        HCastSite p=site[i];uint64_t score[254]={0};
        for(int32_t z=p.z-7;z<=p.z+7;++z)for(int32_t x=p.x-7;x<=p.x+7;++x) {
            uint32_t found=HCastLookup(table,cap-1,site,x,z,NULL);
            if(!found)continue;
            size_t j=found-1;
            if(j==i||cast[j]==255)continue;
            int64_t dx=(int64_t)p.cmX-site[j].cmX,dz=(int64_t)p.cmZ-site[j].cmZ;
            score[cast[j]]+=HCastPenalty(dx*dx+dz*dz);
        }
        unsigned first=HCastMix(seeds[i].node)%count,best=first;
        for(unsigned j=1;j<count;++j) {
            unsigned c=(first+j)%count;
            if(score[c]<score[best])best=c;
        }
        if(cast[i]==255||score[best]<score[cast[i]])cast[i]=(uint8_t)best;
    }
    free(table);free(order);free(site);return 1;
}
#endif
