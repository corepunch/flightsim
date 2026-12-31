#import "CityGround.h"

// A shallow parabola approximates the catenary of the suspended conductor.
float LCUtilitySag(float horizontal) { return fminf(1.15f,.023f*horizontal); }
simd_float3 LCUtilityPoint(LCUtilityCable cable,float t) {
    return simd_mix(cable.a,cable.b,t)-(simd_float3){0,4*LCUtilitySag(simd_distance(LCXZ(cable.a),LCXZ(cable.b)))*t*(1-t),0};
}

void LCUtilityDraw(LCMeshBatch *batch,LCUtilityCable cable) {
    // Shared circular rings keep adjacent cable segments watertight.
    float length=simd_distance(LCXZ(cable.a),LCXZ(cable.b));
    int segments=MAX(4,MIN(12,(int)ceilf(length/5.f))), sides=4;
    simd_float3 right=simd_normalize(simd_cross(cable.b-cable.a,(simd_float3){0,1,0}));
    uint32_t previous[5], current[5];
    float distance=0;
    simd_float3 last=cable.a;
    for (int i=0;i<=segments;++i) {
        float t=(float)i/segments;
        simd_float3 p=LCUtilityPoint(cable,t);
        simd_float3 tangent=simd_normalize(cable.b-cable.a-(simd_float3){0,4*LCUtilitySag(length)*(1-2*t),0});
        simd_float3 up=simd_cross(right,tangent);
        distance+=simd_distance(last,p);last=p;
        for (int side=0;side<=sides;++side) {
            float angle=(float)(2*M_PI*side/sides);
            simd_float3 normal=right*cosf(angle)+up*sinf(angle);
            current[side]=[batch vertex:p+normal*.019f normal:normal
                                      uv:(simd_float2){distance,side/(float)sides} light:1];
        }
        if (i) for (int j=0;j<sides;++j) {
            [batch triangle:11 a:previous[j] b:current[j] c:current[j+1]];
            [batch triangle:11 a:previous[j] b:current[j+1] c:previous[j+1]];
        }
        memcpy(previous,current,sizeof(current));
    }
}
