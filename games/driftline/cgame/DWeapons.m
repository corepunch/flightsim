#import "Driftline.h"
#include <math.h>

// Spread is the maximum off-axis angle, in degrees. A two-pellet weapon fires
// a left/right pair; larger arrays put an odd center pellet on-axis and fan
// the remaining pellets evenly around it. Pellet ordering is stable so the
// same fit produces the same firing pattern on every trigger pull.
simd_float3 DWeaponDirection(DWeapon weapon,int pellet,simd_quatf attitude) {
    simd_float3 forward=QuatForward(attitude);
    int count=weapon.pellets;
    if(count<=1||!isfinite(weapon.spread)||weapon.spread<=0)return forward;
    if(pellet<0)pellet=0;
    pellet%=count;

    float angle=fminf(30.f,weapon.spread)*0.017453292519943295f;
    float phase=0.f;
    if(count==2){
        phase=pellet==0?0.f:(float)M_PI;
    }else if((count&1)&&pellet==0){
        return forward;
    }else{
        int ringCount=(count&1)?count-1:count;
        int ringIndex=(count&1)?pellet-1:pellet;
        phase=2.f*(float)M_PI*(float)ringIndex/(float)ringCount;
    }

    float lateral=tanf(angle);
    simd_float3 right=QuatRight(attitude);
    simd_float3 up=QuatUp(attitude);
    simd_float3 direction=forward+lateral*(right*cosf(phase)+up*sinf(phase));
    return simd_normalize(direction);
}
