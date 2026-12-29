#import "LCBuilding.h"

// A service flag is emitted only after three real outward rays across an
// exposed industrial forecourt reach the road before another footprint.
// This is *opaque* service cladding, not a shallow driveable opening. All
// new geometry lies within the original wall plane or a .045m recess.
static NSInteger LCServicePhoto(NSString *name) {
    NSArray *panels = LCArchitectureCatalog()[@"panels"];
    for (NSUInteger i = 0; i < panels.count; i++)
        if ([panels[i][@"name"] isEqualToString:name]) return LCMeshPanelStart() + i;
    [NSException raise:NSInternalInconsistencyException format:@"Missing service facade photo %@", name];
    return NSNotFound;
}

static void LCServicePanel(LCElevation e, NSInteger slot, float scale, float l, float r, float b, float t, float depth) {
    if (r <= l || t <= b) return;
    // Existing non-residential panel palette repeats every two metres.
    // Correct the photographed source's metric crop in local wall UVs.
    LCPanelMesh(e, e.shell, slot, l, r, b, t, depth, LC2(r-l,t-b)*scale, LCBlindUV(e,l,t)*scale, LCWHITE);
}

static void LCServiceVent(LCElevation e, NSInteger cladding, float scale, LCFacadeRect bay, LCFacadeRect vent) {
    // Cut one opaque backing region, leave the rest of the real photo sheet.
    LCServicePanel(e,cladding,scale,bay.l,vent.l,bay.b,bay.t,0);
    LCServicePanel(e,cladding,scale,vent.r,bay.r,bay.b,bay.t,0);
    LCServicePanel(e,cladding,scale,vent.l,vent.r,bay.b,vent.b,0);
    LCServicePanel(e,cladding,scale,vent.l,vent.r,vent.t,bay.t,0);
    // Existing CC0 steel plate, dark and ordinary shared photo slots. No
    // transparent window, door, collision hole or oversized protrusion.
    LCServicePanel(e,LCMeshJoint,1,vent.l,vent.r,vent.b,vent.t,LCClose(e) ? .045f : 0);
    if (!LCClose(e)) return;
    LCLining(e,(LCFacadeCut){vent,.045f,NO},e.shell,11,0,.60f,nil);
    float step=(vent.t-vent.b)/6.0f;
    for (int i=1;i<6;i++) {
        float y=vent.b+i*step;
        LCServicePanel(e,11,1,vent.l+.045f,vent.r-.045f,y-.025f,y+.025f,.012f);
    }
}

BOOL LCIndustrialServiceWallLayout(LCRegionalBuilding *plan, LCBuildingWall *wall, LCIndustrialServiceLayout *out) {
    if (plan.open || plan.style!=LCBuildingStyleFactory || plan.use!=LCBuildingUseEnclosed || !wall.serviceWall ||
        wall.facingRoof || wall.plate || wall.runs.count || wall.front.openings.count || wall.width<12 || wall.top-wall.base<3.5f) return NO;
    float footing=fminf(wall.top-2.0f,fmaxf(wall.base+.45f,plan.street+.62f));
    float top=wall.top-.19f;
    NSInteger count=MAX(2,MIN(12,lroundf(wall.width/5.5f)));
    if(out) *out=(LCIndustrialServiceLayout){footing,top,top-.88f-fminf(.78f,(top-footing)*.22f),wall.width/count,.18f,count};
    return YES;
}
BOOL LCIndustrialBayHasVent(LCRegionalBuilding *plan, LCBuildingWall *wall, LCIndustrialServiceLayout layout, NSInteger bay) {
    uint32_t phase=LCFacadeMix((uint32_t)plan.seed ^ (uint32_t)lroundf(wall.start.x*32) ^ (uint32_t)lroundf(wall.start.y*32));
    return (phase+bay)%3==0 && layout.top-layout.footing>2.8f;
}
BOOL LCIndustrialServiceWallEligible(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    return LCIndustrialServiceWallLayout(plan,wall,NULL);
}

BOOL LCIndustrialServiceWallDraw(LCElevation e) {
    LCBuildingWall *wall=e.wall;
    LCRegionalBuilding *plan=e.plan;
    LCIndustrialServiceLayout layout;
    if(!LCIndustrialServiceWallLayout(plan,wall,&layout)) return NO;
    // The full height remains physically opaque. Cladding has an integral
    // rhythm between concrete footing, steel mullions and pressed top trim.
    NSInteger cladding=LCServicePhoto(@"photo_corrugated");
    float b=wall.base,t=wall.top,width=wall.width;
    float footing=layout.footing,top=layout.top;
    LCBlindPanel(e,8,0,width,b,footing,0);
    LCServicePanel(e,11,1,0,width,top,t,0);
    float photoScale=2.0f/3.2f;
    if(e.detail==LCBuildingDetailSkyline) {
        LCServicePanel(e,cladding,photoScale,0,width,footing,top,0);
        return YES;
    }
    float pitch=layout.pitch,rib=layout.rib;
    // Two end channels and independent stamped infill panels. Every bay
    // meets exactly the next steel strip without coplanar faces or cracks.
    LCServicePanel(e,11,1,0,rib*.5f,footing,top,0);
    for(NSInteger i=0;i<layout.count;i++) {
        float l=i*pitch+rib*.5f,r=(i+1)*pitch-rib*.5f;
        LCFacadeRect bay={l,r,footing,top};
        if (LCIndustrialBayHasVent(plan,wall,layout,i)) {
            float cx=(l+r)*.5f,half=fminf(1.05f,(r-l)*.31f);
            LCServiceVent(e,cladding,photoScale,bay,(LCFacadeRect){cx-half,cx+half,layout.ventBottom,top-.88f});
        } else LCServicePanel(e,cladding,photoScale,l,r,footing,top,0);
        LCServicePanel(e,11,1,r,fminf(width,r+rib),footing,top,0);
    }
    return YES;
}

BOOL LCIndustrialBlindWallDraw(LCElevation e) {
    LCRegionalBuilding *plan=e.plan;
    LCBuildingWall *wall=e.wall;
    if (plan.open || plan.style!=LCBuildingStyleFactory || plan.use!=LCBuildingUseEnclosed ||
        wall.plate || wall.runs.count || wall.front.openings.count) return NO;
    // These three photographs are complete wall _assemblies_, not seamless
    // y-axis materials: two show a single masonry footing below siding, one
    // shows a single broad stripe. Repeating the entire photo every 2m makes
    // arbitrary candy stripes. Only genuinely blind walls switch materials;
    // surveyed storefronts/doors, painted advertising and open fuel canopies
    // still retain their established architecture and material rules.
    NSInteger old=LCBlindWallSlot(plan);
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    NSInteger index=old-LCMeshPanelStart();
    if(index<0 || (NSUInteger)index>=panels.count) return NO;
    NSString *name=panels[index][@"name"];
    BOOL base=[@[@"building_side4",@"building_side6"] containsObject:name];
    if (!base && ![name isEqual:@"wall_steel_corrugated_2tone"]) return NO;
    float footing=wall.base;
    // A single real plinth at street level is sensible on the photographs
    // that depict one. An upper blind roof band is not another ground floor.
    if(base && wall.base<=plan.street+.3f && wall.top-wall.base>=3.f) {
        footing=fminf(wall.top-.6f,fmaxf(wall.base+.55f,plan.street+.70f));
        LCServicePanel(e,LCServicePhoto(@"photo_brick"),2.f/4.f,0,wall.width,wall.base,footing,0);
    }
    LCServicePanel(e,LCServicePhoto(@"photo_corrugated"),2.f/3.2f,0,wall.width,footing,wall.top,0);
    return YES;
}
