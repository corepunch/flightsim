#import "Review.h"
#import "../../../sources/render/SkyPanorama.h"
#import <QuartzCore/QuartzCore.h>

// Native photo pixels in the same SRGB premultiplied representation used
// by the actual presentation. No generated sky/illustration in this review.
static NSData *Pixels(CGImageRef image) {
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(NULL,width,height,8,width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);ReviewRequire(context!=NULL,@"Sky bitmap unavailable");
    CGContextDrawImage(context,CGRectMake(0,0,width,height),image);
    NSData *data=[NSData dataWithBytes:CGBitmapContextGetData(context) length:width*height*4];CGContextRelease(context);return data;
}
static simd_float3 Pixel(NSData *data,size_t width,size_t x,size_t y) {
    const uint8_t *p=(const uint8_t *)data.bytes+4*(y*width+x);
    return (simd_float3){p[0],p[1],p[2]}/255.f;
}
static simd_float3 Horizon(CGImageRef image) {
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);NSData *pixels=Pixels(image);
    NSUInteger band=MAX(1,h/64),count=0;simd_float3 sum={0};
    for(size_t y=h/2-band;y<h/2+band;++y)for(size_t x=0;x<w;++x){sum+=Pixel(pixels,w,x,y);++count;}
    return sum/count;
}
static simd_float3 RGB(NSColor *color) {
    NSColor *rgb=[color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];ReviewRequire(rgb!=nil,@"Fog color not available in sRGB");
    CGFloat r,g,b,a;[rgb getRed:&r green:&g blue:&b alpha:&a];return (simd_float3){r,g,b};
}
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
static void VerifySkyQueue(LCCityMap *city) {
    id a=LCCityImage(city.roots,@"coast/sky.jpg",0),b=LCCityImage(city.roots,@"coast/sky-overcast.jpg",0);
    CGImageRef clear=SkyPanoramaCreate((__bridge CGImageRef)a),cloud=SkyPanoramaCreate((__bridge CGImageRef)b);
    ReviewRequire(clear&&cloud&&CGImageGetWidth(clear)==CGImageGetWidth(cloud)&&CGImageGetHeight(clear)==CGImageGetHeight(cloud),@"Actual pinned photos incompatible");
    id clearPhoto=CFBridgingRelease(clear),cloudPhoto=CFBridgingRelease(cloud);
    LCPhotoSky *grader=[[LCPhotoSky alloc]initWithPhoto:(__bridge CGImageRef)clearPhoto overcast:(__bridge CGImageRef)cloudPhoto];
    SCNScene *scene=SCNScene.scene;
    LCSkyAppearance clearState={{{1,1,1},{0,0,0}},{0,0}},cloudState={{{1,1,1},{0,0,0}},{1,0}};
    [grader applyAppearance:clearState toScene:scene initial:YES];ReviewRequire(scene.background.contents==clearPhoto,@"Clear/noon no longer uses original photograph object");
    [grader applyAppearance:cloudState toScene:scene initial:NO];ReviewRequire(scene.background.contents==cloudPhoto,@"Ungraded overcast did not use the actual photograph object");
    LCSkyAppearance wanted={{{.99f,.98f,.97f},{.025f,.03f,.035f}},{.46f,.40f}};
    double start=CACurrentMediaTime();LCSkyAppearance applied=[grader applyAppearance:wanted toScene:scene initial:NO];
    double requestMS=(CACurrentMediaTime()-start)*1000;
    for(int i=0;i<800&&LCWeatherDelta(applied.weather,wanted.weather)>.001f;++i){
        [NSThread sleepForTimeInterval:.003];applied=[grader applyAppearance:wanted toScene:scene initial:NO];
    }
    ReviewRequire(LCWeatherDelta(applied.weather,wanted.weather)<.001f&&scene.background.contents!=clearPhoto&&scene.background.contents!=cloudPhoto,@"Async photo blend never installed");
    CGImageRef mixed=(__bridge CGImageRef)scene.background.contents;
    size_t w=CGImageGetWidth(mixed),h=CGImageGetHeight(mixed);NSData *p=Pixels(mixed),*pa=Pixels((__bridge CGImageRef)clearPhoto),*pb=Pixels((__bridge CGImageRef)cloudPhoto);
    for(size_t y=h/8;y<h;y+=h/5)for(size_t x=w/13;x<w;x+=w/7) {
        float latitude=1-fabsf(2*((float)y+.5f)/h-1);
        simd_float3 expected=LCGradeSkyColor(wanted.grade,simd_mix(Pixel(pa,w,x,y),Pixel(pb,w,x,y),wanted.weather.clouds),latitude*latitude*latitude);
        ReviewRequire(simd_distance(expected,Pixel(p,w,x,y))<.015f,@"Photo blend pixel lost source material or wrong horizon tint");
    }
    LCSkyAppearance obsolete={{{.7f,.7f,.8f},{.03f,0,.01f}},{.77f,.1f}};
    [grader applyAppearance:obsolete toScene:scene initial:NO];
    [grader applyAppearance:clearState toScene:scene initial:NO];
    for(int i=0;i<150;++i){[NSThread sleepForTimeInterval:.003];applied=[grader applyAppearance:clearState toScene:scene initial:NO];
        ReviewRequire(scene.background.contents==clearPhoto&&LCWeatherDelta(applied.weather,clearState.weather)==0,@"Obsolete worker overwrote restored exact clear photograph");}
    printf("PASS native exact endpoint photographs, async actual photo pixel blend, stale-worker rejection; async request %.3fms\n",requestMS);
}
static void VerifyPreparedSky(LCCityMap *city) {
    id upper=LCCityImage(city.roots,@"coast/sky.jpg",0),cloud=LCCityImage(city.roots,@"coast/sky-overcast.jpg",0);
    simd_float3 horizon,cloudHorizon;LCPaint *horizonColor,*cloudColor;
    LCPreparedSkyRaster *clear=LCCityPrepareSky((__bridge CGImageRef)upper,YES,&horizonColor,&horizon);
    LCPreparedSkyRaster *overcast=LCCityPrepareSky((__bridge CGImageRef)cloud,NO,&cloudColor,&cloudHorizon);
    ReviewRequire(clear&&overcast&&clear.width==overcast.width&&clear.height==overcast.height,@"Prepared source photos incompatible");
    for(LCPreparedSkyRaster *raster in @[clear,overcast]) {
        CGImageRef image=(__bridge CGImageRef)raster.image;
        CFDataRef provider=CGDataProviderCopyData(CGImageGetDataProvider(image));
        ReviewRequire(CGImageGetWidth(image)==raster.width&&CGImageGetHeight(image)==raster.height&&
            CGImageGetBytesPerRow(image)==raster.width*4&&provider&&CFEqual(provider,(__bridge CFDataRef)raster.pixels),@"Prepared CGImage and blend source must have identical immutable RGBA bytes");
        if(provider)CFRelease(provider);
    }
    LCPhotoSky *prepared=[[LCPhotoSky alloc]initWithRaster:clear overcast:overcast];
    LCPhotoSky *reference=[[LCPhotoSky alloc]initWithPhoto:(__bridge CGImageRef)clear.image overcast:(__bridge CGImageRef)overcast.image];
    SCNScene *actualScene=SCNScene.scene,*expectedScene=SCNScene.scene;
    LCSkyAppearance cases[]={
        {{{1,1,1},{0,0,0}},{0,0}},
        {{{1,1,1},{0,0,0}},{1,0}},
        {{{.99f,.98f,.97f},{.025f,.03f,.035f}},{.46f,.40f}},
        {{{.15f,.12f,.20f},{.016f,.015f,.024f}},{.77f,.20f}}
    };
    for(NSUInteger i=0;i<sizeof(cases)/sizeof(*cases);++i)@autoreleasepool {
        [prepared applyAppearance:cases[i] toScene:actualScene initial:YES];
        [reference applyAppearance:cases[i] toScene:expectedScene initial:YES];
        if(i<2)ReviewRequire(actualScene.background.contents==(i?overcast.image:clear.image),@"Prepared identity endpoints must use their exact source photograph object");
        CGImageRef a=(__bridge CGImageRef)actualScene.background.contents,b=(__bridge CGImageRef)expectedScene.background.contents;
        CFDataRef pa=CGDataProviderCopyData(CGImageGetDataProvider(a)),pb=CGDataProviderCopyData(CGImageGetDataProvider(b));
        ReviewRequire(pa&&pb&&CFEqual(pa,pb),@"Prepared source weather blend must match the independent legacy photo adapter's bytes");
        if(pa)CFRelease(pa);if(pb)CFRelease(pb);
    }
    puts("PASS prepared immutable source rasters and native photo endpoints/grade bytes");
}

static void VerifyScene(HRenderer *view,float hour,LCWeatherState weather) {
    LCDayState base=LCCityDayState(hour),expected=LCCityWeatherDayState(base,weather);
    LCWeatherFactors f=LCWeatherFactorsAt(weather,1-base.street);
    SCNScene *scene=view.scene;SCNNode *root=scene.rootNode;
    SCNNode *sun=ReviewNodes(root,@"CityMap:sun").firstObject,*ambient=ReviewNodes(root,@"CityMap:sky-ambient").firstObject,*fill=ReviewNodes(root,@"CityMap:sky-fill").firstObject;
    ReviewRequire(sun&&ambient&&fill,@"Production light rig absent");
    ReviewRequire(fabs(sun.light.intensity-expected.sun)<.5&&fabs(ambient.light.intensity-expected.ambient)<.5&&fabs(fill.light.intensity-expected.fill)<.5,@"Installed weather and production light intensity differ");
    ReviewRequire(fabs(sun.light.shadowRadius-f.shadowRadius)<.01&&fabs([(NSColor *)sun.light.shadowColor alphaComponent]-f.shadowOpacity)<.015,@"Wrong weather shadow radius/opacity");
    ReviewRequire(fabs(scene.fogStartDistance-expected.fogStart)<.5&&fabs(scene.fogEndDistance-expected.fogEnd)<.5&&fabs(scene.fogDensityExponent-expected.fogExponent)<.015,@"Wrong installed weather fog distances/exponent");
    id photo=scene.background.contents;ReviewRequire(photo&&CFGetTypeID((__bridge CFTypeRef)photo)==CGImageGetTypeID(),@"Production weather sky not a real panorama");
    simd_float3 horizon=Horizon((__bridge CGImageRef)photo),fog=RGB(scene.fogColor);
    ReviewRequire(simd_distance(horizon,fog)<.045f,@"Fog colour no longer follows installed photo horizon");
    printf("PASS production sky/light/fog matching at hour %.2f cloud %.2f haze %.2f; sun %.0f fog %.1f..%.1f, horizon divergence %.4f\n",hour,weather.clouds,weather.haze,sun.light.intensity,scene.fogStartDistance,scene.fogEndDistance,simd_distance(horizon,fog));fflush(stdout);
}
static void VerifyActualCycle(HRenderer *view) {
    // Explicit cycle mode with a frozen noon clock must still follow elapsed
    // simulation seconds. Drive the real presentation protocol (not traffic).
    id<HCityPresentation> district=[view valueForKey:@"district"];
    ReviewRequire(district!=nil,@"Actual city presentation missing");
    id original=view.scene.background.contents;
    [district updateCamera:view.camera viewport:(CGSize){1280,720} time:240 vehicles:@[]];
    VerifyScene(view,12,LCWeatherAt(240,LCWeatherCycle));
    for(int i=0;i<500;++i){[district updateCamera:view.camera viewport:(CGSize){1280,720} time:420 vehicles:@[]];
        if(fabs(view.scene.fogEndDistance-LCCityWeatherDayState(LCCityDayState(12),LCWeatherAt(420,LCWeatherCycle)).fogEnd)<.5)break;
        [NSThread sleepForTimeInterval:.003];}
    VerifyScene(view,12,LCWeatherAt(420,LCWeatherCycle));
    [district updateCamera:view.camera viewport:(CGSize){1280,720} time:720 vehicles:@[]];
    VerifyScene(view,12,LCWeatherAt(720,LCWeatherCycle));
    ReviewRequire(view.scene.background.contents==original,@"Actual clear return did not restore original panorama");
    puts("PASS actual presentation changed weather with clock fixed and restored exact initial photo");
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
    @autoreleasepool {VerifySkyQueue((LCCityMap *)world.city);}
    if(argc==2)@autoreleasepool {VerifyPreparedSky((LCCityMap *)world.city);}
    if(argc==2)return 0; // photographed-pixel and native queue review; no Metal captures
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
