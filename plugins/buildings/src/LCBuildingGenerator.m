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

static vector_float2 LCGraffitiPageOrigin(NSInteger page,vector_float2 original) {
    return (original-LC2((page%2)*512,(page/2)*512))/512.f;
}
static void LCInkPanel(LCElevation e,LCBuildingMural print,BOOL overpaint) {
    simd_ushort4 ink=LCGraffitiInk[print.index];
    const float texel=print.width/(ink.z-ink.x);
    NSInteger page=LCStreetArtPageForIndex(print.index);
    vector_float2 extent=LC2(ink.x-ink.z-2,ink.w-ink.y+2)/512.f;
    vector_float2 origin=LCGraffitiPageOrigin(page,LC2(ink.z+1,ink.y-1));
    NSCAssert(origin.x<=1 && origin.y>=0 && origin.x+extent.x>=0 && origin.y+extent.y<=1,@"Graffiti gutter crosses its owning page");
    LCPanelMesh(e,e.shell,LCMeshStreetArtPageSlot(page,overpaint),print.left-texel,print.left+print.width+texel,
                print.bottom-texel,print.bottom+print.height+texel,-.024f,extent,origin,LCWHITE);
}

static void LCStreetArt(LCElevation e) {
    LCBuildingMural print;
    if(LCBuildingWallMural(e.wall,e.plan,&print)) {
        LCInkPanel(e,print,NO);
        // Complete source pages are separate material groups, so explicitly
        // classify painted signatures as a later painter layer. Both alpha
        // layers still test only opaque wall depth at the exact same plane.
        LCBuildingMural tag;
        if (LCBuildingWallOverpaint(e.wall,e.plan,print,&tag)) LCInkPanel(e,tag,YES);
    } else if(LCBuildingWallGhostSign(e.wall,e.plan,&print)) {
        NSInteger index=print.index-20;vector_float4 crop=LCGhostCrops[index];
        NSInteger page=LCStreetArtPageForIndex(print.index);
        vector_float2 origin=LCGraffitiPageOrigin(page,LC2(index*256+crop.z,1280+crop.y));
        vector_float2 size=LC2(crop.x-crop.z,crop.w-crop.y)/512.f;
        NSCAssert(origin.x<=1 && origin.y>=0 && origin.x+size.x>=0 && origin.y+size.y<=1,@"Ghost sign crosses its owning page");
        LCPanelMesh(e,e.shell,LCMeshStreetArtPageSlot(page,NO),print.left,print.left+print.width,print.bottom,
                    print.bottom+print.height,-.024f,size,origin,LCWHITE);
    }
}

void LCRoofAccess(LCElevation e, vector_float2 core) {
    float l = core.x, r = core.y, crest = e.plan.top + (r - l > 3 ? 1.65f : 0.85f);
    LCPost(e, l, r, e.plan.top, crest, 0.28f, 1.92f, 8);
    LCSlab(e, e.shell, 34, l - 0.08f, r + 0.08f, crest, 0.2f, 2, LCUNIT);
    LCPanelMesh(e, e.shell, 32, l + 0.38f, r - 0.38f, e.plan.top + 0.22f, e.plan.top + 0.64f, 0.25f, LCUNIT, LCZERO, LCWHITE);
}

// Exposed Art Deco pilasters occupy only a gap certified by the actual
// measured openings for this tile, not a painted line crossing glass.
static int LCRibCompare(const void *a,const void *b) {
    float x=((const LCFacadeRect *)a)->l,y=((const LCFacadeRect *)b)->l;
    return (x>y)-(x<y);
}
static void LCArtDecoRibs(LCElevation e,LCPhotoTile *tile,LCPlate *plate) {
    if(e.plan.style!=LCBuildingStyleArtDeco||tile.masonry||e.detail==LCBuildingDetailSkyline)return;
    NSUInteger n=plate.openings.length/sizeof(LCPlateOpening);if(n<2)return;
    LCFacadeRect *bounds=malloc(n*sizeof(*bounds));if(!bounds)return;
    const LCPlateOpening *open=plate.openings.bytes;
    for(NSUInteger i=0;i<n;i++)bounds[i]=open[i].bay.rect;
    qsort(bounds,n,sizeof(*bounds),LCRibCompare);
    float right=bounds[0].r;
    for(NSUInteger i=1;i<n;i++) {
        float gap=bounds[i].l-right;
        if(gap>.39f) {
            float x=right+gap*.5f,w=fminf(.19f,gap*.28f);
            if(x-w*.5f>tile.area.l+.07f&&x+w*.5f<tile.area.r-.07f)
                LCPost(e,x-w*.5f,x+w*.5f,tile.area.b,tile.area.t,-.085f,0,LCMeshLandmarkAshlar());
        }
        right=fmaxf(right,bounds[i].r);
    }
    free(bounds);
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
            if(LCBuildingLandmarkMargins(e.plan.style)) {
                // The authored single run reserves real window-free stone
                // corner zones. Fill the unoccupied wall, not a second run.
                float lo=[e.plan floorBase:floor],hi=[e.plan floorBase:NSMaxRange(range)];
                LCFacadePanel(e,0,run.left,lo,hi,0);
                LCFacadePanel(e,run.right,e.wall.width,lo,hi,0);
            }
            if (!run.count) {
                LCFacadePanel(e, run.left, run.right, [e.plan floorBase:floor], [e.plan floorBase:NSMaxRange(range)], 0);
            } else {
                for (LCPhotoTile *tile in LCPhotoElevationTiles(e.plan, run, range)) {
                    NSInteger course=repair.finish?[e.plan floorIndexAt:LCFacadeRectCenter(tile.area).y]:0;
                    LCPlate *plate=LCPhotoElevationPlateForWall(tile,e.detail,repair,course);
                    if (floor == 0) LCPlateSurface(e,plate,tile.area,e.street);
                    else LCUpperPhotoSurface(e,plate,tile.area);
                    LCArtDecoRibs(e,tile,plate);
                }
            }
        }
        floor = NSMaxRange(range);
    }
}

// Authored landmark geometry uses the same metric material/visibility
// streams as ordinary buildings. Gothic glass is opaque, fixed ecclesiastical
// infill, not an ordinary residential damage window or an invented interior.
static void LCLandmarkPolygon(LCElevation e,NSInteger slot,const simd_float3 *points,int count) {
    simd_float3 n=LC3(0,0,-1),normal=LCWorld(e,n),origin=LCOrigin(e);
    for(int i=0;i<count;i++) {
        simd_float3 p=points[i];
        [e.shell vertex:origin+LCWorld(e,p) normal:normal uv:LC2(p.x,-p.y) light:LCShade(e,p,n)];
    }
    if(count==3)[e.shell triangle:slot];else [e.shell quad:slot];
}
static void LCLandmarkFace(LCElevation e,NSInteger slot,simd_float3 a,simd_float3 b,simd_float3 c,simd_float3 d) {
    const simd_float3 points[]={a,b,c,d};
    LCLandmarkPolygon(e,slot,points,4);
}
static void LCLandmarkStrip(LCElevation e, NSInteger slot, float x0,float x1,float y0,float y1,float t0,float t1,float z) {
    if(x1-x0<.0001f || fmaxf(t0-y0,t1-y1)<.0001f)return;
    const simd_float3 points[]={LC3(x0,y0,z),LC3(x0,t0,z),LC3(x1,t1,z),LC3(x1,y1,z)};
    // A pointed fanlight closes to zero height at each spring. Emit its
    // three distinct corners in original winding instead of a zero-area face.
    if(t0==y0){LCLandmarkPolygon(e,slot,points+1,3);return;}
    if(t1==y1){LCLandmarkPolygon(e,slot,points,3);return;}
    LCLandmarkPolygon(e,slot,points,4);
}
static void LCAshlar(LCElevation e,float l,float r,float b,float t) {
    LCLandmarkStrip(e,LCMeshLandmarkAshlar(),l,r,b,b,t,t,0);
}
static float LCGothicPoint(float u) {
    // Two circular arcs meet at an actual Gothic apex (not a semicircle).
    float d=1.f+fabsf(u);
    return sqrtf(fmaxf(0,4.f-d*d))/sqrtf(3.f);
}
static void LCRosetteRing(LCElevation e,simd_float2 center,float outer,float inner,float z,int segments) {
    NSInteger trim=LCMeshPlasterTrim();
    for(int i=0;i<segments;i++) {
        float a=2*M_PI*i/segments,b=2*M_PI*(i+1)/segments;
        simd_float2 u=LC2(cosf(a),sinf(a)),v=LC2(cosf(b),sinf(b));
        simd_float2 p=center+u*outer,q=center+u*inner,r=center+v*inner,t=center+v*outer;
        LCLandmarkFace(e,trim,LC3(p.x,p.y,z),LC3(q.x,q.y,z),LC3(r.x,r.y,z),LC3(t.x,t.y,z));
    }
}
static void LCRosette(LCElevation e,float x,float y,float radius) {
    simd_float2 center={x,y};float rim=fminf(.19f,radius*.14f),inner=radius-rim;
    int scale=e.detail==LCBuildingDetailSkyline?1:2;
    LCRosetteRing(e,center,radius+rim,inner,-.045f,12*scale);
    LCRosetteRing(e,center,inner*.66f,inner*.66f-rim*.55f,.08f,10*scale);
    LCRosetteRing(e,center,inner*.21f,inner*.11f,.075f,8*scale);
    int spokes=6*scale;
    for(int i=0;i<spokes;i++) {
        float angle=2*M_PI*i/spokes;simd_float2 u=LC2(cosf(angle),sinf(angle)),v=LC2(-u.y,u.x)*rim*.30f;
        simd_float2 a=center+u*inner*.18f-v,b=a+2*v,c=center+u*inner+v,d=c-2*v;
        LCLandmarkFace(e,LCMeshPlasterTrim(),LC3(a.x,a.y,.09f),LC3(b.x,b.y,.09f),LC3(c.x,c.y,.09f),LC3(d.x,d.y,.09f));
    }
}
static void LCGothicBay(LCElevation e,float left,float right,float bottom,float top,BOOL rose) {
    float span=right-left,height=top-bottom;
    if(span<1.9f||height<2.8f) {LCAshlar(e,left,right,bottom,top);return;}
    float center=(left+right)*.5f;
    float half=rose?fminf(span*.29f,height*.32f):fminf(span*.27f,height*.25f);
    float sill=rose?(bottom+top)*.5f:bottom+height*.17f;
    float spring=rose?sill:top-height*.28f;
    float rise=rose?half:fminf(half*1.72f,height*.19f);
    float l=center-half,r=center+half,frame=fminf(.14f,half*.15f);
    NSInteger stone=LCMeshLandmarkAshlar(),trim=LCMeshPlasterTrim();
    LCAshlar(e,left,l,bottom,top);LCAshlar(e,r,right,bottom,top);
    // Keep an even strip count so both arches meet at the apex. A straight
    // sill needs only one stone panel across the entire distant opening.
    BOOL skyline=e.detail==LCBuildingDetailSkyline;
    int strips=skyline ? (rose?12:4) : (rose?24:12);
    if(skyline && !rose)LCAshlar(e,l,r,bottom,sill);
    for(int i=0;i<strips;i++) {
        float u0=-1.f+2.f*i/strips,u1=-1.f+2.f*(i+1)/strips;
        float x0=center+half*u0,x1=center+half*u1;
        float a0=rose?sqrtf(fmaxf(.0004f,1-u0*u0)):LCGothicPoint(u0);
        float a1=rose?sqrtf(fmaxf(.0004f,1-u1*u1)):LCGothicPoint(u1);
        float b0=rose?sill-rise*a0:sill,b1=rose?sill-rise*a1:sill;
        float t0=spring+rise*a0,t1=spring+rise*a1;
        if(!skyline || rose)LCLandmarkStrip(e,stone,x0,x1,bottom,bottom,b0,b1,0);
        LCLandmarkStrip(e,stone,x0,x1,t0,t1,top,top,0);
        LCLandmarkStrip(e,LCMeshLandmarkStainedGlass(),x0,x1,b0,b1,t0,t1,.20f);
        // Real reveal geometry surrounds the recessed fixed glazing.
        float dx=x1-x0,dy=t1-t0;
        LCEmitFace(e,e.shell,stone,LC3(x0,t0,.20f),LC3(x0,t0,0),LC3(x1,t1,0),LC3(x1,t1,.20f),
                   simd_normalize(LC3(dy,-dx,0)),LC2(hypotf(dx,dy),.20f),LCZERO,LCWHITE);
        if(rose) {
            dy=b1-b0;
            LCEmitFace(e,e.shell,stone,LC3(x0,b0,0),LC3(x0,b0,.20f),LC3(x1,b1,.20f),LC3(x1,b1,0),
                       simd_normalize(LC3(-dy,dx,0)),LC2(hypotf(dx,dy),.20f),LCZERO,LCWHITE);
        } else if(!skyline) {
            LCLandmarkStrip(e,trim,x0,x1,t0-frame*.50f,t1-frame*.50f,t0+frame,t1+frame,-.065f);
        }
    }
    if(rose) {LCRosette(e,center,sill,rise);return;}
    LCEmitSide(e,e.shell,stone,l,sill,spring,0,.20f,LCUNIT);
    LCEmitSide(e,e.shell,stone,r,sill,spring,.20f,0,LCUNIT);
    LCSlab(e,e.shell,stone,l,r,sill,0,.20f,LCUNIT);
    // The recess is closed on all sides. Omit the narrow applied mouldings
    // in the skyline while retaining the glass, stone and buttresses.
    if(skyline)return;
    // Actual molded jambs, sill ledge, a thick central mullion and a pair
    // of transoms. Vertical divisions remain in the physical glass plane.
    LCPost(e,l-frame,l+frame*.55f,sill,spring,-.075f,0,trim);
    LCPost(e,r-frame*.55f,r+frame,sill,spring,-.075f,0,trim);
    LCLedge(e,e.shell,l-frame,r+frame,sill,.14f,.13f,0,trim,NULL);
    LCLandmarkStrip(e,trim,center-frame*.32f,center+frame*.32f,sill,sill,spring+rise-.09f,spring+rise-.09f,.11f);
    for(int i=1;i<=2;i++) {
        float transom=sill+(spring-sill)*i/3;
        LCLandmarkStrip(e,trim,l+.07f,r-.07f,transom-.035f,transom-.035f,transom+.035f,transom+.035f,.11f);
    }
}
// Fixed pairs of boards fill the actual surveyed rectangular doorway. The
// native door trigger is untouched. Door grain runs *up* the leaf; narrow iron
// straps taper away from each real hinge instead of dividing the wood in four.
static void LCGothicLeaves(LCElevation e,float l,float r,float b,float t,float depth) {
    float center=(l+r)*.5f,half=(r-l)*.5f,h=t-b,seam=fminf(.018f,half*.025f);
    LCPanelMesh(e,e.shell,LCMeshJoint,l,r,b,t,depth+.025f,LC2(1,1),LCZERO,LCWHITE);
    for(int side=0;side<2;side++) {
        float a=side?center+seam*.5f:l,c=side?r:center-seam*.5f;
        LCEmitFace(e,e.shell,LCMeshWoodWalk,LC3(a,t,depth),LC3(c,t,depth),LC3(c,b,depth),LC3(a,b,depth),
                   LC3(0,0,-1),LC2(h*.52f,(c-a)*.84f),LC2(side*.42f,.11f),LC4(.73f,.73f,.89f,.89f));
        if(!LCClose(e))continue;
        float hinge=side?c:a,dir=side?-1:1,leaf=c-a;
        for(int i=0;i<2;i++){
            float y=b+h*(i?.76f:.27f),hh=fminf(.033f,h*.018f);
            float x0=hinge+dir*.035f,x1=hinge+dir*leaf*.73f;
            float left=fminf(x0,x1),right=fmaxf(x0,x1),h0=side?hh*.30f:hh,h1=side?hh:hh*.30f;
            LCLandmarkStrip(e,LCMeshJoint,left,right,y-h0,y-h1,y+h0,y+h1,depth-.015f);
        }
        // Forged drop pull in front of its escutcheon. Muted metal, not a
        // glowing marker. Both rings and hinge straps share existing material.
        float x=center+(side?1:-1)*fminf(.115f,leaf*.30f),y=b+.48f*h,rad=fminf(.067f,leaf*.15f);
        LCPost(e,x-.031f,x+.031f,y+.005f,y+.11f,depth-.032f,depth,LCMeshJoint);
        for(int j=0;j<8;j++){
            float p=2*M_PI*j/8,q=2*M_PI*(j+1)/8;
            simd_float2 P=LC2(cosf(p),sinf(p)),Q=LC2(cosf(q),sinf(q)),C=LC2(x,y);
            simd_float2 a0=C+P*rad,b0=C+P*rad*.64f,c0=C+Q*rad*.64f,d0=C+Q*rad;
            LCLandmarkFace(e,LCMeshGuardCap,LC3(a0.x,a0.y,depth-.065f),LC3(b0.x,b0.y,depth-.065f),
                           LC3(c0.x,c0.y,depth-.065f),LC3(d0.x,d0.y,depth-.065f));
        }
    }
}

// A stepped archivolt needs both the front stone blocks and their soffits.
// The three jambs continue into the same three curved orders, not a pair of
// freestanding pillars with a painted triangle hanging several metres above.
static void LCGothicDoorway(LCElevation e,float l,float r,float b,float t,float bottom,float top,float margin){
    NSInteger stone=LCMeshLandmarkAshlar(),trim=LCMeshPlasterTrim(),glass=LCMeshLandmarkStainedGlass();
    float center=(l+r)*.5f,half=(r-l)*.5f;
    float band=fminf(.105f,margin*.30f),rise=fmaxf(0,fminf(half*1.52f,top-t-band*3.1f-.045f));
    float depth=.20f;
    LCAshlar(e,l,r,bottom,b);
    LCGothicLeaves(e,l,r,b,t,depth);
    LCEmitSide(e,e.shell,stone,l,b,t,0,depth,LCUNIT);
    LCEmitSide(e,e.shell,stone,r,b,t,depth,0,LCUNIT);
    if(rise<.20f || band<.025f) {
        LCAshlar(e,l,r,t,top);LCSlab(e,e.shell,stone,l,r,t,depth,0,LCUNIT);
        return;
    }
    const int count=LCClose(e)?12:(e.detail==LCBuildingDetailSkyline?6:8);
    for(int j=0;j<count;j++){
        float u=-1.f+2.f*j/count,v=-1.f+2.f*(j+1)/count;
        float y0=LCGothicPoint(u),y1=LCGothicPoint(v);
        float x0=center+half*u,x1=center+half*v,t0=t+rise*y0,t1=t+rise*y1;
        // Cut the actual arched infill out of the masonry: a small glazed
        // tympanum sits back with the oak, under a real shaded stone reveal.
        LCLandmarkStrip(e,stone,x0,x1,t0,t1,top,top,0);
        LCLandmarkStrip(e,glass,x0,x1,t,t,t0,t1,depth);
        LCEmitFace(e,e.shell,trim,LC3(x0,t0,depth),LC3(x0,t0,0),LC3(x1,t1,0),LC3(x1,t1,depth),
                   simd_normalize(LC3(t1-t0,-(x1-x0),0)),LC2(hypotf(x1-x0,t1-t0),depth),LCZERO,LCWHITE);
        for(int k=0;k<3;k++){
            float hi=(k+1)*band,lo=k*band,z=-.055f*(k+1),prev=-.055f*k;
            float a0=center+(half+lo)*u,a1=center+(half+lo)*v,c0=center+(half+hi)*u,c1=center+(half+hi)*v;
            float b0=t+(rise+lo)*y0,b1=t+(rise+lo)*y1,d0=t+(rise+hi)*y0,d1=t+(rise+hi)*y1;
            NSInteger face=k==1?stone:trim;
            LCLandmarkFace(e,face,LC3(a0,b0,z),LC3(c0,d0,z),LC3(c1,d1,z),LC3(a1,b1,z));
            LCEmitFace(e,e.shell,face,LC3(a0,b0,prev),LC3(a0,b0,z),LC3(a1,b1,z),LC3(a1,b1,prev),
                       simd_normalize(LC3(b1-b0,-(a1-a0),0)),LC2(hypotf(a1-a0,b1-b0),prev-z),LCZERO,LCWHITE);
        }
    }
    for(int side=0;side<2;side++)for(int k=0;k<3;k++){
        float edge=side?r:l,sgn=side?1:-1,a=edge+sgn*k*band,c=edge+sgn*(k+1)*band;
        float lo=fminf(a,c),hi=fmaxf(a,c);
        LCPost(e,lo,hi,b,t,-.055f*(k+1),0,k==1?stone:trim);
        if(k==2) {
            LCLedge(e,e.shell,lo-.035f,hi+.035f,b+.21f,.17f,.11f,0,stone,NULL);
            LCLedge(e,e.shell,lo-.04f,hi+.04f,t+.012f,.18f,.095f,0,trim,NULL);
        }
    }
    LCLandmarkStrip(e,trim,l,r,t-.035f,t-.035f,t+.045f,t+.045f,depth-.055f);
    float m=fminf(.031f,half*.07f);
    LCLandmarkStrip(e,trim,center-m,center+m,t,t,t+rise*.955f,t+rise*.955f,depth-.04f);
}

static void LCGothicPortal(LCElevation e,float bottom,float top) {
    float width=e.wall.width;
    if(!e.wall.front.openings.count) {LCAshlar(e,0,width,bottom,top);return;}
    // The survey owns the real door's location, sill, lintel and width. A
    // monumental carved arch surrounds the closed leaves, no fake shop bays.
    float cursor=0;
    NSArray<LCBuildingOpening *> *openings=e.wall.front.openings;
    for(NSUInteger i=0;i<openings.count;i++) {
        LCBuildingOpening *opening=openings[i];
        float l=opening.left,r=opening.right,b=fmaxf(bottom,opening.sill),t=fminf(top,e.wall.front.lintel);
        float leftLimit=i?(openings[i-1].right+l)*.5f:0;
        float rightLimit=i+1<openings.count?(r+openings[i+1].left)*.5f:width;
        float center=(l+r)*.5f,half=fminf((r-l)*.5f+.95f,fminf(center-leftLimit,rightLimit-center));
        float pl=center-half,pr=center+half;
        NSCAssert(pl>=cursor-.002f&&t>b&&half>=(r-l)*.5f,@"Invalid Gothic surveyed portal clearance");
        if(pl-cursor>=2.2f) LCGothicBay(e,cursor,pl,bottom,top,NO); else LCAshlar(e,cursor,pl,bottom,top);
        LCAshlar(e,pl,l,bottom,top);LCAshlar(e,r,pr,bottom,top);
        LCGothicDoorway(e,l,r,b,t,bottom,top,fminf(l-pl,pr-r));
        cursor=pr;
    }
    if(width-cursor>=2.2f) LCGothicBay(e,cursor,width,bottom,top,NO); else LCAshlar(e,cursor,width,bottom,top);
}
static void LCGothicElevation(LCElevation e) {
    float width=e.wall.width,bottom=e.wall.base,top=e.wall.top;
    BOOL portal=e.wall.front!=nil && [e.wall hasBase:e.plan];
    NSInteger trim=LCMeshPlasterTrim(),stone=LCMeshLandmarkAshlar();
    if(portal) {
        float floor=fmaxf(bottom,[e.plan floorBase:1]);LCGothicPortal(e,bottom,floor);bottom=floor;
        LCLedge(e,e.shell,0,width,bottom+.055f,.16f,.12f,0,trim,NULL);
    }
    if(top<=bottom+.01f)return;
    if(portal && width>=10.f && top-bottom>=5.f) {
        float a=width*.25f,b=width*.75f;
        LCGothicBay(e,0,a,bottom,top,NO);LCGothicBay(e,a,b,bottom,top,YES);LCGothicBay(e,b,width,bottom,top,NO);
    } else {
        int bays=MAX(1,(int)lroundf(width/4.7f));
        for(int i=0;i<bays;i++) LCGothicBay(e,width*i/bays,width*(i+1)/bays,bottom,top,NO);
        // The tall side elevation reads as real buttressed Gothic masonry,
        // rather than one flat row of empty rectangular panels.
        if(top-bottom>6)for(int i=1;i<bays;i++) {
            float x=width*i/bays;
            LCPost(e,x-.19f,x+.19f,bottom,top-.18f,-.18f,0,stone);
            LCPost(e,x-.26f,x+.26f,bottom,bottom+fminf(3.2f,(top-bottom)*.27f),-.22f,0,trim);
        }
    }
    if(width>2.5f && top-bottom>3.f) {
        float pier=fminf(.34f,width*.065f);
        LCPost(e,.035f,pier,bottom,top-.22f,-.12f,0,stone);
        LCPost(e,width-pier,width-.035f,bottom,top-.22f,-.12f,0,stone);
        LCLedge(e,e.shell,0,width,top,.18f,.18f,0,trim,NULL);
    }
}
static void LCLandmarkTrim(LCElevation e) {
    float width=e.wall.width,b=e.wall.base,t=e.wall.top;
    if(width<2.5f||t-b<2.7f||e.plan.style<LCBuildingStyleArtDeco||e.plan.style==LCBuildingStyleGothic||LCBuildingLandmarkSolid(e.plan.style))return;
    BOOL hotel=e.plan.style==LCBuildingStyleGrandHotel||e.plan.style==LCBuildingStyleSeasideHotel;
    NSInteger stone=e.plan.style==LCBuildingStyleIndustrialLandmark||e.plan.style==LCBuildingStyleMarketHall?LCMeshBrick:LCMeshLandmarkAshlar();
    NSInteger trim=e.plan.style==LCBuildingStyleModernGlass?LCMeshGuardCap:LCMeshPlasterTrim();
    float pier=fminf(hotel?.38f:.24f,width*.065f);
    BOOL left=YES,right=YES;
    for(LCBuildingRun *run in e.wall.runs)if(run.count) {
        left &= run.left>=pier+.025f;right &= run.right<=width-pier-.025f;
    }
    for(LCBuildingOpening *opening in e.wall.front.openings) {
        left &= opening.left>=pier+.025f;right &= opening.right<=width-pier-.025f;
    }
    if(left)LCPost(e,.035f,pier,b+.10f,t-.24f,-.13f,0,stone);
    if(right)LCPost(e,width-pier,width-.035f,b+.10f,t-.24f,-.13f,0,stone);
    LCLedge(e,e.shell,0,width,t+.08f,hotel?.25f:.20f,.17f,0,trim,NULL);
    LCLedge(e,e.shell,0,width,t-.13f,hotel?.14f:.11f,.07f,0,stone,NULL);
    if(hotel && e.wall.front && [e.wall hasBase:e.plan] && e.plan.floors>1)
        LCLedge(e,e.shell,0,width,[e.plan floorBase:1]+.06f,.16f,.14f,0,trim,NULL);
}

// Taller industrial containers, the maritime signal lantern and the civic
// clock crown are genuine fixed opaque/glazed architectural components, not
// randomly populated photo windows or invented premises. Their real surveyed
// supporting/occupied volume is still owned by the city compiler.
static void LCSolidLandmarkElevation(LCElevation e) {
    float w=e.wall.width,b=e.wall.base,t=e.wall.top,h=t-b;
    NSInteger finish=LCBlindWallSlot(e.plan),trim=LCMeshGuardCap;
    if(e.plan.style==LCBuildingStyleCivicClock && w>3.f && h>3.f) {
        float half=fminf(w*.35f,h*.34f),l=w*.5f-half,r=w*.5f+half,cy=b+h*.53f;
        // Clock face is a directly fitted architectural wall panel. Split
        // the surrounding ashlar instead of hovering a second face over it.
        LCAshlar(e,0,l,b,t);LCAshlar(e,r,w,b,t);LCAshlar(e,l,r,b,cy-half);LCAshlar(e,l,r,cy+half,t);
        LCPanelMesh(e,e.shell,LCMeshLandmarkClock(),l,r,cy-half,cy+half,0,LC2(-1,1),LC2(1,0),LCWHITE);
        // A stepped stone surround casts a shadow over the dial. Keep the
        // dial itself continuous and use the crown's existing trim material.
        if(e.detail!=LCBuildingDetailSkyline) {
            NSInteger stone=LCMeshPlasterTrim();
            float band=fminf(.24f,half*.17f),sill=cy-half,head=cy+half;
            LCFin(e,e.shell,stone,l-band,l,sill,head,-.14f,0,.68f);
            LCFin(e,e.shell,stone,r,r+band,sill,head,-.14f,0,.68f);
            LCLedge(e,e.shell,l-band,r+band,sill,.21f,band,0,stone,NULL);
            LCLedge(e,e.shell,l-1.5f*band,r+1.5f*band,head+band,.32f,band,0,stone,NULL);
        }
        LCLedge(e,e.shell,0,w,t,.18f,.18f,0,LCMeshPlasterTrim(),NULL);
        return;
    }
    if(e.plan.style==LCBuildingStyleMaritimeLantern && w>1.f && h>1.f) {
        float lower=b+h*.19f,upper=t-h*.18f,edge=fminf(w*.16f,.20f);
        LCPlainPanel(e,e.shell,finish,0,w,b,lower,0);LCPlainPanel(e,e.shell,finish,0,w,upper,t,0);
        LCPlainPanel(e,e.shell,finish,0,edge,lower,upper,0);LCPlainPanel(e,e.shell,finish,w-edge,w,lower,upper,0);
        // Fit three panes between the metal fins. The glass retains its
        // continuous UVs and no longer shares a plane with the post backs.
        float pitch=(w-2*edge)/3;
        for(int i=0;i<=3;i++) {
            float x=edge+pitch*i,half=(i==0||i==3)?.025f:.035f;
            LCFin(e,e.shell,trim,x-half,x+half,lower,upper,-.045f,.14f,.72f);
            if(i==3)break;
            float l=x+half,r=edge+pitch*(i+1)-(i==2?.025f:.035f);
            LCPanelMesh(e,e.shell,5,l,r,lower,upper,.14f,LC2(r-l,upper-lower),LC2(l-edge,0),LCWHITE);
        }
        // Close both reveals all the way to the recessed glazing.
        LCSlab(e,e.shell,trim,edge,w-edge,lower,0,.14f,LC2(1,.58f));
        LCSlab(e,e.shell,trim,edge,w-edge,upper,.14f,0,LC2(.48f,.82f));
        LCLedge(e,e.shell,0,w,lower,.20f,.12f,0,trim,NULL);
        LCLedge(e,e.shell,0,w,upper+.10f,.26f,.10f,0,trim,NULL);
        return;
    }
    // Real continuous brick or corrugated storage shell with architectural
    // footing/cap rings. The actual container does not acquire fake windows.
    LCPlainPanel(e,e.shell,finish,0,w,b,t,0);
    LCLedge(e,e.shell,0,w,b+.15f,.14f,.10f,0,trim,NULL);
    LCLedge(e,e.shell,0,w,t-.10f,.18f,.15f,0,trim,NULL);
    if(e.plan.style==LCBuildingStyleIndustrialSilo && h>10)
        for(int i=1;i<3;i++)LCLedge(e,e.shell,0,w,b+h*i/3,.07f,.05f,0,trim,NULL);
}

static void LCElevationBuild(LCElevation e) {
    LCBuildingWall *wall = e.wall;
    LCRegionalBuilding *plan = e.plan;
    float width = wall.width;
    if (plan.style==LCBuildingStyleGothic) {LCGothicElevation(e);return;}
    if (LCBuildingLandmarkSolid(plan.style)) {LCSolidLandmarkElevation(e);return;}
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

LCBuildingOutput *LCBuildingGenerateWithFacadeStyle(NSArray<LCRegionalBuilding *> *plans, NSArray<NSNumber *> *levels,
                                    LCBuildingDamage *broken, NSArray<LCGarage *> *garages,
                                    LCBuildingFacadeRenderStyle style) {
    NSCParameterAssert(levels.count == plans.count);
    NSCParameterAssert(style==LCBuildingFacadeRenderStylePhoto || style==LCBuildingFacadeRenderStyleProceduralUpper);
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
                .balconies = balconies, .broken = broken, .contacts = contacts, .detail = detail, .facadeRenderStyle=style};
            LCElevationBuild(elevation);
            LCLandmarkTrim(elevation);
            LCFinishWall(elevation);
        }
    }
    LCBuildingOutput *output = [LCBuildingOutput new];
    [shell mergeMatchingVertices];
    [upper mergeMatchingVertices];
    [street mergeMatchingVertices];
    [balconies mergeMatchingVertices];
    output.shell = [shell finishMesh];
    output.upper = [upper finishMesh];
    output.street = [street finishMesh];
    output.balconies = [balconies finishMesh];
    return output;
}

LCBuildingOutput *LCBuildingGenerate(NSArray<LCRegionalBuilding *> *plans, NSArray<NSNumber *> *levels,
                                    LCBuildingDamage *broken, NSArray<LCGarage *> *garages) {
    return LCBuildingGenerateWithFacadeStyle(plans,levels,broken,garages,LCBuildingFacadeRenderStylePhoto);
}

LCBuildingOutput *LCBuildingGenerateAtDetail(NSArray<LCRegionalBuilding *> *plans, LCBuildingDetail detail) {
    NSMutableArray *levels = [NSMutableArray arrayWithCapacity:plans.count];
    for (NSUInteger i = 0; i < plans.count; i++) [levels addObject:@(detail)];
    return LCBuildingGenerate(plans, levels, nil, nil);
}
