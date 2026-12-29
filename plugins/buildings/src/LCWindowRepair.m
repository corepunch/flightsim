#import "LCBuilding.h"

// One maintenance job at one address, not independent random noise in each
// window. The same run of neighboring bays is refitted on every LOD and in
// the glass query. Neither the road graph nor the building packet changes.
LCWindowRepairRun LCWindowRepairForWall(LCRegionalBuilding *p, LCBuildingWall *wall) {
    LCWindowRepairRun none={0};
    if (!p.districtArt || p.open || wall.plate || !wall.runs.count || wall.facingRoof ||
        p.use==LCBuildingUseVilla || p.use==LCBuildingUseGarage || p.use==LCBuildingUseHotel ||
        p.use==LCBuildingUseSkybridge || p.style==LCBuildingStyleModern || p.style==LCBuildingStyleOffice) return none;
    NSDictionary *policy=LCDistrictArtProfile(p.districtArt)[@"windowRepair"];
    if(!policy) return none;
    unsigned board=[policy[@"boardedAddresses"] unsignedIntValue],refit=[policy[@"refittedAddresses"] unsignedIntValue];
    uint32_t ticket=((uint64_t)LCFacadeMix(p.seed ^ 0x5ba79b71u)*100)>>32;
    if(ticket>=board+refit)return none;
    NSInteger floor=LCDetachedUse(p.use)?0:1;
    if(floor>=p.floors)return none;
    // A tenant changes its own frontage. Prefer the actual public main front,
    // never a fabricated bay, roof band or a detached upper annex.
    LCBuildingWall *selected=nil;
    for(LCBuildingWall *w in p.walls) {
        if(w.plate || w.facingRoof || !w.runs.count || w.width<2 || [w firstFloor:p]>floor)continue;
        if(![w exposure:p floor:floor].length && !LCDetachedUse(p.use))continue;
        if (!selected || (w.mainFront&&!selected.mainFront) ||
            (w.mainFront==selected.mainFront && (w.streetFront>selected.streetFront ||
             (w.streetFront==selected.streetFront && w.width>selected.width))))selected=w;
    }
    if(selected!=wall)return none;
    float phase=(LCFacadeMix(p.seed ^ 0x26f74b39u)>>8)*(1.f/16777216.f);
    LCWindowFinish finish=ticket<board?LCWindowBoarded:LCWindowRefitted;
    float center=wall.width*(.17f+.66f*phase);
    return (LCWindowRepairRun){finish,floor,center,finish==LCWindowBoarded?2.05f:2.55f};
}

LCWindowFinish LCWindowFinishInRun(LCWindowRepairRun job, NSInteger floor, LCFacadeRect rect) {
    float w=LCFacadeRectWidth(rect), h=LCFacadeRectHeight(rect);
    // Fits ordinary punched windows (one or two lights), not a whole glass
    // shopfront, a clipped sliver, an industrial clerestory strip or a doorway.
    if(!job.finish || floor!=job.floor || w<.55f || w>3.2f || h<.62f || h>2.65f ||
       w>2.75f*h || fabsf(LCFacadeRectCenter(rect).x-job.center)>job.radius)return LCWindowOriginal;
    return job.finish;
}

// A joiner's cut can rotate the grain independently of the wall's UVs.
// Modulate the stock in linear vertex color rather than inventing individual
// material slots or recoloring all timber elsewhere in the neighborhood.
static void BoardFace(LCElevation e,LCMeshBatch *batch,LCFacadeRect r,float z,NSInteger slot,
                      vector_float2 uv,vector_float2 extent,vector_float3 weathering,BOOL rotate) {
    vector_float3 local[]={LC3(r.l,r.b,z),LC3(r.l,r.t,z),LC3(r.r,r.t,z),LC3(r.r,r.b,z)};
    vector_float2 corners[]={LC2(0,1),LC2(0,0),LC2(1,0),LC2(1,1)};
    vector_float3 n=LC3(0,0,-1),nw=LCWorld(e,n),origin=LCOrigin(e);
    for(int i=0;i<4;i++) {
        vector_float2 st=rotate?corners[i].yx:corners[i];
        vector_float3 color=weathering*LCShade(e,local[i],n);
        [batch vertex:origin+LCWorld(e,local[i]) normal:nw uv:uv+st*extent color:LC4(color.x,color.y,color.z,1)];
    }
    [batch quad:slot];
}

static void Fixing(LCElevation e,LCMeshBatch *batch,float x,float y,float z,float radius) {
    LCPlainPanel(e,batch,LCMeshJoint,x-radius,x+radius,y-radius,y+radius,z-.002f);
}

static void TimberInfill(LCElevation e, LCMeshBatch *batch, LCWindowBay bay, float depth) {
    LCFacadeRect r=bay.rect;
    float w=LCFacadeRectWidth(r), h=LCFacadeRectHeight(r);
    uint32_t seed=LCFacadeMix(e.plan.seed ^ (uint32_t)lroundf(r.l*100));
    unsigned stock=LCFacadeMix(e.plan.seed ^ 0x9be074a3u)&3;
    BOOL salvaged=stock<=1, plywood=stock==3;
    NSInteger material=salvaged?LCArchitecturePanelNamed(@"weathered-blue-siding"):LCMeshWoodWalk;
    // Brown, sun-grey or old painted stock. Never freshly varnished orange.
    vector_float3 tint=salvaged?LC3(.79f,.84f,.80f):plywood?LC3(.60f,.76f,.86f):LC3(.47f,.67f,.83f);
    if(e.detail==LCBuildingDetailSkyline) {
        BoardFace(e,batch,r,0,material,LC2(.03f,.07f),LC2(w*.59f,h*.65f),tint,plywood);return;
    }
    float front=depth*.55f, seam=.012f;
    if(plywood) {
        // Standard-width sheets share a butt joint rather than a stretched
        // eight-foot-wide wood texture. Interior bracing leaves only its
        // fixings exposed; the original window reveal remains outside it.
        NSInteger sheets=MAX(1,(NSInteger)ceilf(w/1.22f));
        for(NSInteger i=0;i<sheets;i++) {
            float x=r.l+w*i/sheets,end=r.l+w*(i+1)/sheets, left=x+(i?seam:0);
            if(i)LCPlainPanel(e,batch,LCMeshWindowRecess,x,left,r.b,r.t,depth);
            BoardFace(e,batch,(LCFacadeRect){left,end,r.b,r.t},front,material,
                      LC2((seed&127)*.017f+i*.29f,.08f),LC2(h*.53f,(end-left)*.74f),tint*(1-i*.035f),YES);
            if(LCClose(e))for(int row=0;row<2;row++)for(int col=0;col<2;col++)
                Fixing(e,batch,col?end-.083f:left+.083f,r.b+h*(row?.77f:.23f),front,.008f);
        }
        return;
    }
    NSInteger count=MAX(3,MIN(16,lroundf(h/.208f)));
    float pitch=h/count, b=r.b;
    // Crop within a single existing scanned timber, not across a painted
    // seam. Independent saw cuts keep adjacent boards from repeating knots.
    static const float starts[]={.045f,.18f,.34f,.51f,.69f,.84f};
    for(NSInteger i=0;i<count;i++) {
        uint32_t plank=LCFacadeMix(seed+i);
        float offset=(((plank>>7)&255)/255.f-.5f)*pitch*.18f;
        float t=(i+1==count?r.t:r.b+(i+1)*pitch+offset);
        float y=b+(i?seam:0), z=front+(depth>0 ? (plank&3)*.002f:0);
        if(i) {
            LCPlainPanel(e,batch,LCMeshWindowRecess,r.l,r.r,b,y,depth);
            if(depth>0)LCSlab(e,batch,material,r.l,r.r,y,depth,z,LC2(.51f,.74f));
        }
        float top=.77f+(plank>>8 & 15)*.01f,u0=((plank>>12)&255)*.015f;
        vector_float2 uv=salvaged?LC2(u0,starts[(plank>>20)%6]):LC2(u0,(plank>>20 & 255)*.021f);
        vector_float2 extent=salvaged?LC2(w*.83f,.08f):LC2(w*.59f,(t-y)*.96f);
        BoardFace(e,batch,(LCFacadeRect){r.l,r.r,y,t},z,material,uv,extent,tint*top,NO);
        if(LCClose(e))for(int j=0;j<2;j++) {
            float margin=.047f+((plank>>(j?3:12))&15)*.0012f;
            float y0=b+pitch*(.37f+((plank>>4)&7)*.035f);
            Fixing(e,batch,j?r.r-margin:r.l+margin,y0,z,.005f);
        }
        b=t;
    }
}

static LCPlatePhoto ReplacementGlass(LCRegionalBuilding *plan, LCFacadeRect bay) {
    // Measured white-blind and curtain glass photographed on the existing
    // calibrated elevations. Register only the interior of ONE light,
    // excluding the donor outer frame, wall, central mullion and sill.
    uint32_t job=LCFacadeMix(plan.seed ^ 0x29b87213u);
    NSInteger image=LCFacadeNamed((job&1)?@"blinds":@"azure");
    NSDictionary *fit=LCFittedFacades()[image];
    NSInteger cols=[fit[@"columns"] integerValue],rows=[fit[@"rows"] integerValue];
    uint32_t room=LCFacadeMix(job ^ (uint32_t)lroundf(bay.l*100));
    NSInteger cell=room%(cols*rows);
    float jamb=[fit[@"left"] floatValue],head=[fit[@"head"] floatValue],sill=[fit[@"sill"] floatValue];
    float left=jamb+.085f*(1-2*jamb),right=.5f-.085f*(1-2*jamb);
    float top=head+.11f*(sill-head),bottom=sill-.12f*(sill-head);
    vector_float2 grid=LC2(cols,rows), start=LC2(cell%cols,cell/cols);
    return (LCPlatePhoto){LCMeshFittedFacadeStart+image,(start+LC2(right,top))/grid,LC2(left-right,bottom-top)/grid};
}

void LCDrawWindowRepair(LCElevation e, LCMeshBatch *batch, LCWindowBay bay, float depth, NSSet *damage) {
    if(bay.finish==LCWindowBoarded){TimberInfill(e,batch,bay,depth);return;}
    NSCParameterAssert(bay.finish==LCWindowRefitted);
    LCFacadeRect r=bay.rect;
    float thickness=fminf(depth,.032f), front=depth-thickness;
    NSInteger frame=LCMeshPlasterTrim();  // light painted joinery, no luminous sash
    NSData *lights=LCWindowBayPanes(bay);
    const LCFacadeRect *panes=lights.bytes;
    // A single pane photo is sampled INSIDE its glass, not a second outer
    // sash or facade pasted on top. Retain the game's working night response.
    LCPlatePhoto glass=ReplacementGlass(e.plan,r);
    for(NSUInteger i=0;i<lights.length/sizeof(*panes);i++) {
        LCFacadeRect p=panes[i];
        if([damage containsObject:LCFacadeRectKey(p)]) LCPlainPanel(e,batch,LCMeshWindowRecess,p.l,p.r,p.b,p.t,depth);
        else {
            // Stay inside one photographed pane. Neighboring fitted lights
            // get consecutive parts of the SAME image (no repeated reflections).
            LCPlatePhoto photo=LCPlateCrop(glass,p,r);
            LCPanelMesh(e,batch,photo.slot,p.l,p.r,p.b,p.t,depth,photo.size,photo.origin,LCWHITE);
        }
        if(thickness>0)LCLining(e,(LCFacadeCut){p,thickness,NO},batch,frame,front,.7f,nil);
    }
    LCWindowBayBars(bay,^(LCFacadeRect bar, BOOL vertical){
        (void)vertical;LCPlainPanel(e,batch,frame,bar.l,bar.r,bar.b,bar.t,front);
    });
}
