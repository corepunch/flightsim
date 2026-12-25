#import "CityNative.h"
#import "../src/City.h"
#import "../render/CityRender.h"
#import "../../../sources/render/SkyPanorama.h"
#import <objc/runtime.h>

@interface LCCityPresentationResources : NSObject
@property(nonatomic,strong) id chart,landCover;
@property(nonatomic,strong) LCRailCoach *coach;
@end
@implementation LCCityPresentationResources
@end

static LCCityPresentationResources *PresentationResources(LCCityMap *city) {
    static char resourceKey;
    @synchronized (city) {
        LCCityPresentationResources *resources = objc_getAssociatedObject(city,&resourceKey);
        if (resources) return resources;
        resources = [LCCityPresentationResources new];
        NSURL *chart = [city.directory URLByAppendingPathComponent:@"radar.jpg"];
        NSURL *cover = [city.directory URLByAppendingPathComponent:@"landcover.png"];
        resources.chart = CFBridgingRelease(LCCityImageAtURL(chart,0));
        resources.landCover = CFBridgingRelease(LCCityImageAtURL(cover,0));
        if (!resources.chart || !resources.landCover) {
            NSLog(@"City resources: invalid image at %@",(!resources.chart ? chart : cover).path);
            return nil;
        }
        NSURL *poster = [city.directory URLByAppendingPathComponent:@"shelter-posters.jpg"];
        if ([NSFileManager.defaultManager fileExistsAtPath:poster.path]) {
            CGImageRef image = LCCityImageAtURL(poster,0);
            if (!image) {
                NSLog(@"City resources: invalid image at %@",poster.path);
                return nil;
            }
            CGImageRelease(image);
        }
        if (city.elevatedRail) {
            NSError *error;
            resources.coach = [[LCRailCoach alloc] initWithRoots:city.roots error:&error];
            if (!resources.coach) {
                NSLog(@"City resources: %@",error);
                return nil;
            }
        }
        objc_setAssociatedObject(city,&resourceKey,resources,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return resources;
    }
}

static id PreviewSky(NSArray<NSURL *> *roots,NSString *path,BOOL clearStyle,LCPaint **horizonColor,simd_float3 *horizonRGB) {
    *horizonColor=LCCityPaint(0x9aafc4,1);
    *horizonRGB=(simd_float3){154,175,196}/255.f;
    id upper = LCCityImage(roots,path,0);
    CGImageRef panorama = SkyPanoramaCreate((__bridge CGImageRef)upper);
    NSCAssert(panorama,@"Expected a 4:1 upper sky");
    if (!panorama) return upper;
    id sky = CFBridgingRelease(panorama);
    size_t width = CGImageGetWidth(panorama), height = CGImageGetHeight(panorama);
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL,width,height,8,width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (!context) return sky;
    CGContextDrawImage(context,CGRectMake(0,0,width,height),panorama);
    uint8_t *pixels = CGBitmapContextGetData(context);
    const simd_float3 target = {154,183,207};
    // Keep the approved clear palette exactly. The new photographed
    // overcast is already display-toned; preserve its own cloud contrast.
    if(clearStyle) for (size_t i=0;i<width*height;++i) {
        uint8_t *p = pixels+4*i;
        if (!p[3]) continue;
        float scale = p[3]/255.f;
        simd_float3 color = (simd_float3){p[0],p[1],p[2]}/scale;
        float luma = fminf(1,simd_reduce_add(color)/(3*255));
        float lift = .52f+.42f*(1-luma);
        color = simd_clamp((color+(target-color)*lift)*scale,0.f,255.f);
        p[0] = (uint8_t)color.x;
        p[1] = (uint8_t)color.y;
        p[2] = (uint8_t)color.z;
    }
    // A flat distance haze should approach the color of the visible horizon,
    // not unrelated pale grey. Average the equatorial band across all bearings
    // of the very panorama used by the scene, once, so rotating the camera does
    // not flicker or re-color the atmosphere. The panorama mirrors at height/2.
    NSUInteger band=MAX(1,height/64), count=0;
    simd_float3 horizon={0,0,0};
    for (NSUInteger y=height/2-band;y<height/2+band;++y) {
        for (NSUInteger x=0;x<width;++x) {
            uint8_t *p=pixels+4*(y*width+x);
            if (!p[3]) continue;
            horizon+=(simd_float3){p[0],p[1],p[2]}*(255.f/p[3]);
            ++count;
        }
    }
    if (count) {
        horizon/=count;
        *horizonRGB=horizon/255.f;
        *horizonColor=LCCityPaint(((uint32_t)roundf(horizon.x)<<16)|((uint32_t)roundf(horizon.y)<<8)|
                                  (uint32_t)roundf(horizon.z),1);
    }
    CGImageRef graded = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return graded ? CFBridgingRelease(graded) : sky;
}

static SCNNode *CityLight(SCNNode *parent,SCNLightType type,uint32_t color,CGFloat intensity) {
    SCNNode *node = [SCNNode node];
    node.light = [SCNLight light];
    node.light.type = type;
    node.light.color = LCCityPaint(color,1);
    node.light.intensity = intensity;
    [parent addChildNode:node];
    return node;
}

static LCPaint *ClockColor(simd_float3 rgb) {
    return [LCPaint colorWithRed:rgb.x green:rgb.y blue:rgb.z alpha:1];
}

@interface LCNativePresentation : NSObject <HCityPresentation>
- (instancetype)initWithCity:(LCCityMap *)city resources:(LCCityPresentationResources *)resources scene:(SCNScene *)scene
                      parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene gates:(NSArray<id<HCityGate>> *)gates;
@end

@implementation LCNativePresentation {
    WorldScene *_worldScene;
    LCCityScenery *_scenery;
    LCElevatedRail *_rail;
    NSArray<LCCityGarage *> *_garages;
    SCNScene *_scene;
    SCNNode *_ambient,*_sun,*_fill;
    LCPhotoSky *_photoSky;
    LCStreetLighting *_streetLighting;
    LCPaint *_dayFog;
    simd_float3 _horizonRGB,_overcastHorizonRGB;
    LCDayState _day;
    LCWeatherMode _weatherMode;
    LCWeatherState _weather;
    LCSkyGrade _actualSky;
    LCCityMap *_city;
}

- (instancetype)initWithCity:(LCCityMap *)city resources:(LCCityPresentationResources *)resources scene:(SCNScene *)scene
                      parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene gates:(NSArray<id<HCityGate>> *)gates {
    if (!(self = [super init])) return nil;
    _worldScene = worldScene;
    _city = city;
    _scene=scene;
    LCPaint *horizonColor;
    id photo=PreviewSky(city.roots,@"coast/sky.jpg",YES,&horizonColor,&_horizonRGB);
    LCPaint *overcastColor;
    id overcast=PreviewSky(city.roots,@"coast/sky-overcast.jpg",NO,&overcastColor,&_overcastHorizonRGB);
    NSString *override=NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_WEATHER"];
    _weatherMode=LCWeatherModeForOverride(override.UTF8String,HCityClockForRoots(city.roots).fixedHour>=0);
    scene.background.contents = photo;
    scene.fogColor = horizonColor;
    _dayFog=horizonColor;
    _photoSky=[[LCPhotoSky alloc] initWithPhoto:(__bridge CGImageRef)photo overcast:(__bridge CGImageRef)overcast];
    if(!_photoSky)return nil;
    // Clear daytime: the photo-backed skyline LOD takes over at 155–180 m.
    // Keep that architecture readable rather than making it opaque haze. Fully
    // converge to the horizon before the nearest absent 100 m streaming cell
    // (sqrt(29)*100 ≈ 538 m from an eye anywhere inside the central tile).
    // One stable world-space range for walking, driving and looking around.
    scene.fogStartDistance = 115;
    scene.fogEndDistance = 525;
    scene.fogDensityExponent = 2.4;
    _scenery = [[LCCityScenery alloc] initWithCity:city landCover:resources.landCover garages:city.garages];
    SCNMaterial *letter = LCParkingLetter(_scenery.palette[LCMeshLetters]);
    NSUInteger count = MIN(city.garages.count,gates.count);
    NSMutableArray *garages = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i=0;i<count;++i) {
        LCCityGarage *garage = [[LCCityGarage alloc] initWithBay:city.garages[i] gate:gates[i] parkingLetter:letter];
        [parent addChildNode:garage.root];
        [garages addObject:garage];
    }
    _garages = garages;
    worldScene.renderer = _scenery;
    if (city.elevatedRail) {
        _rail = [[LCElevatedRail alloc] initWithSurvey:city.elevatedRail roots:city.roots palette:_scenery.palette art:resources.coach];
        [_scenery.vehicleOcclusion shadeRail:_rail.covers];
        [parent addChildNode:_rail.root];
    }
    _ambient=CityLight(parent,SCNLightTypeAmbient,0xa3adb8,700);
    _ambient.name=@"CityMap:sky-ambient";
    SCNNode *sun = _sun=CityLight(parent,SCNLightTypeDirectional,0xfff7e6,1040);
    sun.name=@"CityMap:sun";
    sun.light.castsShadow = YES;
    // One continuous receiver volume: with separate SceneKit cascades a lamp
    // shaft can vanish from the sidewalk shadow while its housing still casts.
    // 2560² keeps contacts sharp with fewer texels than two 2048² maps.
    sun.light.shadowMapSize = CGSizeMake(2560,2560);
    sun.light.shadowSampleCount = 8;
    sun.light.shadowCascadeCount = 1;
    sun.light.maximumShadowDistance = 84;
    sun.light.shadowColor = LCCityPaint(0,.95);
    sun.eulerAngles = SCNVector3Make(-.84,-2.15,0);
    SCNNode *fill = _fill=CityLight(parent,SCNLightTypeDirectional,0xb2c2d6,320);
    fill.name=@"CityMap:sky-fill";
    fill.light.castsShadow = NO;
    fill.eulerAngles = SCNVector3Make(-.35,.9,0);
    // CityMap owns the same clock used by ambient gameplay.
    _streetLighting=[[LCStreetLighting alloc] initWithCity:city parent:parent];
    [self updateClock:0 initial:YES];
    return self;
}

- (void)updateClock:(float)time initial:(BOOL)initial {
    float hour=[_city hourAtSimulationTime:time];
    LCDayState baseline=LCCityDayState(hour);
    LCWeatherState desired=LCWeatherAt(time,_weatherMode);
    LCDayState requested=LCCityWeatherDayState(baseline,desired);
    // Poll a pending photo even on a fixed clock; only apply fog/lighting
    // for the exact real-photo blend currently installed by the worker.
    LCSkyAppearance actual=[_photoSky applyAppearance:(LCSkyAppearance){requested.sky,desired} toScene:_scene initial:initial];
    if(!initial&&fabsf(hour-_day.hour)<.001f&&LCWeatherDelta(actual.weather,_weather)==0&&
       simd_distance_squared(actual.grade.scale,_actualSky.scale)<1e-8f&&
       simd_distance_squared(actual.grade.horizonLift,_actualSky.horizonLift)<1e-8f)return;
    BOOL weatherChanged=initial||LCWeatherDelta(actual.weather,_weather)>0;
    _weather=actual.weather;_actualSky=actual.grade;
    _day=LCCityWeatherDayState(baseline,_weather);
    _ambient.light.intensity=_day.ambient;_ambient.light.color=ClockColor(_day.ambientColor);
    _sun.light.intensity=_day.sun;_sun.light.color=ClockColor(_day.sunColor);
    _sun.eulerAngles=SCNVector3Make(_day.sunPitch,_day.sunYaw,0);
    _sun.light.castsShadow=_day.sun>2;
    LCWeatherFactors f=LCWeatherFactorsAt(_weather,1-baseline.street);
    BOOL clear=_weather.clouds==0&&_weather.haze==0;
    if(weatherChanged){
        _sun.light.shadowRadius=f.shadowRadius;
        _sun.light.shadowColor=LCCityPaint(0,clear?.95:f.shadowOpacity);
    }
    _fill.light.intensity=_day.fill;_fill.light.color=ClockColor(_day.fillColor);
    _fill.eulerAngles=SCNVector3Make(-.35f,_day.fillYaw,0);
    BOOL original=clear&&simd_distance_squared(actual.grade.scale,(simd_float3){1,1,1})<1e-8f&&simd_length_squared(actual.grade.horizonLift)<1e-8f;
    simd_float3 horizon=simd_mix(_horizonRGB,_overcastHorizonRGB,_weather.clouds);
    _scene.fogColor=original?_dayFog:ClockColor(LCGradeSkyColor(actual.grade,horizon,1));
    _scene.fogStartDistance=_day.fogStart;_scene.fogEndDistance=_day.fogEnd;_scene.fogDensityExponent=_day.fogExponent;
    [_scenery updateNight:_day.street reflection:_day.reflection windows:_day.windows];
}

- (float)nightLighting { return _day.street; }

- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom {
    return _rail ? [_rail.cameraClearance fit:focus boom:boom] : boom;
}

- (void)updateCamera:(SCNNode *)camera viewport:(CGSize)size time:(float)time vehicles:(NSArray<NSValue *> *)vehicles {
    NSMutableData *data = [NSMutableData dataWithLength:vehicles.count*sizeof(LCShadePan)];
    LCShadePan *pans = data.mutableBytes;
    for (NSUInteger i=0;i<vehicles.count;++i) {
        HShadow shadow = HShadowValue(vehicles[i]);
        pans[i] = (LCShadePan){shadow.pose,shadow.center,shadow.extent};
    }
    [_scenery.vehicleOcclusion update:data];
    simd_float3 eye = camera.simdPosition;
    [self updateClock:time initial:NO];
    [_streetLighting updateEye:eye time:time strength:_day.street];
    for (LCCityGarage *garage in _garages) [garage updateEye:eye];
    [_rail update:time];
    [_scenery updateSignals:time];
    [_worldScene updateForCamera:camera viewport:size time:time];
}
@end

CGImageRef HCityChart(id<HCity> map) {
    LCCityPresentationResources *resources = PresentationResources((LCCityMap *)map);
    return (__bridge CGImageRef)resources.chart;
}

id<HCityPresentation> HCityPresentationCreate(id<HCity> map,SCNScene *scene,SCNNode *parent,
                                             WorldScene *worldScene,NSArray *gates) {
    LCCityMap *city = (LCCityMap *)map;
    LCCityPresentationResources *resources = PresentationResources(city);
    if (!resources) return nil;
    return [[LCNativePresentation alloc] initWithCity:city resources:resources scene:scene
                                              parent:parent worldScene:worldScene gates:gates];
}
