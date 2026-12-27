#import "CityNative.h"
#import "../../../sources/render/ReviewModels.h"
#import "../src/City.h"
#import "../render/CityRender.h"
#import "../../sky/render/SkyRender.h"
#import <objc/runtime.h>

@interface LCCityPresentationResources : NSObject
@property(nonatomic,strong) id landCover;
@property(nonatomic,strong) LCRailCoach *coach;
@end
@implementation LCCityPresentationResources
@end

static LCCityPresentationResources *PresentationResources(LCCityMap *city) {
    if (HReviewSkip(HReviewCity)) return [LCCityPresentationResources new];
    static char resourceKey;
    @synchronized (city) {
        LCCityPresentationResources *resources = objc_getAssociatedObject(city,&resourceKey);
        if (resources) return resources;
        resources = [LCCityPresentationResources new];
        NSURL *cover = [city.directory URLByAppendingPathComponent:@"landcover.png"];
        resources.landCover = CFBridgingRelease(LCCityImageAtURL(cover,0));
        if (!resources.landCover) {
            NSLog(@"City resources: invalid image at %@",cover.path);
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
        if (city.elevatedRail && !HReviewSkip(HReviewRail)) {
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

static NSURL *CitySkyTile(HorizonSkyColors *colors) {
    NSURL *tile=nil;NSError *error=nil;
    if (HorizonTileAssetRead(LCBuildingTextureFile(@"horizon.json"),&tile,colors,&error)) return tile;
    NSLog(@"City sky: %@",error.localizedDescription);return nil;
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
    LCCityScenery *_scenery;
    LCElevatedRail *_rail;
    NSArray<LCCityGarage *> *_garages;
    SCNScene *_scene;
    SCNNode *_ambient,*_sun,*_fill;
    HorizonTileSky *_tileSky;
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
    _city = city;
    _scene=scene;
    HorizonSkyColors colors={0};
    NSURL *tile=nil;
    if (!HReviewSkip(HReviewCity) && !HReviewSkip(HReviewSky)) {
        tile=CitySkyTile(&colors);
        if (!tile) return nil;
    }
    _horizonRGB=colors.clear;_overcastHorizonRGB=colors.overcast;
    simd_float3 h=(simd_float3){roundf(_horizonRGB.x*255),roundf(_horizonRGB.y*255),roundf(_horizonRGB.z*255)};
    LCPaint *horizonColor=LCCityPaint(((uint32_t)h.x<<16)|((uint32_t)h.y<<8)|(uint32_t)h.z,1);
    NSString *override=NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_WEATHER"];
    _weatherMode=LCWeatherModeForOverride(override.UTF8String,HCityClockForRoots(city.roots).fixedHour>=0);
    scene.background.contents=horizonColor;
    scene.fogColor=horizonColor;
    _dayFog=horizonColor;
    if (HReviewSkip(HReviewCity) || HReviewSkip(HReviewSky)) {
        SCNNode *sky=[SCNNode node];sky.name=@"Empty:sky";
        [parent addChildNode:sky];
    } else {
        NSError *skyError=nil;
        _tileSky=[[HorizonTileSky alloc] initWithDevice:MTLCreateSystemDefaultDevice() tileURL:tile shaderURL:HorizonTileSkyShaderURL() error:&skyError];
        if (!_tileSky) { NSLog(@"City sky: %@",skyError.localizedDescription);return nil; }
        [_tileSky setClearHorizon:_horizonRGB overcastHorizon:_overcastHorizonRGB];
        [parent addChildNode:_tileSky.node];
    }
    // Clear daytime: the photo-backed skyline LOD takes over at 155–180 m.
    // Keep that architecture readable rather than making it opaque haze. Fully
    // converge to the horizon before the nearest absent 100 m streaming cell
    // (sqrt(29)*100 ≈ 538 m from an eye anywhere inside the central tile).
    // One stable world-space range for walking, driving and looking around.
    scene.fogStartDistance = 115;
    scene.fogEndDistance = 525;
    scene.fogDensityExponent = 2.4;
    _scenery = [[LCCityScenery alloc] initWithCity:city landCover:resources.landCover garages:city.garages device:worldScene.device];
    worldScene.renderer = _scenery;
    if (HReviewSkip(HReviewCity) || HReviewSkip(HReviewHouses)) {
        for (NSUInteger i=0;i<MIN(city.garages.count,gates.count);++i) {
            SCNNode *bay=[SCNNode node];bay.name=@"Empty:garage";
            [parent addChildNode:bay];
        }
    }
    if (city.elevatedRail && (HReviewSkip(HReviewCity) || HReviewSkip(HReviewRail))) {
        SCNNode *rail=[SCNNode node];rail.name=@"Empty:rail";
        [parent addChildNode:rail];
    }
    if (!HReviewSkip(HReviewCity)) {
        SCNMaterial *letter = HReviewSkip(HReviewHouses) ? nil : LCParkingLetter(_scenery.palette[LCMeshLetters]);
        NSUInteger count = HReviewSkip(HReviewHouses) ? 0 : MIN(city.garages.count,gates.count);
        NSMutableArray *garages = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i=0;i<count;++i) {
            LCCityGarage *garage = [[LCCityGarage alloc] initWithBay:city.garages[i] gate:gates[i] parkingLetter:letter];
            [parent addChildNode:garage.root];
            [garages addObject:garage];
        }
        _garages = garages;
        if (city.elevatedRail && !HReviewSkip(HReviewRail)) {
            _rail = [[LCElevatedRail alloc] initWithSurvey:city.elevatedRail roots:city.roots palette:_scenery.palette art:resources.coach device:worldScene.device];
            [_scenery.vehicleOcclusion shadeRail:_rail.covers];
            [parent addChildNode:_rail.root];
        }
    }
    _ambient=CityLight(parent,SCNLightTypeAmbient,0xa3adb8,700);
    _ambient.name=@"CityMap:sky-ambient";
    SCNNode *sun = _sun=CityLight(parent,SCNLightTypeDirectional,0xfff7e6,1040);
    sun.name=@"CityMap:sun";
    sun.light.categoryBitMask &= ~RenderCategoryBackground;
    sun.light.castsShadow = YES;
    // One continuous receiver volume: with separate SceneKit cascades a lamp
    // shaft can vanish from the sidewalk shadow while its housing still casts.
    // One 1536² map retains the full 84m range; the original two-location
    // lamp contrast gate passes at independent morning/noon/afternoon angles.
    BOOL compact=LCCompactView(_scenery.viewDistance);
    CGFloat shadowSide=compact?768:1536;
    sun.light.shadowMapSize = CGSizeMake(shadowSide,shadowSide);
    sun.light.shadowSampleCount = 8;
    sun.light.shadowCascadeCount = 1;
    sun.light.maximumShadowDistance = compact?42:84;
    sun.light.shadowColor = LCCityPaint(0,.95);
    sun.eulerAngles = SCNVector3Make(-.84,-2.15,0);
    SCNNode *fill = _fill=CityLight(parent,SCNLightTypeDirectional,0xb2c2d6,320);
    fill.name=@"CityMap:sky-fill";
    fill.light.castsShadow = NO;
    fill.eulerAngles = SCNVector3Make(-.35,.9,0);
    // CityMap owns the same clock used by ambient gameplay.
    if (!HReviewSkip(HReviewCity) && !HReviewSkip(HReviewProps)) _streetLighting=[[LCStreetLighting alloc] initWithCity:city parent:parent props:_scenery.streetProps];
    [self updateClock:0 initial:YES];
    return self;
}

- (void)updateClock:(float)time initial:(BOOL)initial {
    float hour=[_city hourAtSimulationTime:time];
    LCDayState baseline=LCCityDayState(hour);
    LCWeatherState desired=LCWeatherAt(time,_weatherMode);
    LCDayState requested=LCCityWeatherDayState(baseline,desired);
    // One resident tile and a typed grade: no pending asynchronous image
    // replacement, so fog, lighting and sky always use this same weather.
    [_tileSky setColorScale:requested.sky.scale horizonLift:requested.sky.horizonLift cloudCover:desired.clouds];
    if(!initial&&fabsf(hour-_day.hour)<.001f&&LCWeatherDelta(desired,_weather)==0&&
       simd_distance_squared(requested.sky.scale,_actualSky.scale)<1e-8f&&
       simd_distance_squared(requested.sky.horizonLift,_actualSky.horizonLift)<1e-8f)return;
    BOOL weatherChanged=initial||LCWeatherDelta(desired,_weather)>0;
    _weather=desired;_actualSky=requested.sky;
    _day=LCCityWeatherDayState(baseline,_weather);
    float ratio=_scenery.viewDistance/525.f;
    _day.fogStart*=ratio;
    _day.fogEnd*=ratio;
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
    BOOL original=clear&&simd_distance_squared(requested.sky.scale,(simd_float3){1,1,1})<1e-8f&&simd_length_squared(requested.sky.horizonLift)<1e-8f;
    simd_float3 horizon=simd_mix(_horizonRGB,_overcastHorizonRGB,_weather.clouds);
    _scene.fogColor=original?_dayFog:ClockColor(LCGradeSkyColor(requested.sky,horizon,1));
    _scene.fogStartDistance=_day.fogStart;_scene.fogEndDistance=_day.fogEnd;_scene.fogDensityExponent=_day.fogExponent;
    [_scenery.signals setFogStart:_day.fogStart end:_day.fogEnd exponent:_day.fogExponent];
    [_scenery updateNight:_day.street reflection:_day.reflection windows:_day.windows];
}

- (float)nightLighting { return _day.street; }
- (float)viewDistance { return _scenery.viewDistance; }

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
    [_tileSky trackCamera:camera];
    simd_float3 eye = camera.simdPosition;
    [self updateClock:time initial:NO];
    [_streetLighting updateEye:eye time:time strength:_day.street];
    for (LCCityGarage *garage in _garages) [garage updateEye:eye];
    [_rail update:time eye:eye.xz];
    [_scenery updateSignals:time];
    // A validated city can move from a staging scene to the display scene.
    // Tick this presentation's provider, not the attachment used at init.
    [_scenery updateForCamera:camera viewport:size time:time];
}
@end

NSData *HCityChartData(id<HCity> map) {
    NSURL *url = [((LCCityMap *)map).directory URLByAppendingPathComponent:@"radar.bin"];
    return [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
}

BOOL HCityReadChart(id<HCity> map, void (^draw)(uint32_t, CGPathRef)) {
    NSData *data=HCityChartData(map);
    return data && HCityDrawChart(data,map.high-map.low,CGRectInfinite,draw);
}

// Clip each closed ring against a half plane, preserving winding and holes.
// A crossing contributes one intersection and at most one original endpoint.
static NSUInteger ChartClip(const CGPoint *src, NSUInteger count, CGPoint *dst, BOOL vertical, CGFloat edge, BOOL lower) {
    if (!count) return 0;
    NSUInteger n=0;
    CGPoint a=src[count-1];
    CGFloat da=(vertical?a.x:a.y)-edge;
    for(NSUInteger i=0;i<count;i++) {
        CGPoint b=src[i];
        CGFloat db=(vertical?b.x:b.y)-edge;
        if ((da<0 && db>0) || (da>0 && db<0)) {
            CGFloat t=da/(da-db);
            dst[n++]=vertical ? CGPointMake(edge,a.y+t*(b.y-a.y)) : CGPointMake(a.x+t*(b.x-a.x),edge);
        }
        if(lower ? db>=0 : db<=0) dst[n++]=b;
        a=b;da=db;
    }
    return n;
}

// HCP1 RGB rings are centred north-up metres. Keep only the packed input
// between window changes. Both scratch buffers are reused across all rings.
BOOL HCityDrawChart(NSData *data, simd_float2 span, CGRect window, void (^draw)(uint32_t, CGPathRef)) {
    NSMutableData *front=[NSMutableData data],*back=[NSMutableData data];
    BOOL clipped=!CGRectIsInfinite(window);
    CGFloat edges[]={CGRectGetMinX(window),CGRectGetMaxX(window),CGRectGetMinY(window),CGRectGetMaxY(window)};
    if (data.length < 4 || data.length % 4 || memcmp(data.bytes, "HCP1", 4)) return NO;
    const uint32_t *words = data.bytes;
    NSUInteger end = data.length / 4, cursor = 1;
    while (cursor < end) {
        if (end - cursor < 2) return NO;
        uint32_t rgb = CFSwapInt32LittleToHost(words[cursor++]);
        uint32_t bytes = CFSwapInt32LittleToHost(words[cursor++]);
        if (rgb > 0xffffff || !bytes || bytes % 4 || bytes / 4 > end - cursor) return NO;
        NSUInteger limit = cursor + bytes / 4;
        CGMutablePathRef path = CGPathCreateMutable();
        while (cursor < limit) {
            uint32_t count = CFSwapInt32LittleToHost(words[cursor++]);
            if (count < 3 || count > limit - cursor) {
                CGPathRelease(path);
                return NO;
            }
            if(front.length<count*sizeof(CGPoint)) front.length=count*sizeof(CGPoint);
            CGPoint *points=front.mutableBytes;
            for (uint32_t i = 0; i < count; ++i) {
                uint32_t xy = CFSwapInt32LittleToHost(words[cursor++]);
                CGFloat x = ((xy & 65535) / 65535.0 - .5) * span.x;
                CGFloat y = (.5 - (xy >> 16) / 65535.0) * span.y;
                points[i]=CGPointMake(x,y);
            }
            NSUInteger n=count;
            if(clipped) for(int j=0;j<4 && n>=3;j++) {
                if(back.length<2*n*sizeof(CGPoint)) back.length=2*n*sizeof(CGPoint);
                n=ChartClip(front.bytes,n,back.mutableBytes,j<2,edges[j],!(j&1));
                NSMutableData *swap=front;front=back;back=swap;
            }
            if(n>=3) {
                CGPathAddLines(path,NULL,front.bytes,n);
                CGPathCloseSubpath(path);
            }
        }
        if (draw) draw(rgb, path);
        CGPathRelease(path);
    }
    return end > 1;
}

id<HCityPresentation> HCityPresentationCreate(id<HCity> map,SCNScene *scene,SCNNode *parent,
                                             WorldScene *worldScene,NSArray *gates) {
    LCCityMap *city = (LCCityMap *)map;
    LCCityPresentationResources *resources = PresentationResources(city);
    if (!resources) return nil;
    return [[LCNativePresentation alloc] initWithCity:city resources:resources scene:scene
                                              parent:parent worldScene:worldScene gates:gates];
}
