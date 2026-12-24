#pragma once
#import <simd/simd.h>
#import "Shared.h"
// All coordinates of the present sidecar ABI are station-local metres, Y up. Gate
// depth is bounded by the two authored approach anchors, not the station sphere.
typedef struct {simd_float3 center,right,up,out;float width,height,inside,outside; BOOL valid;} DGate;
static inline DGate DGateRead(NSDictionary *row) {
    DGate g={0}; if(![row[@"space"] isEqual:@"stationLocalMetresYUp"])return g;
    NSArray *keys=@[@"center",@"min",@"max",@"interior",@"exterior",@"outward"];
    for(NSString *k in keys){NSArray *v=row[k];if(![v isKindOfClass:NSArray.class] || v.count!=3)return g;
        for(id n in v)if(![n isKindOfClass:NSNumber.class] || !isfinite([n floatValue]))return g;}
    g.center=JSONVec3(row,@"center",0);g.out=JSONVec3(row,@"outward",0);g.up=(simd_float3){0,1,0};
    if(fabsf(g.out.y)>.0001f || fabsf(simd_length(g.out)-1)>.0001f)return g;
    g.right=simd_normalize(simd_cross(g.out,g.up));
    simd_float3 lo=JSONVec3(row,@"min",0),hi=JSONVec3(row,@"max",0);
    if(simd_distance((lo+hi)*.5f,g.center)>.005f)return g;
    g.width=fabsf(simd_dot(hi-lo,g.right))*.5f;g.height=(hi.y-lo.y)*.5f;
    g.inside=simd_dot(JSONVec3(row,@"interior",0)-g.center,g.out);
    g.outside=simd_dot(JSONVec3(row,@"exterior",0)-g.center,g.out);
    g.valid=g.width>0 && g.height>0 && g.inside<0 && g.outside>0;return g;
}
static inline BOOL DGateContains(DGate g,simd_float3 p,simd_float3 mins,simd_float3 maxs) {
    if(!g.valid)return NO;
    simd_float3 c=p-g.center;float s=simd_dot(c,g.out);
    if(s<g.inside || s>g.outside)return NO;
    simd_float3 h=(maxs-mins)*.5f; c+=(maxs+mins)*.5f;
    return fabsf(simd_dot(c,g.right))+simd_dot(h,simd_abs(g.right))<=g.width
        && fabsf(c.y)+h.y<=g.height;
}
static inline void DRotatedHull(simd_float3 lo,simd_float3 hi,simd_quatf q,simd_float3 *mins,simd_float3 *maxs){
    simd_float3 center=simd_act(q,(hi+lo)*.5f),half=(hi-lo)*.5f;
    simd_float3x3 R=simd_matrix3x3(q);
    simd_float3 span=simd_abs(R.columns[0])*half.x+simd_abs(R.columns[1])*half.y+simd_abs(R.columns[2])*half.z;
    *mins=center-span;*maxs=center+span;
}
// Sweep only the finite station patch, clipping the centre segment at the two
// authored ends. The surrounding sky seal is not a deep-space collision shell.
static inline BOOL DGateSegment(DGate g,simd_float3 a,simd_float3 b,float padding,float *first,float *last){
    if(!g.valid)return NO;
    simd_float3 aa=a-g.center, bb=b-g.center;
    float p[3]={simd_dot(aa,g.right),aa.y,simd_dot(aa,g.out)};
    float q[3]={simd_dot(bb,g.right),bb.y,simd_dot(bb,g.out)};
    float lo[3]={-g.width-padding,-g.height-padding,g.inside};
    float hi[3]={g.width+padding,g.height+padding,g.outside};
    float f=0,l=1;
    for(int i=0;i<3;i++){float d=q[i]-p[i];if(fabsf(d)<1e-6f){
        if(p[i]<lo[i]||p[i]>hi[i])return NO;
    }else{float x=(lo[i]-p[i])/d,y=(hi[i]-p[i])/d;
        f=fmaxf(f,fminf(x,y));l=fminf(l,fmaxf(x,y));if(f>l)return NO;}}
    *first=f;*last=l;return YES;
}
