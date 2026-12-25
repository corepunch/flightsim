#import "BSP.h"
#import "render/BSPGridLight.h"
#import "Shared.h"
#import <math.h>

@interface BSPAsset : NSObject <WorldAssetV1, WorldCollisionV1, WorldIlluminationV1>
- (instancetype)initWithFile:(NSData *)file scale:(float)scale directDocument:(NSData *)document;
@end

@implementation BSPAsset {
    NSData *_file, *_directDocument;
    float _scale;
    BSPQuake3Collision *_brushes;
    BSPGridLight *_lightGrid;
}

- (instancetype)initWithFile:(NSData *)file scale:(float)scale directDocument:(NSData *)document {
    if (!(self = [super init])) return nil;
    _brushes = [[BSPQuake3Collision alloc] initWithFile:file scale:scale];
    if (!_brushes) return nil;
    _file = file;
    _directDocument=document;
    _scale = scale;
    _lightGrid=[[BSPGridLight alloc] initWithFile:file scale:scale];
    return self;
}

- (id<WorldCollisionV1>)collision { return self; }

- (BOOL)sampleLightAt:(simd_float3)point result:(WorldLightSample *)result {
    return [_lightGrid sampleLightAt:point result:result];
}

- (id<WorldRenderer>)rendererWithMaterials:(WorldMaterialResolver)materials error:(NSError **)error {
    return [[BSPWorld alloc] initWithFile:_file unitsPerMeter:_scale materialFor:materials directDocument:_directDocument error:error];
}

- (WorldTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                  mins:(simd_float3)mins maxs:(simd_float3)maxs purpose:(WorldTracePurpose)purpose {
    uint32_t mask = BSPContentsSolid;
    if (purpose == WorldTraceMovement) mask |= BSPContentsPlayerClip;
    BSPCollisionTrace hit = [_brushes traceFrom:start to:end mins:mins maxs:maxs contents:mask];
    return (WorldTrace){.fraction=hit.fraction, .hit=hit.hit, .startSolid=hit.startSolid, .normal=hit.normal};
}
@end

// Cooked direct data are optional and pinned to the exact BSP by the
// renderer. A stale sidecar cannot replace or brighten the baked map.
static NSData *BSPDirectDocument(NSURL *url) {
    NSURL *directURL=[[url URLByDeletingPathExtension] URLByAppendingPathExtension:@"direct.json"];
    NSNumber *size=nil;
    [directURL getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    return size.unsignedLongLongValue<=1024*1024 && size
        ?[NSData dataWithContentsOfURL:directURL options:NSDataReadingMappedIfSafe error:NULL]:nil;
}
static NSData *BSPDataAtURL(NSURL *url,float scale,NSError **error) {
    if (!url || !isfinite(scale) || scale <= 0) {
        if(error) *error=[NSError errorWithDomain:@"FlightSim.BSP" code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"A BSP map URL and positive scale are required"}];
        return nil;
    }
    return [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
}

@interface BSPWorldLoader : NSObject <WorldLoaderV1, WorldRenderLoaderV1>
@end

@implementation BSPWorldLoader
- (id<WorldAssetV1>)loadWorldAtURL:(NSURL *)url unitsPerMeter:(float)scale error:(NSError **)error {
    NSData *file=BSPDataAtURL(url,scale,error);
    if (!file) return nil;
    BSPAsset *asset=[[BSPAsset alloc] initWithFile:file scale:scale directDocument:BSPDirectDocument(url)];
    if (!asset && error) *error=[NSError errorWithDomain:@"FlightSim.BSP" code:2 userInfo:@{
        NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Invalid or unsupported BSP collision: %@", url.lastPathComponent]}];
    return asset;
}
- (id<WorldRenderer>)loadRendererAtURL:(NSURL *)url unitsPerMeter:(float)scale lighting:(WorldRenderLighting)lighting
                              materials:(WorldMaterialResolver)materials error:(NSError **)error {
    NSData *file=BSPDataAtURL(url,scale,error);
    if (!file) return nil;
    NSData *vertices=nil;
    if(lighting==WorldRenderLightingAuthoredFloatVertex) {
        NSURL *companion=[[url URLByDeletingPathExtension] URLByAppendingPathExtension:@"vertex4f"];
        vertices=[NSData dataWithContentsOfURL:companion options:NSDataReadingMappedIfSafe error:error];
        if(!vertices)return nil;
    }
    // Do not create a collision tree or light grid for a scenery section.
    // The host's own survey/collision and dynamic lighting remain authoritative.
    return [[BSPWorld alloc] initWithFile:file unitsPerMeter:scale materialFor:materials lighting:lighting
                         directDocument:lighting==WorldRenderLightingBaked?BSPDirectDocument(url):nil
                 authoredVertexDocument:vertices error:error];
}
@end

void BSPRegister(EngineRegistry *registry) {
    BSPWorldLoader *loader=[BSPWorldLoader new];
    BOOL world=[registry registerProvider:loader identifier:@"corepunch.bsp"
                               interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1];
    BOOL render=[registry registerProvider:loader identifier:@"corepunch.bsp"
                                interface:@protocol(WorldRenderLoaderV1) version:PluginInterfaceV1];
    if (world && render) [registry addPackage:@"bsp"];
    else NSLog(@"Could not register the corepunch.bsp world or scenery loader");
}
