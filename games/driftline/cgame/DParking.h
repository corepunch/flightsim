#pragma once
#import <simd/simd.h>
#import <Foundation/Foundation.h>
#import <float.h>

// Expand the fixed hull by the moving hull, then sweep the origin through the
// resulting box. Both bounds are in a single station-local metre frame. The
// caller handles orientation (and rotational sag) before this slab test.
static inline BOOL DParkedHullContact(simd_float3 a,simd_float3 b,
                                      simd_float3 movingMin,simd_float3 movingMax,
                                      simd_float3 fixedMin,simd_float3 fixedMax,
                                      float *fraction,simd_float3 *normal) {
    simd_float3 lo=fixedMin-movingMax,hi=fixedMax-movingMin,d=b-a,n=0;
    float first=0,last=1;
    // Touching surfaces are not overlapping solid interiors.
    const float epsilon=.0001f;
    lo+=epsilon;hi-=epsilon;
    BOOL inside=simd_all(a>lo)&&simd_all(a<hi);
    for(int k=0;k<3;k++){
        if(fabsf(d[k])<1e-8f){if(a[k]<=lo[k]||a[k]>=hi[k])return NO;continue;}
        float enter=(lo[k]-a[k])/d[k],leave=(hi[k]-a[k])/d[k],sign=-1;
        if(enter>leave){float q=enter;enter=leave;leave=q;sign=1;}
        if(enter>=first){first=enter;n=0;n[k]=sign;}
        last=fminf(last,leave);
        if(first>last)return NO;
    }
    if(last<=0||first>1)return NO;
    // An old test/save can put an actor just inside a parked envelope. Permit
    // motion away from the hull, never further through it.
    if(inside){
        int axis=0;float best=FLT_MAX,side=0;
        for(int k=0;k<3;k++){
            float l=a[k]-lo[k],h=hi[k]-a[k];
            if(l<best){best=l;axis=k;side=-1;}
            if(h<best){best=h;axis=k;side=1;}
        }
        n=0;n[axis]=side;
        if(simd_dot(d,n)>0)return NO;
        first=0;
    }
    if(fraction)*fraction=fmaxf(0,first);
    if(normal)*normal=n;
    return YES;
}
