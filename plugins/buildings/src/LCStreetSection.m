#import "LCBuilding.h"

// A wall corner is the intersection of its two offset face lines. Sharing
// the signed half-angle keeps the course closed on outside AND inside turns.
LCStreetCourse LCStreetCourseForWall(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    LCStreetCourse c={LCStreetCladding(plan,wall),{NAN,NAN}};
    if (!c.section.face) return c;
    for (int end=0;end<2;end++) {
        vector_float2 p=wall.start+(end ? wall.width : 0)*wall.along;
        for (LCBuildingWall *next in plan.walls) {
            if (next==wall || fabsf(wall.base-next.base)>.001f) continue;
            vector_float2 q=next.start+(end ? 0 : next.width)*next.along;
            if (simd_distance_squared(p,q)>1e-6f) continue;
            LCGroundSection other=LCStreetCladding(plan,next);
            if (!other.face) continue; // free return into the structural plane
            vector_float2 a=end ? wall.along : next.along,b=end ? next.along : wall.along;
            float denom=1+simd_dot(a,b);
            if(denom<=.01f) continue; // not a join across a folded-back wall
            float turn=(a.x*b.y-a.y*b.x)/denom;
            if (fabsf(turn)*c.section.cap>.25f*fminf(wall.width,next.width)) continue;
            c.turns[end]=turn;
            break;
        }
    }
    return c;
}

static vector_float2 FaceSpan(LCBuildingWall *wall, LCStreetCourse c, float depth) {
    return LC2(isfinite(c.turns.x)?-c.turns.x*depth:0,
               wall.width+(isfinite(c.turns.y)?c.turns.y*depth:0));
}

// The city indexes exactly the same solid face and cap strip as the mesh.
// At a surveyed entry only the spandrel projects: the threshold and its
// supporting wall stay on the original plane all the way down to the graded pavement.
void LCStreetVolumes(LCRegionalBuilding *plan,LCBuildingWall *wall,
                     void (^box)(const vector_float2 *corners,float bottom,float top)) {
    LCStreetCourse c=LCStreetCourseForWall(plan,wall);
    BOOL profiled=c.section.face>0;
    float depth=profiled?c.section.face:LCStreetProjection(plan,wall);
    if (!depth) return;
    float head=[plan floorBase:1], band=head-c.section.bandHeight;
    vector_float2 outward=LC2(wall.along.y,-wall.along.x);
    void (^strip)(float,float,float,float,float) = ^(float l,float r,float b,float t,float d) {
        if (l>=r || b>=t) return;
        vector_float2 span=FaceSpan(wall,c,d);
        vector_float2 a=wall.start+wall.along*l, z=wall.start+wall.along*r;
        vector_float2 points[]={a+outward*d+wall.along*(l==0 ? span.x : 0),
            z+outward*d+wall.along*(r==wall.width ? span.y-r : 0),z,a};
        box(points,b,t);
    };
    float left=0;
    if (profiled) for (LCBuildingOpening *opening in wall.front.openings) {
        strip(left,opening.left,wall.base,band,depth);
        strip(opening.left,opening.right,wall.front.lintel,band,depth);
        left=opening.right;
    }
    strip(left,wall.width,wall.base,band,depth);
    if(c.section.bandHeight) strip(0,wall.width,band,head,c.section.cap);
}

static void Horizontal(LCElevation e,LCStreetCourse c,float y,float a,float b) {
    if (a==b) return;
    vector_float2 u=FaceSpan(e.wall,c,a),v=FaceSpan(e.wall,c,b);
    LCEmitFace(e,e.shell,c.section.finish,LC3(u.x,y,-a),LC3(v.x,y,-b),LC3(v.y,y,-b),LC3(u.y,y,-a),
        LC3(0,a>b?1:-1,0),LC2(e.wall.width,fabsf(a-b)),LC2(0,0),LCWHITE);
}

static void Ends(LCElevation e,LCStreetCourse c,float bottom,float top,float d) {
    if(!isfinite(c.turns.x))LCEmitSide(e,e.shell,c.section.finish,0,bottom,top,0,-d,LCUNIT);
    if(!isfinite(c.turns.y))LCEmitSide(e,e.shell,c.section.finish,e.wall.width,bottom,top,-d,0,LCUNIT);
}

void LCCladGroundFront(LCElevation e, LCStreetCourse c, NSData *data) {
    float depth=c.section.face,cap=c.section.cap,head=[e.plan floorBase:1],band=head-c.section.bandHeight;
    vector_float2 span=FaceSpan(e.wall,c,depth),lip=FaceSpan(e.wall,c,cap);
    Ends(e,c,e.wall.base,band,depth);
    if(c.section.bandHeight>0) {
        Ends(e,c,band,head,cap);
        Horizontal(e,c,band,depth,cap);
        LCPlainPanel(e,e.shell,c.section.finish,lip.x,lip.y,band,head,-cap);
    }
    Horizontal(e,c,head,cap,0);

    // Every ground-floor photograph remains in its calibrated local domain.
    // Clip only the masonry head that the solid cap replaces, never scale an
    // opening to accommodate an outside miter or draw a second wall behind it.
    e.projection=depth;
    __attribute__((objc_precise_lifetime)) LCWallContacts *contacts=e.contacts?[LCWallContacts new]:nil;
    e.contacts=contacts;
    float left=span.x;
    const LCStreetTile *tiles=data.bytes;
    for(NSUInteger i=0;i<data.length/sizeof(*tiles);i++) {
        LCStreetTile tile=tiles[i];
        LCFacadeRect face={fmaxf(tile.area.l,span.x),fminf(tile.area.r,span.y),tile.area.b,fminf(tile.area.t,band)};
        if (face.r<=face.l || face.t<=face.b) continue;
        LCPlainPanel(e,e.shell,c.section.finish,left,face.l,e.wall.base,band,0);
        LCPlainPanel(e,e.shell,c.section.finish,face.l,face.r,e.wall.base,face.b,tile.slot==LCMeshEntrance?depth:0);
        LCPlainPanel(e,e.shell,c.section.finish,face.l,face.r,face.t,band,0);
        left=face.r;
        LCPlatePhoto image={tile.slot,tile.uvOrigin,tile.uvSize};
        LCPlatePhoto crop=LCPlateCrop(image,face,tile.area);
        BOOL damaged=tile.window.measured && e.broken.count && e.detail!=LCBuildingDetailSkyline &&
            e.broken[LCWindowBayKey(tile.window,e.wall)]!=nil;
        if(tile.slot==LCMeshEntrance) {
            // Door leaf and threshold stay at their original coordinates;
            // the new cladding adds real jambs, not an outward-moving door.
            float inset=depth+(LCClose(e)?.14f:0);
            // Keep the entire threshold, not merely the leaf, at its old depth.
            // A projecting sill would put a step across the approach on sloped lots.
            LCEmitSide(e,e.shell,c.section.finish,face.l,e.wall.base,face.t,0,depth,LC2(1,.80f));
            LCEmitSide(e,e.shell,c.section.finish,face.r,e.wall.base,face.t,depth,0,LC2(.80f,1));
            LCSlab(e,e.shell,c.section.finish,face.l,face.r,face.t,depth,0,LC2(.80f,1));
            if(inset>depth) LCLining(e,(LCFacadeCut){face,inset-depth,NO},e.shell,c.section.finish,depth,.72f,nil);
            LCPanelMesh(e,e.shell,tile.slot,face.l,face.r,face.b,face.t,inset,crop.size,crop.origin,LCWHITE);
        } else if(tile.window.measured && (LCClose(e) || damaged)) {
            LCPlate *plate=[LCPlate new];plate.photo=crop;
            LCFacadeRect window=tile.window.rect;
            [plate insert:window depth:depth photo:LCPlateCrop(image,window,tile.area) lining:NSNotFound area:face];
            // The new intact architectural reveal is part of the static
            // wall, just like an ordinary ground-floor photograph. Only an
            // actually broken window belongs to the replaceable street batch.
            LCPlateSurface(e,plate,face,damaged?e.street:e.shell);
        } else {
            LCPanelMesh(e,e.shell,tile.slot,face.l,face.r,face.b,face.t,0,crop.size,crop.origin,LCWHITE);
        }
    }
    LCPlainPanel(e,e.shell,c.section.finish,left,span.y,e.wall.base,band,0);
    if(contacts) LCFinishWall(e);
}
