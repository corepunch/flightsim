#import "Review.h"
#import "HorizonReview.h"
#import <QuartzCore/QuartzCore.h>

static BOOL IdentitySky(LCSkyGrade grade){return simd_equal(grade.scale,(simd_float3){1,1,1})&&simd_length_squared(grade.horizonLift)==0;}
static void VerifyWeatherClock(void) {
    LCDayState day=LCCityDayState(12),clear=LCCityWeatherDayState(day,LCWeatherAt(0,LCWeatherClear));
    ReviewRequire(clear.ambient==700&&clear.sun==1040&&clear.fill==320&&clear.street==0&&clear.reflection==1&&
        clear.fogStart==115&&clear.fogEnd==525&&clear.fogExponent==day.fogExponent&&clear.sunPitch==day.sunPitch&&clear.sunYaw==day.sunYaw&&
        simd_equal(clear.ambientColor,day.ambientColor)&&simd_equal(clear.fillColor,day.fillColor)&&simd_equal(clear.sunColor,day.sunColor)&&IdentitySky(clear.sky),@"Exact approved clear/noon baseline changed");
    LCDayState over=LCCityWeatherDayState(day,LCWeatherAt(0,LCWeatherOvercast)),haze=LCCityWeatherDayState(day,LCWeatherAt(0,LCWeatherHaze));
    ReviewRequire(over.sun<day.sun*.25f&&over.ambient>day.ambient&&haze.fogEnd<over.fogEnd&&haze.fogStart>40&&
        day.street==over.street&&day.street==haze.street&&day.windows==over.windows&&day.windows==haze.windows,@"Weather broke daylight readability/lighting timing");
    LCDayState night=LCCityDayState(0),nightHaze=LCCityWeatherDayState(night,LCWeatherAt(0,LCWeatherHaze));
    ReviewRequire(nightHaze.sun==0&&nightHaze.ambient==night.ambient&&nightHaze.fill==night.fill&&nightHaze.street==night.street&&nightHaze.windows==night.windows,@"Weather brightened night or changed lamp timing");
    puts("PASS exact clear/noon, reduced overcast key, readable haze, unchanged night/lamp timing");
}
static void VerifySkyAsset(void) {
    NSURL *tile=nil;HorizonSkyColors colors;NSError *error=nil;
    ReviewRequire(HorizonTileAssetRead(LCBuildingTextureFile(@"horizon.json"),&tile,&colors,&error),error.localizedDescription?:@"Invalid horizon tile asset");
    printf("PASS pinned single RGB8 512x256 shared sky texture and original horizon color metadata; no renderer required.\n");
}

static void VerifyScene(HRenderer *view,float hour,LCWeatherState weather) {
    LCDayState base=LCCityDayState(hour),expected=LCCityWeatherDayState(base,weather);
    LCWeatherFactors f=LCWeatherFactorsAt(weather,1-base.street);
    SCNScene *scene=view.scene;SCNNode *root=scene.rootNode;
    SCNNode *sun=ReviewNodes(root,@"CityMap:sun").firstObject,*ambient=ReviewNodes(root,@"CityMap:sky-ambient").firstObject,*fill=ReviewNodes(root,@"CityMap:sky-fill").firstObject;
    ReviewRequire(sun&&ambient&&fill,@"Production light rig absent");
    ReviewRequire(fabs(sun.light.intensity-expected.sun)<.5&&fabs(ambient.light.intensity-expected.ambient)<.5&&fabs(fill.light.intensity-expected.fill)<.5,@"Installed weather and production light intensity differ");
    LCCityLighting *lighting=[view valueForKey:@"district"];
    ReviewRequire(fabs(lighting.shadowOpacity-(expected.sun>2 ? f.shadowOpacity : 0))<.001,
                  @"Wrong weather opacity for the city volumes");
    ReviewRequire(fabs(scene.fogStartDistance-expected.fogStart)<.5&&fabs(scene.fogEndDistance-expected.fogEnd)<.5&&fabs(scene.fogDensityExponent-expected.fogExponent)<.015,@"Wrong installed weather fog distances/exponent");
    ReviewRequire(!sun.light.castsShadow && (simd_length_squared(lighting.shadowDirection)>0)==(expected.sun>2),@"Sun shadow/clock policy changed");
    ReviewSkyTexture(scene);
    printf("PASS production tile/light/fog settings at hour %.2f cloud %.2f haze %.2f; sun %.0f fog %.1f..%.1f\n",hour,weather.clouds,weather.haze,sun.light.intensity,scene.fogStartDistance,scene.fogEndDistance);fflush(stdout);
}
static void VerifyActualCycle(HRenderer *view) {
    // Drive the real city presentation with the fixed noon clock. No image
    // worker should remain; both instant reversal and delayed clear return
    // must use exactly the same texture.
    id<HCityPresentation> district=[view valueForKey:@"district"];
    ReviewRequire(district!=nil,@"Actual city presentation missing");
    id<MTLTexture> original=ReviewSkyTexture(view.scene);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    renderer.scene=view.scene;renderer.playing=YES;
    const float clock[]={0,240,420,720,420,0,0};
    simd_float3 clear=0;
    for(NSUInteger i=0;i<sizeof(clock)/sizeof(*clock);i++)@autoreleasepool {
        [district updateCamera:view.camera viewport:(CGSize){1280,720} time:clock[i] floorPans:NSData.data];
        if (i==6) [NSThread sleepForTimeInterval:.20];
        VerifyScene(view,12,LCWeatherAt(clock[i],LCWeatherCycle));
        simd_float3 actual=ReviewNativeHorizon(renderer,view.scene,view.camera,1+i*.35);
        ReviewRequire(ReviewSkyTexture(view.scene)==original,@"Weather allocated another sky texture");
        if (i==0) clear=actual;
        if (clock[i]==0||clock[i]==720) ReviewRequire(simd_distance(clear,actual)<.015f,@"Stale weather did not restore clear appearance");
    }
    puts("PASS actual weather changes and clear return on the same single tile, with 28 rendered horizon rays");
}
typedef struct { NSString *__unsafe_unretained name; simd_float3 eye,target; } WeatherShot;
static void Capture(HWorld *world,HRenderer *view,WorldScene *worldScene,SCNRenderer *renderer,WeatherShot shot,NSURL *output,float hour,LCWeatherState weather) {
    CGSize size={1280,720};SCNNode *camera=SCNNode.node;camera.simdPosition=shot.eye;
    [camera simdLookAt:shot.target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];simd_float4x4 pose=camera.simdTransform;
    // Identical review observer placement and simulation across fixed weather
    // processes, using actual source world and native renderer only.
    world.photoMode=YES;world.player.position=shot.eye.xz;
    for(int i=0;i<20;++i)[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    BOOL ready=NO;
    for(int i=0;i<300;++i){[view updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];
        if([(LCCityScenery *)worldScene.renderer buildingsReady]){ready=YES;break;}[NSThread sleepForTimeInterval:.015];}
    ReviewRequire(ready,@"Native weather view streaming timeout");VerifyScene(view,hour,weather);
    [SCNTransaction flush];NSImage *image=[renderer snapshotAtTime:world.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    ReviewSavePNG(bitmap,[output URLByAppendingPathComponent:[shot.name stringByAppendingPathExtension:@"png"]]);
    printf("CAPTURE actual %s\n",shot.name.UTF8String);fflush(stdout);
}
int main(int argc,char **argv){@autoreleasepool {
    ReviewRequire(argc==3||argc==2,@"WeatherReview MAP [OUTPUT]");VerifyWeatherClock();
    HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
    VerifySkyAsset();
    if(argc==2)return 0; // portable asset and weather policy validation; no Metal captures
    ReviewRequire(MTLCreateSystemDefaultDevice()!=nil,@"Metal unavailable");
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSString *fixedHour=env[@"HARBOR_FIXED_HOUR"];
    ReviewRequire(fixedHour.length&&fabsf(fixedHour.floatValue-12)<.001,@"Matched weather QA requires fixed noon");
    NSString *override=env[@"HARBOR_FIXED_WEATHER"];ReviewRequire(override.length,@"Set explicit clear/overcast/haze/cycle QA weather");
    LCWeatherMode mode=LCWeatherModeForOverride(override.UTF8String,YES);
    WorldScene *worldScene;HRenderer *view=ReviewRenderer(world,&worldScene);ReviewRequire(view!=nil,@"Actual production renderer missing");
    if(mode==LCWeatherCycle){VerifyActualCycle(view);return 0;}
    NSURL *out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    ReviewRequire([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil],@"Cannot create review output");
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];renderer.scene=view.scene;renderer.pointOfView=view.camera;
    LCWeatherState weather=LCWeatherAt(0,mode);VerifyScene(view,12,weather);
    @autoreleasepool { SCNRenderer *skyReview=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];skyReview.scene=view.scene;skyReview.playing=YES;ReviewNativeHorizon(skyReview,view.scene,view.camera,1); }
    LCCityMap *city=(LCCityMap *)world.city;float lower=[city surface:(simd_float2){-485,-972} from:@15];
    // The existing elevated residential view was authored 30m above a
    // flat datum. Keep its exact horizontal camera and look direction on
    // the real terrain: translating both endpoints by the observer's
    // surveyed bed neither rotates nor relocates this review.
    float residentialBed=[city bed:(simd_float2){-75,-835}];
    ReviewRequire(isfinite(residentialBed),@"Residential review terrain unavailable");
    float residentialAltitude=residentialBed+30.f;
    printf("Residential original elevated camera: bed %.3fm, eye %.3fm, relative 30m\n",residentialBed,residentialAltitude);
    WeatherShot shots[]={
        {@"downtown",{-120,2.1,65},{-120,5,0}},
        {@"residential",{-75,residentialAltitude,-835},{-63,residentialAltitude,-810}},
        {@"bridge",{920,12.2,-805},{920,17,-740}},
        {@"tunnel",{-485,lower+1.6f,-972},{-410,lower+2,-972}},
    };
    for(NSUInteger i=0;i<sizeof shots/sizeof *shots;++i)Capture(world,view,worldScene,renderer,shots[i],out,12,weather);
    return 0;
}}
