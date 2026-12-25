#include "SkeletalCompactInfluence.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
int main(void) {
    enum{N=65000};
    FSSkinBoneRange b=FSSkinEmptyRange();
    for(unsigned i=0;i<N;i++){
        float p[3]={455.25f+(i%997)*.001f,-1.7f+(i%503)*.002f,3};
        float n[3]={.7f*sinf(i*.002f),.5f*cosf(i*.011f),1.8f*sinf(i*.035f)};
        FSSkinInclude(&b,p,n);
    }
    double position=0,normal=0;
    for(unsigned i=0;i<N;i++){
        float p[3]={455.25f+(i%997)*.001f,-1.7f+(i%503)*.002f,3};
        float n[3]={.7f*sinf(i*.002f),.5f*cosf(i*.011f),1.8f*sinf(i*.035f)};
        float wt=i/65000.f;FSSkinInfluence16 r=FSSkinEncode(b,511,wt,p,n);
        assert(r.bone==511&&!memcmp(&r.weight,&wt,4)&&r.reserved==0);
        for(unsigned c=0;c<3;c++){
            double span=(double)b.maximum[c]-b.minimum[c];
            double d=b.minimum[c]+span*r.position[c]/65535.;
            double dn=(double)b.normalRange*r.normal[c]/127.;
            position=fmax(position,fabs(d-p[c]));normal=fmax(normal,fabs(dn-n[c]));
            assert(fabs(d-p[c])<=span/131070.+1e-10);
            assert(fabs(dn-n[c])<=b.normalRange/254.+1e-10);
        }
    }
    float p[3]={4,-2,7},z[3]={0};FSSkinBoneRange same=FSSkinEmptyRange();FSSkinInclude(&same,p,z);
    FSSkinInfluence16 v=FSSkinEncode(same,0,1,p,z);for(unsigned c=0;c<3;c++)assert(v.position[c]==0&&v.normal[c]==0);
    printf("%u records, 16B each, retained exact f32 weights and joint 511; max position component=%.9g normal=%.9g\n",N,position,normal);return 0;
}
