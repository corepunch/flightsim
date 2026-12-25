// Dedicated non-shipping driver fixture only. Two 2D swept oriented hulls
// with their actual vertical drivable surfaces; no collision or game-state
// mutation. Conservative bounded interval test avoids tunneling between
// future samples while the predicted lane turns the bodies.
#pragma once
#include <simd/simd.h>
#include <math.h>
#include <stdbool.h>

typedef struct {
    simd_float2 center, forward;
    float level, travelled;
} HPForecastPose;

static inline simd_float2 HPHullRight(simd_float2 f) {return (simd_float2){-f.y,f.x};}
static inline float HPHullSupport(simd_float2 axis,simd_float2 forward,simd_float2 half) {
    return fabsf(simd_dot(axis,forward))*half.y+fabsf(simd_dot(axis,HPHullRight(forward)))*half.x;
}
static inline bool HPClipLinear(float p,float v,float width,float *lo,float *hi) {
    if(fabsf(v)<1e-6f)return fabsf(p)<=width;
    float a=(-width-p)/v,b=(width-p)/v;
    *lo=fmaxf(*lo,fminf(a,b));*hi=fminf(*hi,fmaxf(a,b));
    return *lo<=*hi;
}
// Earliest fraction inside both swept projected support envelopes.
// The orientation interpolation is conservative: endpoint support plus the
// maximum interior arc displacement of a physical corner. Extra endpoint
// axes keep ordinary opposite lanes from looking like crossing hazards.
static inline float HPSweptHullContact(HPForecastPose a,HPForecastPose a1,simd_float2 ha,
                                      HPForecastPose b,HPForecastPose b1,simd_float2 hb) {
    if(!isfinite(a.level)||!isfinite(a1.level)||!isfinite(b.level)||!isfinite(b1.level))return INFINITY;
    float lo=0,hi=1,dy=b.level-a.level,dy1=b1.level-a1.level;
    if(!HPClipLinear(dy,dy1-dy,2.25f,&lo,&hi))return INFINITY;
    simd_float2 axes[]={a.forward,HPHullRight(a.forward),a1.forward,HPHullRight(a1.forward),
                       b.forward,HPHullRight(b.forward),b1.forward,HPHullRight(b1.forward)};
    float ea=.5f*simd_length(ha)*simd_length(a1.forward-a.forward);
    float eb=.5f*simd_length(hb)*simd_length(b1.forward-b.forward);
    simd_float2 offset=b.center-a.center,change=(b1.center-b.center)-(a1.center-a.center);
    for(int k=0;k<8;k++){
        simd_float2 axis=axes[k];
        float radius=fmaxf(HPHullSupport(axis,a.forward,ha),HPHullSupport(axis,a1.forward,ha))+ea+
                     fmaxf(HPHullSupport(axis,b.forward,hb),HPHullSupport(axis,b1.forward,hb))+eb;
        if(!HPClipLinear(simd_dot(offset,axis),simd_dot(change,axis),radius,&lo,&hi))return INFINITY;
    }
    return lo;
}
static inline bool HPForecastGeometrySelfCheck(void) {
    const simd_float2 h={.93f,2.441f};
    HPForecastPose a={{0,0},{0,1},0,0},a1={{0,10},{0,1},0,10};
    // Cross only during this continuous interval, not at either endpoint.
    HPForecastPose cross={{-7,5},{1,0},0,0},cross1={{7,5},{1,0},0,14};
    float t=HPSweptHullContact(a,a1,h,cross,cross1,h);
    if(!(t>.05f&&t<.95f))return false;
    // Own actual parallel opposing lane with 3.5m center separation.
    HPForecastPose parallel={{3.5f,10},{0,-1},0,0},parallel1={{3.5f,0},{0,-1},0,10};
    if(isfinite(HPSweptHullContact(a,a1,h,parallel,parallel1,h)))return false;
    cross.level=cross1.level=5.5f; // genuine overpass, not a brake target
    if(isfinite(HPSweptHullContact(a,a1,h,cross,cross1,h)))return false;
    // An ordinary stopped physical hull near the future centerline.
    HPForecastPose ahead={{0,9},{0,1},0,0};
    t=HPSweptHullContact(a,a1,h,ahead,ahead,h);
    if(fabsf(t-(9.f-2.f*h.y)/10.f)>.0001f)return false;
    // Same adjacent center as parallel, but actually rotated broadside.
    parallel.forward=parallel1.forward=(simd_float2){1,0};
    parallel.center=(simd_float2){2.8f,10};parallel1.center=(simd_float2){2.8f,0};
    return isfinite(HPSweptHullContact(a,a1,h,parallel,parallel1,h));
}
