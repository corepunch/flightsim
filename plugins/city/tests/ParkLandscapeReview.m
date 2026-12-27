#import "Review.h"
#import <QuartzCore/QuartzCore.h>

// Verify the actual city decoder, including new low shrub solids, not just
// the cooker proposals. Legacy pre-landscape maps still open unchanged.
static void ValidateFoliage(LCCityMap *city,BOOL planted) {
    NSUInteger trees=0,palms=0,bushes=0,scaled=0,turned=0,cleared=0,near=0,far=0;
    LCPlantCatalog *plants=[[LCPlantCatalog alloc] initWithRoots:city.roots];
    NSMutableSet *models=[NSMutableSet set];
    const simd_float2 halves[]={{.65f,.65f},{.75f,.75f},{.65f,.62f}};
    const float top[]={.74f,.64f,.89f};
    for (LCFixture *f in city.fixtures) {
        if (f.kind!=LCFixtureTree && f.kind!=LCFixturePalm && f.kind!=LCFixtureBush) continue;
        BOOL shrub=f.kind==LCFixtureBush;
        SCNGeometry *mesh=[plants plant:f.treeModel+(f.kind==LCFixturePalm?3:0) bush:shrub];
        SCNGeometry *distant=mesh.levelsOfDetail.firstObject.geometry;
        NSInteger a=ReviewTriangles(mesh),b=ReviewTriangles(distant);
        ReviewRequire(a>b && b>0,@"Shared foliage LOD missing or not cheaper");near+=a;far+=b;
        for (SCNMaterial *m in mesh.materials) ReviewRequire(m.diffuse.contents!=nil,@"Missing photographic foliage finish");
        if (f.kind==LCFixtureTree) {++trees;scaled+=fabsf(f.scale-1)>.03f;turned+=fabsf(f.yaw)>.03f;}
        else if (f.kind==LCFixturePalm) ++palms;
        else {
            ++bushes;[models addObject:@(f.treeModel)];
            ReviewRequire(f.treeModel>=0 && f.treeModel<3,@"Unknown shrub variant");
            simd_float2 half=halves[f.treeModel];
            for (SCNGeometry *g in @[mesh,distant]) {
                SCNVector3 lo,hi;ReviewRequire([g getBoundingBoxMin:&lo max:&hi],@"No shrub bounds");
                ReviewRequire(fmax(fabs(lo.x),fabs(hi.x))<=half.x+.001f && fmax(fabs(lo.z),fabs(hi.z))<=half.y+.001f &&
                    hi.y<=top[f.treeModel]+.001f && lo.y>=-.051f,@"Measured shrub solid misses actual HPR geometry");
            }
            float ground=[city surface:f.position.xz from:@(f.position.y)];
            ReviewRequire(fabsf(ground-f.position.y)<.035f,@"Floating or buried shrub root");
            ReviewRequire([city blocks:f.position.xz radius:.025f altitude:f.position.y+.12f travelHeight:@(ground)],@"Native low shrub missing collider");
            if (![city blocks:f.position.xz radius:.025f altitude:f.position.y+top[f.treeModel]*f.scale+.20f travelHeight:@(ground)]) ++cleared;
        }
    }
    if (planted) ReviewRequire(bushes>50 && models.count==3 && scaled>100 && turned>100 && cleared==bushes,@"Incomplete vegetation variants or shrub headroom collision");
    printf("trees=%lu palms=%lu shrubs=%lu scaled=%lu yaw_varied=%lu shrubs_clear_above=%lu full_map_near_tris=%lu full_map_far_tris=%lu\n",
        (unsigned long)trees,(unsigned long)palms,(unsigned long)bushes,(unsigned long)scaled,(unsigned long)turned,(unsigned long)cleared,
        (unsigned long)near,(unsigned long)far);
}

static void ValidateMountedFoliage(LCCityMap *city,SCNNode *root,BOOL planted) {
    __block NSUInteger found=0,shrubs=0;
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        BOOL leaf=NO;
        for (SCNMaterial *m in node.geometry.materials)
            if ([m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"nightFoliage"]) leaf=YES;
        if (!leaf) return;
        simd_float3 p=node.simdPosition;simd_int2 ij=[city cell:p.xz];
        for (LCFixture *f in [city fixturesForKey:LCSurveyGridKey(city.grid,ij.x,ij.y)]) {
            // Bushes inside an existing planter are intentional children, not
            // additional mapped solids. Their local origin will not match a
            // world fixture; only test actual mapped foliage here.
            if (!simd_equal(p,f.position) || (f.kind!=LCFixtureTree && f.kind!=LCFixturePalm && f.kind!=LCFixtureBush)) continue;
            ReviewRequire(simd_length(node.simdScale-(simd_float3){f.scale,f.scale,f.scale})<.001f &&
                          fabsf(HShortAngle(node.simdEulerAngles.y-f.yaw))<.001f,@"Rendered foliage lost cooked yaw or scale");
            ++found;if (f.kind==LCFixtureBush)++shrubs;break;
        }
    }];
    ReviewRequire(found>5,@"No mapped foliage mounted in native scene");
    if (planted) ReviewRequire(shrubs>0,@"New shrub beds not mounted");
    printf("  mounted foliage=%lu shrubs=%lu\n",(unsigned long)found,(unsigned long)shrubs);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==4 || argc==5,@"Usage: ParkLandscapeReview MAP OUTPUT CAMERAS [--validate-only]");
        NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*output=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"]] options:0 error:NULL];
        BOOL planted=layout[@"landscape"]!=nil;
        HWorld *world=ReviewWorld(map);LCCityMap *city=(LCCityMap *)world.city;
        ValidateFoliage(city,planted);fflush(stdout);
        if (argc==5) return 0;
        NSArray *views=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[3])] options:0 error:NULL];
        ReviewRequire(views.count>=4,@"Missing matched park cameras");
        [NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:NULL];
        WorldScene *worldScene;HRenderer *view=ReviewRenderer(world,&worldScene);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
        id<MTLCommandQueue> queue=[device newCommandQueue];CGSize size=CGSizeMake(1280,720);
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:size.width height:size.height mipmapped:NO];
        desc.usage=MTLTextureUsageRenderTarget;desc.storageMode=MTLStorageModePrivate;
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=[device newTextureWithDescriptor:desc];
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        for (NSDictionary *row in views) @autoreleasepool {
            NSArray *eye=row[@"eye"],*target=row[@"target"];NSString *name=row[@"name"];
            simd_float2 p={[eye[0] floatValue],[eye[1] floatValue]},q={[target[0] floatValue],[target[1] floatValue]};
            float floor=[city surface:p from:nil];simd_float3 a={p.x,floor+1.94f,p.y},b={q.x,[city surface:q from:nil]+1.45f,q.y};
            ReviewRequire(![city blocks:p radius:.20f altitude:floor+.85f travelHeight:@(floor)], [NSString stringWithFormat:@"Camera %@ is inside new/old obstacle",name]);
            SCNNode *camera=[SCNNode node];camera.simdPosition=a;[camera simdLookAt:b up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
            simd_float4x4 pose=camera.simdTransform;world.photoMode=YES;world.player.position=p;
            for (int i=0;i<20;i++) [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
            BOOL ready=NO;
            for (int i=0;i<300;i++) {
                [view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];
                if (((LCCityScenery *)worldScene.renderer).buildingsReady) {ready=YES;break;}
                [NSThread sleepForTimeInterval:.015];
            }
            ReviewRequire(ready,@"Building stream did not settle for park capture");
            ValidateMountedFoliage(city,view.scene.rootNode,planted);
            double simulation=0,presentation=0,gpu=0,wait=0;const int frames=12;
            for (int i=-4;i<frames;i++) @autoreleasepool {
                double start=CACurrentMediaTime();[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
                double middle=CACurrentMediaTime();[view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];[SCNTransaction flush];
                double begin=CACurrentMediaTime();id<MTLCommandBuffer> command=[queue commandBuffer];
                [renderer renderAtTime:world.elapsed viewport:(CGRect){CGPointZero,size} commandBuffer:command passDescriptor:pass];[command commit];[command waitUntilCompleted];
                ReviewRequire(command.status==MTLCommandBufferStatusCompleted,@"Park native render command failed");
                if(i>=0){simulation+=(middle-start)*1000;presentation+=(begin-middle)*1000;gpu+=(command.GPUEndTime-command.GPUStartTime)*1000;wait+=(CACurrentMediaTime()-begin)*1000;}
            }
            NSImage *image=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone];
            ReviewSavePNG([[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation],[output URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]]);
            printf("%s eye=%g,%g,%g target=%g,%g,%g sim_ms=%.2f presentation_ms=%.2f render_wait_ms=%.2f gpu_ms=%.2f\n",name.UTF8String,a.x,a.y,a.z,b.x,b.y,b.z,
                simulation/frames,presentation/frames,wait/frames,gpu/frames);fflush(stdout);
        }
    }
}
