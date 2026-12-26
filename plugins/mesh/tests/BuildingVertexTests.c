#include "../MeshBuildingVertex.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void check(const float origin[3], float v[8], bool tiled) {
    MeshTiledBuildingVertex row={0};
    const float color[]={0.062f,12.25f,3.8f,0};
    assert(MeshPackBuildingVertex(&row.vertex,tiled ? row.tile : NULL,origin,v,color));
    assert(!memcmp(row.vertex.color,color,sizeof(color)));
    for (int j=0;j<3;j++) {
        float p=origin[j]+(row.vertex.xyz[j]/32767.f)*(32767.f/MeshBuildingUnits);
        assert(fabsf(p-v[j])<=.5f/MeshBuildingUnits+.0001f);
        assert(fabsf(row.vertex.normal[j]/127.f-v[j+3])<=.5f/127+.000001f);
    }
    for (int j=0;j<2;j++) {
        float uv=roundf(row.tile[j]/32767.f*32767.f)+row.vertex.uv[j]/65535.f;
        assert(floorf(uv)==floorf(v[6+j]));
        assert(fabsf(uv-v[6+j])<=.000016f);
    }
}

int main(void) {
    const float a[]={-90,12,100}, b[]={-120,0,123};
    float v[]={-80.123f,11.25f,99.9f,-1,0,0,0,1};
    check(a,v,false);
    for (unsigned i=0;i<65536;i++) {
        v[0]=-90.f+(i-32768.f)/512;
        v[3]=cosf(i*.01f);
        v[5]=sinf(i*.01f);
        v[6]=i/65535.f;
        v[7]=1.f-v[6];
        check(a,v,false);
        v[6]+=i%2049-1024.f;
        v[7]-=i%256;
        check(b,v,true);
        MeshBuildingVertex x,y;
        int16_t tile[2];
        assert(MeshPackBuildingVertex(&x,tile,a,v,v));
        assert(MeshPackBuildingVertex(&y,tile,b,v,v));
        for (int j=0;j<3;j++) assert(x.xyz[j]+a[j]*256==y.xyz[j]+b[j]*256);
    }
    MeshBuildingVertex row;
    int16_t tile[2];
    v[6]=-0.125f;v[7]=655.f;
    check(a,v,true);
    assert(!MeshPackBuildingVertex(&row,NULL,a,v,v));
    v[7]=32768.f;
    assert(!MeshPackBuildingVertex(&row,tile,a,v,v));
    v[7]=0;v[0]=a[0]+128;
    assert(!MeshPackBuildingVertex(&row,tile,a,v,v));
    v[0]=0;v[3]=nextafterf(1,2);
    check(a,v,true);
    v[3]=1.01f;
    assert(!MeshPackBuildingVertex(&row,tile,a,v,v));
    v[3]=0;v[6]=NAN;
    assert(!MeshPackBuildingVertex(&row,tile,a,v,v));
    puts("PASS building vertex layout, section seams, signed repeats, shader codes and range checks");
}
