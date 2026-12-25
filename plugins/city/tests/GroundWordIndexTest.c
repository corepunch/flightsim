#include "../../../sources/shared/WordIndex.h"
#include <assert.h>
#include <stdio.h>
int main(void){
    // Include keys with the same tail/hash bucket, zero/-1 payload,
    // monotonic and permuted hits across seven growths and two key sizes.
    const uint32_t n=65537;
    for(uint8_t w=4;w<=7;w+=3){
        WordIndex t={.keyWords=w};size_t cap=0;
        for(uint32_t i=0;i<n;i++){uint32_t key[7]={i<<5,i/7,0,0x80000000u,0,0,i};bool found=true;
            uint32_t *p=WordIndexSlot(&t,key,&found);assert(p&&!found);*p=i?UINT32_MAX-i:0;
        }
        cap=t.capacity;
        for(uint32_t k=0;k<n;k++){uint32_t i=(uint32_t)((uint64_t)k*8191%n),key[7]={i<<5,i/7,0,0x80000000u,0,0,i};bool found=false;
            uint32_t *p=WordIndexSlot(&t,key,&found);assert(found&&p&&*p==(i?UINT32_MAX-i:0));
        }
        assert(t.count==n&&t.capacity==cap);WordIndexRelease(&t);assert(!t.slots&&!t.capacity&&!t.count);
    }
    puts("PASS: exact 4- and 7-word keys, zero/unsigned values, repeat hits, collisions, table growth and cleanup.");
}
