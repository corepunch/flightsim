#include "../../../plugins/mesh/packed/StaticPropVertex.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static void require(bool b){if(!b)abort();}
static uint32_t word(FILE *f){uint32_t x;require(fread(&x,4,1,f)==1);return x;}
typedef struct{size_t nv,ng,nm;double pos,uv,norm;} Stats;
static float scan(FILE *f,MeshPropFrame frame,Stats *stats,float *lo,float *hi){
    rewind(f);require(word(f)==0x35525048u);float extent=0;
    for(;;){
      int first=fgetc(f);if(first==EOF)break;ungetc(first,f);
      uint32_t n=word(f),g=word(f),idx=0;require(n&&n<=65536&&g&&g<=512);
      for(uint32_t j=0;j<g;j++){(void)word(f);uint32_t count=word(f);require(count&&count%3==0&&count<=UINT32_MAX-idx);idx+=count;}
      for(uint32_t j=0;j<n;j++){float v[8];require(fread(v,32,1,f)==1);
        for(int i=0;i<3;i++){require(isfinite(v[i]));extent=fmaxf(extent,fabsf(v[i]));lo[i]=fminf(lo[i],v[i]);hi[i]=fmaxf(hi[i],v[i]);}
        if(!stats)continue;
        MeshPropVertex a;require(MeshPropEncode(v,255,frame,&a)&&a.ambientVisibility==255);
        for(int i=0;i<3;i++){stats->pos=fmax(stats->pos,fabs(((double)a.position[i]+frame.center[i])/frame.ticks-v[i]));
          stats->norm=fmax(stats->norm,fabs((double)a.normal[i]/127-v[i+3]));}
        for(int i=0;i<2;i++)stats->uv=fmax(stats->uv,fabs((double)a.uv[i]/MeshPropUVTicks-v[i+6]));
      }
      for(uint32_t j=0;j<idx;j++){uint16_t ix;require(fread(&ix,2,1,f)==1&&ix<n);}
      for(uint32_t j=0;j<n;j++)require(fgetc(f)!=EOF);
      while(ftell(f)%4)require(fgetc(f)!=EOF);
      if(stats){stats->nv+=n;stats->ng+=g;stats->nm++;}
    }
    return extent;
}
static void limits(void){
    unsigned t=0;require(MeshPropPositionScale(.499f,&t)&&t==65536);require(MeshPropPositionScale(32,&t)&&t==512);
    require(!MeshPropPositionScale(-1,&t)&&!MeshPropPositionScale(INFINITY,&t)&&!MeshPropPositionScale(32768,&t));
    float ok[8]={-2,1,3,0,-1,1,-62.25f,63.5f};MeshPropVertex old;
    require(MeshPropEncode(ok,117,(MeshPropFrame){512,{0,0,0}},&old)&&old.uv[0]==-31872&&old.normal[1]==-127&&old.ambientVisibility==117);
    for(int k=0;k<8;k++){float x[8];memcpy(x,ok,sizeof(x));x[k]=NAN;MeshPropVertex b=old;
        require(!MeshPropEncode(x,0,(MeshPropFrame){512,{0,0,0}},&b)&&!memcmp(&b,&old,sizeof(old)));}
    ok[7]=64;require(!MeshPropEncode(ok,0,(MeshPropFrame){512,{0,0,0}},&old));ok[7]=0;ok[4]=1.01f;require(!MeshPropEncode(ok,0,(MeshPropFrame){512,{0,0,0}},&old));
    ok[4]=1;require(!MeshPropEncode(ok,0,(MeshPropFrame){0,{0,0,0}},&old));ok[1]=100;require(!MeshPropEncode(ok,0,(MeshPropFrame){512,{0,0,0}},&old));
}
int main(int argc,char **argv){
  limits();Stats s={0};unsigned min=65536,max=0;
  for(int a=1;a<argc;++a){
    FILE *f=fopen(argv[a],"rb");require(f!=NULL);float lo[3]={INFINITY,INFINITY,INFINITY},hi[3]={-INFINITY,-INFINITY,-INFINITY};MeshPropFrame frame={0};scan(f,frame,NULL,lo,hi);require(MeshPropFrameForBounds(lo,hi,&frame));unsigned t=frame.ticks;
    if(t<min)min=t;
    if(t>max)max=t;
    (void)scan(f,frame,&s,lo,hi);fclose(f);
  }
  printf("models=%d packets=%zu material-groups=%zu vertices=%zu authored-floats+expanded-visibility=%zu compact=%zu per-model-ticks=%u..%u max-axis-error-m=%.9f max-uv=%.9f max-normal-component=%.9f\n",argc-1,s.nm,s.ng,s.nv,s.nv*48,s.nv*sizeof(MeshPropVertex),min,max,s.pos,s.uv,s.norm);
  return s.nv?0:1;
}
