#include "LCStaticVertex.h"
#include <float.h>
#include <math.h>
#include <string.h>
#include <limits.h>

static inline float ByteValue(float v){return (float)lroundf(v*255.f)/255.f;}
static inline float ShortValue(float v){return (float)lroundf(v*65535.f)/65535.f;}
static inline float NormValue(float v){return (float)lroundf(v*127.f)/127.f;}
static inline float HalfValue(float v){return (float)(_Float16)v;}
static inline int32_t PositionTick(float v){return (int32_t)llround((double)v*LC_CITY_VERTEX_GRID);}
static bool PreserveCode(float a,float b){
    // Exact zero/one flags, sign and integer bin where shader data carries
    // flags/widths, atlas cell IDs, integer exposure, or repeating tile codes.
    return ((a==0)==(b==0)) && ((a==1)==(b==1)) && ((a<0)==(b<0)) && floorf(a)==floorf(b);
}
size_t LCVertexFieldSize(LCVertexField f){
    size_t scalar=f.encoding==LCVertexFloat?4:(f.encoding==LCVertexUNorm16||f.encoding==LCVertexHalf)?2:(f.encoding==LCVertexSNorm8||f.encoding==LCVertexUNorm8)?1:0;
    return scalar*f.components;
}
static uint16_t Align4(uint16_t n){return (uint16_t)((n+3u)&~3u);}
void LCVertexFinalizeLayout(LCVertexLayout *l){
    // Alignment is 4 bytes for all attribute origins (even byte components).
    // Two 3-component attributes cost 8 and 4 respectively, not 6 and 3
    // after actual Metal/SceneKit stride constraints. Normalless starts at 8.
    uint16_t cursor=0;
    LCVertexField *f[]={&l->position,&l->normal,&l->color,&l->uv};
    for(size_t i=0;i<4;i++){f[i]->offset=cursor;cursor=Align4((uint16_t)(cursor+LCVertexFieldSize(*f[i])));}
    l->stride=cursor;
}

void LCVertexFinalizeTightLayout(LCVertexLayout *l){
    // Metal native vertex fetch accepts packed scalar row strides on tested
    // Apple GPU. Place 4-byte components first, then 2, then 1; retain zero
    // padding in rows. SceneKit support and platform policy must be verified.
    uint16_t cursor=0;
    LCVertexField *f[]={&l->position,&l->normal,&l->color,&l->uv};
    for(size_t align=4;align;align/=2)for(size_t i=0;i<4;i++){
        size_t size=LCVertexFieldSize(*f[i]);
        if(size&&size/f[i]->components==align){f[i]->offset=cursor;cursor=(uint16_t)(cursor+size);}
    }
    l->stride=cursor;
}

bool LCVertexAnalyse(const float *v,const float *c,size_t count,bool normals,bool byteColor,bool shortUV,LCVertexLayout *l){
    if(!v||!c||!count||!l||count>SIZE_MAX/48)return false;
    memset(l,0,sizeof(*l)); l->count=count;
    l->position=(LCVertexField){LCVertexUNorm16,0,3};l->normal=(LCVertexField){normals?LCVertexSNorm8:LCVertexAbsent,0,3};
    l->color=(LCVertexField){byteColor?LCVertexUNorm8:LCVertexHalf,0,4};l->uv=(LCVertexField){shortUV?LCVertexUNorm16:LCVertexHalf,0,2};
    l->colorHasCode=!byteColor;l->uvHasCode=!shortUV;
    l->low=(simd_float3){INFINITY,INFINITY,INFINITY};l->high=-l->low;
    int32_t minTick[3]={INT32_MAX,INT32_MAX,INT32_MAX},maxTick[3]={INT32_MIN,INT32_MIN,INT32_MIN};
    bool fitsPosition=true, fitsNorm=normals, fitsByte=byteColor,fitsColorHalf=true,fitsUShort=shortUV,fitsUVHalf=true;
    float pErr=0,nErr=0,c8Err=0,chErr=0,u16Err=0,uhErr=0;
    for(size_t i=0;i<count;i++){
        const float *x=v+8*i,*q=c+4*i;
        for(int j=0;j<8;j++)if(!isfinite(x[j]))return false;
        for(int j=0;j<4;j++)if(!isfinite(q[j]))return false;
        for(int k=0;k<3;k++){
            float p=x[k];l->low[k]=fminf(l->low[k],p);l->high[k]=fmaxf(l->high[k],p);
            double scaled=(double)p*LC_CITY_VERTEX_GRID;
            if(scaled<(double)INT32_MIN+1.0||scaled>(double)INT32_MAX-1.0){fitsPosition=false;continue;}
            int32_t tick=PositionTick(p);minTick[k]=minTick[k]<tick?minTick[k]:tick;maxTick[k]=maxTick[k]>tick?maxTick[k]:tick;
            pErr=fmaxf(pErr,fabsf(p-(float)((double)tick/LC_CITY_VERTEX_GRID)));
        }
        if(normals){
            simd_float3 n={x[3],x[4],x[5]}, d={0};
            for(int j=0;j<3;j++){if(fabsf(n[j])>1.f)fitsNorm=false;else d[j]=NormValue(n[j]);}
            float a=simd_length(n),b=simd_length(d);
            if(a>0&&b>0){float angle=acosf(fminf(1.f,fmaxf(-1.f,simd_dot(n,d)/(a*b))));nErr=fmaxf(nErr,angle);if(angle>0.008727f||fabsf(a-b)>.005f)fitsNorm=false;}
            else if(a!=b)fitsNorm=false;
            // Trim shader chooses roof-vs-wall by abs(world normal.y)>.7.
            if((fabsf(n.y)>.7f)!=(fabsf(d.y)>.7f))fitsNorm=false;
        }
        for(int j=0;j<4;j++){
            float a=q[j],h=HalfValue(a);chErr=fmaxf(chErr,fabsf(a-h));
            if(!isfinite(h)||!PreserveCode(a,h)||fabsf(a-h)>0.000976563f)fitsColorHalf=false;
            if(a<0.f||a>1.f){fitsByte=false;l->colorExtended++;}
            else {float b=ByteValue(a);c8Err=fmaxf(c8Err,fabsf(a-b));if(!PreserveCode(a,b))fitsByte=false;}
        }
        for(int j=0;j<2;j++){
            float a=x[j+6],h=HalfValue(a);uhErr=fmaxf(uhErr,fabsf(a-h));
            // At most quarter of a texel on an actual 1024-pixel source,
            // preserve repeat/bay floor and flag boundaries independently.
            if(!isfinite(h)||fabsf(a-h)>.000244141f||!PreserveCode(a,h))fitsUVHalf=false;
            if(a<0.f||a>1.f){fitsUShort=false;l->uvExtended++;}
            else {float b=ShortValue(a);u16Err=fmaxf(u16Err,fabsf(a-b));if(!PreserveCode(a,b))fitsUShort=false;}
        }
    }
    for(int k=0;k<3;k++)if((int64_t)maxTick[k]-minTick[k]>UINT16_MAX)fitsPosition=false;
    if(fitsPosition){memcpy(l->origin,minTick,sizeof(minTick));l->positionError=pErr;}
    else{l->position.encoding=LCVertexFloat;l->positionRangeRejected=1;}
    if(normals){if(fitsNorm)l->normalError=nErr;else{l->normal.encoding=LCVertexFloat;l->normalRejected=1;}}
    if(fitsByte){l->color.encoding=LCVertexUNorm8;l->colorError=c8Err;}
    else{l->colorByteRejected=1;if(fitsColorHalf){l->color.encoding=LCVertexHalf;l->colorError=chErr;}else l->color.encoding=LCVertexFloat;}
    if(fitsUShort){l->uv.encoding=LCVertexUNorm16;l->uvError=u16Err;}
    else{l->uvHalfRejected=!fitsUVHalf;if(fitsUVHalf){l->uv.encoding=LCVertexHalf;l->uvError=uhErr;}else l->uv.encoding=LCVertexFloat;}
    LCVertexFinalizeLayout(l);return true;
}
static inline simd_double3 P(const float *v,uint32_t i){const float *p=v+8*(size_t)i;return(simd_double3){p[0],p[1],p[2]};}
static inline simd_double3 Q(const float *v,uint32_t i){const float *p=v+8*(size_t)i;return(simd_double3){PositionTick(p[0])/LC_CITY_VERTEX_GRID,PositionTick(p[1])/LC_CITY_VERTEX_GRID,PositionTick(p[2])/LC_CITY_VERTEX_GRID};}
bool LCVertexValidateTriangles(LCVertexLayout *l,const float *v,const uint32_t *idx,size_t n){
    if(!l||!v||!idx||!n||n%3)return false;
    for(size_t i=0;i<n;i+=3){
        uint32_t a=idx[i],b=idx[i+1],c=idx[i+2];if(a>=l->count||b>=l->count||c>=l->count)return false;
        if(l->position.encoding!=LCVertexUNorm16)continue;
        simd_double3 x=simd_cross(P(v,b)-P(v,a),P(v,c)-P(v,a));
        simd_double3 y=simd_cross(Q(v,b)-Q(v,a),Q(v,c)-Q(v,a));
        double ax=simd_length(x),ay=simd_length(y);
        // No disappearing, resurrected or reversed triangles. For tiny
        // geometry the ordinary float position stream is the safe fallback.
        if((ax==0)!=(ay==0)||(ax>0&&(simd_dot(x,y)<=0||fabs(ay/ax-1.)>.075))){
            l->position.encoding=LCVertexFloat;l->positionTopologyRejected=1;l->positionError=0;LCVertexFinalizeLayout(l);
        }
    }
    return true;
}
static void WriteField(uint8_t *dst,LCVertexField f,const float *v){
    for(int j=0;j<f.components;j++)switch(f.encoding){
        case LCVertexFloat: memcpy(dst+4*j,&v[j],4);break;
        case LCVertexUNorm16:{uint16_t u=(uint16_t)lroundf(v[j]*65535.f);memcpy(dst+2*j,&u,2);break;}
        case LCVertexSNorm8:{int8_t u=(int8_t)lroundf(v[j]*127.f);memcpy(dst+j,&u,1);break;}
        case LCVertexUNorm8:{uint8_t u=(uint8_t)lroundf(v[j]*255.f);memcpy(dst+j,&u,1);break;}
        case LCVertexHalf:{_Float16 u=(_Float16)v[j];memcpy(dst+2*j,&u,2);break;}
        case LCVertexAbsent:break;
    }
}
static void ReadField(const uint8_t *src,LCVertexField f,float *v){
    for(int j=0;j<f.components;j++)switch(f.encoding){
        case LCVertexFloat: memcpy(&v[j],src+4*j,4);break;
        case LCVertexUNorm16:{uint16_t u;memcpy(&u,src+2*j,2);v[j]=(float)u/65535.f;break;}
        case LCVertexSNorm8:{int8_t u;memcpy(&u,src+j,1);v[j]=(float)u/127.f;break;}
        case LCVertexUNorm8:{uint8_t u;memcpy(&u,src+j,1);v[j]=(float)u/255.f;break;}
        case LCVertexHalf:{_Float16 u;memcpy(&u,src+2*j,2);v[j]=(float)u;break;}
        case LCVertexAbsent:v[j]=0;break;
    }
}
bool LCVertexPack(const LCVertexLayout *l,const float *v,const float *c,void *output,size_t length){
    if(!l||!v||!c||!output||!l->stride||l->count>SIZE_MAX/l->stride||length<l->count*l->stride)return false;
    uint8_t *dst=output;memset(dst,0,l->count*l->stride);
    for(size_t i=0;i<l->count;i++){
        const float *x=v+8*i,*q=c+4*i;uint8_t *p=dst+i*l->stride;
        if(l->position.encoding==LCVertexUNorm16){for(int j=0;j<3;j++){int64_t delta=(int64_t)PositionTick(x[j])-l->origin[j];if(delta<0||delta>UINT16_MAX)return false;uint16_t u=(uint16_t)delta;memcpy(p+l->position.offset+2*j,&u,2);}}
        else WriteField(p+l->position.offset,l->position,x);
        WriteField(p+l->normal.offset,l->normal,x+3);WriteField(p+l->color.offset,l->color,q);WriteField(p+l->uv.offset,l->uv,x+6);
    }
    return true;
}
bool LCVertexDecode(const LCVertexLayout *l,const void *bytes,size_t i,float v[8],float c[4]){
    if(!l||!bytes||i>=l->count||!v||!c)return false;
    const uint8_t *p=(const uint8_t*)bytes+i*l->stride;
    if(l->position.encoding==LCVertexUNorm16){for(int j=0;j<3;j++){uint16_t u;memcpy(&u,p+l->position.offset+2*j,2);v[j]=(float)(((double)u+l->origin[j])/LC_CITY_VERTEX_GRID);}}
    else ReadField(p+l->position.offset,l->position,v);
    ReadField(p+l->normal.offset,l->normal,v+3);ReadField(p+l->color.offset,l->color,c);ReadField(p+l->uv.offset,l->uv,v+6);return true;
}
