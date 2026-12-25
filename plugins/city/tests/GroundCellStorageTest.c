#include "../src/CityGroundStorage.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

// The complete VTP horizontal code domain at both ends of the largest
// supported city and across zero, independent of Apple frameworks.
int main(void) {
    const float origins[]={-5000.f,-1000.f,-100.f,0.f,800.f,4900.f};
    const float heights[]={-.06f,-0.f,0.f,.13f,179.75f,-97.f};
    unsigned samples=0;
    for (unsigned o=0;o<sizeof(origins)/sizeof(*origins);o++)
        for(unsigned i=0;i<=25600;i++) {
            float ox=origins[o],oz=origins[(o+1)%6],y=heights[i%6];
            float x=ox+i/256.f,z=oz+(25600-i)/256.f;LCGroundCellPoint p;
            assert(LCGroundCellEncode(x,y,z,ox,oz,&p));assert(p.x==i && p.z==25600-i);
            float dx=LCGroundCellAxis(p.x,ox),dz=LCGroundCellAxis(p.z,oz);
            assert(!memcmp(&dx,&x,4) && !memcmp(&dz,&z,4) && !memcmp(&p.y,&y,4));
            float local=x-ox,upper=nextafterf(local,-INFINITY);
            int lo=(int)(local/5),hi=(int)(upper/5);
            assert(LCGroundCellLowerBin(i)==(lo<20?lo:19));
            assert(LCGroundCellUpperBin(i)==(hi<20?hi:19));
            samples++;
        }
    LCGroundCellPoint p;
    assert(!LCGroundCellEncode(.1f,0,1,0,0,&p));
    assert(!LCGroundCellEncode(100.01f,0,0,0,0,&p));
    assert(!LCGroundCellEncode(-1,0,0,0,0,&p));
    assert(!LCGroundCellEncode(NAN,0,0,0,0,&p));
    assert(!LCGroundCellEncode(0,NAN,0,0,0,&p));
    assert(!LCGroundCellEncode(0,0,INFINITY,0,0,&p));
    printf("cell-geometry: %u exact coordinate/height round trips, face=%zu bytes\n",samples,sizeof(LCGroundCellFace));
    return 0;
}
