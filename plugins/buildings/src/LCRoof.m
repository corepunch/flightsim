#import "LCBuilding.h"

// MARK: - Horizontal decks and pitched surfaces

// A roof texture is measured in metres on the actual plane, never the XY
// facade or plan's projected rectangle. U follows a level course; V runs
// downhill along the pitch (RHS). Flat sheets follow the longest lot edge.
vector_float2 LCHouseRoofUV(LCRegionalBuilding *plan,vector_float3 p,vector_float3 n) {
    if (simd_length_squared(n.xz)>.0001f) {
        vector_float3 course=simd_normalize(LC3(n.z,0,-n.x));
        return LC2(simd_dot(p,course),simd_dot(p,simd_cross(course,n)));
    }
    vector_float2 along=LC2(1,0);float width=0;
    for (LCBuildingWall *wall in plan.walls) if (wall.width>width) {
        along=wall.along;width=wall.width;
    }
    if (along.x<-.001f || (fabsf(along.x)<=.001f && along.y<0)) along=-along;
    return LC2(simd_dot(p.xz,along),simd_dot(p.xz,LC2(-along.y,along.x)));
}



static void Deck(LCMeshBatch *batch, LCRegionalBuilding *plan, float y, NSInteger slot, vector_float4 color, BOOL under) {
    uint32_t start = batch.vertexCount;
    vector_float3 normal = {0,under ? -1.f : 1.f,0};
    vector_float2 axis=LC2(1,0);float width=0;
    if(under&&plan.use==LCBuildingUseShelter) for(LCBuildingWall *w in plan.walls) if(w.width>width){width=w.width;axis=w.along;}
    vector_float2 cross=LC2(-axis.y,axis.x);
    const vector_float2 *points = plan.outline.bytes;
    for (NSUInteger i=0; i<plan.outline.length/sizeof(*points); i++) {
        vector_float2 p = points[i];
        vector_float3 v=LC3(p.x,y,p.y);
        vector_float2 uv=!under&&LCDetachedUse(plan.use)?LCHouseRoofUV(plan,v,normal):p;
        // True wood grain follows the longest structural canopy member,
        // rather than being world-axis rotated on an angled residential lot.
        if(under&&plan.use==LCBuildingUseShelter)uv=LC2(simd_dot(p,axis),simd_dot(p,cross));
        [batch vertex:v normal:normal uv:uv color:color];
    }
    if (!under) {
        [batch appendTriangles:plan.roof slot:slot offset:start];
    } else {
        const uint16_t *idx = plan.roof.bytes;
        for (NSUInteger i=plan.roof.length/sizeof(*idx); i>=3; i-=3)
            [batch triangle:slot a:start+idx[i-1] b:start+idx[i-2] c:start+idx[i-3]];
    }
}

static vector_float4 RoofColor(LCRegionalBuilding *plan) {
    // Zero alpha selects the roof finish stored in RGB.
    float shade = (plan.seed%7)*.018f;
    switch (plan.roofDetails.finish) {
        case LCBuildingRoofZinc: return (vector_float4){.21f,.26f,.32f,0};
        case LCBuildingRoofSlate: return (vector_float4){.062f,.082f,.11f,0};
        case LCBuildingRoofTile: return (vector_float4){.37f,.11f,.058f,0};
        case LCBuildingRoofGlass: return (vector_float4){.27f,.38f,.45f,0};
        case LCBuildingRoofPlanted: return (vector_float4){.10f,.20f,.06f,0};
        case LCBuildingRoofUnknown: return (vector_float4){.115f+shade,.153f+shade,.204f+shade,0};
    }
}

// Join only exposed wall ends. The roof triangulation may split a courtyard
// into several contours whose internal seams must not acquire parapets.
static float LCRoofJoint(LCRegionalBuilding *plan, LCBuildingWall *wall, BOOL start) {
    vector_float2 corner = start ? wall.start : wall.start + wall.along * wall.width;
    for (LCBuildingWall *other in plan.walls) {
        if (other == wall || other.top != plan.top) continue;
        vector_float2 joint = start ? other.start + other.along * other.width : other.start;
        if (simd_distance_squared(corner,joint) > .001f*.001f) continue;
        vector_float2 a = start ? other.along : wall.along, b = start ? wall.along : other.along;
        float turn = a.x*b.y - a.y*b.x;
        float limit = fminf(2, fminf(wall.width, other.width) / .6f);
        return LCClamp(turn / fmaxf(.001f, 1 + simd_dot(a,b)), -limit, limit);
    }
    return NAN;
}

static void LCParapet(LCElevation e) {
    float base = e.plan.top, top = base + e.plan.parapetHeight, lip = top - .16f;
    float width = e.wall.width, depth = .24f, back = .16f;
    float l = LCRoofJoint(e.plan,e.wall,YES), r = LCRoofJoint(e.plan,e.wall,NO);
    // A party wall can interrupt the exposed edge. Close the free ends.
    if (isnan(l)) {
        LCEmitSide(e,e.shell,LCMeshStone,0,base,lip,back,0,LCUNIT);
        LCEmitSide(e,e.shell,LCMeshGuardCap,0,lip,top,back,-depth,LCUNIT);
        l = 0;
    }
    if (isnan(r)) {
        LCEmitSide(e,e.shell,LCMeshStone,width,base,lip,0,back,LCUNIT);
        LCEmitSide(e,e.shell,LCMeshGuardCap,width,lip,top,-depth,back,LCUNIT);
        r = 0;
    }
    float outerL = -l*depth, outerR = width + r*depth, innerL = l*back, innerR = width - r*back;
    // Stone upstand, shadowed soffit and folded metal coping.
    LCEmitFace(e,e.shell,LCMeshStone,LC3(0,base,0),LC3(0,lip,0),LC3(width,lip,0),LC3(width,base,0),
               LC3(0,0,-1),LC2(width,lip-base),LCZERO,LC4(.92f,.56f,.56f,.92f));
    LCEmitFace(e,e.shell,LCMeshGuardCap,LC3(0,lip,0),LC3(outerL,lip,-depth),LC3(outerR,lip,-depth),LC3(width,lip,0),
               LC3(0,-1,0),LC2(width,depth),LCZERO,LC4(.52f,.86f,.86f,.52f));
    LCEmitFace(e,e.shell,LCMeshGuardCap,LC3(outerL,lip,-depth),LC3(outerL,top,-depth),LC3(outerR,top,-depth),LC3(outerR,lip,-depth),
               LC3(0,0,-1),LC2(outerR-outerL,top-lip),LCZERO,LC4(.72f,1,1,.72f));
    LCEmitFace(e,e.shell,LCMeshGuardCap,LC3(outerL,top,-depth),LC3(innerL,top,back),LC3(innerR,top,back),LC3(outerR,top,-depth),
               LC3(0,1,0),LC2(width,depth+back),LCZERO,LCWHITE);
    LCEmitFace(e,e.shell,LCMeshStone,LC3(innerR,base,back),LC3(innerR,top,back),LC3(innerL,top,back),LC3(innerL,base,back),
               LC3(0,0,1),LC2(innerR-innerL,top-base),LCZERO,LC4(.6f,1,1,.6f));
}

// Continue a boundary roof edge along the slope by a few centimetres; follow
// concave wall joints rather than expanding the whole mesh about its centre.
static void HouseEave(LCMeshBatch *batch,LCRegionalBuilding *p,vector_float3 a,vector_float3 b,
                      vector_float3 n,NSInteger roofSlot) {
    for (LCBuildingWall *w in p.walls) {
        vector_float2 axis=w.along, out=LC2(axis.y,-axis.x);
        vector_float2 da=a.xz-w.start,db=b.xz-w.start;
        if (fabsf(simd_dot(out,da))>.012f || fabsf(simd_dot(out,db))>.012f) continue;
        float l=simd_dot(da,axis),r=simd_dot(db,axis);
        if (fminf(l,r)<-.012f || fmaxf(l,r)>w.width+.012f || fabsf(l-r)<.02f) continue;
        if (r<l) { vector_float3 tmp=a;a=b;b=tmp; float t=r;r=l;l=t; }
        float d=p.use==LCBuildingUseShack?.32f:p.use==LCBuildingUseVilla?.42f:p.use==LCBuildingUseCottage?.38f:.44f;
        float ml=l<.012f?LCRoofJoint(p,w,YES):0, mr=r>w.width-.012f?LCRoofJoint(p,w,NO):0;
        vector_float2 shiftA=d*(out-axis*(isfinite(ml)?ml:0)),shiftB=d*(out+axis*(isfinite(mr)?mr:0));
        vector_float3 A=a+LC3(shiftA.x,-simd_dot(shiftA,n.xz)/n.y,shiftA.y);
        vector_float3 B=b+LC3(shiftB.x,-simd_dot(shiftB,n.xz)/n.y,shiftB.y);
        BOOL flat=!p.roofDetails.vertices.length;
        vector_float3 down=LC3(0,-(flat?p.parapetHeight+.025f:.14f),0);
        NSInteger fascia=LCHouseTrimSlot(p);
        vector_float3 quads[][4]={{A,a,b,B},{A+down,A,B,B+down},{a+down,A+down,B+down,b+down}};
        vector_float3 normals[]={n,LC3(out.x,0,out.y),-n};
        for(int face=0;face<3;face++) {
            for(int j=0;j<4;j++) {
                vector_float3 v=quads[face][j]; vector_float2 uv=face ?
                    LC2(simd_dot(v.xz,axis),face==1?-v.y:simd_dot(v.xz,out)) :
                    LCHouseRoofUV(p,v,n);
                v.y+=p.top;
                [batch vertex:v normal:normals[face] uv:uv light:face==2?.61f:face==1?.86f:1];
            }
            [batch quad:face?fascia:roofSlot];
        }
        break;
    }
}

typedef struct {vector_float3 a,b,c,n;} LCRoofEdge;
static BOOL SameRoofPoint(vector_float3 a,vector_float3 b) {
    return simd_distance_squared(a,b)<.00001f;
}

// Half of a real folded ridge cap or hip tile strip. Both outer points lie
// strictly inside the source triangle, tapering at the actual roof endpoints.
// The shared raised crest and material coordinates are identical on both sides.
static void RidgeSide(LCMeshBatch *batch,LCRegionalBuilding *plan,LCRoofEdge edge,
                      vector_float3 a,vector_float3 b,NSInteger slot) {
    vector_float3 direction=simd_normalize(b-a),cross=edge.c-a-direction*simd_dot(edge.c-a,direction);
    float h=simd_length(cross);
    if (h<.04f) return;
    float t=fminf(.3f,.145f/h), width=h*t;
    vector_float3 lift=LC3(0,.026f,0),off=edge.n*.009f;
    vector_float3 vs[]={a+lift,b+lift,b+(edge.c-b)*t+off,a+(edge.c-a)*t+off};
    vector_float3 raw=simd_cross(vs[1]-vs[0],vs[3]-vs[0]);
    if (simd_length_squared(raw)<1e-10f) return;
    BOOL reverse=simd_dot(raw,edge.n)<0;
    vector_float3 n=simd_normalize(reverse?-raw:raw);
    for (int k=0;k<4;k++) {
        int j=reverse?(4-k)%4:k;
        vector_float3 p=vs[j];float u=simd_dot(p,direction);
        vector_float2 uv=LC2(u,j>=2?width:0);
        p.y+=plan.top;
        [batch vertex:p normal:n uv:uv light:1];
    }
    [batch quad:slot];
}

static void HouseRidgeCaps(LCMeshBatch *batch,LCRegionalBuilding *plan,NSInteger slot) {
    if (slot==4) return; // a flat membrane has no hip tiles
    const vector_float3 *v=plan.roofDetails.vertices.bytes;
    NSUInteger nv=plan.roofDetails.vertices.length/sizeof(*v);
    // Detached roof rings are small. Search exact paired triangle edges;
    // coplanar triangulation seams, gable walls, open eaves and valleys are excluded.
    NSMutableData *edges=[NSMutableData data];
    for (NSUInteger i=0;i+2<nv;i+=3) {
        vector_float3 p[]={v[i],v[i+2],v[i+1]};
        vector_float3 raw=simd_cross(p[1]-p[0],p[2]-p[0]);
        if (simd_length_squared(raw)<1e-10f) continue;
        vector_float3 n=simd_normalize(raw);
        if(n.y<=.01f)continue;
        for(int j=0;j<3;j++){
            LCRoofEdge e={p[j],p[(j+1)%3],p[(j+2)%3],n};
            [edges appendBytes:&e length:sizeof(e)];
        }
    }
    const LCRoofEdge *e=edges.bytes;NSUInteger count=edges.length/sizeof(*e);
    for (NSUInteger i=0;i<count;i++) for (NSUInteger j=i+1;j<count;j++) {
        if (!SameRoofPoint(e[i].a,e[j].b)||!SameRoofPoint(e[i].b,e[j].a))continue;
        vector_float3 a=e[i].a,b=e[i].b;
        // A flat top meeting a bevel is a roof-plane transition, not a
        // pitched ridge. Only genuinely sloping neighbours need the cap.
        if (e[i].n.y>=.9999f || e[j].n.y>=.9999f) continue;
        if(simd_distance_squared(a,b)<.12f*.12f || simd_dot(e[i].n,e[j].n)>.999f)continue;
        // A convex crease lies above both extended adjacent planes. A valley
        // has the opposite sign, and cannot have a raised ridge tile cap.
        if (simd_dot(e[j].n,e[i].c-a)>=-.003f || simd_dot(e[i].n,e[j].c-a)>=-.003f)continue;
        RidgeSide(batch,plan,e[i],a,b,slot);RidgeSide(batch,plan,e[j],a,b,slot);
        break;
    }
}

void LCRoofAtDetail(LCMeshBatch *batch, LCRegionalBuilding *plan, LCBuildingDetail detail) {
    vector_float4 white = {1,1,1,1}, color = plan.roofDetails ? RoofColor(plan) : white;
    NSData *vertices = plan.roofDetails.vertices;
    BOOL home = LCDetachedUse(plan.use);
    NSInteger roofSlot = home ? LCHouseRoofSlot(plan) : 4;
    if (!vertices.length && home) {
        // Flat-roof homes have a low, physically joined board/folded-metal
        // cap rather than a city parapet surrounding an exposed tar deck.
        float rise=plan.parapetHeight;
        Deck(batch,plan,plan.top+rise,roofSlot,white,NO);
        for (LCBuildingWall *w in plan.walls) if (w.top==plan.top) {
            vector_float2 a=w.start,b=a+w.along*w.width;
            HouseEave(batch,plan,LC3(a.x,rise,a.y),LC3(b.x,rise,b.y),LC3(0,1,0),roofSlot);
        }
    } else if (!vertices.length) Deck(batch,plan,plan.top,4,color,NO);
    if (!home && plan.parapetHeight > 0) {
        for (LCBuildingWall *wall in plan.walls) {
            if (wall.top == plan.top) LCParapet((LCElevation){.plan=plan, .wall=wall, .shell=batch});
        }
    }
    const vector_float3 *points = vertices.bytes;
    for (NSUInteger i=0; i+2<vertices.length/sizeof(*points); i+=3) {
        vector_float3 p[] = {points[i],points[i+2],points[i+1]};
        vector_float3 normal = simd_cross(p[1]-p[0],p[2]-p[0]);
        if (simd_length_squared(normal)<=1e-10f) continue;
        vector_float3 n = simd_normalize(normal);
        BOOL gable = fabsf(n.y)<.001f;
        vector_float2 along = {-n.z,n.x};
        if (gable) along = simd_normalize(along);
        if (home && detail!=LCBuildingDetailSkyline && n.y>.01f) for(int j=0;j<3;j++) HouseEave(batch,plan,p[j],p[(j+1)%3],n,roofSlot);
        for (int j=0; j<3; j++) {
            vector_float2 uv = gable ? (vector_float2){simd_dot(p[j].xz,along),-p[j].y} : p[j].xz;
            if (home && !gable) uv=LCHouseRoofUV(plan,p[j],n);
            p[j].y += plan.top;
            [batch vertex:p[j] normal:n uv:uv color:gable || home ? white : color];
        }
        [batch triangle:gable ? LCBlindWallSlot(plan) : roofSlot];
    }
    if (home && detail==LCBuildingDetailClose && vertices.length) HouseRidgeCaps(batch,plan,roofSlot);
    if (plan.use == LCBuildingUseGarage) {
        vector_float4 concrete = {.34f,.34f,.34f,1};
        Deck(batch,plan,plan.street,7,concrete,NO);
        for (int i=0; i<plan.floors; i++) Deck(batch,plan,LCParkingCeiling(plan,i),7,concrete,NO);
    }
    if (plan.open || plan.use == LCBuildingUseSkybridge)
        Deck(batch,plan,plan.bottom,plan.use==LCBuildingUseShelter?LCMeshWoodWalk:7,(vector_float4){.64f,.64f,.64f,1},YES);
    LCRoofEquipmentDraw(batch,plan,detail);
}

void LCRoof(LCMeshBatch *batch, LCRegionalBuilding *plan) {
    LCRoofAtDetail(batch,plan,LCBuildingDetailClose);
}

// MARK: - Dormers and chimneys

// Sample all three seats so a fitting cannot bridge a hip or valley.
static float Seat(LCElevation e, LCBuildingRoof *roof, float x, float half, float z) {
    const vector_float3 *v = roof.vertices.bytes;
    float low = INFINITY, high = -INFINITY;
    for (int j=-1; j<=1; j++) {
        vector_float2 p = (LCOrigin(e)+LCWorld(e,(vector_float3){x+j*half,0,z})).xz;
        float h;
        BOOL found = NO;
        for (NSUInteger i=0; i+2<roof.vertices.length/sizeof(*v); i+=3) {
            if (LCMeshTriangleHeight((LCMeshTriangle){v[i],v[i+1],v[i+2]},p,&h)) { found = YES; break; }
        }
        if (!found) return NAN;
        low = fminf(low,h);
        high = fmaxf(high,h);
    }
    return high-low<.48f ? e.plan.top+low : NAN;
}

// A flue must meet the real sloping mesh on both edges of its footprint.
// Only the addressed front owns it; a short wing or valley can decline it.
void LCHouseFlue(LCElevation e) {
    LCRegionalBuilding *p=e.plan;
    BOOL pipe=p.use==LCBuildingUseShack || p.use==LCBuildingUseBungalow;
    if (pipe ? (p.seed%3!=0 || e.detail==LCBuildingDetailSkyline) : p.use!=LCBuildingUseCottage && (p.use!=LCBuildingUseVilla || !(p.seed%3))) return;
    float x=e.wall.width*((p.seed&1)?.26f:.71f),half=pipe?.075f:.27f,depth=pipe?.15f:.47f;
    for (float z=2.0f; z<=4.1f;z+=.6f) {
        float a=Seat(e,p.roofDetails,x,half,z),b=Seat(e,p.roofDetails,x,half,z+depth);
        if (!isfinite(a) || !isfinite(b)) continue;
        float foot=fminf(a,b)-.12f,cap=fmaxf(a,b)+(pipe?.42f:1.03f),lip=pipe?.025f:.05f;
        LCPost(e,x-half,x+half,foot,cap,z,z+depth,pipe?LCMeshGuardCap:LCMeshStone);
        LCPost(e,x-half-lip,x+half+lip,cap-(pipe?.055f:.12f),cap+.03f,z-lip,z+depth+lip,LCMeshGuardCap);
        LCSlab(e,e.shell,LCMeshGuardCap,x-half-lip,x+half+lip,cap+.03f,z-lip,z+depth+lip,LCUNIT);
        break;
    }
}

static void Dormer(LCElevation e, int bay, float x, float half, float foot, float z, float end, BOOL gable) {
    float l = x-half, r = x+half, b = foot-.06f, t = foot+1.46f;
    NSInteger image = LCFacadeNamed(@"buff");
    NSDictionary *fit = LCFittedFacades()[image];
    vector_float2 cell = LCFacadeOrigin(e.plan,image)+(vector_float2){bay,0};
    vector_float2 inset = {[fit[@"left"] floatValue]-.1f,[fit[@"head"] floatValue]-.1f};
    vector_float2 grid = {[fit[@"columns"] floatValue],[fit[@"rows"] floatValue]};
    vector_float2 lit = {1,1}, zero = {0};
    vector_float4 white = {1,1,1,1};
    LCPanelMesh(e,e.shell,LCMeshFittedFacadeStart+image,l,r,b,t,z,(1.f-2.f*inset)/grid,(cell+inset)/grid,white);
    LCEmitSide(e,e.shell,LCMeshGuardCap,l,b,t,end,z,(vector_float2){.6f,1});
    LCEmitSide(e,e.shell,LCMeshGuardCap,r,b,t,z,end,(vector_float2){1,.6f});
    if (LCClose(e) && gable) {
        float ridge = t+.3f;
        vector_float3 points[] = {{l,t,z},{x,ridge,z},{r,t,z}}, normal = {0,0,-1};
        for (int i=0; i<3; i++) {
            vector_float3 p = points[i];
            [e.shell vertex:LCOrigin(e)+LCWorld(e,p) normal:LCWorld(e,normal)
                        uv:(vector_float2){p.x-l,ridge-p.y} light:LCShade(e,p,normal)];
        }
        [e.shell triangle:7];
        for (int i=0; i<2; i++) {
            vector_float3 a = points[i], b1 = points[i+1], back = {0,0,end-z};
            vector_float3 n = simd_normalize((vector_float3){i ? .3f : -.3f,half,0});
            LCEmitFace(e,e.shell,LCMeshGuardCap,a,a+back,b1+back,b1,n,(vector_float2){half,end-z},zero,white);
        }
    } else LCSlab(e,e.shell,LCMeshGuardCap,l,r,t,z,end,lit);
    if (LCClose(e)) {
        LCPanelMesh(e,e.shell,7,l-.05f,r+.05f,t-.08f,t+.02f,z-.05f,(vector_float2){r-l+.1f,.1f},zero,white);
        LCSlab(e,e.shell,7,l-.05f,r+.05f,t+.02f,z-.05f,z+.05f,lit);
    }
}

static void Chimney(LCElevation e, float x, float base, float z, NSInteger seed) {
    float l = x-.52f, r = x+.52f, end = z+.58f, top = e.plan.high.y+.82f+(seed%5)*.14f;
    LCPost(e,l,r,base,top,z,end,seed%3 == 0 ? 36 : 7);
    float lip = LCClose(e) ? .07f : 0;
    vector_float2 lit = {1,1};
    LCSlab(e,e.shell,LCMeshGuardCap,l-lip,r+lip,top,z-lip,end+lip,lit);
    if (!LCClose(e)) return;
    LCPost(e,l-lip,r+lip,top-.12f,top,z-lip,end+lip,LCMeshGuardCap);
    int count = 2+seed%2;
    for (int i=0; i<count; i++) {
        float center = l+(i+.5f)*(r-l)/count, rim = top+.42f+((seed+i)%3)*.09f;
        LCPost(e,center-.12f,center+.12f,top,rim,z+.17f,end-.17f,6);
        LCSlab(e,e.shell,LCMeshGuardCap,center-.12f,center+.12f,rim,z+.17f,end-.17f,lit);
    }
}

void LCRoofFittings(LCElevation e, LCBuildingRoof *roof, LCBuildingFront *front) {
    static const float backs[] = {1.05f,1.45f,2,2.7f,3.55f,4.35f,5}, depths[] = {4.6f,3.4f,2.2f};
    for (LCBuildingRun *run in e.wall.runs) {
        if (!run.count) continue;
        float pitch = (run.right-run.left)/run.count, half = fminf(.73f,pitch*.32f);
        if (half<.5f) continue;
        for (int i=0; i<run.count; i++) {
            float x = run.left+(i+.5f)*pitch;
            if (front.hasCore && x+half>front.core.x && x-half<front.core.y) continue;
            float start = Seat(e,roof,x,half,.15f);
            if (!(start>e.plan.top)) continue;
            float z = LCClamp(.15f*.34f/(start-e.plan.top),.15f,.8f);
            float foot = Seat(e,roof,x,half,z);
            if (!(foot-e.plan.top<.6f)) continue;
            for (NSUInteger j=0; j<sizeof(backs)/sizeof(*backs); j++) {
                float back = Seat(e,roof,x,half,backs[j]);
                if (!isfinite(back)) break;
                if (back-foot<1.6f) continue;
                Dormer(e,i,x,half,foot,z,backs[j],back-foot>=1.8f && e.plan.seed%3==0);
                break;
            }
        }
        if (!e.wall.mainFront || run.count<2 || pitch<=2*(half+.58f)) continue;
        for (int j=0; j<2; j++) {
            if (run.count<6 && j!=e.plan.seed%2) continue;
            NSInteger i = j ? run.count-1 : 1;
            float x = run.left+i*pitch;
            for (int k=0; k<3; k++) {
                float z = depths[k], a = Seat(e,roof,x,.52f,z), b = Seat(e,roof,x,.52f,z+.58f);
                if (!isfinite(a) || !isfinite(b) || fminf(a,b)<=e.plan.high.y-1.05f) continue;
                Chimney(e,x,fminf(a,b)-.1f,z,e.plan.seed+i);
                break;
            }
        }
    }
}
