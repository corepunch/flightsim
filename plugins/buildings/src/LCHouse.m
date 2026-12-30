#include <float.h>
#import "LCBuilding.h"

// MARK: - Detached houses

// Use *parts* of a photographic facade (one measured sash with its surround),
// not a multi-storey tenement scaled down to the height of a one-storey home.
static NSInteger Panel(NSString *name) {return LCArchitecturePanelNamed(name);}

// Three consistent architectural families per home, independent of elevation.
// All materials are shared real photographic plaster/trim/brick surfaces.
typedef NS_ENUM(NSUInteger, LCVillaFamily) { LCVillaMediterranean, LCVillaBrickTraditional, LCVillaModern };
NSInteger LCHouseVillaFamily(LCRegionalBuilding *p) {
    NSDictionary *weights=LCDistrictArtProfile(p.districtArt)[@"villaFamilies"];
    uint32_t choice=LCFacadeMix(p.seed ^ 0x7d62a1);
    if(!weights)return choice%3;
    unsigned n=((uint64_t)choice*100)>>32;
    NSInteger mediterranean=[weights[@"mediterranean"] integerValue],traditional=[weights[@"traditional"] integerValue];
    return n<mediterranean?LCVillaMediterranean:n<mediterranean+traditional?LCVillaBrickTraditional:LCVillaModern;
}
static LCVillaFamily VillaFamily(LCRegionalBuilding *p) {return (LCVillaFamily)LCHouseVillaFamily(p);}

NSInteger LCHouseWallSlot(LCRegionalBuilding *plan) {
    uint32_t choice = LCFacadeMix(plan.seed);
    NSDictionary *walls=LCDistrictArtProfile(plan.districtArt)[@"houseWalls"];
    NSString *use=plan.use==LCBuildingUseBungalow?@"bungalow":plan.use==LCBuildingUseCottage?@"cottage":plan.use==LCBuildingUseShack?@"shack":nil;
    NSArray *local=use?walls[use]:nil;
    if(local.count)return LCArchitecturePanelNamed(local[((uint64_t)choice*local.count)>>32]);
    switch (plan.use) {
        case LCBuildingUseVilla: {
            // A whole house keeps one finish across every elevation and LOD.
            BOOL alternate=LCFacadeMix(plan.seed ^ 0x9d37bU)&1;
            switch (VillaFamily(plan)) {
                case LCVillaBrickTraditional: return Panel(alternate?@"photo_brick":@"photo_tan");
                case LCVillaModern: return alternate?Panel(@"painted-weatherboard"):LCMeshCleanPlaster();
                case LCVillaMediterranean: return LCMeshCleanPlaster();
            }
            return LCMeshCleanPlaster();
        }
        case LCBuildingUseBungalow: return Panel((@[@"painted-weatherboard", @"photo_tan", @"photo_stucco", @"painted-weatherboard"])[choice%4]);
        case LCBuildingUseCottage: return Panel((@[@"photo_brick", @"painted-weatherboard", @"photo_tan", @"photo_brick"])[choice%4]);
        case LCBuildingUseShack: return Panel((@[@"weathered-blue-siding", @"bungalow-siding", @"photo_concrete", @"weathered-blue-siding", @"bungalow-siding"])[choice%5]);
        default: NSCAssert(NO,@"Not a house"); return 0;
    }
}

// A fitted building chooses one physically coherent roof covering. Sheet
// roofing on zinc/worker shacks and membrane on flat decks are deliberate;
// tile and slate are reserved for pitched residential roofs.
NSInteger LCHouseRoofSlot(LCRegionalBuilding *plan) {
    if (plan.use==LCBuildingUseShack || plan.roofDetails.finish==LCBuildingRoofZinc)
        return Panel(@"roof-zinc-seam");
    if (!plan.roofDetails.vertices.length) return 4; // existing bitumen deck
    uint32_t choice = LCFacadeMix(plan.seed ^ 0x184b9);
    if (plan.use==LCBuildingUseVilla) {
        switch (VillaFamily(plan)) {
            case LCVillaMediterranean: return Panel(@"villa-roof");
            case LCVillaBrickTraditional: return Panel(choice%2 ? @"slate-roof" : @"roof-weathered-tile");
            case LCVillaModern: return Panel(@"roof-modern-tile");
        }
    }
    NSString *use=plan.use==LCBuildingUseBungalow?@"bungalow":@"cottage";
    NSArray *options=LCDistrictArtProfile(plan.districtArt)[@"houseRoofs"][use];
    if (!options.count) options=@[@"roof-weathered-tile",@"slate-roof",@"roof-modern-tile"];
    return Panel(options[((uint64_t)choice*options.count)>>32]);
}
// A painted or masonry casing is its own architectural finish; it is not raw
// pavement timber or an exterior warehouse sheet. Retain visibly aged frames
// for weathered dwellings, and more restrained stone on brick cottages.
NSInteger LCHouseTrimSlot(LCRegionalBuilding *plan) {
    if (plan.use==LCBuildingUseVilla) return LCMeshPlasterTrim();
    if (plan.use==LCBuildingUseCottage && LCHouseWallSlot(plan)==Panel(@"photo_brick")) return Panel(@"photo_tan");
    if (plan.use==LCBuildingUseShack && LCHouseWallSlot(plan)==Panel(@"photo_concrete")) return Panel(@"bungalow-siding");
    return Panel(@"painted-weatherboard");
}


void LCHouseWindowBays(LCRegionalBuilding *plan, LCBuildingWall *wall, NSInteger floor,
                         void (^emit)(LCWindowBay, NSUInteger)) {
    if (!wall.runs.count || floor<0 || floor>=plan.floors) return;
    float base = [plan floorBase:floor], high = [plan floorBase:floor+1];
    if (wall.base > base+.02f || wall.top < high-.02f) return;
    LCBuildingUse kind = plan.use;
    LCVillaFamily villa=VillaFamily(plan);
    LCWindowRepairRun repair=LCWindowRepairForWall(plan,wall);
    float sill = kind == LCBuildingUseVilla ? (villa==LCVillaBrickTraditional?.78f:floor?.74f:.42f) : kind==LCBuildingUseShack ? .81f : .76f;
    float head = kind == LCBuildingUseVilla ? (villa==LCVillaBrickTraditional?2.30f:floor?2.44f:2.56f) : kind==LCBuildingUseShack ? 2.15f : 2.22f;
    float nominal = kind == LCBuildingUseVilla ? (villa==LCVillaBrickTraditional?1.68f:villa==LCVillaModern?2.8f:2.45f) : kind == LCBuildingUseBungalow ? 1.83f :
                    kind == LCBuildingUseShack ? 1.30f : 1.46f;
    // Narrower sash proportions are selected per house, not independently per
    // wall or floor, so the existing frontage grid stays aligned.
    if (kind==LCBuildingUseVilla && (LCFacadeMix(plan.seed ^ 0x426159U)&1)) nominal*=.86f;
    NSUInteger phase = LCFacadeMix(plan.seed + (NSInteger)lroundf(wall.width * 16));
    // Fit one set of horizontal bays around the real entrances on every floor.
    // This keeps upper windows on the same axes as the ground-floor sashes;
    // a separate bay above the door may fill its otherwise empty interval.
    NSArray<LCBuildingOpening *> *doors = wall.front.openings;
    for (NSUInteger spanIndex=0; spanIndex<=doors.count*2; spanIndex++) {
        NSUInteger j=spanIndex/2;
        BOOL aboveDoor=spanIndex%2;
        if (aboveDoor && !floor) continue;
        float left=aboveDoor ? doors[j].left-.34f : j ? doors[j-1].right+.34f : .32f;
        float right=aboveDoor ? doors[j].right+.34f : j<doors.count ? doors[j].left-.34f : wall.width-.32f;
        left=fmaxf(.32f,left); right=fminf(wall.width-.32f,right);
        float span=right-left;
        if (span >= .89f) {
            float spacing = kind==LCBuildingUseVilla ? (villa==LCVillaBrickTraditional?3.65f:villa==LCVillaModern?5.3f:4.55f) : kind==LCBuildingUseShack ? 2.8f : 3.05f;
            NSInteger bays=MAX(1,lroundf(span/spacing)), style=(phase>>9)%3;
            float pitch=span/bays;
            for (NSInteger i=0; i<bays; i++) {
                BOOL home=kind!=LCBuildingUseVilla;
                // Living-room picture window and more modest bedroom sashes
                // share a header, not a row of identical pinholes. Side and rear
                // walls use the same measured openings, at usable interior widths.
                float desired=nominal*(style==1 ? (home?.91f:.88f) : 1.f);
                if (home && ((i+j+(phase>>7))%3)==0) desired*=1.33f;
                if (home) desired=fminf(1.95f,desired);
                float w=fminf(desired,pitch-.24f);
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
                if (kind==LCBuildingUseVilla && villa==LCVillaMediterranean && w>=2.0f) {
                    // Paired French lights, not a city-office photograph stretched sideways.
                    // A solid centre mullion separates both damage targets and throws its own shadow.
                    float mullion=.085f;
                    LCFacadeRect L=rect,R=rect;
                    L.r=mid-mullion/2; R.l=mid+mullion/2;
                    emit((LCWindowBay){L,.18f,YES},phase+i+j);
                    emit((LCWindowBay){R,.18f,YES},phase+i+j+1);
                } else emit((LCWindowBay){rect,kind==LCBuildingUseVilla ? .18f : .105f,YES,LCWindowFinishInRun(repair,floor,rect)},phase+i+j);
            }
        }
    }
}

BOOL LCHouseWindow(LCBuildingWall *wall, vector_float2 point, LCRegionalBuilding *plan, LCWindowBay *bay) {
    __block BOOL hit=NO;
    LCHouseWindowBays(plan,wall,[plan floorIndexAt:point.y],^(LCWindowBay b, NSUInteger sequence){
        if (LCFacadeRectContains(b.rect,point)) { *bay=b; hit=YES; }
    });
    return hit;
}

// An expensive home has one coherent glazing language, not random street
// windows selected independently of its architectural family.  These are
// measured existing authored photo crops; no commercial wall surrounds are
// baked over the actual plaster/stone frame of the house.
typedef struct { NSInteger image; unsigned cells; float logAspect; } LCVillaSash;
static LCVillaSash VillaSash(LCRegionalBuilding *plan, LCFacadeRect rect) {
    // The actual 2x4 atlas has intentional city-window variants. Curate the
    // existing measured cells for a residential context (curtains, blinds,
    // houseplants, lamps), explicitly excluding baked high-rise reflections.
    static LCVillaSash portfolios[3][3];static NSUInteger counts[3];
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSArray *names=@[@[@"ivory",@"cream",@"buff"],@[@"limestone",@"terrace"],@[@"azure",@"ribbon"]];
        unsigned masks[3][3]={{0xff,0xff,0xff},{0xfd,0xff,0},{0x6b,0xf1,0}};
        for(NSUInteger family=0;family<3;family++) {
            NSArray *photos=names[family];counts[family]=photos.count;
            for(NSUInteger i=0;i<photos.count;i++) {
                NSInteger image=LCFacadeNamed(photos[i]);NSDictionary *fit=LCFittedFacades()[image];
                NSArray *pixel=fit[@"windowPixels"];
                NSCAssert([fit[@"columns"] integerValue]==2&&[fit[@"rows"] integerValue]==4,@"Villa sash atlas cells changed");
                portfolios[family][i]=(LCVillaSash){image,masks[family][i],logf([pixel[0] floatValue]/[pixel[1] floatValue])};
            }
        }
    });
    LCVillaFamily family=VillaFamily(plan);NSUInteger count=counts[family],preferred=LCFacadeMix(plan.seed ^ 0x153fa)%count;
    float aspect=logf(LCFacadeRectWidth(rect)/LCFacadeRectHeight(rect));
    float best=FLT_MAX;LCVillaSash selected=portfolios[family][preferred];
    // House-level preference remains stable. Only a genuinely different
    // aperture aspect justifies a different measured compatible sash.
    for(NSUInteger i=0;i<count;i++) {
        LCVillaSash candidate=portfolios[family][i];
        float score=fabsf(aspect-candidate.logAspect)+(i==preferred?0:.24f);
        if(score<best){best=score;selected=candidate;}
    }
    return selected;
}

static NSUInteger VillaSashCell(unsigned cells,NSUInteger sequence) {
    NSUInteger choice=sequence%__builtin_popcount(cells);
    for(NSUInteger i=0;i<8;i++)if(cells&(1u<<i)){if(!choice)return i;choice--;}
    NSCAssert(NO,@"Empty residential sash portfolio");return 0;
}

static LCPlatePhoto Sash(LCRegionalBuilding *plan, LCFacadeRect rect, NSUInteger sequence) {
    NSInteger image;NSUInteger cell=sequence;
    if (plan.use==LCBuildingUseVilla) {
        LCVillaSash sash=VillaSash(plan,rect);image=sash.image;cell=VillaSashCell(sash.cells,sequence);
    } else {
        // Domestic glass is differentiated by actual photo content, not a
        // scaled industrial wall: curtains, planted windows, blinds and worn
        // vertical sliding sashes. Select compatible shapes (wide paired or
        // upright) from the authored atlas instead of stretching narrow photos.
        uint32_t style=LCFacadeMix(plan.seed ^ 0x153fa);
        BOOL wide=LCFacadeRectWidth(rect)>1.05f*LCFacadeRectHeight(rect);
        NSArray<NSString *> *regular=@[@"gallery", @"terrace", @"whitewash", @"limestone", @"loggia"];
        NSArray<NSString *> *paired=@[@"claret", @"blinds", @"pebble", @"oxide", @"balcony"];
        image=LCFacadeNamed((wide?paired:regular)[style%regular.count]);
    }
    NSDictionary *fit=LCFittedFacades()[image];
    NSInteger cols=[fit[@"columns"] integerValue],rows=[fit[@"rows"] integerValue];
    vector_float2 grid=LC2(cols,rows), start=LC2(cell%cols,(cell/cols)%rows);
    float jamb=fmaxf(0,[fit[@"left"] floatValue]-.025f), head=fmaxf(0,[fit[@"head"] floatValue]-.023f);
    float sill=fminf(1,[fit[@"sill"] floatValue]+.023f);
    if (plan.use==LCBuildingUseVilla) {
        jamb=[fit[@"left"] floatValue];head=[fit[@"head"] floatValue];sill=[fit[@"sill"] floatValue];
    }
    return (LCPlatePhoto){LCMeshFittedFacadeStart+image,(start+LC2(1-jamb,head))/grid,LC2(2*jamb-1,sill-head)/grid};
}

static LCPlatePhoto FrontDoor(LCRegionalBuilding *plan, LCBuildingOpening *door) {
    NSUInteger n=door.layout>=16 && door.layout<32 ? door.layout-16 : 1;
    // The white and weathered-dark single panel leaves have the same atlas
    // cell and nominal width. Keep the actual cooked opening/door layout and
    // vary its finish for a modest home without resizing a double doorway.
    if (plan.use==LCBuildingUseShack && n==1 && door.right-door.left<=1.12f) n=(plan.seed&1)?2:3;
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

// The actual porch roof uses the same slope-aligned metre mapping as its
// parent roof. In particular a gabled porch has descending, not reversed,
// tile courses on both slopes. Geometry and support extents stay unchanged.
static void PorchRoofFace(LCElevation e,NSInteger slot,vector_float3 a,vector_float3 b,
                          vector_float3 c,vector_float3 d,vector_float3 n) {
    vector_float3 points[]={a,b,c,d};
    vector_float3 normal=LCWorld(e,n),offset=LCOrigin(e);
    for (int j=0;j<4;j++) {
        vector_float3 p=offset+LCWorld(e,points[j]);
        vector_float3 local=p;local.y-=e.plan.top;
        [e.shell vertex:p normal:normal uv:LCHouseRoofUV(e.plan,local,normal) light:LCShade(e,points[j],n)];
    }
    [e.shell quad:slot];
}

// Mesh and collision both use the same fitted canopy extents, ground heights and post radius.
static void Porch(LCElevation e, LCHousePorch p) {
    NSInteger cap=LCHouseRoofSlot(e.plan), trim=LCHouseTrimSlot(e.plan);
    BOOL villa=e.plan.use==LCBuildingUseVilla;
    LCVillaFamily family=VillaFamily(e.plan);
    BOOL modern=villa&&family==LCVillaModern;
    BOOL loggia=villa && family==LCVillaMediterranean && p.count>=2 && p.depth>1.06f;
    for (unsigned i=0;i<p.count;i++) {
        float x=p.supports[i].x, z=-p.depth+.14f+p.post, base=p.supports[i].y;
        NSInteger slot=e.plan.use==LCBuildingUseVilla ? LCMeshCleanPlaster() : trim;
        if (modern) {
            // Slim dark structural post on a protective masonry shoe, the
            // exact same collision-tested support extents as before.
            float joint=fminf(base+.24f,p.soffit);
            LCPost(e,x-p.post,x+p.post,base-.18f,joint,z-p.post,z+p.post,LCMeshPlasterTrim());
            LCPost(e,x-p.post,x+p.post,joint,p.soffit,z-p.post,z+p.post,LCMeshGuardCap);
        } else LCPost(e,x-p.post,x+p.post,base-.18f,p.soffit,z-p.post,z+p.post,slot);
        if (villa&&!modern) {
            float cap=p.post+.065f;
            if (e.detail!=LCBuildingDetailSkyline) LCPost(e,x-cap,x+cap,p.soffit-.59f,p.soffit-.49f,z-cap,z+cap,LCMeshPlasterTrim());
            if (loggia && i>0) LoggiaArch(e,p.supports[i-1].x,x,p.soffit,-p.depth+.141f,2*p.post,slot);
        }
    }
    const float l=p.left,r=p.right,b=p.soffit,z=-p.depth,t=b+.10f,back=t+p.rise;
    if (!p.count && e.detail!=LCBuildingDetailSkyline && p.depth>=.6f && e.plan.use!=LCBuildingUseVilla && b>=e.plan.street+2.46f) {
        // A little door hood borne by two diagonal brackets, wholly within the
        // collision-tested canopy envelope and above the doorway approach.
        for (int j=0;j<2;j++) {
            float x=(j?r-.14f:l+.14f),h=.043f;
            vector_float3 a=LC3(x-h,b-.24f,-.015f),c=LC3(x-h,b,-p.depth+.12f), d=LC3(2*h,0,0);
            vector_float3 n=simd_normalize(LC3(0,c.z-a.z,a.y-c.y)),t=n*.07f;
            LCEmitFace(e,e.shell,trim,a,a+t,c+t,c,LC3(-1,0,0),LC2(.07f,p.depth),LCZERO,LCWHITE);
            LCEmitFace(e,e.shell,trim,c+d,c+t+d,a+t+d,a+d,LC3(1,0,0),LC2(.07f,p.depth),LCZERO,LCWHITE);
            LCEmitFace(e,e.shell,trim,a+t,a+t+d,c+t+d,c+t,n,LC2(2*h,p.depth),LCZERO,LCWHITE);
            LCEmitFace(e,e.shell,trim,c,c+d,a+d,a,-n,LC2(2*h,p.depth),LCZERO,LCWHITE);
        }
    }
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
            PorchRoofFace(e,cap,a,a+d,c+d,c,simd_normalize(LC3(j?p.rise:-p.rise,m-l,0)));
        }
        LCEmitSide(e,e.shell,trim,l,b,t,0,z,LCUNIT);
        LCEmitSide(e,e.shell,trim,r,b,t,z,0,LCUNIT);
        return;
    }
    LCSlab(e,e.shell,modern?LCMeshWoodWalk:trim,l,r,b,0,z,LC2(.50f,.85f));
    LCPlainPanel(e,e.shell,modern?LCMeshGuardCap:trim,l,r,b,t,z);
    PorchRoofFace(e,cap,LC3(l,t,z),LC3(l,back,0),LC3(r,back,0),LC3(r,t,z),
                  simd_normalize(LC3(0,-z,-p.rise)));
    for (int j=0;j<2;j++) {
        float x=j?r:l;
        vector_float3 a=LC3(x,b,0), c=LC3(x,back,0), d=LC3(x,t,z), f=LC3(x,b,z);
        LCEmitFace(e,e.shell,trim,j?f:a,j?d:c,j?c:d,j?a:f,LC3(j?1:-1,0,0),
                   LC2(p.depth,back-b),LCZERO,LCWHITE);
    }
}

// Render the existing raised threshold, not a fictional high porch. These
// shallow stoops occupy only the already verified porch/entrance approach,
// at the recorded sill and within one walkable 25cm step above ground.
static void Threshold(LCElevation e,LCBuildingOpening *door,LCHousePorch porch) {
    if (porch.depth<.60f || porch.left>door.left-.06f || porch.right<door.right+.06f) return;
    float l=door.left-.06f,r=door.right+.06f,y=fmaxf(e.plan.street,door.sill),z=-fminf(.38f,porch.depth-.12f);
    vector_float2 grade=e.wall.groundAtEnds;
    float a=simd_mix(grade.x,grade.y,l/e.wall.width),b=simd_mix(grade.x,grade.y,r/e.wall.width);
    if (y-fmaxf(a,b)<.035f || y-fminf(a,b)>.25f) return;
    NSInteger stone=Panel(@"photo_concrete");
    LCSlab(e,e.shell,stone,l,r,y,z,.20f,LCUNIT);
    LCEmitFace(e,e.shell,stone,LC3(l,a-.015f,z),LC3(l,y,z),LC3(r,y,z),LC3(r,b-.015f,z),LC3(0,0,-1),
               LC2(r-l,y-fminf(a,b)+.015f),LCZERO,LCWHITE);
    LCEmitSide(e,e.shell,stone,l,a-.015f,y,0,z,LCUNIT);
    LCEmitSide(e,e.shell,stone,r,b-.015f,y,z,0,LCUNIT);
}

// Four sides of an architrave are outside the actual cut aperture. Use a
// shared stone surround for paired French lights; their real narrow centre
// mullion remains exposed. Fixes overlapped double jambs on Mediterranean villas.
static void VillaCasing(LCElevation e,LCFacadeRect q,float minX,float maxX,float minY,float maxY,BOOL door) {
    LCVillaFamily family=VillaFamily(e.plan);
    BOOL modern=family==LCVillaModern;
    NSInteger trim=modern&&!door?LCMeshJoint:door&&family==LCVillaMediterranean?Panel(@"photo_stone"):LCMeshPlasterTrim();
    float rim=door?(modern?.17f:family==LCVillaMediterranean?.20f:.145f):(modern?.055f:.103f);
    float crown=door?(family==LCVillaMediterranean?.20f:.18f):(modern?.06f:family==LCVillaBrickTraditional?.15f:.12f);
    float sill=modern?.06f:.105f;
    float l=fmaxf(minX,q.l-rim),r=fminf(maxX,q.r+rim),top=fminf(maxY,q.t+crown);
    float bottom=door?q.b:fmaxf(minY,q.b-sill);
    float z=modern?-.030f:-.042f;
    // Jamb fronts and lintel; no part crosses glass or an entrance.
    if(l<q.l) LCPlainPanel(e,e.shell,trim,l,q.l,q.b,top,z);
    if(r>q.r) LCPlainPanel(e,e.shell,trim,q.r,r,q.b,top,z);
    if(top>q.t) LCPlainPanel(e,e.shell,trim,q.l,q.r,q.t,top,z);
    if (LCClose(e)) {
        if(l<q.l) {
            LCEmitSide(e,e.shell,trim,l,q.b,top,0,z,LCUNIT);
            LCEmitSide(e,e.shell,trim,q.l,q.b,q.t,z,0,LCUNIT);
        }
        if(r>q.r) {
            LCEmitSide(e,e.shell,trim,r,q.b,top,z,0,LCUNIT);
            LCEmitSide(e,e.shell,trim,q.r,q.b,q.t,0,z,LCUNIT);
        }
        if(top>q.t) {
            LCSlab(e,e.shell,trim,l,r,top,z,0,LCUNIT);
            LCSlab(e,e.shell,trim,q.l,q.r,q.t,0,z,LC2(.50f,.85f));
        }
    }
    if (!door&&bottom<q.b) {
        float depth=LCClose(e)?(modern?-.060f:-.095f):z;
        LCPlainPanel(e,e.shell,trim,l,r,bottom,q.b,depth);
        if (LCClose(e)) {
            LCSlab(e,e.shell,trim,l,r,q.b,depth,0,LCUNIT);
            LCSlab(e,e.shell,trim,l,r,bottom,0,depth,LC2(.50f,.85f));
            LCEmitSide(e,e.shell,trim,l,bottom,q.b,0,depth,LCUNIT);
            LCEmitSide(e,e.shell,trim,r,bottom,q.b,depth,0,LCUNIT);
        }
    }
}

// A distinct residential entry bay has an actual material hierarchy. The
// contemporary finish is a narrow full-height timber or stone portal, bounded
// by real neighboring sash/door edges; no cladding is drawn across an aperture.
static void ModernEntryField(LCElevation e,LCFacadeRect q,float l,float r,float b,float t) {
    float outerL=fmaxf(l,q.l-.52f),outerR=fminf(r,q.r+.52f);
    float low=fmaxf(b,e.plan.street+.30f),high=t-.08f;
    if(high<=q.t+.06f||outerR-outerL<=q.r-q.l+.15f)return;
    NSInteger finish=(LCFacadeMix(e.plan.seed ^ 0x78a961)&1)?LCMeshWoodWalk:Panel(@"photo_stone");
    // Measured UV continues over the jambs and head. Keep relief within the
    // existing 9.5cm facade detail envelope and behind the casing front.
    void (^surface)(float,float,float,float)=^(float a,float z,float y,float top){
        if(z<=a+.004f||top<=y+.004f)return;
        LCPanelMesh(e,e.shell,finish,a,z,y,top,-.020f,LC2(z-a,top-y),LC2(a-outerL,high-top),LCWHITE);
    };
    surface(outerL,q.l,low,high);
    surface(q.r,outerR,low,high);
    surface(q.l,q.r,q.t,high);
}

// Airy open timber shutters distinguish Mediterranean dwellings from an
// apartment row. Fit both leaves only when the actual opaque wall margins can
// receive them. A wide French pair gets a folded two-panel leaf at each end;
// their full closing spans are folded against the existing masonry, not fake
// painted stripes or an obstacle in a window/door. Keep every surface within
// the existing 9.5cm sill projection. Real inclined louver faces catch light.
static void VillaShutter(LCElevation e,float l,float r,float b,float t,BOOL folded,BOOL leftLeaf,NSInteger material) {
    float rail=.043f,front=-.087f,rear=-.038f;
    LCPlainPanel(e,e.shell,material,l,l+rail,b,t,front);
    LCPlainPanel(e,e.shell,material,r-rail,r,b,t,front);
    LCPlainPanel(e,e.shell,material,l+rail,r-rail,b,b+rail,front);
    LCPlainPanel(e,e.shell,material,l+rail,r-rail,t-rail,t,front);
    float low=b+rail,high=t-rail,left=l+rail,right=r-rail;
    if(folded) {
        // A thin stacked hinge edge signals the folded double leaf.
        float hinge=leftLeaf?r-.033f:l+.018f;
        LCPlainPanel(e,e.shell,material,hinge,hinge+.015f,b+.01f,t-.01f,-.094f);
    }
    if(LCClose(e)) {
        LCEmitSide(e,e.shell,material,l,b,t,rear,front,LCUNIT);
        LCEmitSide(e,e.shell,material,r,b,t,front,rear,LCUNIT);
        LCSlab(e,e.shell,material,l,r,t,front,rear,LCUNIT);
    }
    NSInteger count=LCClose(e)?MAX(7,lroundf((high-low)/.115f)):MAX(4,lroundf((high-low)/.25f));
    float pitch=(high-low)/count;
    for(NSInteger i=0;i<count;i++){
        float y=low+i*pitch,next=y+pitch;
        vector_float3 n=simd_normalize(LC3(0,.034f,-pitch));
        LCEmitFace(e,e.shell,material,LC3(left,y,-.078f),LC3(left,next,-.044f),LC3(right,next,-.044f),LC3(right,y,-.078f),n,
                   LC2(right-left,pitch),LC2(0,high-next),LCWHITE);
    }
}

static void VillaOpenShutters(LCElevation e,LCFacadeRect q,float l,float r) {
    if(VillaFamily(e.plan)!=LCVillaMediterranean||!e.wall.mainFront||LCFacadeRectHeight(q)<1.15f)return;
    float width=LCFacadeRectWidth(q);BOOL folded=width>=1.8f;
    float leaf=width*(folded?.25f:.5f),edge=.115f;
    if(leaf<.33f||leaf>.76f||q.l-edge-leaf<l||q.r+edge+leaf>r)return;
    NSInteger slot=(LCFacadeMix(e.plan.seed ^ 0x6ca2d1)&3)==0?LCMeshWoodWalk:LCMeshGreenPaintedTrim;
    VillaShutter(e,q.l-edge-leaf,q.l-edge,q.b,q.t,folded,YES,slot);
    VillaShutter(e,q.r+edge,q.r+edge+leaf,q.b,q.t,folded,NO,slot);
}

// A shallow French window guard, not a walkable projecting balcony. Its face
// stays inside the existing 9.5 cm sill envelope and uses the same window on
// which hit testing and the photo plate are based. Family-specific rail
// rhythms use only shared opaque materials and never alter collision.
static void VillaWindowGuard(LCElevation e,LCFacadeRect q,NSUInteger index) {
    if (!e.wall.mainFront || LCFacadeRectHeight(q)<.95f || LCFacadeRectWidth(q)<.75f) return;
    if ((index+(LCFacadeMix(e.plan.seed ^ 0x8bc4U)&1))%2) return;
    float l=q.l+.04f,r=q.r-.04f,b=q.b+.07f,t=fminf(q.t-.08f,b+.78f),z=-.094f;
    if (r-l<.65f || t-b<.5f) return;
    LCVillaFamily family=VillaFamily(e.plan);
    NSInteger metal=family==LCVillaMediterranean?LCMeshGreenPaintedTrim:LCMeshGuardCap;
    LCPlainPanel(e,e.shell,metal,l,r,t-.035f,t,z);
    LCPlainPanel(e,e.shell,metal,l,r,b,b+.035f,z);
    if (family==LCVillaModern) {
        for(int i=1;i<=3;i++) {
            float y=b+(t-b)*i/4.f;
            LCPlainPanel(e,e.shell,metal,l,r,y-.012f,y+.012f,z);
        }
    } else {
        int bars=MAX(2,(int)floorf((r-l)/.23f));
        for(int i=0;i<=bars;i++) {
            float x=l+(r-l)*i/bars;
            LCPlainPanel(e,e.shell,metal,fmaxf(l,x-.014f),fminf(r,x+.014f),b,t,z);
        }
        if (family==LCVillaMediterranean) {
            float y=b+(t-b)*.47f;
            LCPlainPanel(e,e.shell,metal,l,r,y-.014f,y+.014f,z);
        }
    }
}

static void VillaExteriorFrames(LCElevation e,NSInteger floor,float b,float t) {
    NSMutableData *groups=[NSMutableData data];LCBuildingWall *w=e.wall;
    LCHouseWindowBays(e.plan,w,floor,^(LCWindowBay window,NSUInteger sequence){
        LCFacadeRect q=window.rect;
        NSUInteger count=groups.length/sizeof(q);
        LCFacadeRect *last=count?(LCFacadeRect *)groups.mutableBytes+count-1:NULL;
        if (last&&q.l>=last->r&&q.l-last->r<.12f&&fabsf(q.b-last->b)<.02f&&fabsf(q.t-last->t)<.02f) last->r=q.r;
        else [groups appendBytes:&q length:sizeof(q)];
    });
    const LCFacadeRect *rects=groups.bytes;NSUInteger count=groups.length/sizeof(*rects);
    for (NSUInteger i=0;i<count;i++) {
        LCFacadeRect q=rects[i];
        // Half of the real opaque gap is the most each adjacent surround can
        // consume; leave a visible masonry joint even on short wall returns.
        float l=i?(rects[i-1].r+q.l)*.5f+.01f:0,r=i+1<count?(q.r+rects[i+1].l)*.5f-.01f:w.width;
        if (!floor) for (LCBuildingOpening *d in w.front.openings) {
            if(d.right<=q.l) l=fmaxf(l,(d.right+q.l)*.5f+.01f);
            if(d.left>=q.r) r=fminf(r,(q.r+d.left)*.5f-.01f);
        }
        VillaCasing(e,q,fminf(l,q.l),fmaxf(r,q.r),b,t,NO);
        VillaOpenShutters(e,q,l,r);
        if (floor>0) VillaWindowGuard(e,q,i);
    }
    if (!floor) for (LCBuildingOpening *d in w.front.openings) {
        LCFacadeRect q={d.left,d.right,fmaxf(b,d.sill),fminf(t,w.front.lintel)};
        float l=0,r=w.width,fieldL=0,fieldR=w.width;
        for (NSUInteger i=0;i<count;i++) {
            if(rects[i].r<=q.l) {l=fmaxf(l,(rects[i].r+q.l)*.5f+.01f);fieldL=fmaxf(fieldL,rects[i].r+.14f);}
            if(rects[i].l>=q.r) {r=fminf(r,(q.r+rects[i].l)*.5f-.01f);fieldR=fminf(fieldR,rects[i].l-.14f);}
        }
        for (LCBuildingOpening *other in w.front.openings) if(other!=d) {
            if(other.right<=q.l) {l=fmaxf(l,(other.right+q.l)*.5f+.01f);fieldL=fmaxf(fieldL,(other.right+q.l)*.5f+.02f);}
            if(other.left>=q.r) {r=fminf(r,(q.r+other.left)*.5f-.01f);fieldR=fminf(fieldR,(q.r+other.left)*.5f-.02f);}
        }
        if(q.t>q.b) {
            if(w.mainFront&&VillaFamily(e.plan)==LCVillaModern)ModernEntryField(e,q,fminf(fieldL,q.l),fmaxf(fieldR,q.r),b,t);
            VillaCasing(e,q,fminf(l,q.l),fmaxf(r,q.r),b,t,YES);
        }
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
            [plate insert:r depth:p.use==LCBuildingUseVilla?.16f:.20f photo:FrontDoor(p,door) lining:LCHouseTrimSlot(p) area:area];
        }
        LCHouseWindowBays(p,w,f,^(LCWindowBay bay, NSUInteger seq){
            [plate insertBay:bay photo:Sash(p,bay.rect,seq) lining:LCHouseTrimSlot(p) area:area];
        });
        // Cut the plinth out of the same wall plate before emitting a separate
        // masonry surface. The actual doorway remains flush with its authored
        // threshold; no floating or obstructive decorative foundation.
        if (!f) {
            BOOL villa=p.use==LCBuildingUseVilla;
            NSInteger baseSlot=villa && VillaFamily(p)==LCVillaMediterranean ? Panel(@"photo_stone") : Panel(@"photo_concrete");
            float plinth=fminf(t,p.street+(villa?.34f:.29f)+(p.seed%3)*.06f);
            void (^patch)(float,float,float)=^(float left,float right,float top){
                if (top<=b+.015f || right<=left+.015f) return;
                LCFacadeRect r={left,right,b,top};
                LCPlateOpening hole={{r,0,NO},{0},NSNotFound,YES};
                [plate.openings appendBytes:&hole length:sizeof(hole)];
                LCBlindPanel(e,baseSlot,left,right,b,top,0);
            };
            float left=0;
            for (NSUInteger j=0;j<=w.front.openings.count;j++) {
                LCBuildingOpening *door=j<w.front.openings.count?w.front.openings[j]:nil;
                patch(left,door?door.left:w.width,plinth);
                if (door) {
                    patch(door.left,door.right,fminf(door.sill,plinth));
                    left=door.right;
                }
            }
        }
        // The skyline renderer does not attach a dynamic street batch. Keep
        // flattened ground-floor apertures (including the addressed door)
        // in the permanent shell, just like the city storefront path.
        LCMeshBatch *batch=f ? e.upper : (e.detail==LCBuildingDetailSkyline ? e.shell : e.street);
        LCPlateSurface(e,plate,area,batch);
        if (e.detail!=LCBuildingDetailSkyline && p.use==LCBuildingUseVilla) {
            VillaExteriorFrames(e,f,b,t);
        } else if (p.use!=LCBuildingUseVilla && e.detail!=LCBuildingDetailSkyline) {
            NSInteger trim=LCHouseTrimSlot(p);
            void (^casing)(LCFacadeRect,BOOL)=^(LCFacadeRect q,BOOL door){
                float rim=p.use==LCBuildingUseVilla?.07f:.065f;
                float l=fmaxf(0,q.l-rim),r=fminf(w.width,q.r+rim),top=fminf(t,q.t+rim);
                // A slender textured exterior frame and a real recessed reveal.
                // Flat LOD retains its proportions; close adds a projecting sill.
                LCPlainPanel(e,e.shell,trim,l,q.l,q.b,top,-.023f);
                LCPlainPanel(e,e.shell,trim,q.r,r,q.b,top,-.023f);
                LCPlainPanel(e,e.shell,trim,q.l,q.r,q.t,top,-.023f);
                if (!door) {
                    float depth=LCClose(e)?.095f:.023f;
                    LCPlainPanel(e,e.shell,trim,l,r,q.b-.07f,q.b,-depth);
                    if (LCClose(e)) {
                        LCSlab(e,e.shell,trim,l,r,q.b,-depth,0,LCUNIT);
                        LCSlab(e,e.shell,trim,l,r,q.b-.07f,0,-depth,LC2(.50f,.85f));
                        LCEmitSide(e,e.shell,trim,l,q.b-.07f,q.b,0,-depth,LCUNIT);
                        LCEmitSide(e,e.shell,trim,r,q.b-.07f,q.b,-depth,0,LCUNIT);
                    }
                }
            };
            LCHouseWindowBays(p,w,f,^(LCWindowBay window, NSUInteger seq){ casing(window.rect,NO); });
            if (!f) for (LCBuildingOpening *d in w.front.openings)
                casing((LCFacadeRect){d.left,d.right,fmaxf(b,d.sill),fminf(t,w.front.lintel)},YES);
        }
    }
    if (e.detail!=LCBuildingDetailSkyline && p.use==LCBuildingUseVilla && p.floors>1 && w.width>=2.3f && w.base<=[p floorBase:1]) {
        float y=[p floorBase:1]-.08f;
        LCVillaFamily family=VillaFamily(p);
        // Masonry homes have a shallow string course; contemporary houses
        // use one narrow recessed-looking shadow line rather than a tan band.
        float h=family==LCVillaModern?.055f:.14f;
        float z=family==LCVillaModern?-.018f:-.06f;
        NSInteger belt=family==LCVillaModern?LCMeshJoint:LCMeshPlasterTrim();
        LCPlainPanel(e,e.shell,belt,0,w.width,y,y+h,z);
        if(LCClose(e)) LCSlab(e,e.shell,belt,0,w.width,y+h,z,0,LCUNIT);
    }
    if (p.use!=LCBuildingUseVilla && e.detail!=LCBuildingDetailSkyline && w.width>=1.55f && w.top>=p.top-.02f &&
        (masonry==Panel(@"bungalow-siding") || masonry==Panel(@"painted-weatherboard") || masonry==Panel(@"weathered-blue-siding"))) {
        float y=fmaxf(w.base,p.street+.33f);
        if (p.top>y+.2f) {
            // Ends terminate at the real wall corners; keep the small board in
            // the plane rather than expanding footprint at concave wings.
            NSInteger trim=LCHouseTrimSlot(p);
            LCPlainPanel(e,e.shell,trim,0,.095f,y,p.top,-.013f);
            LCPlainPanel(e,e.shell,trim,w.width-.095f,w.width,y,p.top,-.013f);
        }
    }
    LCHousePorch porch=w.front ? w.front.porch : (LCHousePorch){0};
    if (porch.depth>0) {
        Porch(e,porch);
        if (p.use!=LCBuildingUseVilla && e.detail!=LCBuildingDetailSkyline)
            for (LCBuildingOpening *door in w.front.openings) Threshold(e,door,porch);
    }
    if (w.mainFront && p.roofDetails.vertices.length) LCHouseFlue(e);
}
