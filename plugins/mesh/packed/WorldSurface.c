#include "WorldSurface.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
static void floats(float *v,const uint8_t *p,size_t n){memcpy(v,p,n*sizeof(*v));}
static bool field(size_t offset,size_t n,size_t stride){return stride>=n && offset<=stride-n;}
static bool encode(float x,unsigned fraction,int16_t *page,uint16_t *res){
    double ticks=round(ldexp((double)x,(int)fraction));
    if(!isfinite(ticks)||ticks<INT32_MIN||ticks>INT32_MAX)return false;
    int64_t q=(int64_t)ticks, c=q/65536,r=q%65536;
    if(r<0){--c;r+=65536;}
    *page=(int16_t)c;*res=(uint16_t)r;return true;
}
static float decode(int16_t c,uint16_t r,unsigned fraction){
    int32_t ticks=(int32_t)c*65536+(int32_t)r;
    return ldexpf((float)ticks,-(int)fraction);
}
void MeshWorldSurfaceDestroy(MeshWorldSurface *s){
    if(!s)return;
    free(s->vertices);free(s->origins);*s=(MeshWorldSurface){0};
}
bool MeshWorldSurfaceCreate(const void *source,MeshWorldSourceLayout l,uint32_t n,unsigned fraction,MeshWorldSurface *out){
    if(!source||!out||!n||n>65536||(fraction!=12&&fraction!=16)||
       !field(l.position,12,l.stride)||!field(l.normal,12,l.stride)||!field(l.uv,8,l.stride)||
       !field(l.visibility,4,l.stride)||l.stride>SIZE_MAX/n)return false;
    MeshWorldSurface s={.count=n,.positionFractionBits=(uint8_t)fraction};
    uint32_t cap=4;while(cap<n*2)cap*=2;
    uint32_t *hash=calloc(cap,sizeof(*hash));
    MeshWorldSurfaceOrigin *temp=malloc((size_t)n*sizeof(*temp));
    s.vertices=malloc((size_t)n*sizeof(*s.vertices));
    if(!hash||!temp||!s.vertices)goto bad;
    for(uint32_t i=0;i<n;i++){
        const uint8_t *src=(const uint8_t*)source+i*l.stride;MeshWorldSurfaceVertex *v=s.vertices+i;
        MeshWorldSurfaceOrigin o={{0},0};float p[3],nm[3],uv[2],vis;
        floats(p,src+l.position,3);floats(nm,src+l.normal,3);floats(uv,src+l.uv,2);floats(&vis,src+l.visibility,1);
        for(unsigned j=0;j<3;j++)if(!encode(p[j],fraction,&o.cell[j],&v->pos[j]))goto bad;
        for(unsigned j=0;j<2;j++)if(!encode(uv[j],16,&o.cell[3+j],&v->uv[j]))goto bad;
        double len=sqrt((double)nm[0]*nm[0]+(double)nm[1]*nm[1]+(double)nm[2]*nm[2]);
        if(!isfinite(len)||fabs(len-1)>.001||!isfinite(vis)||vis<0||vis>1)goto bad;
        for(unsigned j=0;j<3;j++)v->normal[j]=(int8_t)lround((double)nm[j]*127/len);
        v->visibility=(uint8_t)lroundf(vis*255.f);
        uint32_t h=2166136261u;for(unsigned j=0;j<5;j++)h=(h^(uint16_t)o.cell[j])*16777619u;
        h^=h>>16;uint32_t id;
        for(h&=(cap-1);;h=(h+1)&(cap-1)){
            if(!hash[h]){id=s.originCount++;temp[id]=o;hash[h]=id+1;break;}
            id=hash[h]-1;if(!memcmp(temp+id,&o,sizeof(o)))break;
        }
        v->originID=(uint16_t)id;
    }
    s.origins=malloc((size_t)s.originCount*sizeof(*s.origins));
    if(!s.origins)goto bad;
    memcpy(s.origins,temp,(size_t)s.originCount*sizeof(*s.origins));free(temp);free(hash);*out=s;return true;
bad:
    free(temp);free(hash);MeshWorldSurfaceDestroy(&s);return false;
}
bool MeshWorldSurfaceRead(const MeshWorldSurface *s,uint32_t i,float p[3],float nm[3],float uv[2],float *vis){
    if(!s||i>=s->count||!s->vertices||!s->origins||!p||!nm||!uv||!vis||
        (s->positionFractionBits!=12&&s->positionFractionBits!=16))return false;
    const MeshWorldSurfaceVertex *v=s->vertices+i;if(v->originID>=s->originCount)return false;
    const MeshWorldSurfaceOrigin *o=s->origins+v->originID;
    for(int k=0;k<3;k++){p[k]=decode(o->cell[k],v->pos[k],s->positionFractionBits);nm[k]=v->normal[k]*(1.f/127.f);}
    for(int k=0;k<2;k++)uv[k]=decode(o->cell[3+k],v->uv[k],16);
    *vis=v->visibility*(1.f/255.f);return true;
}
