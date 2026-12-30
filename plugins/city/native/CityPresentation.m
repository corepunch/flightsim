#import "CityNative.h"
#import "../metal/CityMetal.h"
#import "../../mesh/Mesh.h"
#import "../src/City.h"
#import "../render/CityRender.h"
#import "../../sky/render/SkyRender.h"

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

@implementation LCCityLighting {
    LCPaint *_dayFog;
    LCWeatherMode _weatherMode;
    LCSkyGrade _actualSky;
    LCCityMap *_city;
}
- (instancetype)initWithCity:(LCCityMap *)city scene:(SCNScene *)scene parent:(SCNNode *)parent
                    skyTile:(NSURL * __autoreleasing *)skyTile {
    if (!(self = [super init])) return nil;
    _city = city;
    _scene=scene;
    HorizonSkyColors colors={0};
    NSURL *tile=CitySkyTile(&colors);
    if (!tile) return nil;
    if (skyTile) *skyTile=tile;
    _horizonRGB=colors.clear;_overcastHorizonRGB=colors.overcast;
    simd_float3 h=(simd_float3){roundf(_horizonRGB.x*255),roundf(_horizonRGB.y*255),roundf(_horizonRGB.z*255)};
    LCPaint *horizonColor=LCCityPaint(((uint32_t)h.x<<16)|((uint32_t)h.y<<8)|(uint32_t)h.z,1);
    NSString *override=NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_WEATHER"];
    _weatherMode=LCWeatherModeForOverride(override.UTF8String,HCityClockForRoots(city.roots).fixedHour>=0);
    scene.background.contents=horizonColor;
    scene.fogColor=horizonColor;
    _dayFog=horizonColor;
    _ambient=CityLight(parent,SCNLightTypeAmbient,0xa3adb8,700);
    _ambient.name=@"CityMap:sky-ambient";
    SCNNode *sun = _sun=CityLight(parent,SCNLightTypeDirectional,0xfff7e6,1040);
    sun.name=@"CityMap:sun";
    sun.light.categoryBitMask &= ~RenderCategoryBackground;
    sun.light.castsShadow=NO;
    sun.eulerAngles = SCNVector3Make(-.84,-2.15,0);
    SCNNode *fill = _fill=CityLight(parent,SCNLightTypeDirectional,0xb2c2d6,320);
    fill.name=@"CityMap:sky-fill";
    fill.light.castsShadow = NO;
    fill.eulerAngles = SCNVector3Make(-.35,.9,0);
    return self;
}

- (BOOL)updateClock:(float)time initial:(BOOL)initial {
    float hour=[_city hourAtSimulationTime:time];
    LCDayState baseline=LCCityDayState(hour);
    LCWeatherState desired=LCWeatherAt(time,_weatherMode);
    LCDayState requested=LCCityWeatherDayState(baseline,desired);
    // One resident tile and a typed grade: no pending asynchronous image
    // replacement, so fog, lighting and sky always use this same weather.
    if(!initial&&fabsf(hour-_day.hour)<.001f&&LCWeatherDelta(desired,_weather)==0&&
       simd_distance_squared(requested.sky.scale,_actualSky.scale)<1e-8f&&
       simd_distance_squared(requested.sky.horizonLift,_actualSky.horizonLift)<1e-8f)return NO;
    _weather=desired;_actualSky=requested.sky;
    _day=requested;
    float ratio=self.viewDistance/525.f;
    _day.fogStart*=ratio;
    _day.fogEnd*=ratio;
    _ambient.light.intensity=_day.ambient;_ambient.light.color=ClockColor(_day.ambientColor);
    _sun.light.intensity=_day.sun;_sun.light.color=ClockColor(_day.sunColor);
    _sun.eulerAngles=SCNVector3Make(_day.sunPitch,_day.sunYaw,0);
    BOOL clear=_weather.clouds==0&&_weather.haze==0;
    _fill.light.intensity=_day.fill;_fill.light.color=ClockColor(_day.fillColor);
    _fill.eulerAngles=SCNVector3Make(-.35f,_day.fillYaw,0);
    BOOL original=clear&&simd_distance_squared(requested.sky.scale,(simd_float3){1,1,1})<1e-8f&&simd_length_squared(requested.sky.horizonLift)<1e-8f;
    simd_float3 horizon=simd_mix(_horizonRGB,_overcastHorizonRGB,_weather.clouds);
    _scene.fogColor=original?_dayFog:ClockColor(LCGradeSkyColor(requested.sky,horizon,1));
    _scene.fogStartDistance=_day.fogStart;_scene.fogEndDistance=_day.fogEnd;_scene.fogDensityExponent=_day.fogExponent;
    return YES;
}

- (float)nightLighting { return _day.street; }
- (float)shadowOpacity {
    return _day.sun>2 ? LCWeatherFactorsAt(_weather,1-_day.street).shadowOpacity : 0;
}
- (float)viewDistance { return LCCityViewDistance(); }

- (simd_float3)shadowDirection {
    return _day.sun>2 ? _sun.simdWorldFront : (simd_float3){0};
}

@end

@interface LCNativePresentation : LCCityLighting <HCityPresentation,WorldRenderer>
- (instancetype)initWithCity:(LCCityMap *)city scene:(SCNScene *)scene
                      parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene gates:(NSArray<id<HCityGate>> *)gates;
@end

@implementation LCNativePresentation {
    LCMetalCity *_metal;
    LCMetalView _view;
    LCMetalLights *_localLights;
    MeshShadow *_actorShadows;
    __weak SCNNode *_actorLightParent;
    NSMutableArray<SCNNode *> *_actorLights;
    uint8_t _actorLightKinds[LCMetalStreetLightLimit];
    LCMetalLamp _headlights[LCMetalHeadlightCount];
}

- (instancetype)initWithCity:(LCCityMap *)city scene:(SCNScene *)scene
                      parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene gates:(NSArray<id<HCityGate>> *)gates {
    if (!worldScene.supportsWorldPass || !(self=[super initWithCity:city scene:scene parent:parent skyTile:NULL]))
        return nil;
    // Only actors, lights and the camera use the scene graph on this
    // surface. The city owns no scene node, material or geometry here.
    NSURL *pack=[city.directory URLByAppendingPathComponent:@"metal" isDirectory:YES];
    if (![[NSFileManager defaultManager] fileExistsAtPath:pack.path]) {
        pack=[[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"city" isDirectory:YES]
              URLByAppendingPathComponent:city.directory.lastPathComponent isDirectory:YES];
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:[pack.path stringByAppendingPathComponent:@"world.bin"]]) {
        NSLog(@"Missing Metal city at %@",pack.path);
        return nil;
    }
    _metal=[[LCMetalCity alloc] initWithDevice:worldScene.device directory:pack.path city:city gates:gates];
    if (!_metal) return nil;
    MTLRenderPipelineDescriptor *layout=[MTLRenderPipelineDescriptor new];
    LCCityAttachments(layout);
    layout.colorAttachments[4].writeMask=MTLColorWriteMaskRed;
    MeshShadow *casters=_actorShadows=[[MeshShadow alloc] initWithDevice:worldScene.device
                                                                 library:_metal.library attachments:layout];
    if (!casters) return nil;
    _localLights=[[LCMetalLights alloc] initWithCity:city];
    _actorLightParent=parent;
    __weak SCNNode *actors=parent;
    _metal.actorShadows=^(id<MTLRenderCommandEncoder> encoder,LCActorVolumes *volumes,
                          id<MTLTexture> coverage,const LCMetalView *view) {
        [casters encodeRoot:actors encoder:encoder camera:view->eye projection:view->projection
                   coverage:coverage sun:view->sunDirection sunlight:view->sun.xyz*view->fog.w
                   distance:view->shadowDistance defaultReceiver:LCShadowActor
                      visit:^uint32_t(SCNNode *node){ return [volumes addNode:node]; }];
    };
    scene.background.contents=nil;
    worldScene.renderer=self;
    _view.shadowDistance=LCCompactView(self.viewDistance) ? 42 : 84;
    [self updateClock:0 initial:YES];
    return self;
}

static simd_float4 LinearColor(LCPaint *color,float intensity) {
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGColorRef linear=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,color.CGColor,NULL);
    CGColorSpaceRelease(space);
    const CGFloat *rgb=CGColorGetComponents(linear);
    simd_float4 c={rgb[0]*intensity,rgb[1]*intensity,rgb[2]*intensity,rgb[3]};
    CGColorRelease(linear);
    return c;
}

- (BOOL)updateClock:(float)time initial:(BOOL)initial {
    if (![super updateClock:time initial:initial]) return NO;
    _view.ambient=LinearColor(_ambient.light.color,_day.ambient*.001f);
    _view.sun=LinearColor(_sun.light.color,_day.sun*.001f);
    _view.fill=LinearColor(_fill.light.color,_day.fill*.001f);
    _view.sunDirection=-_sun.simdWorldFront;
    _view.fillDirection=simd_make_float4(-_fill.simdWorldFront,0);
    _view.fogColor=LinearColor(_scene.fogColor,1);
    _view.fog=(simd_float4){_day.fogStart,_day.fogEnd,_day.fogExponent,self.shadowOpacity};
    _view.night=_day.street; _view.windows=_day.windows; _view.reflection=_day.reflection;
    _view.viewDistance=self.viewDistance;
    _view.sky[0]=simd_make_float4(_day.sky.scale,_weather.clouds);
    _view.sky[1]=simd_make_float4(_day.sky.horizonLift,0);
    _view.sky[2]=simd_make_float4(_horizonRGB,0);
    _view.sky[3]=simd_make_float4(_overcastHorizonRGB,0);
    return YES;
}

- (SCNNode *)node { return nil; }

- (void)setHeadlightSockets:(const simd_float3 *)points direction:(simd_float3)direction strength:(float)strength {
    _Static_assert((int)HCityHeadlightCount==(int)LCMetalHeadlightCount,"headlight sockets");
    if (!points || strength<.005f) {
        _headlights[0].intensity=0;
        return;
    }
    for (NSUInteger i=0;i<LCMetalHeadlightCount;++i)
        _headlights[i]=(LCMetalLamp){points[i],direction,850.f*strength,LCMetalLampHeadlight};
}

- (void)updateActorLights:(const LCMetalLampList *)list {
    if (!_actorLights && list->count) _actorLights=[NSMutableArray arrayWithCapacity:LCMetalStreetLightLimit];
    while (_actorLights.count<list->count) {
        SCNNode *node=SCNNode.node;
        node.name=@"CityMap:actor-local-light";
        node.light=SCNLight.light;
        node.light.castsShadow=NO;
        node.light.categoryBitMask &= ~RenderCategoryBackground;
        [_actorLightParent addChildNode:node];
        [_actorLights addObject:node];
    }
    for (NSUInteger i=0;i<_actorLights.count;++i) {
        SCNNode *node=_actorLights[i];
        node.hidden=i>=list->count;
        if (node.hidden) continue;
        LCMetalLamp lamp=list->lamps[i];
        if (_actorLightKinds[i]!=lamp.kind+1) {
            _actorLightKinds[i]=lamp.kind+1;
            LCMetalLampStyle style=LCMetalStyleForLamp(lamp.kind);
            simd_float3 c=style.color;
            SCNLight *light=node.light;
            light.type=style.outer>0 ? SCNLightTypeSpot : SCNLightTypeOmni;
            light.color=[LCPaint colorWithRed:c.x green:c.y blue:c.z alpha:1];
            light.attenuationStartDistance=style.start;
            light.attenuationEndDistance=style.end;
            light.attenuationFalloffExponent=style.exponent;
            if (style.outer>0) {
                light.spotInnerAngle=style.inner;
                light.spotOuterAngle=style.outer;
            }
        }
        node.simdWorldPosition=lamp.point;
        if (lamp.kind==LCMetalLampSpot)
            node.simdWorldOrientation=simd_quaternion((simd_float3){0,0,-1},-lamp.direction);
        node.light.intensity=lamp.intensity;
    }
}

- (void)encodeWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass camera:(SCNNode *)camera {
    SCNCamera *lens=camera.camera;
    id<MTLTexture> output=pass.colorAttachments[0].texture;
    float aspect=(float)output.width/output.height;
    float half=tanf((float)lens.fieldOfView*((float)M_PI/360));
    float y=lens.projectionDirection==SCNCameraProjectionDirectionVertical ? half : half/aspect;
    float z=lens.zNear,f=lens.zFar;
    _view.projection=(simd_float4x4){.columns={{1/(y*aspect),0,0,0},{0,1/y,0,0},
        {0,0,z/(f-z),-1},{0,0,z*f/(f-z),0}}};
    _view.eye=camera.simdWorldTransform;
    [_localLights updateEye:_view.eye.columns[3].xyz time:_view.clock strength:_view.night lamps:&_view.lamps];
    [self updateActorLights:&_view.lamps];
    if (_actorLights.count) [SCNTransaction flush];
    if (_headlights[0].intensity>0) {
        for (NSUInteger i=0;i<LCMetalHeadlightCount;++i) _view.lamps.lamps[_view.lamps.count++]=_headlights[i];
    }
    [_metal render:commands pass:pass view:_view];
}

- (double)prepassGPUTime { return _metal.visibilityGPUTime; }

- (NSDictionary *)metalGeometryStats {
    RCPStats s=_metal.stats;
    return @{@"vertices":@(s.vertices),@"indices":@(s.indices),@"geometry":@(s.geometry),
             @"heap":@(s.heaps),@"textures":@(s.textures),@"shadow":@(s.shadow),
             @"shadowTechnique":@"stencilVolumes",@"shadowMetres":@(_view.shadowDistance),
             @"volumeBytes":@(s.volumeBytes),@"actorCoverageBytes":@(s.coverageBytes),
             @"buildingCasters":@(s.buildings),@"propCasters":@(s.props),
             @"cutoutVolumeTriangles":@(s.cutoutTriangles),
             @"personCasters":@(s.people),@"vehicleCasters":@(s.vehicles),
             @"personVolumeTriangles":@(s.personTriangles),@"vehicleVolumeTriangles":@(s.vehicleTriangles),
             @"draws":@(s.drawCalls),@"shadowDraws":@(s.shadowCalls),@"triangles":@(s.colorTriangles),
             @"shadowTriangles":@(s.shadowTriangles),@"terrain":@(s.terrain),@"detail":@(s.detail),
             @"actorShadowDraws":@(_actorShadows.drawCalls),@"actorShadowTriangles":@(_actorShadows.triangles),
             @"vertexCount":@(s.vertexCount),@"indexCount":@(s.indexCount),@"colorTables":@(s.colorTables),
             @"targets":@(s.targets),@"textureCount":@(s.textureCount),@"programs":@(s.programs),
             @"drawList":@(s.drawList),@"uniforms":@(s.uniforms),@"worldIndex":@(s.indexFile)};
}

- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom {
    return [_metal fitCamera:focus boom:boom];
}

- (void)updateCamera:(SCNNode *)camera viewport:(CGSize)size time:(float)time floorPans:(NSData *)data {
    _view.clock=time;
    [_metal updateVehiclePans:data];
    [self updateClock:time initial:NO];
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
#if LC_CITY_AUTHORING
    // Linked only by scene inspectors. The game has no scene-graph city.
    if (!worldScene.supportsWorldPass)
        return [[LCCityAuthoring alloc] initWithCity:city parent:parent scene:scene worldScene:worldScene gates:gates];
#endif
    return [[LCNativePresentation alloc] initWithCity:city scene:scene
                                              parent:parent worldScene:worldScene gates:gates];
}
