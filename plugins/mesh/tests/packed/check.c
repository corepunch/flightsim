#include "../../packed/Packed.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static unsigned checked;
#define CHECK(test) do { ++checked; if(!(test)){ fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#test);return 1;} } while(0)
static uint32_t state=42;
static float randomUnit(void){state=state*1664525u+1013904223u;return (float)(state>>8)/16777215.f;}
int main(void){
    double pmax=0,uvmax[4]={0},cmax=0,nmax=0;
    for(unsigned lit=0;lit<2;lit++)for(unsigned uv=1;uv<=3;uv++)for(unsigned kind=1;kind<=3;kind++){
        MPDescriptor d={.lit=lit,.uv=(MPUV)uv,.payload=(MPPayload)kind,.origin={-4096,6831,17015}};
        if(uv==MPUVRepeat){d.tile[0]=-1000;d.tile[1]=1000;}
        MPLayout l;CHECK(MPDescribe(&d,&l));
        CHECK(l.stride==(uv==MPUVWide?(lit?24:20):(lit?20:16)));
        CHECK(l.uv%2==0&&(uv!=MPUVWide||l.uv%4==0)&&(kind!=MPMetadataU32||l.payload%4==0));
        uint8_t h[MPDescriptorBytes],j[MPDescriptorBytes];MPDescriptor read;
        CHECK(MPWriteDescriptor(&d,h,sizeof(h))&&MPReadDescriptor(h,sizeof(h),&read)&&MPWriteDescriptor(&read,j,sizeof(j))&&!memcmp(h,j,sizeof(h)));
        for(unsigned n=0;n<2000;n++){
            MPVertex v={0},q={0};uint8_t b[MPLitWideBytes];
            for(unsigned i=0;i<3;i++){v.position[i]=(float)d.origin[i]/512+randomUnit()*125.f;v.normal[i]=2*randomUnit()-1;}
            float len=sqrtf(v.normal[0]*v.normal[0]+v.normal[1]*v.normal[1]+v.normal[2]*v.normal[2]);
            for(unsigned i=0;i<3;i++)v.normal[i]/=len;
            for(unsigned i=0;i<2;i++)v.uv[i]=uv==MPUVUnit?randomUnit():uv==MPUVRepeat?d.tile[i]+31.9f*randomUnit():-1200.f+randomUnit()*2400.f;
            for(unsigned i=0;i<4;i++)v.rgba[i]=randomUnit();
            if(kind==MPAO){v.rgba[1]=v.rgba[2]=v.rgba[0];v.rgba[3]=1;}
            v.metadata=state;
            CHECK(MPEncodeVertex(&d,&v,b,l.stride)&&MPValidateVertices(&d,b,l.stride,1,1)&&MPDecodeVertex(&d,b,l.stride,&q));
            for(unsigned i=0;i<3;i++){
                double e=fabs(v.position[i]-q.position[i]);CHECK(e<=1./1024);pmax=fmax(pmax,e);
                if(lit){e=fabs(v.normal[i]-q.normal[i]);CHECK(e<=1./254+1e-7);nmax=fmax(nmax,e);}
                else CHECK(q.normal[i]==0);
            }
            for(unsigned i=0;i<2;i++){double e=fabs(v.uv[i]-q.uv[i]);CHECK(e<=(uv==MPUVUnit?1./131070+3e-8:uv==MPUVRepeat?1./4096:0));uvmax[uv]=fmax(uvmax[uv],e);}
            if(kind==MPMetadataU32) CHECK(q.metadata==v.metadata);
            else for(unsigned i=0;i<4;i++){double e=fabs(v.rgba[i]-q.rgba[i]);CHECK(e<=1./510+3e-8);cmax=fmax(cmax,e);}
            if(n==0){
                CHECK(!MPValidateVertices(&d,b,l.stride,1,0)&&!MPValidateVertices(&d,b,l.stride-1,1,1)&&!MPValidateVertices(&d,b,l.stride,UINT32_MAX,UINT32_MAX));
                memcpy(j,h,sizeof(j));j[7]^=1;CHECK(!MPReadDescriptor(j,sizeof(j),&read));
                memcpy(j,h,sizeof(j));j[4]=2;CHECK(!MPReadDescriptor(j,sizeof(j),&read));
                memcpy(j,h,sizeof(j));j[31]=1;CHECK(!MPReadDescriptor(j,sizeof(j),&read));
                if(lit){b[l.normal]=128;CHECK(!MPDecodeVertex(&d,b,l.stride,&q));}
                if(kind==MPAO){CHECK(MPEncodeVertex(&d,&v,b,l.stride));b[l.payload+1]=1;CHECK(!MPDecodeVertex(&d,b,l.stride,&q));}
                if(l.uv>(lit?9u:6u)){CHECK(MPEncodeVertex(&d,&v,b,l.stride));b[lit?9:6]=1;CHECK(!MPDecodeVertex(&d,b,l.stride,&q));}
                v.position[0]=(float)d.origin[0]/512-.0001f;CHECK(!MPEncodeVertex(&d,&v,b,l.stride)); // no near-boundary clamp
                v.position[0]=(float)d.origin[0]/512;
                v.uv[0]=INFINITY;CHECK(!MPEncodeVertex(&d,&v,b,l.stride));
                v.uv[0]=uv==MPUVRepeat?d.tile[0]-.0001f:uv==MPUVUnit?-1e-6f:1048577.f;
                CHECK(!MPEncodeVertex(&d,&v,b,l.stride));v.uv[0]=uv==MPUVRepeat?d.tile[0]:0.f;
                if(kind==MPAO){v.rgba[1]=v.rgba[0]+.001f;CHECK(!MPEncodeVertex(&d,&v,b,l.stride));}
                if(kind==MPRGBA){v.rgba[3]=1.01f;CHECK(!MPEncodeVertex(&d,&v,b,l.stride));}
            }
        }
    }
    // Same physical boundary with different overlapping section origins and tile
    // bases; negative ties and positive ties must quantize globally once.
    MPDescriptor left={.lit=true,.uv=MPUVRepeat,.payload=MPAO,.origin={-16384,-512,-512},.tile={-20,990}},
                 right={.lit=true,.uv=MPUVRepeat,.payload=MPAO,.origin={0,-1024,-1024},.tile={-10,999}};
    MPVertex seam={.position={.0009765625f,-.0009765625f,.71699f},.normal={0,1,0},.uv={-.000244140625f,1000},.rgba={.5,.5,.5,1}},a,b;
    uint8_t packed[20],packed2[20];
    CHECK(MPEncodeVertex(&left,&seam,packed,20)&&MPEncodeVertex(&right,&seam,packed2,20)&&MPDecodeVertex(&left,packed,20,&a)&&MPDecodeVertex(&right,packed2,20,&b));
    CHECK(!memcmp(a.position,b.position,sizeof(a.position))&&!memcmp(a.uv,b.uv,sizeof(a.uv)));
    CHECK(a.position[0]==1.f/512&&a.position[1]==-1.f/512&&a.uv[0]==-1.f/2048);
    left.origin[0]=INT32_MIN;MPLayout dummy;CHECK(!MPDescribe(&left,&dummy));left.origin[0]=0;
    left.tile[0]=INT32_MAX;CHECK(!MPDescribe(&left,&dummy));
    printf("PASS %u checks, 36,000 randomized vertices + malformed inputs and shared seam\n",checked);
    printf("max errors position %.9g m, component normal %.9g, normalized UV %.9g, repeating UV %.9g, wide UV %.9g, color %.9g\n",pmax,nmax,uvmax[1],uvmax[2],uvmax[3],cmax);
    return 0;
}
