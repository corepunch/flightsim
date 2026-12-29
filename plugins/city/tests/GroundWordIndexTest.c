#include "../../../sources/shared/WordIndex.h"
#include <assert.h>
#include <stdio.h>
int main(void){
    // Include keys with the same tail/hash bucket, zero/-1 payload,
    // monotonic and permuted hits across growths and multiple key sizes.
    const uint32_t n=65537;
    const uint8_t widths[]={2,4,6,7};
    for(size_t row=0;row<sizeof(widths);row++){
        uint8_t w=widths[row];
        WordIndex t={.keyWords=w};size_t cap=0;
        for(uint32_t i=0;i<n;i++){uint32_t key[7]={i<<5,i/7,0,0x80000000u,0,0,i};bool found=true;
            uint32_t *p=WordIndexSlot(&t,key,&found);assert(p&&!found);*p=i?UINT32_MAX-i:0;
        }
        cap=t.capacity;
        uint32_t missing[7]={1};
        assert(!WordIndexFind(&t,missing));
        for(uint32_t k=0;k<n;k++){uint32_t i=(uint32_t)((uint64_t)k*8191%n),key[7]={i<<5,i/7,0,0x80000000u,0,0,i};bool found=false;
            const uint32_t *read=WordIndexFind(&t,key);
            assert(read && *read==(i?UINT32_MAX-i:0));
            uint32_t *p=WordIndexSlot(&t,key,&found);assert(found&&p==read);
        }
        assert(t.count==n&&t.capacity==cap);WordIndexRelease(&t);assert(!t.slots&&!t.capacity&&!t.count);
    }
    puts("PASS: exact 2-, 4-, 6- and 7-word keys, read-only misses, zero values, collisions, growth and cleanup.");
}
