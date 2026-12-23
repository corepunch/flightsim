#import "LCBuilding.h"

// MARK: - Detached houses

// Use *parts* of a photographic facade (one measured sash with its surround),
// not a multi-storey tenement scaled down to the height of a one-storey home.
static NSInteger Panel(NSString *name) {
    static NSDictionary *indices;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *map = [NSMutableDictionary dictionary];
        [LCArchitectureCatalog()[@"panels"] enumerateObjectsUsingBlock:^(NSDictionary *panel, NSUInteger i, BOOL *stop) {
            map[panel[@"name"]] = @(LCMeshPanelStart() + i);
        }];
        indices = map.copy;
    });
    NSNumber *slot = indices[name];
    NSCAssert(slot, @"Missing residential finish %@", name);
    return slot.integerValue;
}

NSInteger LCHouseWallSlot(LCRegionalBuilding *plan) {
    uint32_t choice = LCFacadeMix(plan.seed);
    switch (plan.use) {
        case LCBuildingUseVilla: return Panel(choice % 4 ? @"photo_stucco" : @"photo_tan");
        case LCBuildingUseBungalow: return Panel(choice % 5 == 0 ? @"bungalow-siding" : choice % 3 ? @"photo_tan" : @"photo_stucco");
        case LCBuildingUseCottage: return Panel(choice % 3 ? @"photo_brick" : @"bungalow-siding");
        case LCBuildingUseShack: return Panel(choice % 3 ? @"bungalow-siding" : @"photo_corrugated");
        default: NSCAssert(NO,@"Not a house"); return 0;
    }
}

NSInteger LCHouseRoofSlot(LCRegionalBuilding *plan) {
    switch (plan.use) {
        case LCBuildingUseVilla: return Panel(@"villa-roof");
        case LCBuildingUseBungalow: return LCFacadeMix(plan.seed) % 3 ? Panel(@"photo_corrugated") : Panel(@"villa-roof");
        case LCBuildingUseCottage: return LCFacadeMix(plan.seed) % 2 ? Panel(@"villa-roof") : Panel(@"photo_corrugated");
        default: return Panel(@"photo_corrugated");
    }
}

static void HouseWindows(LCRegionalBuilding *plan, LCBuildingWall *wall, NSInteger floor,
                         void (^emit)(LCWindowBay, NSUInteger)) {
    if (!wall.runs.count || floor<0 || floor>=plan.floors) return;
    float base = [plan floorBase:floor], high = [plan floorBase:floor+1];
    if (wall.base > base+.02f || wall.top < high-.02f) return;
    LCBuildingUse kind = plan.use;
    float sill = kind == LCBuildingUseShack ? 1.0f : kind == LCBuildingUseVilla ? (floor?.66f:.35f) : .83f;
    float head = kind == LCBuildingUseVilla ? (floor?2.45f:2.55f) : kind == LCBuildingUseShack ? 1.99f : 2.18f;
    float nominal = kind == LCBuildingUseVilla ? 3.2f : kind == LCBuildingUseBungalow ? 1.65f :
                    kind == LCBuildingUseShack ? .87f : 1.10f;
    NSUInteger phase = LCFacadeMix(plan.seed + (NSInteger)lroundf(wall.width * 16));
    // Keep an actual gap in the sequence at doors. Each side is fitted independently,
    // so an off-centre door cannot collide with a sash or erase the only window.
    float left=.32f;
    NSArray<LCBuildingOpening *> *doors = floor ? @[] : wall.front.openings;
    for (NSUInteger j=0; j<=doors.count; j++) {
        float right = j < doors.count ? doors[j].left-.34f : wall.width-.32f;
        float span=right-left;
        if (span >= .89f) {
            float spacing = kind==LCBuildingUseVilla ? (floor?3.8f:4.7f) : kind==LCBuildingUseShack ? 3.4f : 3.0f;
            NSInteger bays=MAX(1,lroundf(span/spacing)), style=(phase>>9)%3;
            float pitch=span/bays;
            for (NSInteger i=0; i<bays; i++) {
                float w=fminf(nominal*(style==1 ? .88f : 1.f),pitch-.24f);
                float mid=left+(i+.5f)*pitch;
                float l=mid-w/2,r=mid+w/2,bottom=base+sill;
                if (!floor) {
                    vector_float2 grade=wall.groundAtEnds;
                    float a=simd_mix(grade.x,grade.y,l/wall.width);
                    float b=simd_mix(grade.x,grade.y,r/wall.width);
                    bottom=fmaxf(bottom,fmaxf(a,b)+.47f);
                }
                // Follow the bank on uphill faces without moving the storey or
                // stretching the photo. The downhill face retains its plinth.
                LCFacadeRect rect={l,r,bottom,fminf(high-.28f,bottom+head-sill)};
                if (rect.t<=rect.b+.35f) continue;
                if (kind==LCBuildingUseVilla && w>=1.55f) {
                    // Paired French lights, not a city-office photograph stretched sideways.
                    // A solid centre mullion separates both damage targets and throws its own shadow.
                    float mullion=.085f;
                    LCFacadeRect L=rect,R=rect;
                    L.r=mid-mullion/2; R.l=mid+mullion/2;
                    emit((LCWindowBay){L,.18f,YES},phase+i+j);
                    emit((LCWindowBay){R,.18f,YES},phase+i+j+1);
                } else emit((LCWindowBay){rect,kind==LCBuildingUseVilla ? .18f : .105f,YES},phase+i+j);
            }
        }
        if (j<doors.count) left=doors[j].right+.34f;
    }
}

BOOL LCHouseWindow(LCBuildingWall *wall, vector_float2 point, LCRegionalBuilding *plan, LCWindowBay *bay) {
    __block BOOL hit=NO;
    HouseWindows(plan,wall,[plan floorIndexAt:point.y],^(LCWindowBay b, NSUInteger sequence){
        if (LCFacadeRectContains(b.rect,point)) { *bay=b; hit=YES; }
    });
    return hit;
}

static LCPlatePhoto Sash(LCRegionalBuilding *plan, NSUInteger sequence) {
    NSInteger image=LCPlanFacadeImage(plan);
    NSDictionary *fit=LCFittedFacades()[image];
    NSInteger cols=[fit[@"columns"] integerValue],rows=[fit[@"rows"] integerValue];
    vector_float2 grid=LC2(cols,rows), start=LC2(sequence%cols,(sequence/cols)%rows);
    float jamb=fmaxf(0,[fit[@"left"] floatValue]-.025f), head=fmaxf(0,[fit[@"head"] floatValue]-.023f);
    float sill=fminf(1,[fit[@"sill"] floatValue]+.023f);
    return (LCPlatePhoto){LCMeshFittedFacadeStart+image,(start+LC2(1-jamb,head))/grid,LC2(2*jamb-1,sill-head)/grid};
}

static LCPlatePhoto FrontDoor(LCBuildingOpening *door) {
    NSUInteger n=door.layout>=16 && door.layout<32 ? door.layout-16 : 1;
    vector_float2 gutter=LC2(8.f/256,8.f/512);
    return (LCPlatePhoto){LCMeshEntrance,(LC2(n%4+1,n/4)+gutter*LC2(-1,1))/4,
                          LC2(-1,1)*(1-2*gutter)/4};
}

// A masonry spandrel sits *in front* of the sheltered entrance, with air
// below its segmented arch and shaded return. Its piers are actual blockers.
static void LoggiaArch(LCElevation e,float l,float r,float y,float front,float depth,NSInteger stone) {
    float spring=y-.69f, crown=y-.075f;
    NSInteger steps=LCClose(e)?8:e.detail==LCBuildingDetailFlat?5:3;
    for (NSInteger i=0;i<steps;i++) {
        float a=M_PI*(1.f-i/(float)steps),b=M_PI*(1.f-(i+1)/(float)steps);
        float x=l+(r-l)*(.5f+.5f*cosf(a)),xx=l+(r-l)*(.5f+.5f*cosf(b));
        float low=spring+(crown-spring)*sinf(a),high=spring+(crown-spring)*sinf(b);
        vector_float3 A=LC3(x,low,front),B=LC3(x,y+.045f,front),C=LC3(xx,y+.045f,front),D=LC3(xx,high,front);
        vector_float3 back=LC3(0,0,depth),n=simd_normalize(LC3(high-low,x-xx,0));
        LCEmitFace(e,e.shell,stone,A,B,C,D,LC3(0,0,-1),LC2(xx-x,y-low),LC2(x,0),LCWHITE);
        if (e.detail==LCBuildingDetailSkyline) continue;
        LCEmitFace(e,e.shell,stone,D+back,C+back,B+back,A+back,LC3(0,0,1),LC2(xx-x,y-low),LC2(x,0),LCWHITE);
        LCEmitFace(e,e.shell,stone,A,D,D+back,A+back,n,LC2(xx-x,depth),LC2(x,0),LC4(.73f,.73f,.64f,.64f));
    }
}

// Mesh and collision both use the same fitted canopy extents, ground heights and post radius.
static void Porch(LCElevation e, LCHousePorch p) {
    NSInteger cap=LCHouseRoofSlot(e.plan), trim=LCHouseWallSlot(e.plan);
    BOOL loggia=e.plan.use==LCBuildingUseVilla && p.count>=2 && p.depth>1.06f;
    for (unsigned i=0;i<p.count;i++) {
        float x=p.supports[i].x, z=-p.depth+.14f+p.post, base=p.supports[i].y;
        NSInteger slot=loggia ? Panel(@"photo_stucco") : LCMeshWoodWalk;
        LCPost(e,x-p.post,x+p.post,base-.18f,p.soffit,z-p.post,z+p.post,slot);
        if (e.plan.use==LCBuildingUseVilla) {
            float cap=p.post+.065f;
            if (e.detail!=LCBuildingDetailSkyline) LCPost(e,x-cap,x+cap,p.soffit-.59f,p.soffit-.49f,z-cap,z+cap,Panel(@"photo_stone"));
            if (loggia && i>0) LoggiaArch(e,p.supports[i-1].x,x,p.soffit,-p.depth+.141f,2*p.post,slot);
        }
    }
    const float l=p.left,r=p.right,b=p.soffit,z=-p.depth,t=b+.10f,back=t+p.rise;
    if (e.plan.use==LCBuildingUseCottage || (e.plan.use==LCBuildingUseBungalow && (e.plan.seed&1))) {
        // Street-facing gabled entry; field-clad triangular tympanum under two roof planes.
        float m=(l+r)*.5f;
        vector_float3 face[]={LC3(l,t,z),LC3(m,back,z),LC3(r,t,z)};
        LCSlab(e,e.shell,trim,l,r,b,0,z,LC2(.5,.85));
        LCPlainPanel(e,e.shell,trim,l,r,b,t,z);
        for (int j=0;j<3;j++)
            [e.shell vertex:LCOrigin(e)+LCWorld(e,face[j]) normal:LCWorld(e,LC3(0,0,-1))
                         uv:LC2(face[j].x,back-face[j].y) light:.85f];
        [e.shell triangle:trim];
        for (int j=0;j<2;j++) {
            vector_float3 a=face[j],c=face[j+1],d=LC3(0,0,p.depth);
            LCEmitFace(e,e.shell,cap,a,a+d,c+d,c,simd_normalize(LC3(j?p.rise:-p.rise,m-l,0)),
                       LC2(p.depth,hypotf(m-l,p.rise)),LCZERO,LCWHITE);
        }
        LCEmitSide(e,e.shell,trim,l,b,t,0,z,LCUNIT);
        LCEmitSide(e,e.shell,trim,r,b,t,z,0,LCUNIT);
        return;
    }
    LCSlab(e,e.shell,trim,l,r,b,0,z,LC2(.50f,.85f));
    LCPlainPanel(e,e.shell,trim,l,r,b,t,z);
    LCEmitFace(e,e.shell,cap,LC3(l,t,z),LC3(l,back,0),LC3(r,back,0),LC3(r,t,z),
               simd_normalize(LC3(0,-z,-p.rise)),LC2(r-l,hypotf(z,p.rise)),LCZERO,LCWHITE);
    for (int j=0;j<2;j++) {
        float x=j?r:l;
        vector_float3 a=LC3(x,b,0), c=LC3(x,back,0), d=LC3(x,t,z), f=LC3(x,b,z);
        LCEmitFace(e,e.shell,trim,j?f:a,j?d:c,j?c:d,j?a:f,LC3(j?1:-1,0,0),
                   LC2(p.depth,back-b),LCZERO,LCWHITE);
    }
}

void LCHouseElevation(LCElevation e) {
    LCBuildingWall *w=e.wall;
    LCRegionalBuilding *p=e.plan;
    NSInteger masonry=LCHouseWallSlot(p);
    if (!w.runs.count || w.top<=p.street) { LCFacadePanel(e,0,w.width,w.base,w.top,0); return; }
    LCBlindPanel(e,Panel(@"photo_stone"),0,w.width,w.base,fminf(p.street,w.top),0);
    for (NSInteger f=0;f<p.floors;f++) {
        float b=fmaxf(w.base,[p floorBase:f]),t=fminf(w.top,[p floorBase:f+1]);
        if (t<=b) continue;
        LCFacadeRect area={0,w.width,b,t};
        LCPlate *plate=[LCPlate new];
        plate.photo=(LCPlatePhoto){masonry,LCBlindUV(e,0,t),LC2(w.width,t-b)};
        if (!f) for (LCBuildingOpening *door in w.front.openings) {
            LCFacadeRect r={door.left,door.right,fmaxf(b,door.sill),fminf(t,w.front.lintel)};
            [plate insert:r depth:.16f photo:FrontDoor(door) lining:masonry area:area];
        }
        HouseWindows(p,w,f,^(LCWindowBay bay, NSUInteger seq){
            [plate insert:bay.rect depth:bay.depth photo:Sash(p,seq) lining:masonry area:area];
        });
        // The skyline renderer does not attach a dynamic street batch. Keep
        // flattened ground-floor apertures (including the addressed door)
        // in the permanent shell, just like the city storefront path.
        LCMeshBatch *batch=f ? e.upper : (e.detail==LCBuildingDetailSkyline ? e.shell : e.street);
        LCPlateSurface(e,plate,area,batch);
        if (LCClose(e) && (p.use==LCBuildingUseVilla || p.use==LCBuildingUseCottage)) {
            HouseWindows(p,w,f,^(LCWindowBay window, NSUInteger seq){
                LCFacadeRect q=window.rect;
                float l=fmaxf(0,q.l-.07f),r=fminf(w.width,q.r+.07f);
                NSInteger trim=p.use==LCBuildingUseVilla ? Panel(@"photo_stone") : LCMeshWoodWalk;
                LCPost(e,l,r,q.b-.095f,q.b,-.095f,0,trim);
                LCSlab(e,e.shell,trim,l,r,q.b,-.095f,0,LCUNIT);
            });
        }
    }
    if (e.detail!=LCBuildingDetailSkyline && p.use==LCBuildingUseVilla && p.floors>1 && w.width>=2.3f && w.base<=[p floorBase:1]) {
        float y=[p floorBase:1]-.08f;
        NSInteger belt=Panel(@"photo_tan");
        LCPost(e,0,w.width,y,y+.12f,-.09f,0,belt);
        LCSlab(e,e.shell,belt,0,w.width,y+.12f,-.09f,0,LCUNIT);
    }
    LCHousePorch porch=w.front ? w.front.porch : (LCHousePorch){0};
    if (porch.depth>0) Porch(e,porch);
    if (w.mainFront && p.roofDetails.vertices.length) LCHouseFlue(e);
}
