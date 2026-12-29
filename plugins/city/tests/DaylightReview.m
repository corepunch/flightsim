#import "Review.h"
#import "HorizonReview.h"
#import <QuartzCore/QuartzCore.h>

static void CheckClock(void) {
    ReviewRequire(LCCityHour(0,1800,12)==12 && LCCityHour(900,1800,12)==0 && LCCityHour(1800,1800,12)==12,
                  @"Clock did not wrap in simulation time");
    LCDayState day=LCCityDayState(12),night=LCCityDayState(0);
    ReviewRequire(day.ambient==700 && day.sun==1040 && day.fill==320 && day.street==0 && day.reflection==1 &&
                  day.fogStart==115 && day.fogEnd==525 && fabsf(day.fogExponent-2.4f)<1e-6f &&
                  fabsf(day.sunPitch+.84f)<1e-6f && fabsf(day.sunYaw+2.15f)<1e-6f &&
                  simd_equal(day.sky.scale,(simd_float3){1,1,1}) && simd_length_squared(day.sky.horizonLift)==0,
                  @"Initial daytime baseline changed");
    ReviewRequire(night.street==1 && night.sun==0 && night.ambient>150 && night.reflection<.35f,@"Unreadable night policy");
    LCDayState previous=night;
    for (int i=1;i<=2400;i++) {
        LCDayState state=LCCityDayState(i*.01f);
        ReviewRequire(fabsf(state.sun-previous.sun)<15 && fabsf(state.ambient-previous.ambient)<10 &&
                      simd_distance(state.sky.scale,previous.sky.scale)<.03f &&
                      fabsf(state.street-previous.street)<.025f,@"Visible time-of-day snap");
        previous=state;
    }
    printf("PASS: deterministic cycle, continuous lighting and exact noon baseline.\n");
}

static NSUInteger ActiveLights(SCNNode *root,NSString *name) {
    NSUInteger active=0;
    for (SCNNode *n in ReviewNodes(root,name)) if (!n.hidden && n.light.intensity>=.5f) {
        ReviewRequire(!n.light.castsShadow && n.light.attenuationEndDistance<=([name isEqual:@"Harbor:player-headlight"]?38:29),@"Unbounded local light");
        ++active;
    }
    return active;
}

static void CheckLightFixtures(HWorld *world,HRenderer *view,LCDayState state,BOOL underground,BOOL downtown,BOOL driving) {
    SCNNode *root=view.scene.rootNode;
    NSUInteger street=ActiveLights(root,@"CityMap:street-light"),tunnel=ActiveLights(root,@"CityMap:tunnel-light");
    ReviewRequire(street<=6 && tunnel<=4,@"Exceeded local light budget");
    if (state.street==0 || underground) ReviewRequire(street==0,@"Street light leak in daytime/tunnel");
    if (underground) ReviewRequire(tunnel>=1,@"Tunnel lighting disabled by time-of-day");
    if (downtown && state.street>.75f) ReviewRequire(street>=1,@"No active nearby street lamps at night");
    NSUInteger headlights=ActiveLights(root,@"Harbor:player-headlight");
    ReviewRequire(headlights==(driving && state.street>.005f ? 2 : 0),@"Player headlight pool not tied to driving/night");
    __block NSUInteger lenses=0;__block SCNMaterial *shared=nil;
    NSMutableSet<SCNMaterial *> *photoMasks=[NSMutableSet set],*vehicleLenses=[NSMutableSet set];
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        for (SCNMaterial *m in node.geometry.materials) {
            NSString *surface=m.shaderModifiers[SCNShaderModifierEntryPointSurface];
            if ([surface containsString:@"windowMask"]) {
                [photoMasks addObject:m];
                SCNMaterialProperty *mask=[m valueForKey:@"windowMask"];
                id<MTLTexture> tex=mask.contents;
                ReviewRequire([tex conformsToProtocol:@protocol(MTLTexture)] && tex.width==128 && tex.height==128,
                    @"Measured photo mask lost at scene material copy");
                SCNVector3 lighting=[[m valueForKey:@"photoLighting"] SCNVector3Value];
                ReviewRequire(lighting.y==0||lighting.y==1,@"Invalid window mask wrap mode");
                ReviewRequire(fabs(lighting.x-state.windows)<.01f,@"Photo window lights disagree with clock");
            }
            if (![m.name isEqual:@"lampLens"]) continue;
            ReviewRequire(!shared || shared==m,@"Street lens not shared inside review scene");
            shared=m; ++lenses;
            ReviewRequire(fabs(m.emission.intensity-1.15f*state.street)<.01f,@"Street lamp lens disagrees with clock");
        }
    }];
    NSDictionary *vehicles=[view valueForKey:@"vehicles"];
    HCar *driver=world.currentCar;
    for(HCar *car in world.cars){
        HVehicleMounted *mounted=[vehicles[car.identifier] valueForKey:@"mounted"];
        if(!mounted)continue;
        float expected=car==driver || car.civilianDriver!=nil ? state.street : 0;
        for(SCNNode *lod in @[mounted.near,mounted.far])
            for(SCNNode *part in lod.childNodes)for(SCNMaterial *m in part.geometry.materials){
                if(![m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"vehicleNight"])continue;
                [vehicleLenses addObject:m];
                ReviewRequire(fabs([[m valueForKey:@"vehicleNight"] floatValue]-expected)<.01f,
                    [NSString stringWithFormat:@"Vehicle lamp lenses disagree with driver power and clock: %@",car.identifier]);
            }
    }
    if (downtown) ReviewRequire(photoMasks.count>0 && vehicleLenses.count>0,@"No actual measured facade/vehicle lamp materials");
    printf("  local street=%lu tunnel=%lu headlights=%lu shared lenses=%lu facade masks=%lu vehicle finishes=%lu\n",
           (unsigned long)street,(unsigned long)tunnel,(unsigned long)headlights,(unsigned long)lenses,
           (unsigned long)photoMasks.count,(unsigned long)vehicleLenses.count);
}

static void VerifySkyGrade(HRenderer *view) {
    // Verify the actual rendered day/night grade, instead of an unrelated
    // asynchronously generated panorama in a second scene.
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=view.scene;renderer.playing=YES;
    ReviewNativeHorizon(renderer,view.scene,view.camera,1);
}
typedef struct { NSString *__unsafe_unretained name; simd_float3 eye,target; BOOL underground; } DayShot;

static void CaptureShot(HWorld *world,HRenderer *view,WorldScene *worldScene,SCNRenderer *renderer,id<MTLCommandQueue> queue,
                        MTLRenderPassDescriptor *pass,DayShot shot,LCDayState state,NSURL *output) {
    CGSize size=CGSizeMake(1280,720);SCNNode *camera=[SCNNode node];camera.simdPosition=shot.eye;
    [camera simdLookAt:shot.target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=camera.simdTransform;
    world.photoMode=YES;world.player.position=shot.eye.xz;
    for (int i=0;i<20;i++) [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    BOOL ready=NO;
    for (int i=0;i<300;i++) {
        [view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];
        LCCityScenery *scenery=(LCCityScenery *)worldScene.renderer;
        if (scenery.buildingsReady) { ready=YES;break; }
        [NSThread sleepForTimeInterval:.015];
    }
    ReviewRequire(ready,@"Building stream did not settle for matched view");

    // Measure real offscreen 720p frames including native presentation and
    // the submission/wait; GPU command duration separately, not readback FPS.
    const int warmup=5,frames=18;double simulation=0,presentation=0,wall=0,gpu=0,peak=0;
    for (int i=-warmup;i<frames;i++) @autoreleasepool {
        double start=CACurrentMediaTime();
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        double middle=CACurrentMediaTime();
        [view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];[SCNTransaction flush];
        double render=CACurrentMediaTime();
        id<MTLCommandBuffer> command=[queue commandBuffer];
        [renderer renderAtTime:world.elapsed viewport:(CGRect){CGPointZero,size} commandBuffer:command passDescriptor:pass];
        [command commit];[command waitUntilCompleted];
        ReviewRequire(command.status==MTLCommandBufferStatusCompleted,@"Day/night render command failed");
        if (i>=0) {
            simulation+=(middle-start)*1000;presentation+=(render-middle)*1000;
            wall+=(CACurrentMediaTime()-render)*1000;gpu+=(command.GPUEndTime-command.GPUStartTime)*1000;
            peak=fmax(peak,(CACurrentMediaTime()-start)*1000);
        }
    }
    printf("hour=%.2f scene=%s sim_ms=%.2f presentation_ms=%.2f render_wait_ms=%.2f gpu_ms=%.2f peak_total_ms=%.2f\n",
           state.hour,shot.name.UTF8String,simulation/frames,presentation/frames,wall/frames,gpu/frames,peak);
    CheckLightFixtures(world,view,state,shot.underground,[shot.name isEqual:@"downtown"],world.currentCar!=nil);
    NSImage *image=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    ReviewSavePNG(bitmap,[output URLByAppendingPathComponent:[shot.name stringByAppendingPathExtension:@"png"]]);
    fflush(stdout);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        CheckClock();
        ReviewRequire(argc==3,@"Expected MAP OUTPUT with HARBOR_FIXED_HOUR");
        NSString *fixed=NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_HOUR"];
        ReviewRequire(fixed.length,@"Set a fixed hour for matched captures");LCDayState state=LCCityDayState(fixed.floatValue);
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        WorldScene *worldScene;HRenderer *view=ReviewRenderer(world,&worldScene);
        VerifySkyGrade(view);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
        id<MTLCommandQueue> queue=[device newCommandQueue];
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:1280 height:720 mipmapped:NO];
        desc.usage=MTLTextureUsageRenderTarget;desc.storageMode=MTLStorageModePrivate;
        MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=[device newTextureWithDescriptor:desc];
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        float lower=[city surface:(simd_float2){-485,-972} from:@15];
        DayShot scenes[]={
            {@"downtown",{-120,2.1,65},{-120,5,0},NO},
            {@"residential",{-75,30,-835},{-63,30,-810},NO},
            {@"bridge",{920,12.2,-805},{920,17,-740},NO},
            {@"tunnel",{-485,lower+1.6f,-972},{-410,lower+2.0f,-972},YES},
        };
        NSURL *output=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        for (NSUInteger i=0;i<sizeof(scenes)/sizeof(*scenes);i++) CaptureShot(world,view,worldScene,renderer,queue,pass,scenes[i],state,output);
        // Same actual player sedan and bridge approach for day versus night.
        HCar *car=[[HCar alloc] initWithID:@"daylight-player-car" position:(simd_float2){923,-780}
            yaw:HBearing((simd_float2){0,1}) style:0 model:HCarModel.sedan];
        car.travelHeight=@10.5;world.cars=@[car];
        [(NSMutableSet *)[world valueForKey:@"persistent"] addObject:car.identifier];
        [world.player enter:HActivityDriving vehicle:car.identifier at:car.position];
        ReviewRequire(world.currentCar==car,@"Fixture did not enter actual sedan");
        DayShot drive={@"driving",{923,13.2,-787},{923,11.8,-745},NO};
        CaptureShot(world,view,worldScene,renderer,queue,pass,drive,state,output);
        [world.player enter:HActivityOnFoot vehicle:nil at:car.position];
        [view updateWorld:world dt:1.f/60 viewport:CGSizeMake(1280,720)];
        ReviewRequire(ActiveLights(view.scene.rootNode,@"Harbor:player-headlight")==0,@"Headlights remained on after exit");
    }
}
