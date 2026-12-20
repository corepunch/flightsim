// Adapt the depot's authoring geometry and fixtures to the shared brush compiler.
#import "../cgame/BreachDepot.h"
#import "../cgame/BreachDepotMesh.h"
#import "../game/BreachRoute.h"
#import <Cocoa/Cocoa.h>

static NSString *textureRoot;

NSURL *FSURL(NSString *directory, NSString *name, NSString *extension) {
    if (![directory hasPrefix:@"textures/"]) return nil;
    NSString *path = [[[textureRoot stringByAppendingPathComponent:[directory substringFromIndex:@"textures/".length]]
                        stringByAppendingPathComponent:name] stringByAppendingPathExtension:extension];
    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? [NSURL fileURLWithPath:path] : nil;
}

NSURL *FSURLWithFallbackExtension(NSString *directory, NSString *name, NSString *extension, NSString *fallback) {
    return FSURL(directory,name,extension) ?: (fallback?FSURL(directory,name,fallback):nil);
}

static NSDictionary *ClipBox(NSString *kind, float minX, float maxX, float minZ, float maxZ) {
    return @{@"kind":kind,@"min":@[@(minX),@(-maxZ),@(-.25f)],@"max":@[@(maxX),@(-minZ),@2.5f]};
}

static NSArray *DepotClipBoxes(void) {
    const float edge=BreachRouteHalfX, near=BreachRouteNearZ, far=BreachRouteFarZ;
    const BreachCrossing bridge=BreachSpillwayCrossing;
    return @[
        ClipBox(@"playerclip",-edge-1,-edge,far,near),
        ClipBox(@"playerclip",edge,edge+1,far,near),
        ClipBox(@"solidclip",-edge-1,edge+1,far-1,far),
        ClipBox(@"solidclip",-edge-1,edge+1,near,near+1),
        ClipBox(@"playerclip",-edge,-bridge.halfWidth,bridge.southZ,bridge.northZ),
        ClipBox(@"playerclip",bridge.halfWidth,edge,bridge.southZ,bridge.northZ),
    ];
}

static NSArray *MapPoint(simd_float3 p) { return @[@(p.x),@(-p.z),@(p.y)]; }

// MARK: - Authoring geometry

// The cap and kick plate sit below the .18 m gameplay trace plane.
static void DepotWallShoe(DepotBox box, float x, float z, float width, float depth) {
    box(DepotSkirting, x, .063f, z, width + .32f, .126f, depth + .32f);
    box(DepotRail, x, .136f, z, width + .24f, .032f, depth + .24f);
}

static void DepotSpillwayTruss(DepotBatch *structure);

static void DepotSpillway(DepotBox box, DepotBatch *structure, BreachSector sector) {
    const BreachCrossing crossing = BreachSpillwayCrossing;
    const float width = crossing.halfWidth * 2, span = crossing.northZ - crossing.southZ;
    const float mid = (crossing.northZ + crossing.southZ) * .5f;
    const float bankWidth = BreachRouteHalfX * 2;
    const float slabDepth = .34f, retainingDepth = 1.72f;
    box(DepotPaving, 0, -slabDepth * .5f, (sector.entryZ + crossing.northZ) * .5f,
        bankWidth, slabDepth, sector.entryZ - crossing.northZ);
    box(DepotPaving, 0, -slabDepth * .5f, (crossing.southZ + sector.exitZ) * .5f,
        bankWidth, slabDepth, crossing.southZ - sector.exitZ);
    box(DepotWater, 0, -1.34f, mid, bankWidth, .14f, span);
    box(DepotDeck, 0, -.18f, mid, width, .36f, span);
    for (int side = -1; side <= 1; side += 2) {
        const float bankZ = side == 1 ? crossing.northZ : crossing.southZ;
        // The paving sits on the retaining wall. Their top faces must not overlap.
        box(DepotWall, 0, -(retainingDepth + slabDepth) * .5f, bankZ + side * .22f,
            bankWidth, retainingDepth - slabDepth, .44f);
        box(DepotGrate, 0, .018f, bankZ, width - .42f, .035f, .33f);
        box(DepotWhite, side * (crossing.halfWidth - .80f), .012f, mid, .115f, .022f, span - .32f);
        box(DepotCover, side * (crossing.halfWidth - .40f), -.62f, mid, .49f, .57f, span);
    }

    DepotSpillwayTruss(structure);
}

static void DepotSpillwayTruss(DepotBatch *structure) {
    const BreachCrossing crossing = BreachSpillwayCrossing;
    const float span = crossing.northZ - crossing.southZ, mid = (crossing.northZ + crossing.southZ) * .5f;
    const float x = -crossing.halfWidth, foot = 1.35f, bottom = 1.07f;
    const int bays = 3;
    const float baySpan = span / bays;
    const simd_float3 up = {0,1,0};
    const DepotQuadratic arch={{ {x,foot,crossing.southZ}, {x,4.92f,mid}, {x,foot,crossing.northZ} }};
    const simd_float3 left={-.19f,-.16f,0}, right={.19f,-.16f,0}, beam={0,.32f,0};
    const DepotQuadratic section[]={DepotCurveMoved(arch,left),DepotCurveMoved(arch,right),
                                    DepotCurveMoved(arch,right+beam),DepotCurveMoved(arch,left+beam)};
    [structure sweepSection:section segments:12];
    for (int i=0; i<=bays; i++) {
        const float z = crossing.southZ + baySpan*i;
        const float top=DepotCurvePoint(arch,(float)i/bays).y;
        [structure boxAt:simd_make_float3(x,(top+bottom)*.5f,z)
                     size:simd_make_float3(.24f,top-bottom,.24f)];
        if (i==bays) break;
        const float nextTop=DepotCurvePoint(arch,(float)(i+1)/bays).y;
        const simd_float3 a={x,i%2?top:bottom,z},b={x,i%2?bottom:nextTop,z+baySpan};
        [structure boxAt:(a+b)*.5f size:simd_make_float3(.19f,simd_distance(a,b),.19f)
                 rotation:simd_quaternion(up,simd_normalize(b-a))];
    }
}

static const float PumpBayRadius=4.25f;

static void DepotPumpBay(NSArray<DepotBatch *> *batches, float east) {
    const simd_float3 center={-east-3.8f,0,DepotPumpBayZ};
    [batches[DepotCanal] drumAt:center+simd_make_float3(0,-.28f,0) radius:PumpBayRadius+.3f height:.32f];
    // Two tangent-matched quarter arcs make a cutaway circular room facing the route.
    const simd_float3 directions[]={ {0,0,1},{-1,0,0},{0,0,-1} };
    for (int i=0;i<2;i++) {
        simd_float3 a=directions[i],b=directions[i+1];
        const DepotQuadratic inner={{center+PumpBayRadius*a,center+PumpBayRadius*(a+b),center+PumpBayRadius*b}};
        const float outerRadius=PumpBayRadius+.28f;
        const DepotQuadratic outer={{center+outerRadius*a,center+outerRadius*(a+b),center+outerRadius*b}};
        const simd_float3 top={0,3.10f,0}, base={0,-.24f,0};
        const DepotQuadratic wall[]={DepotCurveMoved(inner,base),DepotCurveMoved(outer,base),
                                     DepotCurveMoved(outer,top),DepotCurveMoved(inner,top)};
        [batches[DepotWall] sweepSection:wall segments:8];
        const simd_float3 lip={0,.17f,0};
        const DepotQuadratic cap[]={wall[3],wall[2],DepotCurveMoved(wall[2],lip),DepotCurveMoved(wall[3],lip)};
        [batches[DepotRail] sweepSection:cap segments:8];
    }
}

static CGRect DepotFloorInlay(int sectorIndex) {
    const BreachSector sector=BreachSectors[sectorIndex];
    const float width=sectorIndex==1 ? 4.35f : 3.8f;
    const float center=sectorIndex==1 ? -2.7f : sectorIndex==2 ? -3.1f : 4.3f;
    return sectorIndex==0 ? CGRectZero : CGRectMake(center-width*.5f,sector.exitZ,width,sector.entryZ-sector.exitZ);
}

static void DepotReactor(DepotBox box, NSArray<DepotBatch *> *batches, BreachObstacle base) {
    const float x = base.x, z = base.z, y = base.height;
    box(DepotWall, x, y * .5f, z, base.w, y, base.d);
    box(DepotGrate, x, y + .05f, z, base.w - .14f, .10f, base.d - .14f);
    box(DepotHazard, x, y + .028f, z + base.d * .43f, base.w - .3f, .05f, .23f);
    [batches[DepotRail] drumAt:simd_make_float3(x, y + .27f, z) radius:2.01f height:.38f];
    [batches[DepotCeramic] drumAt:simd_make_float3(x, y + 1.00f, z) radius:1.62f height:1.20f];
    [batches[DepotCore] drumAt:simd_make_float3(x, y + 1.81f, z) radius:1.48f height:.43f];
    [batches[DepotRail] drumAt:simd_make_float3(x, y + 2.18f, z) radius:1.81f height:.33f];
    [batches[DepotCeramic] drumAt:simd_make_float3(x, y + 2.53f, z) radius:1.27f height:.40f];
    [batches[DepotVoid] drumAt:simd_make_float3(x, y + 2.78f, z) radius:.75f height:.14f];
    for (int side = -1; side <= 1; side += 2) {
        box(DepotCover, x + side * 1.75f, y + 1.02f, z, .37f, 1.90f, .86f);
        box(DepotRail, x + side * 1.93f, y + .38f, z, .86f, .53f, .98f);
        box(DepotCore, x + side * 1.75f, y + 1.43f, z + .44f, .17f, .24f, .06f);
    }
    box(DepotVoid, x, y + .69f, z + 1.55f, .87f, .65f, .39f);
    box(DepotAmber, x, y + .79f, z + 1.76f, .47f, .12f, .06f);

}

// A row of open arches on the far bank gives the crossing a silhouette through
// negative space. Each wedge is one piece with radial joints and a real soffit.
static void DepotArcade(DepotBox box, DepotBatch *stone, float x, BreachSector sector) {
    const float bay = 5, inner = 2, outer = 2.5f, spring = 1.25f, depth = 1.5f;
    const int segments = 10;
    for (int bayIndex=0; bayIndex<4; bayIndex++) {
        const float z = sector.entryZ - 3.5f - bayIndex*bay;
        for (int i=0; i<segments; i++) {
            const float a = M_PI*i/segments, b = M_PI*(i+1)/segments;
            const simd_float3 center = {x, spring, z};
            const simd_float3 rayA = {0,sinf(a),cosf(a)}, rayB = {0,sinf(b),cosf(b)};
            const simd_float3 front[] = {center+inner*rayA, center+inner*rayB,
                                         center+outer*rayB, center+outer*rayA};
            const simd_float3 back = {depth,0,0};
            const simd_float3 rear[] = {front[3]-back,front[2]-back,front[1]-back,front[0]-back};
            [stone face:front count:4 tangent:front[1]-front[0] uShift:0 upperEdge:2];
            [stone face:rear count:4 tangent:rear[1]-rear[0] uShift:0 upperEdge:0];
            for (int j=0; j<4; j++) {
                const int k=(j+1)%4;
                const simd_float3 surface[]={front[j], front[j]-back, front[k]-back, front[k]};
                [stone face:surface count:4 tangent:back uShift:0 upperEdge:-1];
            }
            [stone finishSolid];
        }
        box(DepotWall,x-depth*.5f,.5f,z+bay*.5f,depth,1.5f,1);
        if (bayIndex==3) box(DepotWall,x-depth*.5f,.5f,z-bay*.5f,depth,1.5f,1);
    }
}

static void DepotFoundryCrane(DepotBox box, float east, float z) {
    // Keep the trolley over the service bay so the rail lane stays visible beneath the camera.
    const float column = -east - .85f, reach = -6.3f, trolley = reach - 1.65f, beamY = 4.52f;
    for (int side = -1; side <= 1; side += 2) {
        const float railZ = z + side * 1.12f;
        box(DepotCover, column, 1.86f, railZ, .58f, 4.55f, .56f);
        box(DepotOchre, (column + reach) * .5f, beamY, railZ, reach - column + .62f, .42f, .31f);
    }
    box(DepotRail, reach, beamY, z, .31f, .36f, 2.48f);
    box(DepotCover, trolley, beamY - .33f, z, 1.45f, .58f, 2.54f);
    box(DepotRail, trolley, beamY - .89f, z, .105f, .65f, .105f);
    box(DepotHazard, trolley, beamY - 1.29f, z, .88f, .26f, .37f);
    box(DepotAmber, reach, beamY - .24f, z + 1.27f, .37f, .12f, .09f);
}

static SCNNode *RecordDepot(void (^record)(NSString *, NSArray *), void (^patch)(NSString *, NSArray *)) {
    SCNNode *root = [SCNNode node];
    NSArray<SCNMaterial *> *materials = DepotSurfaceMaterials(nil);
    NSMutableArray<DepotBatch *> *batches = [NSMutableArray arrayWithCapacity:DepotSurfaceCount];
    for (int i=0;i<DepotSurfaceCount;i++) {
        DepotBatch *batch = [DepotBatch new];
        batch.fitsTextureToBoxFaces = i >= DepotLampCyan && i <= DepotStripAmber;
        batch.wearsAtEdges = DepotSurfaceWearsAtEdges(i);
        if (i == DepotRail) batch.railWearRepeatMeters = 2048.0f / DepotTexelsPerMeter;
        NSString *name = materials[i].name;
        batch.recordSolid = ^(NSArray *faces){ record(name,faces); };
        if (patch) batch.recordPatch = ^(NSArray *rows){ patch(name,rows); };
        [batches addObject:batch];
    }
    DepotBox box = ^(DepotSurface s, float x, float y, float z, float w, float h, float d) {
        [batches[s] boxAt:simd_make_float3(x,y,z) size:simd_make_float3(w,h,d)];
    };
    void (^rail)(float,float,float,float) = ^(float x,float z,float d,float height) {
        box(DepotRail,x,height,z,.10,.10,d);
        box(DepotRail,x,height*.49,z,.07,.07,d);
        for(float k=-d*.48;k<d*.5;k+=2.50f)
            box(DepotRail,x,height*.5,z+k,.13,height,.13);
    };

    for (int i=0;i<BreachSectorCount;i++) {
        const BreachSector sector = BreachSectors[i];
        const float span = sector.entryZ-sector.exitZ, mid = (sector.entryZ+sector.exitZ)*.5f, east = BreachRouteHalfX;
        const BOOL foundry = i>=2;
        const CGRect inlay=DepotFloorInlay(i);
        if (i == 0) DepotSpillway(box, batches[DepotOchre], sector);
        else box(foundry?DepotFoundry:DepotPaving,0,-.17f,mid,east*2,.34f,span);
        box(DepotWall,-east-.22f,-.7f,mid,.52f,2.7f,span);
        box(DepotWall,east+.22f,-.85f,mid,.53f,2.33f,span);
        for (int side=-1;side<=1;side+=2) {
            const float edge = side*(east+.22f);
            if (i==0) {
                const BreachCrossing bridge = BreachSpillwayCrossing;
                DepotWallShoe(box, edge, (sector.entryZ+bridge.northZ)*.5f, .52f, sector.entryZ-bridge.northZ);
                DepotWallShoe(box, edge, (bridge.southZ+sector.exitZ)*.5f, .52f, bridge.southZ-sector.exitZ);
            } else {
                DepotWallShoe(box, edge, mid, .52f, span);
            }
        }
        box(DepotRail,-east-.21f,.70f,mid,.67f,.14f,span);
        box(DepotRail,east+.23f,.33f,mid,.67f,.14f,span);
        if (!foundry) {
            if (i == 1) {
                const float gutter = CGRectGetMidX(inlay);
                box(DepotCanal,gutter,.008f,mid,CGRectGetWidth(inlay),.016f,span);
                for (int side=-1;side<=1;side+=2)
                    box(DepotGrate,gutter+side*2.15f,.018,mid,.19f,.032f,span);
            }
            box(DepotWater,east+4.4f,-1.34f,mid,7.8f,.14f,span);
            box(DepotWall,east+8.45f,-.24f,mid,.61f,2.6f,span);
            box(DepotRail,east+8.48f,1.10f,mid,.75f,.15f,span);
            rail(east+.22f,mid,span-.2f,.86f);
        } else {
            const float line = CGRectGetMidX(inlay);
            box(DepotGrate,line,.010f,mid,CGRectGetWidth(inlay),.022f,span);
            for (float r=-.82f;r<=.85f;r+=1.64f) {
                box(DepotRail,line+r,.035f,mid,.103f,.04f,span);
                box(DepotOchre,line+r*.81f,.029f,mid,.043f,.025f,span);
            }
            for (float z=sector.exitZ+.7f;z<sector.entryZ;z+=.91f)
                box(DepotVoid,line,.025f,z,2.25f,.025f,.18f);
            box(DepotBrick,east+4.2,-1.11,mid,7.8f,.32f,span);
        }
        // Views over the near side remain clear while the far side carries the silhouette.
        if (i==0) DepotArcade(box,batches[DepotWall],-east-1.25f,sector);
        else if (i==1) DepotPumpBay(batches,east);
        else box(foundry?DepotBrick:DepotWall,-east-3,.625f,mid,4.5f,2.25f,span-.5f);
        for (int j=0;j<3;j++) {
            float z=sector.entryZ-3-j*6.25f;
            if (i==0) continue;
            if (i==1 && fabsf(z-DepotPumpBayZ)<PumpBayRadius+2.25f) continue;
            float w=i==1 ? 2.5f : 1.5f;
            float h=i==2 ? 5.25f : i==1 ? 4.25f : 3.0f;
            if (i==3) h+=j*.75f;
            box(i==2?DepotBrick:DepotCover,-east-3.0f,h*.5f,z,w,h,4.5f);
            box(DepotRail,-east-3.0f,h+.125f,z,w+.5f,.25f,5.0f);
            box(DepotVoid,-east-3.0f+w*.5f+.026f,h*.57f,z,.077f,h*.39f,3.45f);
            for (int k=-2;k<=2;k++)
                box(k==0?(foundry?DepotAmber:DepotCyan):DepotRail,-east-3.0f+w*.5f+.077f,h*.58f+k*.25f,z,.085f,.096f,3.14f);
            box(foundry?DepotPanelAmber:DepotPanelCyan,-east-3.0f+w*.5f+.07f,h*.73f,z+1.76f,.12f,.60f,.72f);
            box(DepotOchre,-east+.58f,.019f,z,.078f,.025f,1.85f);
            box(DepotWhite,east-.58f,.020f,z,.066f,.026f,1.62f);
        }
        if (i==2) {
            DepotFoundryCrane(box, east, mid + 1.2f);
            // A side-loading rail wagon is visible but not a false walkable route.
            const float x=east+3.15f,z=mid-1.85f;
            box(DepotRail,x,-.89f,z,3.42f,.27f,8.0f);
            box(DepotHazard,x,.11f,z,3.2f,1.45f,7.45f);
            box(DepotVoid,x,.87f,z,3.12f,.09f,7.13f);
            for(int j=-2;j<=2;j++) {
                box(DepotRail,x,.96f,z+j*1.35f,3.21f,.19f,.26f);
                box(DepotCover,x-1.65f,.14f,z+j*1.35f,.18f,1.52f,.22f);
            }
        }
        if (i==3) {
            // Gantry and glass inspection room frame the extraction lift at the far end.
            for (int side=-1;side<=1;side+=2) {
                const float x=side*6.6f;
                box(DepotCover,x,2.08f,sector.exitZ-3.2f,1.05f,4.15f,1.38f);
                box(DepotPanelAmber,x,3.68f,sector.exitZ-2.49f,.65f,.65f,.08f);
                box(DepotHazard,x,1.4f,sector.exitZ-2.48f,.95f,.50f,.12f);
            }
            box(DepotRail,0,4.46f,sector.exitZ-3.2f,14.4f,.46f,1.19f);
            box(DepotCyan,0,4.26f,sector.exitZ-2.57f,9.3f,.09f,.062f);
            box(DepotGrate,0,-.10f,sector.exitZ-2.5f,14.2f,.2f,5.0f);
        }

        // A lit threshold marks the next stretch of the route.
        const float x=sector.gateX,z=sector.exitZ,w=sector.gateHalfWidth*2;
        for (int side=-1;side<=1;side+=2) {
            const float edge=x+side*(w*.5f+.08f);
            box(DepotCover,edge,.96f,z,.20f,1.92f,.73f);
            box(DepotHazard,edge,.023f,z+1.23f,.27f,.045f,1.75f);
        }

        box(DepotGrate,x,.020f,z,w,.037f,1.05f);
        NSString *signName=[NSString stringWithFormat:@"depot/sign-%d",i];
        float signX=i ? BreachSectors[i-1].gateX : 0;
        DepotBatch *sign=[DepotBatch new];
        sign.recordSolid=^(NSArray *faces){ record(signName,faces); };
        [sign signAt:simd_make_float3(signX,.048f,sector.entryZ-2.75f) width:4.25f depth:.875f];
        for (int side=-1;side<=1;side+=2) {
            const simd_float3 at={x+side*.27f,.04f,z+2.25f};
            [batches[DepotOchre] boxAt:at size:simd_make_float3(.125f,.016f,.875f)
                rotation:simd_quaternion(side*M_PI_4,simd_make_float3(0,1,0))];
        }
    }
    const float foundationMid = (BreachRouteFarZ+BreachRouteNearZ)*.5f;
    const float foundationSpan = BreachRouteNearZ-BreachRouteFarZ+30;
    box(DepotWall,0,-2.62f,foundationMid,73,.43f,foundationSpan);
    for (int side=-1;side<=1;side+=2) {
        const float x=side*25.4f;
        box(DepotBrick,x,-1.7f,foundationMid,3.8f,1.35f,foundationSpan-7);
        box(DepotRail,x,-.92f,foundationMid,3.2f,.17f,foundationSpan-7);
        for (float z=BreachRouteNearZ+3;z>BreachRouteFarZ;z-=9.5f) {
            box(DepotWall,x,.60f,z,2.4f,3.5f,1.3f);
            box(DepotGrate,x,2.37f,z,2.60f,.14f,1.58f);
        }
    }
    box(DepotPaving,0,-.17f,BreachRouteNearZ+2.9f,26,.34f,5.8f);
    box(DepotWall,0,.33f,BreachRouteNearZ+.34f,26.7f,.69f,.68f);
    box(DepotRail,0,.73f,BreachRouteNearZ+.34f,26.7f,.13f,.77f);
    DepotWallShoe(box, 0, BreachRouteNearZ+.34f, 26.7f, .68f);
    for (int j=0;j<BreachObstacleCount;j++) {
        const BreachObstacle o = BreachObstacles[j];
        if (o.kind == BreachReactorBase) {
            DepotReactor(box, batches, o);
            continue;
        }
        if (o.kind == BreachBankWall || o.kind == BreachBridgeRail) {
            const BOOL rail = o.kind == BreachBridgeRail;
            box(rail ? DepotCover : DepotWall, o.x, o.height * .5f, o.z, o.w, o.height, o.d);
            box(rail ? DepotOchre : DepotRail, o.x, o.height + .055f, o.z, o.w + .09f, .11f, o.d + .09f);
            continue;
        }
        const BOOL warm=o.z<BreachSectors[2].entryZ;
        const BOOL flank = o.kind == BreachGateFlank;
        const BOOL pump = o.z<BreachSectors[1].entryZ && !warm;
        const BOOL crate = !flank && !pump && (j%3!=1);
        if (flank) {
            box(DepotWall,o.x,o.height*.50f,o.z,o.w,o.height,o.d);
            box(DepotRail,o.x,o.height+.036f,o.z,o.w+.045f,.072f,o.d+.045f);
            DepotWallShoe(box, o.x, o.z, o.w, o.d);
        } else {
            // The low plinth follows the solid footprint. Clipped service housings
            // slope inward above it, keeping the route around their corners legible.
            const float plinth=.25f, inset=.125f, shoulder=.25f;
            box(DepotWall,o.x,plinth*.5f,o.z,o.w,plinth,o.d);
            [batches[crate && warm ? DepotBrick : DepotCover]
                housingAt:simd_make_float3(o.x,plinth,o.z)
                size:simd_make_float3(o.w-2*inset,o.height-plinth,o.d-2*inset)
                corner:.5f shoulder:shoulder];
            const float panelZ=o.z+o.d*.5f-inset;
            box(DepotVoid,o.x,o.height*.51f,panelZ,o.w*.44f,.14f,.04f);
            box(warm?DepotAmber:DepotCyan,o.x,o.height*.51f,panelZ+.025f,o.w*.37f,.044f,.028f);
            box(DepotHazard,o.x,o.height+.009f,o.z+o.d*.22f,o.w*.55f,.016f,.16f);
            if (crate || pump) {
                float height = pump ? .36f : .23f;
                for (int k=-1;k<=1;k++) {
                    box(pump?DepotRail:DepotCover,o.x+k*o.w*.24f,o.height+height*.5f,o.z,
                        o.w*(pump?.16f:.085f),height,o.d*.68f);
                    if (pump) box(DepotPanelCyan,o.x+k*o.w*.24f,o.height+height+.012f,o.z,
                        o.w*.10f,.024f,o.d*.23f);
                }
            }
        }
    }
    DepotFixtures(root,box);
    for (int i=0;i<DepotSurfaceCount;i++) {
        if (batches[i].empty) continue;
        SCNNode *mesh=[batches[i] nodeWithMaterial:materials[i]];
        [root addChildNode:mesh];
    }
    return root;
}

// MARK: - Lighting export

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc<2) return 2;
        textureRoot=@(argv[1]);
        NSMutableArray *lights=[NSMutableArray array], *solids=[NSMutableArray array], *patches=[NSMutableArray array];
        NSMutableArray *spots=[NSMutableArray array];
        void (^patch)(NSString *, NSArray *)=nil;
        if (argc>2 && strcmp(argv[2],"--patches")==0)
            patch=^(NSString *name, NSArray *rows) { [patches addObject:@{@"material":name,@"points":rows}]; };
        SCNNode *depot=RecordDepot(^(NSString *name, NSArray *faces) {
            [solids addObject:@{@"material":name,@"faces":faces}];
        }, patch);
        NSArray *sun=@[];
        for (SCNNode *n in depot.childNodes) {
            SCNLightType type=n.light.type;
            if (![type isEqual:SCNLightTypeOmni] && ![type isEqual:SCNLightTypeDirectional] &&
                ![type isEqual:SCNLightTypeSpot]) continue;
            NSColor *c=[n.light.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            simd_float3 p=n.simdPosition;
            if ([type isEqual:SCNLightTypeDirectional]) {
                simd_float3 d=simd_act(n.simdOrientation,simd_make_float3(0,0,1));
                // Weak moonlight leaves the work lamps as the main sources on the deck.
                sun=@[@(d.x),@(-d.z),@(d.y),@(n.light.intensity*.09),
                      @(c.redComponent),@(c.greenComponent),@(c.blueComponent)];
                continue;
            }
            if (patch && [type isEqual:SCNLightTypeSpot]) {
                [spots addObject:@{@"origin":MapPoint(p),@"target":MapPoint(p+4*n.simdWorldFront),
                                   @"cone":@(n.light.spotOuterAngle),@"strength":@(n.light.intensity*.65),
                                   @"color":@[@(c.redComponent),@(c.greenComponent),@(c.blueComponent)]}];
                continue;
            }
            [lights addObject:@[@(p.x),@(-p.z),@(p.y),@(n.light.attenuationEndDistance),
                                @(c.redComponent),@(c.greenComponent),@(c.blueComponent)]];
        }
        NSMutableDictionary *colors=[NSMutableDictionary dictionary];
        for (SCNNode *n in depot.childNodes) {
            SCNMaterial *m=n.geometry.firstMaterial;
            if (![m.diffuse.contents isKindOfClass:NSColor.class] || !m.name.length) continue;
            NSColor *c=[m.diffuse.contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            colors[m.name]=[NSString stringWithFormat:@"#%02x%02x%02x",(int)lround(c.redComponent*255),
                            (int)lround(c.greenComponent*255),(int)lround(c.blueComponent*255)];
        }
        NSDictionary *surfaceLights=@{@"lights/strip-amber":@360, @"lights/strip-cyan":@300};
        NSDictionary *world=@{@"sun":sun,@"colors":colors,@"solids":solids,@"patches":patches,@"surface_lights":surfaceLights,
                              @"clip_boxes":patch?DepotClipBoxes():@[],@"lights":lights,@"spotlights":spots,
                              @"start":@[@(BreachStartX),@(-BreachStartZ),@1.5]};
        NSData *data=[NSJSONSerialization dataWithJSONObject:world options:0 error:NULL];
        [NSFileHandle.fileHandleWithStandardOutput writeData:data];
    }
}
