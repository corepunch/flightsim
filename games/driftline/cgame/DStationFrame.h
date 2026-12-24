#pragma once
#import "DGate.h"
// A single rigid transform for models, BSP traces, flight cameras and approach
// anchors. The sidecar stays in its own metres/Y-up space, not sector coordinates.
typedef struct {simd_float3 origin;simd_quatf attitude;BOOL valid;} DStationFrame;
static inline DStationFrame DReadFrame(NSDictionary *record,NSString *asset,simd_float3 position){
    DStationFrame f={0};id offset=record[@"offset"],angle=record[@"yaw"];
    if(![record[@"asset"] isEqual:asset] || ![offset isKindOfClass:NSArray.class] || [offset count]!=3
       || ![angle isKindOfClass:NSNumber.class] || !isfinite([angle floatValue]))return f;
    for(id n in offset)if(![n isKindOfClass:NSNumber.class] || !isfinite([n floatValue]))return f;
    f.origin=position+JSONVec3(record,@"offset",0);
    f.attitude=simd_quaternion([angle floatValue]*(float)M_PI/180.f,(simd_float3){0,1,0});f.valid=YES;return f;
}
static inline simd_float3 DSectorPoint(DStationFrame f,simd_float3 p){return f.origin+simd_act(f.attitude,p);}
static inline simd_float3 DLocalPoint(DStationFrame f,simd_float3 p){return simd_act(simd_inverse(f.attitude),p-f.origin);}
static inline simd_float4x4 DFrameMatrix(DStationFrame f){simd_float4x4 m=simd_matrix4x4(f.attitude);m.columns[3]=simd_make_float4(f.origin,1);return m;}

// Earliest contact of a spherical sector body with a finite station-local box.
// On intervals between the six slab crossings, squared distance to the box
// is a quadratic. A miss beside a rounded corner is deliberately not a hit.
static inline BOOL DLargeContact(simd_float3 a,simd_float3 b,simd_float3 lo,simd_float3 hi,float radius,float *hitT,simd_float3 *normal){
    simd_float3 v=b-a;
    if(simd_any(simd_min(a,b)-radius>hi)||simd_any(simd_max(a,b)+radius<lo))return NO;
    float ts[8]={0,1};int n=2;
    for(int k=0;k<3;k++)if(fabsf(v[k])>1e-7f)for(int e=0;e<2;e++){
        float t=((e?hi[k]:lo[k])-a[k])/v[k];if(t>0&&t<1)ts[n++]=t;}
    for(int i=1;i<n;i++){float q=ts[i];int j=i;while(j&&ts[j-1]>q){ts[j]=ts[j-1];j--;}ts[j]=q;}
    for(int i=0;i<n-1;i++){float t0=ts[i],end=ts[i+1];if(end<=t0)continue;
        simd_float3 x=a+v*t0,m=a+v*((t0+end)*.5f),q=0,w=0;
        for(int k=0;k<3;k++)if(m[k]<lo[k]||m[k]>hi[k]){q[k]=x[k]-(m[k]<lo[k]?lo[k]:hi[k]);w[k]=v[k];}
        float c=simd_length_squared(q)-radius*radius,A=simd_length_squared(w),B=simd_dot(q,w),t=t0;
        if(c>.00001f){float disc=B*B-A*c;if(A<1e-10f||B>=0||disc<0)continue;
            t+=c/(-B+sqrtf(disc));if(t>end+1.e-6f)continue;}
        simd_float3 pos=a+v*t,d=pos-simd_clamp(pos,lo,hi);float len=simd_length(d);
        if(len<=1e-6f)continue;
        *normal=d/len;if(simd_dot(v,*normal)>=-1e-6f)continue;
        *hitT=clampf(t,0,1);return YES;
    }
    return NO;
}
