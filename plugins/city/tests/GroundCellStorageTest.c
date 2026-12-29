#include "../src/CityGroundStorage.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

// All three widths must preserve shared faces, encounter order, the
// exclusive upper bound of a bin and the full water/cut exclusion list.
static void CheckContacts(size_t count,uint8_t width) {
    LCGroundCellFace *faces=calloc(count,sizeof(*faces));
    assert(faces);
    for(size_t i=0;i<count;++i) {
        faces[i].p[1].x=1280;
        faces[i].p[2].z=1280;
    }
    faces[1].slot=73;
    faces[count-1].slot=250;
    faces[count-1].p[1].x=25600;
    faces[count-1].p[2].z=25600;
    LCGroundIndex bins={0};
    assert(LCGroundBuildIndex(&bins,faces,count,73,250));
    assert(bins.width==width && bins.offsets[0]==0 && bins.offsets[1]==count);
    assert(bins.offsets[400]==count+399 && bins.count==count+401);
    for (size_t i=0;i<count;++i) assert(LCGroundLoadIndex(bins.entries,width,i)==i);
    for (int i=1;i<400;++i) {
        assert(bins.offsets[i+1]==bins.offsets[i]+1);
        assert(LCGroundLoadIndex(bins.entries,width,bins.offsets[i])==count-1);
    }
    assert(LCGroundLoadIndex(bins.entries,width,bins.count-2)==1);
    assert(LCGroundLoadIndex(bins.entries,width,bins.count-1)==count-1);
    free(bins.entries);
    free(faces);
}

// The complete VTP horizontal code domain at both ends of the largest
// supported city and across zero, independent of Apple frameworks.
int main(void) {
    LCGroundIndex empty={0};
    assert(LCGroundBuildIndex(&empty,NULL,0,73,250) && !empty.entries && !empty.count);
    assert(!LCGroundBuildIndex(&empty,NULL,1,73,250));
    CheckContacts(256,1);
    CheckContacts(257,2);
    CheckContacts(65536,2);
    CheckContacts(65537,4);
    puts("cell-contacts: exact ordered bins and exclusions across all three widths");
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
