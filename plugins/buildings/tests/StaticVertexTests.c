#include "../scene-kit/LCStaticVertex.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static void Layout(const LCVertexLayout *l){printf("stride=%u encodings=%u,%u,%u,%u offsets=%u,%u,%u,%u pos=%.8g normal=%.8g color=%.8g uv=%.8g\n",l->stride,l->position.encoding,l->normal.encoding,l->color.encoding,l->uv.encoding,l->position.offset,l->normal.offset,l->color.offset,l->uv.offset,l->positionError,l->normalError,l->colorError,l->uvError);}
int main(void){
    const uint32_t idx[]={0,1,2,0,2,3};
    float v[]={-946.25f,3.0f,100.002f,0,1,0,0,0, -946.25f,3.0f,104.0f,0,1,0,0,1,
                -941.0f,3.0f,104.0f,0,1,0,1,1, -941.0f,3.0f,100.002f,0,1,0,1,0};
    float c[]={.40f,.60f,.80f,1,.75f,.5f,.25f,0, .35f,.2f,.8f,1, 1,1,1,1};
    LCVertexLayout l; assert(LCVertexAnalyse(v,c,4,true,true,true,&l));assert(LCVertexValidateTriangles(&l,v,idx,6));
    assert(l.position.encoding==LCVertexUNorm16&&l.normal.encoding==LCVertexSNorm8&&l.color.encoding==LCVertexUNorm8&&l.uv.encoding==LCVertexUNorm16&&l.stride==20);
    uint8_t bytes[4*48];assert(LCVertexPack(&l,v,c,bytes,sizeof(bytes)));Layout(&l);
    for(size_t i=0;i<4;i++){float d[8],r[4];assert(LCVertexDecode(&l,bytes,i,d,r));for(int j=0;j<3;j++){assert(fabsf(d[j]-v[8*i+j])<=1.f/1024);assert(d[3+j]==v[8*i+3+j]);}for(int j=0;j<2;j++)assert(d[6+j]==v[8*i+6+j]);for(int j=0;j<4;j++)assert(fabsf(c[4*i+j]-r[j])<=1.f/510+.0000001f);}
    LCVertexLayout tight=l;LCVertexFinalizeTightLayout(&tight);assert(tight.stride==17&&LCVertexPack(&tight,v,c,bytes,sizeof(bytes)));for(int i=0;i<4;i++){float d[8],r[4];assert(LCVertexDecode(&tight,bytes,i,d,r));for(int j=0;j<3;j++)assert(fabsf(d[j]-v[8*i+j])<=1.f/1024);}
    LCVertexLayout n;assert(LCVertexAnalyse(v,c,4,false,true,true,&n)&&n.stride==16&&n.normal.encoding==LCVertexAbsent);Layout(&n);LCVertexFinalizeTightLayout(&n);assert(n.stride==14);
    // Same corner from independent origins must decode to same common grid.
    float w[32];memcpy(w,v,sizeof(w));w[0]-=50;w[8]-=50;
    assert(LCVertexAnalyse(w,c,4,true,true,true,&n));assert(n.origin[0]!=l.origin[0]);assert(LCVertexPack(&n,w,c,bytes,sizeof(bytes)));float p[8],d[4];assert(LCVertexDecode(&n,bytes,2,p,d));assert(p[0]==-941.f);
    // Extended road/roof/window channels are never clamped by the byte format.
    c[0]=5.0;c[1]=26.125;c[2]=.75f;c[3]=0;v[6]=127.125f;v[7]=-64.375f;
    assert(LCVertexAnalyse(v,c,4,true,true,true,&l));assert(l.color.encoding==LCVertexHalf&&l.uv.encoding==LCVertexHalf&&l.stride==24);assert(LCVertexPack(&l,v,c,bytes,sizeof(bytes)));assert(LCVertexDecode(&l,bytes,0,p,d));assert(d[0]==5&&d[1]==26.125&&d[3]==0&&p[6]==127.125&&p[7]==-64.375);Layout(&l);LCVertexFinalizeTightLayout(&l);assert(l.stride==21);
    // Large nonrepresentable UV/color and near-integer code floors: explicit float fallback.
    c[1]=1000.1234f;v[6]=1024.1234f;v[7]=.999999f;
    assert(LCVertexAnalyse(v,c,4,true,true,true,&l));assert(l.color.encoding==LCVertexFloat&&l.uv.encoding==LCVertexFloat&&l.stride==36);assert(LCVertexPack(&l,v,c,bytes,sizeof(bytes)));assert(LCVertexDecode(&l,bytes,0,p,d));assert(d[1]==c[1]&&p[6]==v[6]&&p[7]==v[7]);Layout(&l);
    // A sub-grid feature cannot collapse; keep the exact float coordinates.
    float thin[]={0,0,0,0,1,0,0,0, .0003f,0,0,0,1,0,1,0, 0,0,.002f,0,1,0,0,1};float white[12];for(int i=0;i<12;i++)white[i]=1;uint32_t t[]={0,1,2};
    assert(LCVertexAnalyse(thin,white,3,true,true,true,&l));assert(l.position.encoding==LCVertexUNorm16);assert(LCVertexValidateTriangles(&l,thin,t,3)&&l.position.encoding==LCVertexFloat&&l.positionTopologyRejected);assert(LCVertexPack(&l,thin,white,bytes,sizeof(bytes)));assert(LCVertexDecode(&l,bytes,1,p,d)&&p[0]==thin[8]);Layout(&l);
    thin[8]=130;assert(LCVertexAnalyse(thin,white,3,true,true,true,&l)&&l.positionRangeRejected&&l.position.encoding==LCVertexFloat);
    t[2]=3;assert(!LCVertexValidateTriangles(&l,thin,t,3));thin[8]=NAN;assert(!LCVertexAnalyse(thin,white,3,true,true,true,&l));
    puts("PASS 20/16B aligned static formats, shared grid seams, exact extended fallback, thin triangle preservation, invalid source/index rejection");return 0;
}
