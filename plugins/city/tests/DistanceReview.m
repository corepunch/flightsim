#import "Review.h"

// Native rendering isolates distance haze from façade LOD, lighting and AO:
// the same settled city scene, gameplay camera and time, no changes to meshes.
static void Frame(SCNRenderer *renderer,NSURL *out,NSString *name) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:0 withSize:CGSizeMake(1280,720) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    ReviewRequire(bitmap!=nil,@"Missing native city frame");
    ReviewSavePNG(bitmap,[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]]);
}

static void Settle(HRenderer *view,HWorld *world,LCCityScenery *city,const simd_float4x4 *pose) {
    const CGSize size={1280,720};
    [view updateWorld:world dt:0 viewport:size cameraPose:pose];
    for(int i=0;i<500 && !city.buildingsReady;i++) {
        [NSThread sleepForTimeInterval:.01];
        [view updateWorld:world dt:0 viewport:size cameraPose:pose];
    }
    ReviewRequire(city.buildingsReady,@"City LOD jobs did not finish");
}

static void CheckFog(SCNScene *production,SCNRenderer *r) {
    SCNScene *scene=[SCNScene scene];
    [scene setFogColor:production.fogColor];
    scene.fogStartDistance=production.fogStartDistance;
    scene.fogEndDistance=production.fogEndDistance;
    scene.fogDensityExponent=production.fogDensityExponent;
    SCNNode *camera=[SCNNode node];
    camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES;
    camera.camera.orthographicScale=1;
    camera.camera.zNear=.1;camera.camera.zFar=900;
    [scene.rootNode addChildNode:camera];
    SCNNode *pair=[SCNNode node];
    for(int i=0;i<2;++i) {
        SCNPlane *panel=[SCNPlane planeWithWidth:1 height:2];
        panel.firstMaterial=LCCityMaterial(i ? 0xbfbfbf : 0x303030,YES);
        SCNNode *node=[SCNNode nodeWithGeometry:panel];
        node.position=SCNVector3Make(i ? .5 : -.5,0,0);
        [pair addChildNode:node];
    }
    [scene.rootNode addChildNode:pair];
    SCNScene *original=r.scene;
    SCNNode *pointOfView=r.pointOfView;
    r.scene=scene;r.pointOfView=camera;
    float previous=INFINITY,clear=0;
    const float distances[]={60,150,225,325,425,525,560};
    const float lowerBounds[]={.999,.92,.78,.50,.18,0,0};
    for(int i=0;i<sizeof(distances)/sizeof(*distances);++i) {
        pair.position=SCNVector3Make(0,0,-distances[i]);
        [SCNTransaction flush];
        NSImage *image=[r snapshotAtTime:0 withSize:CGSizeMake(64,64) antialiasingMode:SCNAntialiasingModeNone];
        NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        float gap=[bmp colorAtX:48 y:32].greenComponent-[bmp colorAtX:16 y:32].greenComponent;
        if(!i) clear=gap;
        ReviewRequire(clear>.25f,@"Invalid contrast reference panels");
        float ratio=gap/clear;
        printf("contrast at %.0f m: %.3f\n",distances[i],ratio);
        ReviewRequire(ratio>lowerBounds[i]-.0001f && ratio<=previous+.012f,
                      @"Distance haze flattened façade contrast too early or became discontinuous");
        if(distances[i]>520) ReviewRequire(ratio<.02f,@"Distance haze no longer hides the streamed horizon");
        previous=ratio;
    }
    r.scene=original;r.pointOfView=pointOfView;
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc>1,@"Output directory required");
        NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        HWorld *world=ReviewWorld(argc>2?[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]:nil);
        WorldScene *worldScene;
        HRenderer *view=ReviewRenderer(world,&worldScene);
        [world.player enter:HActivityOnFoot vehicle:nil at:(simd_float2){-70.41023,-115.3}];
        world.cameraYaw=M_PI_2;
        LCCityScenery *city=(LCCityScenery *)worldScene.renderer;
        Settle(view,world,city,NULL);
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        ReviewRequire(renderer.device!=nil,@"Metal is required");
        renderer.scene=view.scene; renderer.pointOfView=view.camera;
        SCNScene *scene=view.scene;
        const CGFloat start=scene.fogStartDistance,end=scene.fogEndDistance,power=scene.fogDensityExponent;
        NSLog(@"Distance fog %.1f..%.1f exponent %.2f horizon %@",start,end,power,scene.fogColor);
        ReviewRequire(start>=100 && end>=480 && end<538 && power>=2,@"Premature distance haze or visible stream boundary");
        CheckFog(scene,renderer);
        Frame(renderer,out,@"street");
        // Save a no-fog diagnostic from this exact scene; all else is invariant.
        scene.fogStartDistance=0;scene.fogEndDistance=0;
        Frame(renderer,out,@"street-clear-reference");
        scene.fogStartDistance=start;scene.fogEndDistance=end;
        // One coastline eye with alongshore and seaward headings, and an
        // elevated view looking across multiple loaded cells to the horizon.
        const simd_float3 eyes[]={{886,3.8,0},{886,3.8,0},{690,36,-480}};
        const simd_float3 targets[]={{880,3.8,600},{1500,3.8,0},{1000,18,85}};
        NSArray *labels=@[@"coast-along",@"coast-seaward",@"open-city"];
        id originalFog=scene.fogColor;
        for(int i=0;i<3;i++) {
            view.camera.simdPosition=eyes[i];
            [view.camera simdLookAt:targets[i] up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
            simd_float4x4 pose=view.camera.simdTransform;
            Settle(view,world,city,&pose);
            ReviewRequire(start==scene.fogStartDistance && end==scene.fogEndDistance && power==scene.fogDensityExponent &&
                          [originalFog isEqual:scene.fogColor],@"Rotating or moving the camera changed the atmosphere");
            Frame(renderer,out,labels[i]);
        }
        puts("PASS: meaningful skyline contrast, stable atmosphere, distance taper before streaming horizon; native street, coastline and open views captured.");
    }
}
