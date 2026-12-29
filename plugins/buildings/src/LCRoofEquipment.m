#import "LCBuilding.h"

// Equipment sits on the real triangulated regional roof, including roofs
// partitioned around courtyards. Do not treat the building AABB as a roof.
static float Cross2(vector_float2 a,vector_float2 b) { return a.x*b.y-a.y*b.x; }
static float CoveredArea(LCRegionalBuilding *plan,vector_float2 center,vector_float2 axis,vector_float2 half) {
    const vector_float2 *points=plan.outline.bytes;
    const uint16_t *idx=plan.roof.bytes;
    vector_float2 side=LC2(-axis.y,axis.x);
    float total=0;
    for (NSUInteger i=0;i+2<plan.roof.length/sizeof(*idx);i+=3) {
        vector_float2 ring[8],next[8]; int count=3;
        for (int j=0;j<3;j++) {
            vector_float2 p=points[idx[i+j]]-center;
            ring[j]=LC2(simd_dot(p,axis),simd_dot(p,side));
        }
        for (int dim=0;dim<2 && count>=3;dim++) for (int sign=-1;sign<=1;sign+=2) {
            int n=0; vector_float2 a=ring[count-1];
            for (int j=0;j<count;j++) {
                vector_float2 b=ring[j]; float da=sign*a[dim]-half[dim],db=sign*b[dim]-half[dim];
                if ((da<0 && db>0)||(da>0 && db<0)) next[n++]=a+(b-a)*da/(da-db);
                if (db<=0) next[n++]=b;
                a=b;
            }
            count=n; memcpy(ring,next,n*sizeof(*ring));
            if(count<3)break;
        }
        float area=0;
        for(int j=2;j<count;j++)area+=Cross2(ring[j-1]-ring[0],ring[j]-ring[0]);
        total+=fabsf(area)*.5f;
    }
    return total;
}

static float SegmentDistance(vector_float2 p,vector_float2 a,vector_float2 b) {
    vector_float2 ab=b-a; float s=simd_length_squared(ab);
    return simd_distance(p,a+ab*(s>.00001f?LCClamp(simd_dot(p-a,ab)/s,0,1):0));
}

BOOL LCRoofEquipmentFits(LCRegionalBuilding *plan,LCRoofDevice device) {
    vector_float2 pad=device.half+LC2(.65f,.65f);
    float area=pad.x*pad.y*4;
    if (fabsf(CoveredArea(plan,device.center,device.axis,pad)-area)>.002f) return NO;
    float radius=simd_length(pad);
    for (LCBuildingWall *w in plan.walls) {
        if(w.top>plan.top+.05f && SegmentDistance(device.center,w.start,w.start+w.along*w.width)<radius+.15f)return NO;
        if(w.top!=plan.top || !w.front.hasCore)continue;
        vector_float2 core=w.front.core;
        vector_float2 inward=LC2(-w.along.y,w.along.x);
        vector_float2 p=w.start+w.along*((core.x+core.y)*.5f)+inward*1.1f;
        if(simd_distance(p,device.center)<radius+hypotf((core.y-core.x)*.5f+.18f,1.1f)+.25f)return NO;
    }
    return YES;
}

static float Unit(uint32_t *state) {
    *state=LCFacadeMix(*state+0x9e3779b9u);return (*state&0xffff)/65535.f;
}

NSData *LCRoofEquipmentPlan(LCRegionalBuilding *plan) {
    if(plan.open || plan.roofDetails.vertices.length || LCDetachedUse(plan.use) || (plan.floors<2 && plan.style!=LCBuildingStyleFactory) ||
       plan.use==LCBuildingUseShelter || plan.use==LCBuildingUseFuel || plan.use==LCBuildingUseGarage ||
       plan.use==LCBuildingUseSkybridge || plan.use==LCBuildingUseHotel)return NSData.data;
    vector_float2 axis=LC2(1,0);
    float longest=0;
    // Catalogue plates supply their own local palette. Only regional walls
    // can anchor equipment that uses the city's metal, grille and timber slots.
    for(LCBuildingWall *w in plan.walls)if(!w.plate && w.top==plan.top && w.width>longest){longest=w.width;axis=w.along;}
    if(longest<5)return NSData.data;
    vector_float2 side=LC2(-axis.y,axis.x),min=LC2(INFINITY,INFINITY),max=-min;
    const vector_float2 *points=plan.outline.bytes;
    for(NSUInteger i=0;i<plan.outline.length/sizeof(*points);i++) {
        vector_float2 p=LC2(simd_dot(points[i],axis),simd_dot(points[i],side));
        min=simd_min(min,p);max=simd_max(max,p);
    }
    vector_float2 extent=max-min;
    if(extent.x<4 || extent.y<4 || (plan.floors<2 && extent.x*extent.y<60))return NSData.data;
    uint32_t state=LCFacadeMix(plan.seed^0x322c75u);
    // Larger retail/industrial buildings favor air handlers. Residential
    // mid-rises sometimes have a recognizable raised rooftop water tank.
    float chance=plan.use==LCBuildingUseRetail?.86f:plan.style==LCBuildingStyleFactory?.80f:.64f;
    if(Unit(&state)>chance)return NSData.data;
    float area=extent.x*extent.y;
    int count=area>240 && Unit(&state)<.65f?2:1;
    LCRoofDevice fitted[2];int placed=0;
    for(int i=0;i<count;i++) {
        float choice=Unit(&state);
        LCRoofDevice device={.axis=axis,.kind=(plan.floors>=4 && choice<.18f && !i)?LCRoofTank:choice<.44f?LCRoofVent:LCRoofAirHandler};
        if(device.kind==LCRoofTank)device.half=LC2(1.45f,1.45f);
        else if(device.kind==LCRoofAirHandler)device.half=LC2(1.05f,.64f);
        else device.half=LC2(.46f,.46f);
        for(int j=0;j<12;j++) {
            float x=Unit(&state),z=Unit(&state);
            vector_float2 q=min+extent*LC2(.18f+.64f*x,.18f+.64f*z);
            device.center=axis*q.x+side*q.y;
            if(!LCRoofEquipmentFits(plan,device))continue;
            BOOL clear=YES;
            for(int k=0;k<placed;k++) if(simd_distance(device.center,fitted[k].center)<simd_length(device.half)+simd_length(fitted[k].half)+1.2f)clear=NO;
            if(!clear)continue;
            fitted[placed++]=device;break;
        }
    }
    return [NSData dataWithBytes:fitted length:placed*sizeof(*fitted)];
}

static vector_float3 World(LCRoofDevice d,vector_float3 p) {
    vector_float2 side=LC2(-d.axis.y,d.axis.x),q=d.center+d.axis*p.x+side*p.z;
    return LC3(q.x,p.y,q.y);
}
static vector_float3 Normal(LCRoofDevice d,vector_float3 p) {
    vector_float2 side=LC2(-d.axis.y,d.axis.x),q=d.axis*p.x+side*p.z;
    return LC3(q.x,p.y,q.y);
}
static void Face(LCMeshBatch *batch,LCRoofDevice d,const vector_float3 p[4],vector_float3 n,NSInteger mat,float u,float v,float light) {
    vector_float2 uv[]={LC2(0,0),LC2(0,v),LC2(u,v),LC2(u,0)};
    // Callers supply outward normal; guard against accidental reversed face
    // whenever a model recipe changes corner order.
    BOOL reverse=simd_dot(simd_cross(p[1]-p[0],p[2]-p[0]),n)<0;
    for(int i=0;i<4;i++){int j=reverse?3-i:i;[batch vertex:World(d,p[j]) normal:Normal(d,n) uv:uv[j] light:light];}
    [batch quad:mat];
}
static void Box(LCMeshBatch *batch,LCRoofDevice d,vector_float3 l,vector_float3 h,NSInteger mat,NSInteger grille) {
    vector_float3 p[]={LC3(l.x,l.y,l.z),LC3(h.x,l.y,l.z),LC3(h.x,l.y,h.z),LC3(l.x,l.y,h.z),
                       LC3(l.x,h.y,l.z),LC3(h.x,h.y,l.z),LC3(h.x,h.y,h.z),LC3(l.x,h.y,h.z)};
    const int faces[][4]={{0,4,5,1},{1,5,6,2},{2,6,7,3},{3,7,4,0},{4,7,6,5},{0,1,2,3}};
    vector_float3 normals[]={LC3(0,0,-1),LC3(1,0,0),LC3(0,0,1),LC3(-1,0,0),LC3(0,1,0),LC3(0,-1,0)};
    for(int i=0;i<6;i++) {
        vector_float3 q[4];for(int j=0;j<4;j++)q[j]=p[faces[i][j]];
        float u=simd_distance(q[0],q[3]),v=simd_distance(q[0],q[1]);
        Face(batch,d,q,normals[i],grille>=0 && i==0?grille:mat,u,v,i==4?1:i==5?.56f:.86f);
    }
}
static void Drum(LCMeshBatch *batch,LCRoofDevice d,float low,float high,float radius,float topRadius,int sides,NSInteger mat,BOOL cap) {
    for(int i=0;i<sides;i++) {
        float a=(float)i*2*M_PI/sides,b=(float)(i+1)*2*M_PI/sides;
        vector_float3 p[]={LC3(cosf(a)*radius,low,sinf(a)*radius),LC3(cosf(a)*topRadius,high,sinf(a)*topRadius),
                          LC3(cosf(b)*topRadius,high,sinf(b)*topRadius),LC3(cosf(b)*radius,low,sinf(b)*radius)};
        vector_float3 n=simd_normalize(LC3(cosf((a+b)*.5f),(radius-topRadius)/fmaxf(.001f,high-low),sinf((a+b)*.5f)));
        Face(batch,d,p,n,mat,2*M_PI*radius/sides,high-low,.92f);
    }
    if(cap)for(int i=0;i<sides;i++) {
        float a=(float)i*2*M_PI/sides,b=(float)(i+1)*2*M_PI/sides;
        vector_float3 p[]={LC3(0,high,0),LC3(cosf(b)*topRadius,high,sinf(b)*topRadius),LC3(cosf(a)*topRadius,high,sinf(a)*topRadius)};
        for(int j=0;j<3;j++) [batch vertex:World(d,p[j]) normal:LC3(0,1,0) uv:p[j].xz light:1];
        [batch triangle:mat];
    }
}

void LCRoofEquipmentDraw(LCMeshBatch *batch,LCRegionalBuilding *plan,LCBuildingDetail detail) {
    NSData *data=LCRoofEquipmentPlan(plan);const LCRoofDevice *devices=data.bytes;
    for(NSUInteger i=0;i<data.length/sizeof(*devices);i++) {
        LCRoofDevice d=devices[i];float y=plan.top;
        BOOL near=detail==LCBuildingDetailClose;
        // Existing shared CC0 galvanized/photo metal, concrete, shutter
        // and timber. All opaque faces are photo textured.
        if(d.kind==LCRoofAirHandler) {
            if(detail==LCBuildingDetailSkyline)continue;
            Box(batch,d,LC3(-.9f,y,-.55f),LC3(.9f,y+.14f,.55f),8,-1);
            Box(batch,d,LC3(-1.05f,y+.14f,-.64f),LC3(1.05f,y+1.02f,.64f),11,32);
            if(near) {
                Box(batch,d,LC3(-1.08f,y+.20f,-.67f),LC3(1.08f,y+.30f,-.64f),LCMeshGuardCap,-1);
                Box(batch,d,LC3(-1.08f,y+.90f,-.67f),LC3(1.08f,y+1.00f,-.64f),LCMeshGuardCap,-1);
                // A short raised vent, not a black decal on the flat box.
                Drum(batch,d,y+1.02f,y+1.15f,.34f,.34f,8,LCMeshGuardCap,YES);
            }
        } else if(d.kind==LCRoofVent) {
            if(detail==LCBuildingDetailSkyline)continue;
            Box(batch,d,LC3(-.46f,y,-.46f),LC3(.46f,y+.13f,.46f),8,-1);
            Box(batch,d,LC3(-.31f,y+.13f,-.31f),LC3(.31f,y+.78f,.31f),11,32);
            Box(batch,d,LC3(-.45f,y+.78f,-.45f),LC3(.45f,y+.88f,.45f),LCMeshGuardCap,-1);
        } else {
            int sides=near?12:8;
            float bottom=y+.94f,top=y+2.35f;
            // Four supports, footings; silhouette retained at skyline LOD.
            for(int x=-1;x<=1;x+=2)for(int z=-1;z<=1;z+=2) {
                float a=x*.78f,b=z*.78f;
                Box(batch,d,LC3(a-.13f,y,b-.13f),LC3(a+.13f,bottom,b+.13f),LCMeshGuardCap,-1);
            }
            Drum(batch,d,bottom,top,1.25f,1.25f,sides,LCMeshWoodWalk,NO);
            for(int j=0;j<sides;j++) {
                float a=j*2*M_PI/sides,b=(j+1)*2*M_PI/sides;
                vector_float3 p[]={LC3(0,bottom,0),LC3(cosf(a)*1.25f,bottom,sinf(a)*1.25f),LC3(cosf(b)*1.25f,bottom,sinf(b)*1.25f)};
                for(int k=0;k<3;k++) [batch vertex:World(d,p[k]) normal:LC3(0,-1,0) uv:p[k].xz light:.58f];
                [batch triangle:LCMeshWoodWalk];
            }
            if(near)for(int j=0;j<2;j++) {
                float level=bottom+.18f+j*1.05f;
                Drum(batch,d,level,level+.085f,1.28f,1.28f,sides,LCMeshGuardCap,NO);
            }
            Drum(batch,d,top,top+.48f,1.32f,.11f,sides,11,YES);
        }
    }
}
