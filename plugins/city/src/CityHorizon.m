#import "City.h"

// A visual continuation of the actual finite city edge. Nothing here enters
// the terrain reader, playable frame, collision, routing or map chart.
typedef struct {
    simd_float3 point,normal;
    simd_float2 uv;
    simd_float4 color;
} LCBorderPoint;
typedef struct { LCBorderPoint a,b; NSInteger side,slot; } LCBorderEdge;
static const float rings[]={0,24,64,140,270,500,800,1200};

static simd_float2 BorderOut(simd_float3 p,simd_float2 low,simd_float2 high) {
    return (simd_float2){(p.x==high.x)-(p.x==low.x),(p.z==high.y)-(p.z==low.y)};
}
static NSInteger BorderSide(simd_float3 a,simd_float3 b,simd_float2 low,simd_float2 high) {
    if (a.x==b.x) {
        if (a.x==low.x) return 0;
        if (a.x==high.x) return 1;
    }
    if (a.z==b.z) {
        if (a.z==low.y) return 2;
        if (a.z==high.y) return 3;
    }
    return -1;
}
static float LandLift(simd_float2 world,float distance) {
    // Smooth broad hills, zero value and zero derivative on the surveyed
    // edge. The global coordinates are shared by all neighbouring tiles.
    float t=1-expf(-distance/190.f);
    float hills=16+9*sinf(world.x*.0061f+world.y*.0038f)+5*cosf(world.y*.0091f-world.x*.0022f);
    return t*t*hills;
}
static simd_float3 LandPoint(LCBorderPoint v,float distance,simd_float2 low,simd_float2 high) {
    simd_float2 p=LCXZ(v.point)+BorderOut(v.point,low,high)*distance;
    return (simd_float3){p.x,v.point.y+LandLift(p,distance),p.y};
}
static LCBorderPoint BorderVertex(const float *v,simd_float4 color) {
    return (LCBorderPoint){{v[0],v[1],v[2]},{v[3],v[4],v[5]},{v[6],v[7]},color};
}
static BOOL LandSlot(NSInteger slot) {
    // Base terrain top surfaces, not curb/retaining-wall geometry.
    switch (slot) {
        case 0:case 1:case 2:case 9:case 10:case 11:case 35:case 36:case 37:
        case 53:case 54:case 55:case 56:case 60:case 61:case 62:case 63:case 64:
        case 66:case 67:case 68:case 69:case 70:case LCMeshLawn:case LCMeshSand:
        case LCMeshBikeLane:return YES;
        default:return NO;
    }
}
static BOOL AxialUV(NSInteger slot) {
    return slot==1 || slot==9 || slot==10 || slot==54 || slot==LCMeshAsphaltLot ||
           slot==LCMeshBikeLane || LCTerrainRaised((uint8_t)slot);
}
static void LandVertex(LCMeshBatch *batch,LCBorderPoint v,simd_float3 normal,float distance,
                       NSInteger slot,simd_float2 low,simd_float2 high) {
    simd_float3 p=LandPoint(v,distance,low,high);
    float blend=simd_clamp(distance/64.f,0.f,1.f);
    simd_float3 n=simd_normalize(simd_mix(v.normal,normal,(simd_float3){blend,blend,blend}));
    simd_float2 uv=distance==0 ? v.uv : (AxialUV(slot) ? v.uv+(simd_float2){distance,0} : LCXZ(p));
    simd_float4 color=v.color;
    // Keep source road profile/sidewalk UV channels; fade only baked
    // near-city ambient visibility into the unoccluded surrounding land.
    color.r=v.color.r+(1-v.color.r)*blend;
    if (!AxialUV(slot)) color.g=color.b=color.r;
    [batch vertex:p normal:n uv:uv color:color];
}
static NSData *BorderKey(LCBorderPoint p,NSInteger side) {
    // Different raised curb and road heights need their own edge skirt.
    float value[]={p.point.x,p.point.y,p.point.z,(float)side};
    return [NSData dataWithBytes:value length:sizeof(value)];
}

LCMesh *LCLandHorizon(LCMesh *terrain,simd_float2 low,simd_float2 high) {
    const float *v=terrain.vertices.bytes;
    const simd_float4 *colors=terrain.colors.bytes;
    if (!v || !colors) return nil;
    NSMutableData *edges=[NSMutableData data];
    NSMutableDictionary<NSData *,NSNumber *> *ends=[NSMutableDictionary dictionary];
    for (LCMeshGroup *group in terrain.groups) {
        if (!LandSlot(group.slot)) continue;
        const uint32_t *ids=group.indices.bytes;
        for (NSUInteger i=0;i<group.indices.length/sizeof(*ids);i+=3) {
            LCBorderPoint p[3];
            for (int j=0;j<3;++j) p[j]=BorderVertex(v+8*ids[i+j],colors[ids[i+j]]);
            simd_float3 normal=simd_cross(p[1].point-p[0].point,p[2].point-p[0].point);
            if (fabsf(normal.y)<.05f*simd_length(normal)) continue;
            for (int j=0;j<3;++j) {
                LCBorderPoint a=p[j],b=p[(j+1)%3];
                NSInteger side=BorderSide(a.point,b.point,low,high);
                if (side<0 || simd_distance_squared(LCXZ(a.point),LCXZ(b.point))<.000001f) continue;
                LCBorderEdge e={a,b,side,group.slot};
                [edges appendBytes:&e length:sizeof(e)];
                for (int k=0;k<2;++k) {
                    NSData *key=BorderKey(k ? b:a,side);
                    ends[key]=@(ends[key].integerValue+1);
                }
            }
        }
    }
    if (!edges.length) return nil;
    LCMeshBatch *batch=[LCMeshBatch new];
    const LCBorderEdge *rows=edges.bytes;
    for (NSUInteger i=0;i<edges.length/sizeof(*rows);++i) {
        LCBorderEdge e=rows[i];
        for (NSUInteger ring=1;ring<sizeof(rings)/sizeof(*rings);++ring) {
            float a=rings[ring-1],b=rings[ring];
            simd_float3 p=LandPoint(e.a,a,low,high),q=LandPoint(e.b,a,low,high);
            simd_float3 r=LandPoint(e.a,b,low,high),s=LandPoint(e.b,b,low,high);
            simd_float3 n=simd_normalize(simd_cross(p-q,r-q));
            if (n.y<0) n=-n;
            // Match source triangle winding, then continue its outside strip.
            LandVertex(batch,e.b,n,a,e.slot,low,high);
            LandVertex(batch,e.a,n,a,e.slot,low,high);
            LandVertex(batch,e.a,n,b,e.slot,low,high);
            LandVertex(batch,e.b,n,b,e.slot,low,high);
            [batch quad:e.slot];
            // Close a dry/wet or tile-end gap. Internal coincident end caps
            // are hidden by the neighbouring strip; real coastline ends show
            // a photographed earth/gravel face, not sky below the ground.
            for (int j=0;j<2;++j) {
                LCBorderPoint v=j ? e.b:e.a;
                if (ends[BorderKey(v,e.side)].integerValue!=1) continue;
                simd_float3 start=j?q:p,end=j?s:r;
                simd_float3 floorA={start.x,-.06f,start.z},floorB={end.x,-.06f,end.z};
                if (start.y<-.05f && end.y<-.05f) continue;
                simd_float3 direction=simd_normalize(end-start);
                simd_float3 side=simd_normalize(simd_cross(direction,(simd_float3){0,1,0}))*(j ? 1.f:-1.f);
                simd_float3 corner[]={floorA,floorB,end,start};
                if (!j) { corner[0]=floorB;corner[1]=floorA;corner[2]=start;corner[3]=end; }
                for (int k=0;k<4;++k)
                    [batch vertex:corner[k] normal:side uv:(simd_float2){simd_dot(LCXZ(corner[k]),LCXZ(direction)),corner[k].y} light:.85f];
                [batch quad:LCMeshSoil];
            }
        }
    }
    return batch.mesh;
}
