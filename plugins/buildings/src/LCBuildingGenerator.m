#import "LCBuilding.h"

LCBuildingDetail LCBuildingDetailLevel(LCBuildingDetail previous, float distance) {
    if (distance < (previous == LCBuildingDetailClose ? 72 : 56)) return LCBuildingDetailClose;
    if (distance < (previous == LCBuildingDetailSkyline ? 155 : 180)) return LCBuildingDetailFlat;
    return LCBuildingDetailSkyline;
}

// Ink bounds, not transparent atlas cells. Packed once, never
// measured from textures during rendering. Coordinates use exclusive ends.
static const simd_ushort4 LCGraffitiInk[] = {
#include "LCGraffitiBounds.inc"
};

static uint32_t LCWallPaintSeed(LCBuildingWall *wall, LCRegionalBuilding *plan) {
    // Include the wall location so parallel blind walls of the same block
    // do not repeat the very same tag.
    uint32_t location = (uint32_t)(int32_t)lroundf(wall.start.x*16)*0x85ebca6bU ^
                        (uint32_t)(int32_t)lroundf(wall.start.y*16)*0xc2b2ae35U;
    uint32_t bearing = (uint32_t)((atan2f(wall.along.y, wall.along.x) + (float)M_PI) * 100);
    return LCFacadeMix((uint32_t)plan.seed ^ location ^ (bearing * 0x9e3779b9U));
}

// These inks are narrow single-colour handstyles; most read as signatures,
// unlike the wide bubble-letter outlines, stencils and multi-colour pieces.
static const unsigned LCHandstyles[] = {0,1,2,5,7,8,10,11,13,14,15,16};
static BOOL LCIsHandstyle(unsigned art) {
    for (unsigned i=0;i<sizeof(LCHandstyles)/sizeof(*LCHandstyles);++i)
        if (LCHandstyles[i]==art) return YES;
    return NO;
}

BOOL LCBuildingWallMural(LCBuildingWall *wall, LCRegionalBuilding *plan, LCBuildingMural *mural) {
    // Paint only a surveyed blind panel or the verified windowless roof
    // band. Utility/advertising walls may contain independent garage doors,
    // tenant signage or loading entrances and are never painted over, except
    // verified opaque industrial service cladding with no real opening.
    if (plan.style >= LCBuildingStyleArtDeco || LCDetachedUse(plan.use) || plan.open || plan.use == LCBuildingUseGarage || plan.use == LCBuildingUseSkybridge ||
        wall.plate || (wall.utilityWall && !LCIndustrialServiceWallEligible(plan,wall)) || wall.advertising != LCBuildingAdvertisingNone || wall.width < 4.56f) return NO;
    NSNumber *roof = wall.facingRoof;
    if (!roof && wall.base > plan.street + 1 && wall.top == plan.top) roof = @(wall.base);
    NSRange band = [wall roofBand:plan];
    if (wall.runs.count && band.location == NSNotFound) return NO;
    float floor = fmaxf(roof ? roof.floatValue : plan.street, wall.base);
    float ceiling = band.location == NSNotFound ? wall.top : [plan floorBase:NSMaxRange(band)];
    uint32_t code=LCWallPaintSeed(wall,plan);
    BOOL rough = plan.style == LCBuildingStyleFactory || plan.style == LCBuildingStyleTenement ||
                 plan.style == LCBuildingStyleWeathered;
    unsigned chance;
    if (roof) chance = wall.top-floor >= 6 ? 42 : 12;
    else if (rough) chance = 72;
    else if (plan.style == LCBuildingStyleOffice || plan.style == LCBuildingStyleModern || plan.use == LCBuildingUseHotel)
        chance = 12;
    else chance = plan.style == LCBuildingStyleHistoric ? 22 : 40;
    if (code % 100 >= chance) return NO;
    if (band.location != NSNotFound) floor = fmaxf(floor, [plan floorBase:band.location]);
    float l = .28f, r = wall.width-.28f;
    // Bay ribs and recessed vents are not a continuous paintable surface.
    LCIndustrialServiceLayout layout;
    if (LCIndustrialServiceWallLayout(plan,wall,&layout)) {
        NSInteger bay = (code >> 16) % layout.count;
        // Place on one solid bay, beside rather than across a recessed vent.
        if (LCIndustrialBayHasVent(plan,wall,layout,bay)) bay = bay+1<layout.count ? bay+1 : bay-1;
        l = bay*layout.pitch + layout.rib*.5f+.18f;
        r = (bay+1)*layout.pitch - layout.rib*.5f-.18f;
        floor = fmaxf(floor,layout.footing);
        ceiling = fminf(ceiling,layout.top);
    }
    float bottom = floor + (roof ? .20f + (code >> 8 & 3)*.06f : .34f+(code >> 8 & 7)*.09f);
    if ([wall hasBase:plan] && bottom < [plan floorBase:1]) return NO;
    unsigned tag = code>>28;
    if (!roof && rough && ((code>>22)&3)==0) tag=16+((code>>24)&3);
    float requested = 4.f + ((code>>11)&15)*(4.f/15);
    // Broad ground-level blind masonry reads well from the road. Retain the
    // rough-wall graphics, service-bay markings and rooftop handstyles.
    if (!roof && !wall.utilityWall && tag<16 && wall.width>=10.f && requested>=5.75f)
        tag = 24+((code>>19)&3);
    else if (!roof && !wall.utilityWall && LCIsHandstyle(tag)) {
        // A 6m one-stroke signature on every other wall looks like a scaled
        // sticker. Prefer real throw-ups here; keep occasional standalone
        // roller-sized writing, plus the small overpainting on full pieces.
        uint32_t ink=LCFacadeMix(code^0x5061696eU);
        if (ink%5!=0) {
            static const unsigned wide[]={3,4,6,9,12,17,18};
            tag=wide[(ink>>7)%(rough?7:5)];
        }
    }
    simd_ushort4 ink = LCGraffitiInk[tag];
    float aspect = (float)(ink.z-ink.x)/(ink.w-ink.y);
    float width = fminf(requested,fminf(r-l,(ceiling-bottom-.12f)*aspect));
    if (width < 4.f) return NO;
    float fraction = .12f + (code >> 17 & 63)*.012f;
    float center = l+(r-l-width)*fraction+width*.5f;
    if (!roof && plan.siteGround) {
        // Only when emitting this static wall, not per frame. Grade can
        // change along a long mural, especially at the top of a sloping lot.
        simd_float2 outside = wall.start+LC2(wall.along.y,-wall.along.x)*.04f;
        NSInteger steps=(NSInteger)ceilf(width);
        for (NSInteger i=0;i<=steps;i++) {
            float u=center+width*((float)i/steps-.5f);
            bottom=fmaxf(bottom,plan.siteGround(outside+wall.along*u)+.25f);
        }
        width=fminf(width,(ceiling-bottom-.12f)*aspect);
        if (width<4.f) return NO;
    }
    *mural = (LCBuildingMural){tag,center-width*.5f,bottom,width,width/aspect};
    return YES;
}

// The dedicated ghost-sign row has source-measured dimensions, including 2–5 pixels
// of clear padding around the alpha bounds. Keep their physical aspect exact.
static const vector_float4 LCGhostCrops[] = {
    {6,74,250,182},{6,70,250,185},{6,35,250,220},{6,68,250,187}
};
BOOL LCBuildingWallGhostSign(LCBuildingWall *wall,LCRegionalBuilding *plan,LCBuildingMural *sign) {
    LCIndustrialServiceLayout layout;LCBuildingMural old;
    if(!LCIndustrialServiceWallLayout(plan,wall,&layout) || LCBuildingWallMural(wall,plan,&old))return NO;
    // Stable per-wall marks on the road-facing opaque service cladding, not
    // generic advertising on occupied frontages. Never replace prior murals.
    uint32_t location=(uint32_t)(int32_t)lroundf(wall.start.x*16)*0x85ebca6bU ^
                      (uint32_t)(int32_t)lroundf(wall.start.y*16)*0xc2b2ae35U;
    uint32_t code=LCFacadeMix(plan.seed ^ location ^ 0x47d12f28U);
    if(code%100>=75 || wall.width<22 || wall.top-wall.base<5.5f)return NO;
    NSInteger index=(code>>10)&3;
    vector_float4 crop=LCGhostCrops[index];float ratio=(crop.z-crop.x)/(crop.w-crop.y);
    float bottom=layout.footing+.24f,top=layout.ventBottom-.35f;
    float width=fminf(4.5f,fminf(layout.pitch-layout.rib-.24f,(top-bottom)*ratio));
    if(width<2.8f)return NO;
    float height=width/ratio;
    // Center in a real uncluttered bay, not over the sheet junction or vent.
    NSInteger bay=1+(code>>17)%MAX(1,layout.count-2);
    float left=(bay+.5f)*layout.pitch-width*.5f;
    *sign=(LCBuildingMural){20+index,left,bottom+(top-bottom-height)*.60f,width,height};
    return YES;
}

BOOL LCBuildingWallOverpaint(LCBuildingWall *wall, LCRegionalBuilding *plan,
                             LCBuildingMural primary, LCBuildingMural *tag) {
    // Smaller writing on an existing, older fill. Not another primary and
    // never a sticker scattered independently across unpainted facades.
    if (primary.index<24 || primary.width<5.75f) return NO;
    uint32_t code=LCFacadeMix(LCWallPaintSeed(wall,plan)^0x4e6f7465U);
    if (code%6!=0) return NO;
    unsigned index=LCHandstyles[(code>>6)%(sizeof(LCHandstyles)/sizeof(*LCHandstyles))]; simd_ushort4 ink=LCGraffitiInk[index];
    float aspect=(float)(ink.z-ink.x)/(ink.w-ink.y);
    float width=fminf(primary.width*(.21f+((code>>14)&7)*.012f),primary.height*.55f*aspect);
    float side=(code>>18)&1 ? .84f : .16f;
    float bottom=primary.bottom+(primary.height-width/aspect)*(.19f+((code>>19)&3)*.07f);
    *tag=(LCBuildingMural){index,primary.left+(primary.width-width)*side,bottom,width,width/aspect};
    return YES;
}

static void LCInkPanel(LCElevation e,LCBuildingMural print) {
    simd_ushort4 ink=LCGraffitiInk[print.index];
    const float texel=print.width/(ink.z-ink.x);
    vector_float2 extent=LC2(ink.x-ink.z-2,ink.w-ink.y+2)/LC2(1024,2048);
    vector_float2 origin=LC2(ink.z+1,ink.y-1)/LC2(1024,2048);
    LCPanelMesh(e,e.shell,LCMeshStreetArt,print.left-texel,print.left+print.width+texel,
                print.bottom-texel,print.bottom+print.height+texel,-.024f,extent,origin,LCWHITE);
}

static void LCStreetArt(LCElevation e) {
    LCBuildingMural print;
    if(LCBuildingWallMural(e.wall,e.plan,&print)) {
        LCInkPanel(e,print);
        // Same z and same alpha element, emitted in painter's order. No
        // fragment writes depth; both layers test only the opaque wall.
        LCBuildingMural tag;
        if (LCBuildingWallOverpaint(e.wall,e.plan,print,&tag)) LCInkPanel(e,tag);
    } else if(LCBuildingWallGhostSign(e.wall,e.plan,&print)) {
        NSInteger index=print.index-20;vector_float4 crop=LCGhostCrops[index];
        vector_float2 origin=LC2(index*256+crop.z,1280+crop.y)/LC2(1024,2048);
        vector_float2 size=LC2(crop.x-crop.z,crop.w-crop.y)/LC2(1024,2048);
        LCPanelMesh(e,e.shell,LCMeshStreetArt,print.left,print.left+print.width,print.bottom,
                    print.bottom+print.height,-.024f,size,origin,LCWHITE);
    }
}

void LCRoofAccess(LCElevation e, vector_float2 core) {
    float l = core.x, r = core.y, crest = e.plan.top + (r - l > 3 ? 1.65f : 0.85f);
    LCPost(e, l, r, e.plan.top, crest, 0.28f, 1.92f, 8);
    LCSlab(e, e.shell, 34, l - 0.08f, r + 0.08f, crest, 0.2f, 2, LCUNIT);
    LCPanelMesh(e, e.shell, 32, l + 0.38f, r - 0.38f, e.plan.top + 0.22f, e.plan.top + 0.64f, 0.25f, LCUNIT, LCZERO, LCWHITE);
}

static void LCUpperFloors(LCElevation e, NSInteger first) {
    LCBuildingFront *front = e.wall.front;
    LCBuildingRoof *roof = e.plan.roofDetails;
    LCWindowRepairRun repair=LCWindowRepairForWall(e.plan,e.wall);
    if (LCClose(e) && front.hasCore) LCRoofAccess(e, front.core);
    if (e.detail != LCBuildingDetailSkyline && front && roof.vertices.length &&
        roof.finish != LCBuildingRoofGlass && roof.finish != LCBuildingRoofPlanted) {
        LCRoofFittings(e, roof, front);
    }
    for (NSInteger floor = first; floor < e.plan.floors;) {
        NSRange range = [e.wall exposure:e.plan floor:floor];
        if (range.location == NSNotFound) {
            NSRange band = [e.wall roofBand:e.plan];
            NSInteger end = NSMaxRange(band);
            NSCAssert(band.location != NSNotFound && end > floor, @"Missing surveyed roof band");
            LCFacadePanel(e, 0, e.wall.width, [e.plan floorBase:floor], [e.plan floorBase:end], 0);
            LCStreetArt(e);
            floor = end;
            continue;
        }
        for (LCBuildingRun *run in e.wall.runs) {
            if(e.plan.style==LCBuildingStyleArtDeco || e.plan.style==LCBuildingStyleGrandHotel) {
                // The authored single run reserves real window-free stone
                // corner zones. Fill the unoccupied wall, not a second run.
                float lo=[e.plan floorBase:floor],hi=[e.plan floorBase:NSMaxRange(range)];
                LCFacadePanel(e,0,run.left,lo,hi,0);
                LCFacadePanel(e,run.right,e.wall.width,lo,hi,0);
            }
            if (!run.count) {
                LCFacadePanel(e, run.left, run.right, [e.plan floorBase:floor], [e.plan floorBase:NSMaxRange(range)], 0);
            } else {
                LCMeshBatch *batch = floor == 0 ? e.street : e.upper;
                for (LCPhotoTile *tile in LCPhotoElevationTiles(e.plan, run, range)) {
                    NSInteger course=repair.finish?[e.plan floorIndexAt:LCFacadeRectCenter(tile.area).y]:0;
                    LCPlateSurface(e,LCPhotoElevationPlateForWall(tile,e.detail,repair,course),tile.area,batch);
                }
            }
        }
        floor = NSMaxRange(range);
    }
}

// Original landmark architecture uses the same shell/upper groups, wall AO,
// palette and roof geometry as the ordinary city. Gothic glass is fixed
// ecclesiastical infill, not an ordinary damageable residential window.
static void LCLandmarkStrip(LCElevation e, NSInteger slot, float x0, float x1,
                            float y0, float y1, float t0, float t1, float z) {
    LCEmitFace(e,e.shell,slot,LC3(x0,y0,z),LC3(x0,t0,z),LC3(x1,t1,z),LC3(x1,y1,z),
               LC3(0,0,-1),LC2(x1-x0,fmaxf(t0-y0,t1-y1)),LC2(x0,0),LCWHITE);
}

static float LCGothicPoint(float u) {
    // Two circular arcs meet at an actual Gothic apex (not a semicircle).
    float d=1.f+fabsf(u);
    return sqrtf(fmaxf(0,4.f-d*d))/sqrtf(3.f);
}

static void LCGothicBay(LCElevation e,float left,float right,float bottom,float top,BOOL rose) {
    float span=right-left,height=top-bottom;
    if(span<1.9f||height<2.8f) {LCPlainPanel(e,e.shell,LCMeshStone,left,right,bottom,top,0);return;}
    float center=(left+right)*.5f;
    float half=rose?fminf(span*.29f,height*.32f):fminf(span*.27f,height*.25f);
    float sill=rose?(bottom+top)*.5f:bottom+height*.17f;
    float spring=rose?sill:top-height*.28f;
    float rise=rose?half:fminf(half*1.72f,height*.19f);
    float l=center-half,r=center+half;
    LCPlainPanel(e,e.shell,LCMeshStone,left,l,bottom,top,0);
    LCPlainPanel(e,e.shell,LCMeshStone,r,right,bottom,top,0);
    int strips=rose?16:10;
    for(int i=0;i<strips;i++) {
        float u0=-1.f+2.f*i/strips,u1=-1.f+2.f*(i+1)/strips;
        float x0=center+half*u0,x1=center+half*u1;
        float a0=rose?sqrtf(fmaxf(.0004f,1-u0*u0)):LCGothicPoint(u0);
        float a1=rose?sqrtf(fmaxf(.0004f,1-u1*u1)):LCGothicPoint(u1);
        float b0=rose?sill-rise*a0:sill,b1=rose?sill-rise*a1:sill;
        float t0=spring+rise*a0,t1=spring+rise*a1;
        LCLandmarkStrip(e,LCMeshStone,x0,x1,bottom,bottom,b0,b1,0);
        LCLandmarkStrip(e,LCMeshStone,x0,x1,t0,t1,top,top,0);
        LCLandmarkStrip(e,LCMeshWindowRecess,x0,x1,b0,b1,t0,t1,.16f);
        // Real reveal geometry surrounds the recessed dark glazing.
        float dx=x1-x0,dy=t1-t0;
        LCEmitFace(e,e.shell,LCMeshStone,LC3(x0,t0,.16f),LC3(x0,t0,0),LC3(x1,t1,0),LC3(x1,t1,.16f),
                   simd_normalize(LC3(dy,-dx,0)),LC2(hypotf(dx,dy),.16f),LCZERO,LCWHITE);
        if(rose) {
            dy=b1-b0;
            LCEmitFace(e,e.shell,LCMeshStone,LC3(x0,b0,0),LC3(x0,b0,.16f),LC3(x1,b1,.16f),LC3(x1,b1,0),
                       simd_normalize(LC3(-dy,dx,0)),LC2(hypotf(dx,dy),.16f),LCZERO,LCWHITE);
        }
    }
    if (!rose) {
        LCEmitSide(e,e.shell,LCMeshStone,l,sill,spring,0,.16f,LCUNIT);
        LCEmitSide(e,e.shell,LCMeshStone,r,sill,spring,.16f,0,LCUNIT);
        LCSlab(e,e.shell,LCMeshStone,l,r,sill,0,.16f,LCUNIT);
    } else {
        LCEmitSide(e,e.shell,LCMeshStone,l,sill-rise*.02f,sill+rise*.02f,0,.16f,LCUNIT);
        LCEmitSide(e,e.shell,LCMeshStone,r,sill-rise*.02f,sill+rise*.02f,.16f,0,LCUNIT);
    }
    // Narrow mullion and transom divide the glazing without covering masonry.
    float lower=rose?sill-rise+.07f:sill;
    LCPlainPanel(e,e.shell,LCMeshStone,center-.055f,center+.055f,lower,spring+rise-.07f,.115f);
    float transom=rose?sill:sill+(spring-sill)*.65f;
    LCPlainPanel(e,e.shell,LCMeshStone,l+.065f,r-.065f,transom-.045f,transom+.045f,.115f);
}

static void LCGothicElevation(LCElevation e) {
    float width=e.wall.width,bottom=e.wall.base,top=e.wall.top;
    BOOL portal=e.wall.front!=nil && [e.wall hasBase:e.plan];
    if(portal) {LCGroundFront(e);bottom=fmaxf(bottom,[e.plan floorBase:1]);}
    if(top<=bottom+.01f)return;
    if(portal && width>=10.f && top-bottom>=5.f) {
        // A central recessed rose above the actual closed entrance.
        float a=width*.25f,b=width*.75f;
        LCGothicBay(e,0,a,bottom,top,NO);
        LCGothicBay(e,a,b,bottom,top,YES);
        LCGothicBay(e,b,width,bottom,top,NO);
    } else {
        int bays=MAX(1,(int)lroundf(width/4.7f));
        for(int i=0;i<bays;i++) LCGothicBay(e,width*i/bays,width*(i+1)/bays,bottom,top,NO);
    }
    // Low-relief masonry piers retain their actual stone lighting and stay
    // within the corner/partition margins, away from windows and doors.
    if(width>2.5f && top-bottom>3.f) {
        float pier=fminf(.34f,width*.065f);
        LCPost(e,.035f,pier,bottom,top-.22f,-.12f,0,LCMeshStone);
        LCPost(e,width-pier,width-.035f,bottom,top-.22f,-.12f,0,LCMeshStone);
        LCLedge(e,e.shell,0,width,top,.16f,.18f,0,LCMeshStone,NULL);
    }
}

static void LCLandmarkTrim(LCElevation e) {
    float width=e.wall.width,b=e.wall.base,t=e.wall.top;
    if (width<2.5f || t-b<2.7f || e.plan.style<LCBuildingStyleArtDeco ||
            e.plan.style==LCBuildingStyleGothic) return;
    BOOL hotel=e.plan.style==LCBuildingStyleGrandHotel;
    float pier=fminf(hotel?.38f:.24f,width*.065f);
    // Vertical Art Deco ribs and grand-hotel masonry pilasters occupy only
    // the wall corners; the existing measured window/door mesh is untouched.
    BOOL left=YES,right=YES;
    for (LCBuildingRun *run in e.wall.runs) if(run.count) {
        left &= run.left>=pier+.025f; right &= run.right<=width-pier-.025f;
    }
    for (LCBuildingOpening *opening in e.wall.front.openings) {
        left &= opening.left>=pier+.025f; right &= opening.right<=width-pier-.025f;
    }
    if(left) LCPost(e,.035f,pier,b+.10f,t-.24f,-.10f,0,LCMeshStone);
    if(right) LCPost(e,width-pier,width-.035f,b+.10f,t-.24f,-.10f,0,LCMeshStone);
    LCLedge(e,e.shell,0,width,t+.08f,hotel?.20f:.16f,.14f,0,LCMeshStone,NULL);
    if (hotel && e.wall.front && [e.wall hasBase:e.plan] && e.plan.floors>1)
        LCLedge(e,e.shell,0,width,[e.plan floorBase:1]+.06f,.13f,.10f,0,LCMeshStone,NULL);
}

static void LCElevationBuild(LCElevation e) {
    LCBuildingWall *wall = e.wall;
    LCRegionalBuilding *plan = e.plan;
    float width = wall.width;
    if (plan.style==LCBuildingStyleGothic) {LCGothicElevation(e);return;}
    if (LCDetachedUse(plan.use)) { LCHouseElevation(e); return; }
    if (wall.plate) {
        LCPlateSurface(e, wall.plate, (LCFacadeRect){0, width, wall.base, wall.top}, e.upper);
        return;
    }
    if (plan.open) {
        float band = (wall.top - wall.base) * 0.25f;
        if (plan.use == LCBuildingUseFuel) {
            LCPlainPanel(e, e.shell, 40, 0, width, wall.base, wall.base + band, 0);
            LCPlainPanel(e, e.shell, 7, 0, width, wall.base + band, wall.base + 2 * band, 0);
            LCPlainPanel(e, e.shell, plan.stripe, 0, width, wall.base + 2 * band, wall.top, 0);
        } else if(plan.use==LCBuildingUseShelter) {
            // Residential carport: clean supported canopy perimeter, not the
            // same raw cast wall as an industrial shed. Split the exact fascia
            // geometry so a narrow folded dark flashing terminates the face.
            float seam=fminf(wall.top,wall.base+.10f);
            LCPlainPanel(e,e.shell,LCMeshGuardCap,0,width,wall.base,seam,0);
            LCPlainPanel(e,e.shell,LCMeshPlasterTrim(),0,width,seam,wall.top,0);
        } else LCPlainPanel(e, e.shell, 8, 0, width, wall.base, wall.top, 0);
        return;
    }
    if (plan.use == LCBuildingUseGarage) {
        LCParkingBays(e);
        return;
    }
    if (!wall.runs.count) {
        if (LCIndustrialServiceWallDraw(e) || LCIndustrialBlindWallDraw(e)) {LCStreetArt(e);return;}
        LCFacadePanel(e, 0, width, wall.base, wall.top, 0);
        LCStreetArt(e);
        return;
    }
    BOOL streetFloor = [wall hasBase:plan];
    NSInteger first = streetFloor ? 1 : [wall firstFloor:plan];
    float base = [plan floorBase:first];
    if (streetFloor) LCGroundFront(e);
    else LCFacadePanel(e, 0, width, wall.base, base, 0);
    if (first < plan.floors) LCUpperFloors(e, first);
}

static void LCBuildSupport(LCMeshBatch *batch, LCBuildingSupport *post, LCRegionalBuilding *plan, LCBuildingDetail detail) {
    vector_float2 u = post.along, v = LC2(-u.y, u.x);
    void (^block)(NSInteger, vector_float2, float, float, float, BOOL) =
        ^(NSInteger slot, vector_float2 extent, float base, float top, float offset, BOOL cap) {
            if (top <= base) return;
            vector_float2 center = post.center + u * offset, a = u * extent.x, b = v * extent.y;
            vector_float2 ring[] = {center - a - b, center + a - b, center + a + b, center - a + b};
            for (int i = 0; i < 4; i++) {
                vector_float2 p = ring[i], q = ring[(i + 1) % 4], d = simd_normalize(q - p);
                vector_float3 n = LC3(d.y, 0, -d.x);
                float width = simd_distance(p, q);
                [batch vertex:LC3(p.x, base, p.y) normal:n uv:LC2(0, top - base) light:0.62f];
                [batch vertex:LC3(p.x, top, p.y) normal:n uv:LCZERO light:0.85f];
                [batch vertex:LC3(q.x, top, q.y) normal:n uv:LC2(width, 0) light:0.85f];
                [batch vertex:LC3(q.x, base, q.y) normal:n uv:LC2(width, top - base) light:0.62f];
                [batch quad:slot];
            }
            if (cap) {
                for (int i = 3; i >= 0; i--) {
                    vector_float2 p = ring[i];
                    [batch vertex:LC3(p.x, top, p.y) normal:LC3(0, 1, 0) uv:p light:0.8f];
                }
                [batch quad:slot];
            }
        };
    float base = post.ground;
    if (plan.use == LCBuildingUseShelter) {
        // The open-canopy building use is distinct from fuel kiosks and
        // civic street-furniture shelters. In Smena it is exactly 29 fitted
        // villa carports. These are its real supports: same four faces and
        // footprint, subdivided only in height, with a masonry shoe and dark
        // painted steel above. No new obstacle or reduction of parking space.
        float shoe=fminf(base+.27f,plan.bottom),head=fmaxf(shoe,plan.bottom-.12f);
        if(detail==LCBuildingDetailSkyline)block(LCMeshGuardCap,post.extent,base-.3f,plan.bottom,0,NO);
        else {
            block(LCMeshPlasterTrim(),post.extent,base-.3f,shoe,0,NO);
            block(LCMeshGuardCap,post.extent,shoe,head,0,NO);
            block(LCMeshPlasterTrim(),post.extent,head,plan.bottom,0,NO);
        }
        return;
    }
    if (plan.use != LCBuildingUseFuel) {
        block(8, post.extent, base - 0.3f, plan.bottom, 0, NO);
        return;
    }
    float scale = post.extent.x / 1.45f, island = base + 0.18f;
    block(7, LC2(0.23f, 0.23f) * scale, base - 0.3f, plan.bottom, -0.68f * scale, NO);
    if (detail == LCBuildingDetailSkyline) return;
    block(8, post.extent, base - 0.3f, island, 0, YES);
    float offset = 0.48f * scale;
    block(plan.stripe, LC2(0.52f, 0.32f) * scale, island, island + 0.96f, offset, NO);
    block(39, LC2(0.54f, 0.33f) * scale, island + 0.96f, island + 1.85f, offset, YES);
    if (detail != LCBuildingDetailClose) return;
    block(41, LC2(0.38f, 0.345f) * scale, island + 1.13f, island + 1.57f, offset, NO);
    block(40, LC2(0.56f, 0.35f) * scale, island + 1.72f, island + 1.83f, offset, NO);
    const vector_float2 hose[] = {{0.5f, 1.66f}, {0.69f, 1.5f}, {0.78f, 0.36f}, {0.7f, 0.18f}, {0.55f, 0.24f}, {0.46f, 1.02f}};
    for (int sign = -1; sign <= 1; sign += 2) {
        vector_float3 normal = LC3(v.x * sign, 0, v.y * sign);
        for (int i = 0; i < 5; i++) {
            vector_float2 p = hose[i], q = hose[i + 1], side = simd_normalize(LC2(q.y - p.y, p.x - q.x)) * 0.026f;
            vector_float2 ends[] = {p - side, q - side, q + side, p + side};
            for (int j = 0; j < 4; j++) {
                vector_float2 s = ends[j], point = post.center + u * (offset + s.x * scale) + v * (sign * 0.36f * scale);
                [batch vertex:LC3(point.x, island + s.y, point.y) normal:normal uv:LCZERO light:0.8f];
            }
            [batch quad:41];
        }
    }
}

@interface LCBuildingOutput ()
@property(nonatomic, readwrite) LCMesh *shell, *upper, *street, *balconies;
@end
@implementation LCBuildingOutput
@end

LCBuildingOutput *LCBuildingGenerate(NSArray<LCRegionalBuilding *> *plans, NSArray<NSNumber *> *levels,
                                    LCBuildingDamage *broken, NSArray<LCGarage *> *garages) {
    NSCParameterAssert(levels.count == plans.count);
    LCMeshBatch *shell = [LCMeshBatch new], *upper = [LCMeshBatch new], *street = [LCMeshBatch new], *balconies = [LCMeshBatch new];
    for (NSUInteger i = 0; i < plans.count; i++) {
        LCRegionalBuilding *plan = plans[i];
        LCBuildingDetail detail = levels[i].integerValue;
        LCRoofAtDetail(shell, plan, detail);
        if (plan.use == LCBuildingUseGarage) LCParkingColumns(shell, plan, detail, garages ?: @[]);
        for (LCBuildingSupport *post in plan.supports) LCBuildSupport(shell, post, plan, detail);
        for (LCBuildingWall *wall in plan.walls) {
            __attribute__((objc_precise_lifetime)) LCWallContacts *contacts = detail == LCBuildingDetailSkyline ? nil : [LCWallContacts new];
            LCElevation elevation = {.plan = plan, .wall = wall, .shell = shell, .upper = upper, .street = street,
                .balconies = balconies, .broken = broken, .contacts = contacts, .detail = detail};
            LCElevationBuild(elevation);
            LCLandmarkTrim(elevation);
            LCFinishWall(elevation);
        }
    }
    LCBuildingOutput *output = [LCBuildingOutput new];
    output.shell = shell.mesh;
    output.upper = upper.mesh;
    output.street = street.mesh;
    output.balconies = balconies.mesh;
    return output;
}

LCBuildingOutput *LCBuildingGenerateAtDetail(NSArray<LCRegionalBuilding *> *plans, LCBuildingDetail detail) {
    NSMutableArray *levels = [NSMutableArray arrayWithCapacity:plans.count];
    for (NSUInteger i = 0; i < plans.count; i++) [levels addObject:@(detail)];
    return LCBuildingGenerate(plans, levels, nil, nil);
}
