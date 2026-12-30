#import "Review.h"

// Review geometry from cook-residential.py, through the runtime decoder, damage lookup and all LODs.
static NSUInteger Triangles(LCMesh *mesh) {
    NSUInteger n=0; for(LCMeshGroup *g in mesh.groups) n+=g.indices.length/(3*sizeof(uint32_t)); return n;
}

static NSUInteger AlignedWindows(LCRegionalBuilding *p, LCBuildingWall *wall) {
    NSMutableArray<NSNumber *> *upper=[NSMutableArray array];
    LCHouseWindowBays(p,wall,1,^(LCWindowBay b,NSUInteger sequence){
        (void)sequence; [upper addObject:@((b.rect.l+b.rect.r)*.5f)];
    });
    __block NSUInteger matched=0;
    LCHouseWindowBays(p,wall,0,^(LCWindowBay b,NSUInteger sequence){
        (void)sequence; float x=(b.rect.l+b.rect.r)*.5f;
        for(NSNumber *candidate in upper) if(fabsf(candidate.floatValue-x)<.02f) { matched++; return; }
        ReviewRequire(NO,@"Upper sash lost its ground-floor axis");
    });
    return matched;
}

static void Capture(LCRegionalBuilding *p, NSArray<SCNMaterial *> *palette, NSURL *url, BOOL street, BOOL front) {
    SCNScene *scene=[SCNScene scene];
    scene.background.contents=[NSColor colorWithRed:.72 green:.80 blue:.84 alpha:1];
    LCSceneInstallBuilding(LCBuildingGenerateAtDetail(@[p],LCBuildingDetailClose),scene.rootNode,palette);
    SCNNode *ground=[SCNNode nodeWithGeometry:[SCNFloor floor]];
    ((SCNFloor *)ground.geometry).reflectivity=0; ground.position=SCNVector3Make(0,-.03,0);
    ground.geometry.firstMaterial.diffuse.contents=[NSColor colorWithRed:.36 green:.41 blue:.31 alpha:1];
    [scene.rootNode addChildNode:ground];
    SCNNode *ambient=[SCNNode node]; ambient.light=[SCNLight light]; ambient.light.type=SCNLightTypeAmbient;
    ambient.light.color=[NSColor colorWithWhite:.6 alpha:1]; [scene.rootNode addChildNode:ambient];
    SCNNode *sun=[SCNNode node]; sun.light=[SCNLight light]; sun.light.type=SCNLightTypeDirectional;
    sun.light.intensity=980; sun.light.castsShadow=YES; sun.light.shadowSampleCount=12;
    sun.light.shadowRadius=2; sun.light.orthographicScale=20; sun.light.maximumShadowDistance=65;
    sun.light.shadowColor=[NSColor colorWithWhite:0 alpha:.43]; [scene.rootNode addChildNode:sun];
    SCNNode *camera=[SCNNode node]; camera.camera=[SCNCamera camera]; [scene.rootNode addChildNode:camera];
    vector_float3 center=(p.low+p.high)*.5f; float size=fmaxf(p.high.x-p.low.x,p.high.z-p.low.z);
    sun.simdPosition=center+LC3(-19,26,-32); [sun lookAt:SCNVector3FromFloat3(center)];
    camera.simdPosition=center+(street?LC3(-.47f,-.15f,-1.59f):LC3(-.92f,.42f,-1.45f))*size;
    if(front) for(LCBuildingWall *w in p.walls) if(w.mainFront && w.front.openings.count) {
        simd_float2 midpoint=w.start+w.along*w.width*.5f, out=LC2(w.along.y,-w.along.x);
        camera.simdPosition=LC3(midpoint.x+out.x*w.width*1.6f+w.along.x*w.width*.18f,
                                p.street+6,midpoint.y+out.y*w.width*1.6f+w.along.y*w.width*.18f);
        center=LC3(midpoint.x,p.street+(p.top-p.street)*.48f,midpoint.y);
        break;
    }
    [camera lookAt:SCNVector3FromFloat3(center)]; camera.camera.fieldOfView=38;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"Cannot capture without a Metal device");
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil]; r.scene=scene; r.pointOfView=camera;
    NSImage *image=[r snapshotAtTime:0 withSize:CGSizeMake(640,440) antialiasingMode:SCNAntialiasingModeMultisampling4X];
    ReviewSavePNG([NSBitmapImageRep imageRepWithData:image.TIFFRepresentation],url);
}

// Sweep an actual mixed-city production plan as well as the controlled fixture.
static void AuditMap(LCRegionalPlans *plans, NSUInteger cells) {
    NSUInteger homes=0,porches=0,piers=0,narrow=0,aligned=0,variants[4]={};
    float steepest=0,minSill=INFINITY;
    NSMutableArray<NSNumber *> *budgets[4] = {[NSMutableArray array],[NSMutableArray array],[NSMutableArray array],[NSMutableArray array]};
    for (NSInteger k=0;k<cells;k++) @autoreleasepool {
        NSError *err=nil; NSArray *cell=[plans plansForKey:k error:&err]; ReviewRequire(cell!=nil,err.localizedDescription);
        for (LCRegionalBuilding *p in cell) {
            if (!LCDetachedUse(p.use)) continue;
            homes++; variants[p.use-LCBuildingUseVilla]++;
            if (p.floors==1) {
                LCBuildingOutput *o=LCBuildingGenerateAtDetail(@[p],LCBuildingDetailClose);
                NSUInteger tris=Triangles(o.shell)+Triangles(o.upper)+Triangles(o.street)+Triangles(o.balconies);
                [budgets[p.use-LCBuildingUseVilla] addObject:@(tris)];
            }
            NSUInteger entrances=0; float lo=INFINITY,hi=-INFINITY;
            for (LCBuildingWall *w in p.walls) {
                if (p.floors>=2) aligned+=AlignedWindows(p,w);
                entrances+=w.front.openings.count;
                LCHousePorch h=w.front?(w.front.porch):(LCHousePorch){0};
                porches+=h.depth>0;piers+=h.count;
                vector_float2 grades=w.groundAtEnds;
                lo=fminf(lo,fminf(grades.x,grades.y));hi=fmaxf(hi,fmaxf(grades.x,grades.y));
                BOOL glazed=NO;
                for(float x=.16f;x<w.width;x+=.3f) {
                    LCWindowBay b; float grade=simd_mix(grades.x,grades.y,x/w.width);
                    if (!LCHouseWindow(w,LC2(x,fmaxf(p.street+1.4f,grade+.70f)),p,&b)) continue;
                    float a=simd_mix(grades.x,grades.y,b.rect.l/w.width),z=simd_mix(grades.x,grades.y,b.rect.r/w.width);
                    minSill=fminf(minSill,b.rect.b-fmaxf(a,z)); glazed=YES;
                }
                narrow+=glazed && w.width<2.3f;
            }
            ReviewRequire(entrances>=1,@"Home missing its address"); steepest=fmaxf(steepest,hi-lo);
        }
    }
    for(int i=0;i<4;i++) ReviewRequire(variants[i]>0,@"Missing dwelling class in the city");
    ReviewRequire(minSill>=.465f,@"Ground floor sash intersects hillside");
    ReviewRequire(aligned>0,@"No two-storey window axes checked");
    for (int i=0;i<4;i++) if (budgets[i].count) {
        NSArray<NSNumber *> *counts=[budgets[i] sortedArrayUsingSelector:@selector(compare:)];
        NSUInteger n=counts.count;
        printf("One-storey use %ld: %lu buildings, p50=%lu p90=%lu max=%lu close triangles.\n",(long)(i+LCBuildingUseVilla),
               (unsigned long)n,(unsigned long)counts[n/2].unsignedIntegerValue,
               (unsigned long)counts[(n-1)*9/10].unsignedIntegerValue,(unsigned long)counts.lastObject.unsignedIntegerValue);
    }
    printf("PASS: %lu homes: %lu villas / %lu bungalows / %lu cottages / %lu shacks. %lu porches, %lu terrain-seated piers, %lu glazed returns under 2.3m; %lu aligned window axes; %.2fm maximum lot relief; minimum tested sill clearance %.3fm.\n",
           homes,variants[0],variants[1],variants[2],variants[3],porches,piers,narrow,aligned,steepest,minSill);
}

// Actual map points with an open sightline to the addressed door, suitable for
// SurveyReview --view. Distinct finish and roof form, not synthetic samples.
static void Locations(NSURL *dir) {
    HWorld *world=ReviewWorld(dir);
    LCCityMap *city=(LCCityMap *)world.city;
    NSMutableSet *seen=[NSMutableSet set];
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    for (NSInteger k=0;k<LCSurveyGridCount(city.grid);k++) @autoreleasepool {
        NSError *err=nil;
        NSArray *plans=[city.architecture plansForKey:k error:&err];ReviewRequire(plans!=nil,err.localizedDescription);
        for (LCRegionalBuilding *p in plans) {
            if (p.floors!=1 || p.use<=LCBuildingUseVilla || p.use>LCBuildingUseShack) continue;
            NSString *finish=panels[LCHouseWallSlot(p)-LCMeshPanelStart()][@"name"];
            NSString *key=[NSString stringWithFormat:@"%ld-%@-%@",(long)p.use,finish,p.roofDetails.vertices.length?@"pitched":@"flat"];
            if ([seen containsObject:key]) continue;
            for (LCBuildingWall *w in p.walls) {
                if (!w.mainFront || !w.front.openings.count || w.width<4) continue;
                simd_float2 along=w.along,out=LC2(along.y,-along.x),center=w.start+along*w.width*.5f;
                float height=p.street+1.7f;
                for (int j=0;j<2;j++) {
                    simd_float2 eye=center+out*fmaxf(10,w.width*1.35f)+along*(j?-1.f:1.f)*w.width*.63f;
                    if (![city contains:eye margin:.2f]) continue;
                    float eyes=[city bed:eye]+2.1f;
                    if ([city blocks:eye radius:.3f altitude:eyes travelHeight:nil]) continue;
                    BOOL clear=YES;
                    for(float t=.12f;t<.75f;t+=.08f) {
                        if ([city blocks:simd_mix(eye,center,LC2(t,t)) radius:.15f altitude:eyes+(height-eyes)*t travelHeight:nil]) clear=NO;
                    }
                    if (!clear) continue;
                    printf("%s %.3f %.3f %.3f %.3f %.3f %.3f\n",key.UTF8String,eye.x,eyes,eye.y,center.x,height,center.y);
                    [seen addObject:key];break;
                }
                if ([seen containsObject:key]) break;
            }
        }
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if ((argc==4 || argc==5) && !strcmp(argv[2],"--sample-villa")) {
            NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
            NSError *error=nil;
            LCRegionalPlans *plans=[[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfURL:
                [dir URLByAppendingPathComponent:@"buildings.plan"]] error:&error];
            ReviewRequire(plans!=nil,@"Map missing building plans");
            NSArray *palette=ReviewPalette((LCCityMap *)ReviewWorld(dir).city);
            NSUInteger count=(-plans.low.x/50)*(-plans.low.y/50);
            for (NSInteger k=0;k<count;k++) {
                for (LCRegionalBuilding *p in [plans plansForKey:k error:&error]) {
                    if (p.use!=LCBuildingUseVilla || p.floors<2 || (argc==5 && LCHouseVillaFamily(p)!=atoi(argv[3]))) continue;
                    for (LCBuildingWall *w in p.walls) if (w.mainFront && w.front.openings.count && w.width>=7) {
                        printf("Villa seed %ld, family %ld, cell %ld, frontage %.2fm\n",(long)p.seed,(long)LCHouseVillaFamily(p),(long)k,w.width);
                        NSUInteger front=AlignedWindows(p,w),side=0;
                        for(LCBuildingWall *other in p.walls) if(other!=w && !other.front.openings.count && other.runs.count)
                            side+=AlignedWindows(p,other);
                        ReviewRequire(front>0 && side>0,@"Need entrance and unbroken-wall controls");
                        printf("Aligned sash axes: %lu on entrance wall, %lu on other walls\n",(unsigned long)front,(unsigned long)side);
                        LCBuildingOutput *mesh=LCBuildingGenerateAtDetail(@[p],LCBuildingDetailClose);
                        printf("Close triangles: %lu\n",(unsigned long)(Triangles(mesh.shell)+Triangles(mesh.upper)+Triangles(mesh.street)+Triangles(mesh.balconies)));
                        Capture(p,palette,[NSURL fileURLWithPath:@(argv[argc-1])],NO,YES);
                        return 0;
                    }
                }
            }
            ReviewRequire(NO,@"No two-storey villa with an entrance");
        }
        if (argc<2 || argc>3) { fprintf(stderr,"usage: ResidentialReview COOKED_DIR [--capture|--district|--locations|--sample-villa OUTPUT.png]\n"); return 2; }
        NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]; NSError *error=nil;
        if (argc==3 && !strcmp(argv[2],"--locations")) { Locations(dir); return 0; }
        LCRegionalPlans *plans=[[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfURL:
            [dir URLByAppendingPathComponent:@"buildings.plan"]] error:&error];
        ReviewRequire(plans!=nil,@"Fixture missing/invalid");
        NSString *mode=argc==3?@(argv[2]):@"";
        if ([mode isEqualToString:@"--district"]) { AuditMap(plans,(-plans.low.x/50)*(-plans.low.y/50));return 0; }
        if (mode.length && ![mode isEqualToString:@"--capture"]) return 2;
        NSArray *palette=mode.length ? ReviewPalette((LCCityMap *)ReviewWorld(nil).city) : nil;
        NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
        NSUInteger count=(-plans.low.x/50)*(-plans.low.y/50);
        for (NSInteger k=0;k<count;k++) {
            NSArray *cell=[plans plansForKey:k error:&error]; ReviewRequire(cell!=nil,error.localizedDescription);
            for (LCRegionalBuilding *p in cell) {
                ReviewRequire(LCDetachedUse(p.use) && ![seen containsIndex:p.use],@"Invalid/duplicate domestic use");
                [seen addIndex:p.use];
                NSUInteger doors=0,glazed=0, narrow=0;
                for (LCBuildingWall *w in p.walls) {
                    if (w.front.openings.count) {
                        doors+=w.front.openings.count; LCHousePorch h=w.front.porch;
                        ReviewRequire(h.depth>0 && h.soffit>=p.street+2.35 && !w.shops.count,@"Lost porch or invented storefront");
                        LCBuildingOpening *d=w.front.openings.firstObject;
                        ReviewRequire(h.left<d.left && h.right>d.right && d.layout>=16 && d.layout<32,@"Uncovered/stretched front door");
                        LCWindowBay bay;
                        ReviewRequire(!LCBuildingWallWindow(w,LC2(.5*(d.left+d.right),d.sill+1),p,&bay),@"Window over front door");
                    }
                    BOOL hit=NO;
                    for (float x=.05f;x<w.width;x+=.12f) {
                        LCWindowBay b;
                        float grade=simd_mix(w.groundAtEnds.x,w.groundAtEnds.y,x/w.width);
                        if (!LCBuildingWallWindow(w,LC2(x,fmaxf(p.street+1.3f,grade+.65f)),p,&b)) continue;
                        float g1=simd_mix(w.groundAtEnds.x,w.groundAtEnds.y,b.rect.l/w.width);
                        float g2=simd_mix(w.groundAtEnds.x,w.groundAtEnds.y,b.rect.r/w.width);
                        ReviewRequire(b.rect.b>=fmaxf(g1,g2)+.465f,@"Buried ground-floor sash");
                        ReviewRequire(b.depth>=.10f && b.depth<.21f && b.rect.r-b.rect.l<2.f,@"Incorrect sash proportions");
                        hit=YES; break;
                    }
                    glazed+=hit; narrow+=hit && w.width<2.1;
                }
                ReviewRequire(doors==1 && glazed>=4 && (p.use!=LCBuildingUseVilla || narrow==1),@"Missing domestic door, window or narrow street return");
                NSUInteger tris[3]={};
                for (int lod=LCBuildingDetailSkyline;lod<=LCBuildingDetailClose;lod++) {
                    LCBuildingOutput *o=LCBuildingGenerateAtDetail(@[p],lod);
                    ReviewRequire(o.shell.vertices.length>0,@"Empty render geometry");
                    if (lod==LCBuildingDetailSkyline)
                        ReviewRequire(o.street==nil,@"Skyline retains dynamic street geometry");
                    tris[lod]=Triangles(o.shell)+Triangles(o.upper)+Triangles(o.street)+Triangles(o.balconies);
                }
                ReviewRequire(tris[0]<=tris[1] && tris[1]<tris[2],@"LOD costs do not decrease");
                printf("style %ld: %lu / %lu / %lu triangles (skyline / flat / close)\n",(long)p.use,
                       (unsigned long)tris[0],(unsigned long)tris[1],(unsigned long)tris[2]);
                if (palette) {
                    Capture(p,palette,[dir URLByAppendingPathComponent:@[@"villa.png",@"bungalow.png",@"cottage.png",@"shack.png"][p.use-LCBuildingUseVilla]],NO,NO);
                    if (p.use==LCBuildingUseVilla) Capture(p,palette,[dir URLByAppendingPathComponent:@"villa-street.png"],YES,NO);
                }
            }
        }
        ReviewRequire(seen.count==4,@"Missing dwelling type");
        puts("PASS: four dwelling styles; doors, canopies, sash hits and all three render LODs.");
    }
}
