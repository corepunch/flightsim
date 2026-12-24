#import "Review.h"

// Real existing surveyed gift pavilion; no invented geometry or standalone
// gallery. Compare the same frozen scene with only its sign uniform toggled.
typedef struct { float x,y,z,nx,ny,nz,u,v; } MarqueeVertex;
static LCMeshGroup *Group(LCMesh *mesh,NSInteger slot) {
    for (LCMeshGroup *g in mesh.groups) if (g.slot==slot) return g;
    return nil;
}
static void ValidateFace(LCRegionalBuilding *plan,LCBuildingWall *wall,LCStreetTile tile) {
    NSInteger slot=LCNightMarqueeSlot(tile.marquee.print.slot);
    ReviewRequire(slot!=tile.marquee.print.slot,@"Configured sign did not receive its own material slot");
    ReviewRequire(!LCMeshIsElevation(slot) && !LCMeshIsStorefront(slot),@"Marquee slot aliases a full wall photo");
    for (NSNumber *detail in @[@(LCBuildingDetailClose),@(LCBuildingDetailFlat),@(LCBuildingDetailSkyline)]) {
        LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[plan],detail.integerValue);
        ReviewRequire(!Group(geometry.shell,slot) && !Group(geometry.street,slot),@"Illumination leaked into wall/window/infill geometry");
        LCMeshGroup *print=Group(geometry.upper,slot);
        if (detail.integerValue==LCBuildingDetailSkyline) {
            ReviewRequire(!print,@"Distant whole photo gained a sign emission pass");continue;
        }
        ReviewRequire(print.indices.length==6*sizeof(uint32_t),@"Expected one actual projected sign front quad");
        const MarqueeVertex *vertices=geometry.upper.vertices.bytes;
        const uint32_t *ids=print.indices.bytes;
        simd_float2 outward={wall.along.y,-wall.along.x};
        for (int i=0;i<6;i++) {
            MarqueeVertex v=vertices[ids[i]];
            ReviewRequire(fabsf(v.ny)<.001f && simd_distance((simd_float2){v.nx,v.nz},outward)<.001f,
                          @"Non-front material face is emissive");
            ReviewRequire(v.u>=-.001f && v.u<=1.001f && v.v>=-.001f && v.v<=1.001f,@"Invalid existing photographic sign UV");
        }
    }
}

static BOOL FindGift(LCCityMap *city,simd_float3 *eye,simd_float3 *aim) {
    NSArray *bays=LCArchitectureCatalog()[@"bays"];
    NSInteger gift=-1;
    for (NSInteger i=0;i<(NSInteger)bays.count;i++) if ([bays[i][@"name"] isEqual:@"cc0-boardwalk-gifts"]) gift=LCMeshBayStart()+i;
    ReviewRequire(gift>=0,@"Existing photo is missing");
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);key++) {
        NSArray *plans=[city.architecture plansForKey:key error:NULL];
        ReviewRequire(plans!=nil,@"Failed to load the actual building survey");
        for (LCRegionalBuilding *plan in plans) for (LCBuildingWall *wall in plan.walls) {
            if (!wall.streetFront || ![wall hasBase:plan]) continue;
            NSData *data=LCStreetTiles(plan,wall);const LCStreetTile *tiles=data.bytes;
            for (NSUInteger i=0;i<data.length/sizeof(*tiles);i++) {
                LCStreetTile t=tiles[i];
                if (t.marquee.depth<=0 || t.marquee.print.slot!=gift) continue;
                simd_float2 outward={wall.along.y,-wall.along.x};
                LCFacadeRect r=t.marquee.rect;
                simd_float2 center=wall.start+wall.along*((r.l+r.r)*.5f)+outward*(LCStreetProjection(plan,wall)+t.marquee.depth);
                float y=(r.b+r.t)*.5f;
                for (int j=0;j<4;j++) {
                    simd_float2 p=center+outward*(5.2f+j*1.6f)+wall.along*(j%2 ? 1.f : -1.f)*.45f;
                    if (![city contains:p margin:0]) continue;
                    float eyes=[city bed:p]+1.85f;
                    if ([city blocks:p radius:.4f altitude:eyes travelHeight:nil]) continue;
                    BOOL clear=YES;
                    for (float f=.08f;f<=.82f;f+=.08f)
                        if ([city blocks:simd_mix(p,center,(simd_float2){f,f}) radius:.13f altitude:eyes+(y-eyes)*f travelHeight:nil]) clear=NO;
                    if (!clear) continue;
                    ValidateFace(plan,wall,t);
                    *eye=(simd_float3){p.x,eyes,p.y};*aim=(simd_float3){center.x,y-.55f,center.y};
                    printf("Actual target cc0-boardwalk-gifts cell %ld at %.3f %.3f %.3f, sign %.3f x %.3f m\n",(long)key,
                        center.x,y,center.y,(r.r-r.l),(r.t-r.b));
                    return YES;
                }
            }
        }
    }
    return NO;
}

static void WriteShot(SCNRenderer *renderer,double elapsed,NSURL *directory,NSString *name) {
    [SCNTransaction flush];
    // Give SceneKit a warm snapshot after each uniform change; the measured
    // frame has the same timestamp and no simulation/streaming step.
    [renderer snapshotAtTime:elapsed withSize:CGSizeMake(1280,720) antialiasingMode:SCNAntialiasingModeNone];
    NSImage *image=[renderer snapshotAtTime:elapsed withSize:CGSizeMake(1280,720) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    ReviewRequire(bitmap!=nil,@"Native SceneKit snapshot failed");
    ReviewSavePNG(bitmap,[directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]]);
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==3,@"Expected MAP_DIRECTORY OUTPUT_DIRECTORY using HARBOR_FIXED_HOUR=0 or 12");
        NSString *hour=NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_HOUR"];
        ReviewRequire([hour isEqual:@"0"] || [hour isEqual:@"12"],@"Use exact midnight or noon");
        LCDayState day=LCCityDayState(hour.floatValue);
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        NSArray *palette=ReviewPalette(city);
        ReviewRequire(LCNightMarqueeSources().count==2 && palette.count==LCMeshMaterialCount(),@"Unexpected number of extra sign finishes");
        for (NSNumber *source in LCNightMarqueeSources()) {
            SCNMaterial *base=palette[source.integerValue],*sign=palette[LCNightMarqueeSlot(source.integerValue)];
            ReviewRequire([base.diffuse.contents isEqual:sign.diffuse.contents] && [base.lightingModelName isEqual:sign.lightingModelName],
                          @"Sign no longer shares original photographic material and day lighting");
            ReviewRequire(![base.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"nightMarquee"] &&
                         [[sign valueForKey:@"nightMarquee"] floatValue]==0,@"Base photo or initial day material gained emission");
        }
        palette=nil;
        simd_float3 eye,aim;ReviewRequire(FindGift(city,&eye,&aim),@"No legal camera to actual surveyed gifts marquee");
        WorldScene *scene;HRenderer *view=ReviewRenderer(world,&scene);
        SCNNode *camera=[SCNNode node];camera.simdPosition=eye;
        [camera simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        simd_float4x4 pose=camera.simdTransform;
        world.photoMode=YES; world.player.position=eye.xz;
        for (int i=0;i<20;i++) [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        BOOL ready=NO;
        for (int i=0;i<300;i++) {
            [view updateWorld:world dt:1.f/60 viewport:CGSizeMake(1280,720) cameraPose:&pose];
            LCCityScenery *scenery=(LCCityScenery *)scene.renderer;
            if (scenery.buildingsReady) {ready=YES;break;}
            [NSThread sleepForTimeInterval:.015];
        }
        ReviewRequire(ready,@"Building stream did not reach actual target");
        NSMutableSet<SCNMaterial *> *all=[NSMutableSet set];
        [view.scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
            for (SCNMaterial *m in node.geometry.materials) {
                if (![m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"nightMarquee"]) continue;
                ReviewRequire([node.name isEqual:@"features"],@"Sign material leaked onto a non-feature node");
                ReviewRequire(fabsf([[m valueForKey:@"nightMarquee"] floatValue]-day.street)<.001f,@"Sign disagrees with existing city clock");
                ReviewRequire([[m valueForKey:@"marqueeStrength"] floatValue]<=.65f,@"Unbounded lamp strength");
                [all addObject:m];
            }
        }];
        ReviewRequire(all.count>0 && all.count<=2,@"Missing or unbounded streamed sign material count");
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
        NSURL *output=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        // Same simulation timestamp, geometry, lamps, texture, window state and camera.
        for (SCNMaterial *m in all) [m setValue:@0.f forKey:@"nightMarquee"];
        WriteShot(renderer,world.elapsed,output,@"before");
        for (SCNMaterial *m in all) [m setValue:@(day.street) forKey:@"nightMarquee"];
        WriteShot(renderer,world.elapsed,output,@"after");
        printf("PASS: %lu streamed sign finishes, midnight/noon clock %.2f, actual legal camera and front-only sign geometry.\n",(unsigned long)all.count,day.street);
    }
}
