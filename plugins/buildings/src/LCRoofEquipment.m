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
    if(!isfinite(device.center.x)||!isfinite(device.center.y)||!isfinite(device.half.x)||!isfinite(device.half.y)||
       device.half.x<=0 || device.half.y<=0 || !isfinite(device.axis.x)||!isfinite(device.axis.y)||
       fabsf(simd_length_squared(device.axis)-1)>.001f)return NO;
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

// A gravity tank belongs on older multi-tenant stock rather than being an
// interchangeable alternative to an air conditioner on any four-storey roof.
// A retail flat can need a unit even when there is no second storey.
typedef struct { float equipped,airHandler,waterTank; } LCRoofService;
static LCRoofService ServiceFor(LCRegionalBuilding *p) {
    // Landmark roofs are explicitly composed as occupied setbacks, belfries
    // and mansards. Do not scatter generic rooftop plant into those volumes.
    if(p.style>=LCBuildingStyleArtDeco || p.suppliesRoofEquipment || p.open || p.roofDetails.vertices.length ||
       p.roofDetails.finish==LCBuildingRoofGlass || p.roofDetails.finish==LCBuildingRoofPlanted)return (LCRoofService){};
    switch(p.use) {
        case LCBuildingUseApartments: return (LCRoofService){.70f,.36f,p.floors>=4 && p.style==LCBuildingStyleTenement?.38f:0};
        case LCBuildingUseHotel: return (LCRoofService){.92f,1,0};
        case LCBuildingUseRetail: return (LCRoofService){.86f,.76f,p.floors>=4 && p.usesHistoricBrick?.25f:0};
        case LCBuildingUseEnclosed:
            if(p.style==LCBuildingStyleFactory)return (LCRoofService){.80f,.63f,0};
            if(p.floors>=2 && (p.style==LCBuildingStyleOffice || p.style==LCBuildingStyleModern))return (LCRoofService){.85f,.86f,0};
            break;
        default: break;
    }
    return (LCRoofService){};
}

static float DeckArea(LCRegionalBuilding *plan) {
    const vector_float2 *p=plan.outline.bytes;const uint16_t *idx=plan.roof.bytes;float area=0;
    for(NSUInteger i=0;i+2<plan.roof.length/sizeof(*idx);i+=3)
        area+=.5f*fabsf(Cross2(p[idx[i+1]]-p[idx[i]],p[idx[i+2]]-p[idx[i]]));
    return area;
}

// Find a service bay against a real exterior wall, not a random point inside
// the bounding box. Keep the raised tank close to two non-parallel walls: the
// survey has no hidden structural beam data, so never guess a mid-span support.
static BOOL CornerBay(LCRegionalBuilding *plan,LCBuildingWall *wall,LCRoofDevice device) {
    for(LCBuildingWall *w in plan.walls) if(w!=wall && w.top==plan.top &&
        fabsf(simd_dot(wall.along,w.along))<.55f && SegmentDistance(device.center,w.start,w.start+w.along*w.width)<3.15f)return YES;
    return NO;
}
static BOOL Place(LCRegionalBuilding *plan,LCRoofDevice *device,const LCRoofDevice *previous,int count,uint32_t seed) {
    LCRoofDevice d=*device;float best=INFINITY;
    for(LCBuildingWall *wall in plan.walls) {
        if(wall.top!=plan.top || wall.width<2*(d.half.x+.80f))continue;
        d.axis=wall.along;vector_float2 inward=LC2(-d.axis.y,d.axis.x);
        uint32_t state=LCFacadeMix(seed^(uint32_t)(int32_t)lroundf(wall.start.x*16)*0x85ebca6bu^
                                   (uint32_t)(int32_t)lroundf(wall.start.y*16)*0xc2b2ae35u);
        float end=d.half.x+.9f,span=wall.width-2*end;
        for(int j=0;j<2 && span>=0;j++) {
            float bay=d.kind==LCRoofTank ? (j?1:0) : .22f+.55f*j+.035f*(Unit(&state)-.5f);
            float inset=d.half.y+.93f+.20f*Unit(&state);
            d.center=wall.start+d.axis*(end+span*bay)+inward*inset;
            // Prefer plant near utility/rear walls, leaving street fronts free
            // when a screened bay offers the same coverage. Devices serving
            // the same building follow the same service side where they fit.
            float score=(wall.serviceWall?0:wall.utilityWall?1:!wall.streetFront?2:4)+Unit(&state)*.8f;
            if(count)score+=fminf(.9f,.015f*simd_distance(previous[0].center,d.center));
            if(score>=best || (d.kind==LCRoofTank && !CornerBay(plan,wall,d)))continue;
            BOOL clear=YES;
            for(int k=0;k<count;k++)if(simd_distance(d.center,previous[k].center)<simd_length(d.half)+simd_length(previous[k].half)+1.2f)clear=NO;
            if(!clear || !LCRoofEquipmentFits(plan,d))continue;
            best=score;*device=d;
        }
    }
    return isfinite(best);
}

NSData *LCRoofEquipmentPlan(LCRegionalBuilding *plan) {
    LCRoofService service=ServiceFor(plan); if(!service.equipped)return NSData.data;
    uint32_t state=LCFacadeMix(plan.seed^0x322c75u);
    if(Unit(&state)>service.equipped)return NSData.data;
    float area=DeckArea(plan);
    if(area<(plan.floors<2?60:25))return NSData.data;
    int count=area>240 && Unit(&state)<.65f?2:1,placed=0;
    LCRoofDevice fitted[2]={};
    for(int i=0;i<count;i++) {
        float usage=Unit(&state),choice=Unit(&state);
        LCRoofDevice d={.kind=(!i && usage<service.waterTank)?LCRoofTank:choice<service.airHandler?LCRoofAirHandler:LCRoofVent};
        d.half=d.kind==LCRoofTank?LC2(1.45f,1.45f):d.kind==LCRoofAirHandler?LC2(1.10f,.69f):LC2(.46f,.46f);
        if(Place(plan,&d,fitted,placed,state))fitted[placed++]=d;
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
static void FaceUV(LCMeshBatch *batch,LCRoofDevice d,const vector_float3 p[4],vector_float3 n,NSInteger mat,const vector_float2 uv[4],float light) {
    // Callers supply outward normal; guard against accidental reversed face
    // whenever a model recipe changes corner order.
    BOOL reverse=simd_dot(simd_cross(p[1]-p[0],p[2]-p[0]),n)<0;
    for(int i=0;i<4;i++){int j=reverse?3-i:i;[batch vertex:World(d,p[j]) normal:Normal(d,n) uv:uv[j] light:light];}
    [batch quad:mat];
}
static void Face(LCMeshBatch *batch,LCRoofDevice d,const vector_float3 p[4],vector_float3 n,NSInteger mat,float u,float v,float light) {
    vector_float2 uv[]={LC2(0,0),LC2(0,v),LC2(u,v),LC2(u,0)};
    FaceUV(batch,d,p,n,mat,uv,light);
}
static void BoxShell(LCMeshBatch *batch,LCRoofDevice d,vector_float3 l,vector_float3 h,NSInteger mat,NSInteger grille,unsigned mask) {
    vector_float3 p[]={LC3(l.x,l.y,l.z),LC3(h.x,l.y,l.z),LC3(h.x,l.y,h.z),LC3(l.x,l.y,h.z),
                       LC3(l.x,h.y,l.z),LC3(h.x,h.y,l.z),LC3(h.x,h.y,h.z),LC3(l.x,h.y,h.z)};
    const int faces[][4]={{0,4,5,1},{1,5,6,2},{2,6,7,3},{3,7,4,0},{4,7,6,5},{0,1,2,3}};
    vector_float3 normals[]={LC3(0,0,-1),LC3(1,0,0),LC3(0,0,1),LC3(-1,0,0),LC3(0,1,0),LC3(0,-1,0)};
    for(int i=0;i<6;i++) if(mask & (1u<<i)) {
        vector_float3 q[4];for(int j=0;j<4;j++)q[j]=p[faces[i][j]];
        float u=simd_distance(q[0],q[3]),v=simd_distance(q[0],q[1]);
        Face(batch,d,q,normals[i],grille>=0 && i==0?grille:mat,u,v,i==4?1:i==5?.56f:.86f);
    }
}
static void Box(LCMeshBatch *batch,LCRoofDevice d,vector_float3 l,vector_float3 h,NSInteger mat,NSInteger grille) {
    BoxShell(batch,d,l,h,mat,grille,0x3f);
}
static void Curb(LCMeshBatch *batch,LCRoofDevice d,vector_float3 l,vector_float3 h) {
    // The deck is the bottom face; do not emit coplanar underside triangles.
    BoxShell(batch,d,l,h,8,-1,0x1f);
}
static void Drum(LCMeshBatch *batch,LCRoofDevice d,float low,float high,float radius,float topRadius,int sides,NSInteger mat,BOOL cap) {
    for(int i=0;i<sides;i++) {
        float a=(float)i*2*M_PI/sides,b=(float)(i+1)*2*M_PI/sides;
        vector_float3 p[]={LC3(cosf(a)*radius,low,sinf(a)*radius),LC3(cosf(a)*topRadius,high,sinf(a)*topRadius),
                          LC3(cosf(b)*topRadius,high,sinf(b)*topRadius),LC3(cosf(b)*radius,low,sinf(b)*radius)};
        vector_float3 n=simd_normalize(LC3(cosf((a+b)*.5f),(radius-topRadius)/fmaxf(.001f,high-low),sinf((a+b)*.5f)));
        if(mat==LCMeshWoodWalk) {
            // The shared timber photo has its grain along U. Tank staves
            // stand vertically; V runs continuously around the cylinder.
            float v=8.f*i/sides,w=8.f*(i+1)/sides,h=(high-low)*.8f;
            vector_float2 uv[]={LC2(0,v),LC2(h,v),LC2(h,w),LC2(0,w)};
            FaceUV(batch,d,p,n,mat,uv,.91f);
        } else Face(batch,d,p,n,mat,2*M_PI*radius/sides,hypotf(high-low,radius-topRadius),.92f);
    }
    if(cap)for(int i=0;i<sides;i++) {
        float a=(float)i*2*M_PI/sides,b=(float)(i+1)*2*M_PI/sides;
        vector_float3 p[]={LC3(0,high,0),LC3(cosf(b)*topRadius,high,sinf(b)*topRadius),LC3(cosf(a)*topRadius,high,sinf(a)*topRadius)};
        for(int j=0;j<3;j++) [batch vertex:World(d,p[j]) normal:LC3(0,1,0) uv:p[j].xz light:1];
        [batch triangle:mat];
    }
}

// Four faces of an open-ended welded angle/strut; endpoints are recessed
// into the steel frame. The cross-section, not a transparent line, casts.
static void Brace(LCMeshBatch *batch,LCRoofDevice d,vector_float3 a,vector_float3 b,float half) {
    vector_float3 along=simd_normalize(b-a),u=simd_normalize(simd_cross(along,LC3(0,1,0))),v=simd_cross(along,u);
    vector_float3 corners[]={(-u-v)*half,(u-v)*half,(u+v)*half,(-u+v)*half};
    for(int j=0;j<4;j++) {
        vector_float3 k=corners[j],l=corners[(j+1)%4],q[]={a+k,b+k,b+l,a+l};
        Face(batch,d,q,simd_normalize(k+l),LCMeshGuardCap,2*half,simd_distance(a,b),.84f);
    }
}
static LCRoofDevice Shift(LCRoofDevice d,float x,float z) {
    d.center+=d.axis*x+LC2(-d.axis.y,d.axis.x)*z;return d;
}
static void FanOutlet(LCMeshBatch *batch,LCRoofDevice d,float top) {
    enum { sides=8 };
    // Rolled metal rim encloses the charcoal throat. Four spokes run from
    // the hub to that lip; no loose hovering bars or alpha-tested screen.
    Drum(batch,d,top,top+.128f,.47f,.445f,sides,LCMeshGuardCap,NO);
    for(int j=0;j<sides;j++) {
        float a=j*2*M_PI/sides,b=(j+1)*2*M_PI/sides;
        vector_float3 u=LC3(cosf(a),0,sinf(a)),v=LC3(cosf(b),0,sinf(b));
        vector_float3 h=LC3(0,top+.128f,0),low=LC3(0,top+.078f,0);
        vector_float3 ring[]={h+u*.445f,h+v*.445f,low+v*.382f,low+u*.382f};
        vector_float3 n=simd_normalize(LC3(0,.063f,0)-simd_normalize(u+v)*.050f);
        Face(batch,d,ring,n,LCMeshGuardCap,.32f,.08f,.90f);
        vector_float3 q[]={low,low+v*.382f,low+u*.382f};
        for(int k=0;k<3;k++)[batch vertex:World(d,q[k]) normal:LC3(0,1,0) uv:q[k].xz light:.75f];
        [batch triangle:LCMeshJoint];
    }
    for(int j=0;j<4;j++) {
        float a=j*M_PI_2+.32f;vector_float2 t=LC2(cosf(a),sinf(a)),v=LC2(-t.y,t.x);
        vector_float2 p[]={t*.045f-v*.05f,t*.23f-v*.105f,t*.354f+v*.025f,t*.28f+v*.147f};
        vector_float3 q[4];for(int k=0;k<4;k++)q[k]=LC3(p[k].x,top+.089f,p[k].y);
        Face(batch,d,q,LC3(0,1,0),11,.32f,.18f,.89f);
        // Connect the protective spokes to the lip. The two stamped bars
        // cross over the fan axis and span all four directions.
        if(j>=2)continue;
        float k=j*M_PI_2+M_PI_4;t=LC2(cosf(k),sinf(k));v=LC2(-t.y,t.x);
        vector_float2 bar[]={-t*.443f-v*.019f,-t*.443f+v*.019f,t*.443f+v*.019f,t*.443f-v*.019f};
        for(int b=0;b<4;b++)q[b]=LC3(bar[b].x,top+.130f+.005f*j,bar[b].y);
        Face(batch,d,q,LC3(0,1,0),LCMeshGuardCap,.88f,.038f,.88f);
    }
}
static void AirHandler(LCMeshBatch *batch,LCRoofDevice d,float y,BOOL near) {
    const float top=y+1.12f;
    Curb(batch,d,LC3(-.94f,y,-.55f),LC3(.94f,y+.20f,.55f));
    Box(batch,d,LC3(-1.05f,y+.20f,-.64f),LC3(1.05f,top,.64f),LCMeshGuardCap,-1);
    vector_float3 n=LC3(0,0,-1),coil[]={LC3(-.05f,y+.29f,-.644f),LC3(-.05f,top-.10f,-.644f),LC3(.96f,top-.10f,-.644f),LC3(.96f,y+.29f,-.644f)};
    Face(batch,d,coil,n,32,1.01f,.73f,.84f);
    if(!near)return;
    // Sheet-metal weather hood and accessible front panel on opposite sides
    // of the chassis. Keep a real case border around the dark condenser.
    BoxShell(batch,d,LC3(-.09f,top-.11f,-.682f),LC3(1.00f,top-.055f,-.64f),LCMeshGuardCap,-1,0x3b);
    BoxShell(batch,d,LC3(-.98f,y+.27f,-.661f),LC3(-.17f,top-.07f,-.64f),LCMeshGuardCap,-1,0x1b);
    vector_float3 handle[]={LC3(-.33f,y+.51f,-.666f),LC3(-.33f,y+.68f,-.666f),LC3(-.28f,y+.68f,-.666f),LC3(-.28f,y+.51f,-.666f)};
    Face(batch,d,handle,n,LCMeshJoint,.05f,.17f,.8f);
    FanOutlet(batch,Shift(d,.41f,0),top);
}
static void WaterTower(LCMeshBatch *batch,LCRoofDevice d,float y,LCBuildingDetail detail) {
    BOOL near=detail==LCBuildingDetailClose,sky=detail==LCBuildingDetailSkyline;
    int sides=near?12:8;float bottom=y+1.75f,top=bottom+1.93f,bearing=bottom-.15f;
    for(int x=-1;x<=1;x+=2) {
        float a=x*.72f;
        if(!sky)Curb(batch,d,LC3(a-.18f,y,-1.05f),LC3(a+.18f,y+.13f,1.05f));
        Box(batch,d,LC3(a-.12f,bearing,-1.02f),LC3(a+.12f,bottom,1.02f),LCMeshGuardCap,-1);
        for(int z=-1;z<=1;z+=2) {
            float b=z*.77f;
            BoxShell(batch,d,LC3(a-.09f,sky?y:y+.13f,b-.09f),LC3(a+.09f,bearing,b+.09f),LCMeshGuardCap,-1,0x0f);
        }
        if(!sky) {
            Brace(batch,d,LC3(a,y+.20f,-.77f*x),LC3(a,bearing-.05f,.77f*x),.043f);
            Brace(batch,d,LC3(-.72f*x,y+.20f,.77f*x),LC3(.72f*x,bearing-.05f,.77f*x),.043f);
        }
    }
    if(!sky)Drum(batch,Shift(d,-.36f,.25f),y,bottom,.12f,.12f,6,LCMeshJoint,NO);
    Drum(batch,d,bottom,top,1.25f,1.25f,sides,LCMeshWoodWalk,NO);
    for(int j=0;j<sides;j++) {
        float a=j*2*M_PI/sides,b=(j+1)*2*M_PI/sides;
        vector_float3 p[]={LC3(0,bottom,0),LC3(cosf(a)*1.25f,bottom,sinf(a)*1.25f),LC3(cosf(b)*1.25f,bottom,sinf(b)*1.25f)};
        for(int k=0;k<3;k++) [batch vertex:World(d,p[k]) normal:LC3(0,-1,0) uv:p[k].xz light:.58f];
        [batch triangle:LCMeshWoodWalk];
    }
    if(!sky)for(int j=0;j<2;j++) {
        float level=bottom+.30f+j*1.22f;
        Drum(batch,d,level,level+.066f,1.275f,1.275f,sides,LCMeshJoint,NO);
    }
    Drum(batch,d,top,top+.54f,1.32f,.11f,sides,LCArchitecturePanelNamed(@"roof-zinc-seam"),YES);
}
void LCRoofEquipmentDraw(LCMeshBatch *batch,LCRegionalBuilding *plan,LCBuildingDetail detail) {
    NSData *data=LCRoofEquipmentPlan(plan);const LCRoofDevice *devices=data.bytes;
    for(NSUInteger i=0;i<data.length/sizeof(*devices);i++) {
        LCRoofDevice d=devices[i];float y=plan.top;
        if(d.kind==LCRoofTank)WaterTower(batch,d,y,detail);
        else if(detail!=LCBuildingDetailSkyline) {
            if(d.kind==LCRoofAirHandler)AirHandler(batch,d,y,detail==LCBuildingDetailClose);
            else {
                Curb(batch,d,LC3(-.46f,y,-.46f),LC3(.46f,y+.13f,.46f));
                Box(batch,d,LC3(-.31f,y+.13f,-.31f),LC3(.31f,y+.78f,.31f),11,32);
                Box(batch,d,LC3(-.45f,y+.78f,-.45f),LC3(.45f,y+.88f,.45f),LCMeshGuardCap,-1);
            }
        }
    }
}
