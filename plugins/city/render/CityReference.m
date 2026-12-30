#import "CityRender.h"
#import "../src/City.h"
#import "../../sky/render/SkyRender.h"
#import "../../../sources/render/ReviewModels.h"
#import <objc/runtime.h>

// Only the authoring tool and explicit scene reviews link this adapter.
@interface LCCityPresentationResources : NSObject
@property(nonatomic,strong) id landCover;
@property(nonatomic,strong) id<MTLDevice> coverDevice;
@property(nonatomic,strong) LCRailCoach *coach;
@end
@implementation LCCityPresentationResources
@end

// The survey uses R for hardscape, G for soil wear and, on some maps,
// B for shade. A missing blue channel samples as zero in Metal. Only
// discard it after checking the entire raster, including opaque alpha.
static id<MTLTexture> CompactLandCover(CGImageRef image,id<MTLDevice> device) {
    if(!image || !device || !LCCompactView(LCCityViewDistance()))return nil;
    if(@available(macOS 11.0,iOS 14.0,tvOS 14.0,*)) {
        if(![device supportsFamily:MTLGPUFamilyApple1])return nil;
        size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
        if(!w || !h || w>4096 || h>4096 || CGImageGetBitsPerComponent(image)!=8)return nil;
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if(!space)return nil;
        CGContextRef context=CGBitmapContextCreate(NULL,w,h,8,w*4,space,
                            (CGBitmapInfo)kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if(!context)return nil;
        CGContextSetBlendMode(context,kCGBlendModeCopy);
        CGContextDrawImage(context,CGRectMake(0,0,w,h),image);
        uint8_t *pixels=CGBitmapContextGetData(context);
        for(size_t i=0;i<w*h;++i) {
            if(pixels[4*i+2] || pixels[4*i+3]!=255) {
                CGContextRelease(context);
                return nil;
            }
            pixels[2*i]=pixels[4*i];
            pixels[2*i+1]=pixels[4*i+1];
        }
        // Match SceneKit's sRGB conversion, row order and complete mip chain.
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm_sRGB
                                                                                    width:w height:h mipmapped:YES];
        desc.storageMode=MTLStorageModeShared;
        desc.usage=MTLTextureUsageShaderRead;
        id<MTLTexture> texture=[device newTextureWithDescriptor:desc];
        [texture replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:pixels bytesPerRow:w*2];
        CGContextRelease(context);
        if(!texture)return nil;
        texture.label=@"City land cover";
        id<MTLCommandQueue> queue=[device newCommandQueue];
        id<MTLCommandBuffer> commands=[queue commandBuffer];
        id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
        if(!blit)return nil;
        [blit generateMipmapsForTexture:texture];
        [blit endEncoding];
        [commands commit];
        [commands waitUntilCompleted];
        if(commands.status==MTLCommandBufferStatusCompleted)return texture;
    }
    return nil;
}

static LCCityPresentationResources *PresentationResources(LCCityMap *city,id<MTLDevice> device) {
    if (HReviewSkip(HReviewCity)) return [LCCityPresentationResources new];
    static char resourceKey;
    @synchronized (city) {
        LCCityPresentationResources *resources = objc_getAssociatedObject(city,&resourceKey);
        if (resources && resources.coverDevice==device) return resources;
        resources = [LCCityPresentationResources new];
        NSURL *cover = [city.directory URLByAppendingPathComponent:@"landcover.png"];
        resources.coverDevice=device;
        @autoreleasepool {
            CGImageRef image=LCCityImageAtURL(cover,0);
            resources.landCover=CompactLandCover(image,device) ?: (__bridge id)image;
            if(image)CGImageRelease(image);
        }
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

@implementation LCSceneReference {
    LCCityScenery *_scenery;
    LCElevatedRail *_rail;
    NSArray<LCCityGarage *> *_garages;
    HorizonTileSky *_tileSky;
    LCStreetLighting *_streetLighting;
}
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent scene:(SCNScene *)scene
                  worldScene:(WorldScene *)worldScene gates:(NSArray<id<HCityGate>> *)gates
                        tile:(NSURL *)tile horizon:(simd_float3)horizon overcast:(simd_float3)overcast {
    if (!(self=[super init])) return nil;
    LCCityPresentationResources *resources=PresentationResources(city,worldScene.device);
    if (!resources) return nil;
    if (HReviewSkip(HReviewCity) || HReviewSkip(HReviewSky)) {
        SCNNode *sky=[SCNNode node];sky.name=@"Empty:sky";
        [parent addChildNode:sky];
    } else {
        NSError *skyError=nil;
        _tileSky=[[HorizonTileSky alloc] initWithDevice:MTLCreateSystemDefaultDevice() tileURL:tile shaderURL:HorizonTileSkyShaderURL() error:&skyError];
        if (!_tileSky) { NSLog(@"City sky: %@",skyError.localizedDescription);return nil; }
        [_tileSky setClearHorizon:horizon overcastHorizon:overcast];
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
    if (!_scenery) return nil;
    if (!HReviewSkip(HReviewCity) && !HReviewSkip(HReviewProps))
        _streetLighting=[[LCStreetLighting alloc] initWithCity:city parent:parent props:_scenery.streetProps];
    return self;
}
- (LCElevatedRail *)motionRail { return _rail; }
- (NSArray<LCCityGarage *> *)motionGarages { return _garages; }
- (void)updateDay:(LCDayState)day clouds:(float)clouds {
    [_tileSky setColorScale:day.sky.scale horizonLift:day.sky.horizonLift cloudCover:clouds];
    [_scenery.signals setFogStart:day.fogStart end:day.fogEnd exponent:day.fogExponent];
    [_scenery updateNight:day.street reflection:day.reflection windows:day.windows];
}
- (void)updateCamera:(SCNNode *)camera viewport:(CGSize)size time:(float)time
                pans:(NSData *)pans street:(float)street {
    [_scenery.vehicleOcclusion update:pans];
    [_tileSky trackCamera:camera];
    simd_float3 eye = camera.simdPosition;
    [_streetLighting updateEye:eye time:time strength:street];
    for (LCCityGarage *garage in _garages) [garage updateEye:eye];
    [_rail update:time eye:eye.xz];
    [_scenery updateSignals:time];
    // A validated city can move from a staging scene to the display scene.
    // Tick this presentation's provider, not the attachment used at init.
    [_scenery updateForCamera:camera viewport:size time:time];
}
@end
