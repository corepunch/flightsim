#pragma once
#import <simd/simd.h>
#import <Foundation/Foundation.h>
#import <math.h>

// Both native character hulls use a .32m horizontal footprint. Keep a small
// shared 6cm social/animation clearance, without extending contact to another
// floor. These are ordinary upright walking bodies, not large craft boxes.
static const float DHumanPairGap=.70f;
static const float DHumanCrewGap=.72f;
static const float DHumanFeet=.06f;
static const float DHumanHeight=1.65f;

static inline BOOL DHumanHeightOverlap(float aY,float bY){
    return aY+DHumanHeight>bY+DHumanFeet&&bY+DHumanHeight>aY+DHumanFeet;
}

// Continuous horizontal disc sweep plus actual vertical overlap. The result
// is a fraction of the already collision-validated BSP walking segment. It
// supplies the contact tangent plane for the same slide loop as parked ships.
static inline BOOL DHumanContact(simd_float3 a,simd_float3 b,float minY,float maxY,
                                  simd_float3 other,float gap,float *fraction,simd_float3 *normal){
    simd_float3 delta=b-a;
    float bottom=other.y+DHumanFeet-maxY,top=other.y+DHumanHeight-minY;
    float v0=0,v1=1;
    if(fabsf(delta.y)<1e-8f){if(a.y<=bottom||a.y>=top)return NO;}
    else{float t0=(bottom-a.y)/delta.y,t1=(top-a.y)/delta.y;
        v0=fmaxf(0,fminf(t0,t1));v1=fminf(1,fmaxf(t0,t1));if(v0>v1)return NO;}
    simd_float2 offset={a.x-other.x,a.z-other.z},motion={delta.x,delta.z};
    float A=simd_length_squared(motion),B=simd_dot(offset,motion),C=simd_length_squared(offset)-gap*gap;
    BOOL insideY=a.y>bottom&&a.y<top;
    simd_float3 verticalNormal={0,delta.y>0?-1:1,0};
    if(A<1e-12f){
        // Normal grounded walking has horizontal motion, but the reusable
        // swept cylinder also handles a vertical entry (e.g. a future lift).
        if(C>=0||fabsf(delta.y)<1e-8f||v1<=0)return NO;
        if(insideY){float side=a.y-(bottom+top)*.5f;if(fabsf(side)<1e-5f||side*delta.y>=0)return NO;}
        if(fraction)*fraction=v0;if(normal)*normal=verticalNormal;return YES;
    }
    if(C<0&&insideY){
        // If a legacy spawn already overlaps, allow ordinary outward motion.
        // Never teleport a person or perpetually trap an existing overlap.
        if(B>=0)return NO;
        float m=simd_length(offset);simd_float2 unit=m>1e-6f?offset/m:-simd_normalize(motion);
        if(fraction)*fraction=0;if(normal)*normal=(simd_float3){unit.x,0,unit.y};return YES;
    }
    float disc=B*B-A*C;if(disc<0)return NO;
    float root=sqrtf(disc),horizontalEnter=(-B-root)/A,enter=fmaxf(v0,horizontalEnter),leave=fminf(v1,(-B+root)/A);
    if(enter>leave||leave<=0||enter>1)return NO;
    if(!insideY&&fabsf(delta.y)>1e-8f&&v0>horizontalEnter){if(fraction)*fraction=enter;if(normal)*normal=verticalNormal;return YES;}
    simd_float2 surface=offset+motion*enter;float m=simd_length(surface);
    simd_float2 unit=m>1e-6f?surface/m:-simd_normalize(motion);
    if(enter<=1e-7f&&simd_dot(motion,unit)>=0)return NO;
    if(fraction)*fraction=enter;if(normal)*normal=(simd_float3){unit.x,0,unit.y};return YES;
}
