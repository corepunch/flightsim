#include "../cgame/HWalkEdge.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void check(size_t count,unsigned density) {
    float *d=malloc(count*sizeof(*d));
    assert(d);
    for(size_t i=0;i<count;++i)
        d[i]=(i*71)%101<density ? (float)((i*91)%215000)/1000.f : INFINITY;
    if(count>63 && density && density<100) {
        d[0]=0; d[31]=215; d[32]=0.017f; d[63]=214.999f;
    }
    size_t bytes=HWalkAccessBytes(d,count);
    assert(bytes<=count*sizeof(uint16_t));
    if(density==101) assert(bytes==count*sizeof(uint16_t));
    if(count>=65 && density<=5) assert(bytes<count*sizeof(uint16_t));
    unsigned char *data=malloc(bytes+1);
    assert(data);
    memset(data,0xa5,bytes+1);
    HWalkStoreAccess(data,bytes,d,count);
    assert(data[bytes]==0xa5);
    for(size_t i=0;i<count;++i) {
        uint16_t reference=isfinite(d[i]) ? (uint16_t)ceilf(d[i]*100.f) : UINT16_MAX;
        assert(HWalkAccessAt(data,bytes,count,i)==reference);
    }
    assert(HWalkAccessAt(data,bytes,count,count)==UINT16_MAX);
    assert(HWalkAccessAt(data,bytes,count,SIZE_MAX)==UINT16_MAX);
    free(data);free(d);
}

static void checkEdges(void) {
    HWalkCrossing crossings[]={{0,1.25f},{INT32_MAX,12.345f}};
    HWalkEdge lane={.to=199999,.lanes=15,.directCost=.015f};
    assert(lane.to==199999 && lane.lanes==15 && !lane.hasCrossing);
    assert(HWalkCrossingID(lane,NULL)==-1 && HWalkCost(lane,NULL)==.015f);
    for(uint32_t i=0;i<2;++i) {
        HWalkEdge step={.to=i,.lanes=5,.hasCrossing=1,.crossingIndex=i};
        assert(HWalkCost(step,crossings)==crossings[i].cost);
        assert(HWalkCrossingID(step,crossings)==crossings[i].identifier);
    }
    // Empty rows before, between and after vertices with parallel edges.
    const uint32_t starts[]={0,0,2,2,2,3,7,7};
    for(uint32_t node=0;node<7;++node)
        for(uint32_t e=starts[node];e<starts[node+1];++e)
            assert(HWalkOrigin(starts,7,e)==node);
}
int main(void) {
    checkEdges();
    const size_t counts[]={1,4,5,31,32,33,63,64,65,50094,200000};
    const unsigned densities[]={0,1,5,49,86,87,88,100,101};
    for(size_t i=0;i<sizeof(counts)/sizeof(*counts);++i)
        for(size_t j=0;j<sizeof(densities)/sizeof(*densities);++j)check(counts[i],densities[j]);
    assert(HWalkAccessAt(NULL,0,20,3)==UINT16_MAX);
    puts("PASS dense and sparse bus stop access costs at every tested node");
}
