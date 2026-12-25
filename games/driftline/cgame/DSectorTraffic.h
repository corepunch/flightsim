#pragma once
#import <simd/simd.h>
#import <math.h>
#include <stdbool.h>

static inline float DSectorClamp(float x,float a,float b){return fminf(b,fmaxf(a,x));}

// Sector-traffic collision primitives. Radii are existing game body bounds,
// not guessed render geometry. A starting overlap may move outward; touching
// tangent/outward is free, while an inward segment clips at first contact.
static inline bool DSectorSphereSweep(simd_float3 a,simd_float3 b,simd_float3 c,float radius,float *fraction,simd_float3 *normal){
    simd_float3 p=a-c,d=b-a;float aa=simd_length_squared(d),pp=simd_length_squared(p);
    if(!(radius>0)||aa<1.e-10f)return false;
    float rr=radius*radius,bb=simd_dot(p,d);
    if(pp<=rr+1.e-4f){
        if(pp<1.e-8f||bb>=-1.e-6f)return false;
        *fraction=0;*normal=simd_normalize(p);return true;
    }
    if(bb>=0)return false;
    float disc=bb*bb-aa*(pp-rr);
    if(disc<=1.e-8f)return false; // a tangent is not an entering contact
    float t=(-bb-sqrtf(disc))/aa;
    if(t<0||t>1)return false;
    *fraction=t;*normal=simd_normalize(p+d*t);return true;
}

static inline simd_float3 DSectorLimitSpeed(simd_float3 v,float cap){
    float length=simd_length(v);return length>cap&&length>.0001f?v*(cap/length):v;
}

// Project nearby actual neighbour positions and existing velocities only
// into the next short traffic interval. Prefer passing on each ship's own
// right in a head-on encounter; steer away from an already offset crossing.
// This is ordinary low-speed civilian/sector traffic avoidance, independent
// of combat, and the continuous contact sweep remains the final authority.
static inline simd_float3 DSectorAvoidance(simd_float3 p,simd_float3 desired,float radius,
                                            simd_float3 other,simd_float3 otherVelocity,float otherRadius,float maxSpeed){
    simd_float3 r=other-p;float distance=simd_length(r),limit=radius+otherRadius;
    if(distance>limit+2.0f*(maxSpeed+simd_length(otherVelocity))+16.f||distance<.0001f)return 0;
    simd_float3 outward=-r/distance;
    float near=DSectorClamp((limit+8.f-distance)/8.f,0.f,1.f);
    simd_float3 correction=outward*(maxSpeed*.60f*near);
    float speed=simd_length(desired);if(speed<.01f)return correction;
    simd_float3 relative=desired-otherVelocity;float vv=simd_length_squared(relative);
    if(vv<.001f)return correction;
    float t=DSectorClamp(simd_dot(r,relative)/vv,0.f,2.f);
    float miss=simd_length(r-relative*t);
    if(t>.01f&&miss<limit+12.f){
        simd_float3 right=simd_cross(simd_normalize(desired),(simd_float3){0,1,0});
        if(simd_length_squared(right)<.001f)right=simd_cross(simd_normalize(desired),(simd_float3){0,0,1});
        right=simd_normalize(right);
        float offset=simd_dot(r,right);
        if(fabsf(offset)>limit*.22f&&offset>0)right=-right;
        float strength=DSectorClamp((limit+12.f-miss)/fmaxf(limit,1.f),0.f,1.f);
        correction+=right*(maxSpeed*.85f*strength);
    }
    return correction;
}

// A moving patrol can hold a physical separation and share the other ship's
// broad motion. Use the existing authored chase speed, not an instant jump.
static inline simd_float3 DSectorPatrolVelocity(simd_float3 p,float radius,simd_float3 q,simd_float3 motion,float targetRadius,float chase){
    simd_float3 d=q-p;float dist=simd_length(d);
    if(dist<.0001f)return 0;
    simd_float3 toward=d/dist;float stay=radius+targetRadius+16.f;
    if(dist>stay+50.f)return toward*chase;
    float radial=DSectorClamp((dist-stay)*.85f,-chase,chase);
    return DSectorLimitSpeed(motion+toward*radial,chase);
}
