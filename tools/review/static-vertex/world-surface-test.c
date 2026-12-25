#include "../../../plugins/mesh/packed/WorldSurface.h"
#include <assert.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
typedef struct {float pos[3], normal[3],uv[2],rgba[4];} Source;
static const MeshWorldSourceLayout layout={sizeof(Source),offsetof(Source,pos),offsetof(Source,normal),offsetof(Source,uv),offsetof(Source,rgba)};
int main(void){
    enum{N=65536}; Source *a=calloc(N,sizeof(*a));assert(a);
    for(unsigned i=0;i<N;i++){
        a[i].pos[0]=(int)(i%2048)-1024+.01314f; a[i].pos[1]=(int)(i%15)-6+.012f; a[i].pos[2]=-(float)(i%2000)*.417f;
        a[i].normal[0]=.6f;a[i].normal[2]=-.8f;a[i].uv[0]=(int)i-32768+.1875f;
        a[i].uv[1]=-(float)(i%1063)*.0351f;a[i].rgba[0]=(i%1001)/1000.f;
    }
    for(unsigned frac=12;frac<=16;frac+=4){
        MeshWorldSurface s={0};assert(MeshWorldSurfaceCreate(a,layout,N,frac,&s)&&s.count==N&&s.originCount==N);
        assert(s.vertices[N-1].originID==UINT16_MAX);
        for(unsigned i=0;i<N;i++){
            float p[3],n[3],uv[2],vis=0;assert(MeshWorldSurfaceRead(&s,i,p,n,uv,&vis));
            for(int j=0;j<3;j++){assert(fabsf(p[j]-a[i].pos[j])<=ldexpf(.5f,-(int)frac)); assert(fabsf(n[j]-a[i].normal[j])<.004f);}
            for(int j=0;j<2;j++)assert(fabsf(uv[j]-a[i].uv[j])<=.5f/65536.f);
            assert(fabsf(vis-a[i].rgba[0])<.002f);
        }
        Source bad=a[0];bad.pos[1]=NAN;MeshWorldSurfaceVertex *old=s.vertices;
        assert(!MeshWorldSurfaceCreate(&bad,layout,1,frac,&s)&&s.vertices==old);
        bad=a[0];bad.rgba[0]=1.01f;assert(!MeshWorldSurfaceCreate(&bad,layout,1,frac,&s)&&s.vertices==old);
        bad=a[0];bad.uv[0]=32768.f;assert(!MeshWorldSurfaceCreate(&bad,layout,1,frac,&s)&&s.vertices==old);
        MeshWorldSurfaceDestroy(&s);assert(!s.vertices&&!s.origins);
    }
    for(int k=0;k<8;k++)a[k]=a[0];
    MeshWorldSurface s={0};assert(MeshWorldSurfaceCreate(a,layout,8,16,&s)&&s.originCount==1&&s.vertices[7].originID==0);
    MeshWorldSurfaceDestroy(&s);free(a);puts("PASS: real layout offsets; all 65,536 origin IDs; packed position, normal, UV with negative/long repeats; shared pages and invalid input.");
}
