#import "BSP.h"
#import "render/BSPGridLight.h"
#import "render/BSPPatchGrid.h"
#import "Shared.h"
#import <math.h>

@interface BSPAsset : NSObject <WorldAssetV1, WorldCollisionV1, WorldIlluminationV1>
- (instancetype)initWithFile:(NSData *)file scale:(float)scale directDocument:(NSData *)document patchGrid:(NSData *)grid;
@end

@implementation BSPAsset {
    NSData *_file, *_directDocument, *_patchGrid;
    float _scale;
    BSPQuake3Collision *_brushes;
    BSPGridLight *_lightGrid;
}

- (instancetype)initWithFile:(NSData *)file scale:(float)scale directDocument:(NSData *)document patchGrid:(NSData *)grid {
    if (!(self = [super init])) return nil;
    _brushes = [[BSPQuake3Collision alloc] initWithFile:file scale:scale];
    if (!_brushes) return nil;
    _file = file;
    _directDocument=document;_patchGrid=grid;
    _scale = scale;
    _lightGrid=[[BSPGridLight alloc] initWithFile:file scale:scale];
    return self;
}

- (id<WorldCollisionV1>)collision { return self; }

- (BOOL)sampleLightAt:(simd_float3)point result:(WorldLightSample *)result {
    return [_lightGrid sampleLightAt:point result:result];
}

- (id<WorldRenderer>)rendererWithMaterials:(WorldMaterialResolver)materials error:(NSError **)error {
    return [[BSPWorld alloc] initWithFile:_file unitsPerMeter:_scale materialFor:materials directDocument:_directDocument patchGrid:_patchGrid error:error];
}

- (id<WorldMetalSurfaceRenderer>)metalRendererWithDevice:(id<MTLDevice>)device
                                               surfaces:(WorldSurfaceResolver)surfaces error:(NSError **)error {
    if (_directDocument.length) {
        if (error) *error=[NSError errorWithDomain:@"FlightSim.BSP" code:2 userInfo:@{
            NSLocalizedDescriptionKey:@"This map requires a separate direct light receiver."}];
        return nil;
    }
    return [[BSPMetalWorld alloc] initWithFile:_file scale:_scale patchGrid:_patchGrid
                                        device:device surfaces:surfaces error:error];
}

- (WorldTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                  mins:(simd_float3)mins maxs:(simd_float3)maxs purpose:(WorldTracePurpose)purpose {
    uint32_t mask = BSPContentsSolid;
    if (purpose == WorldTraceMovement) mask |= BSPContentsPlayerClip;
    BSPCollisionTrace hit = [_brushes traceFrom:start to:end mins:mins maxs:maxs contents:mask];
    return (WorldTrace){.fraction=hit.fraction, .hit=hit.hit, .startSolid=hit.startSolid, .normal=hit.normal};
}
@end

@interface BSPWorldLoader : NSObject <WorldLoaderV1>
@end

@implementation BSPWorldLoader
- (id<WorldAssetV1>)loadWorldAtURL:(NSURL *)url unitsPerMeter:(float)scale error:(NSError **)error {
    if (!url || !isfinite(scale) || scale <= 0) {
        if (error) *error = [NSError errorWithDomain:@"FlightSim.BSP" code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"A BSP map URL and positive scale are required"}];
        return nil;
    }
    NSData *file = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    if (!file) return nil;
    // Cooked direct data are optional and pinned to the exact BSP by the
    // renderer. A stale sidecar cannot replace or brighten the baked map.
    NSURL *directURL=[[url URLByDeletingPathExtension] URLByAppendingPathExtension:@"direct.json"];
    NSNumber *size=nil;
    [directURL getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    NSData *direct=size.unsignedLongLongValue<=1024*1024 && size
        ?[NSData dataWithContentsOfURL:directURL options:NSDataReadingMappedIfSafe error:NULL]:nil;
    BSPAsset *asset = [[BSPAsset alloc] initWithFile:file scale:scale directDocument:direct patchGrid:BSPReadPatchGrid(url,file)];
    if (!asset && error) *error = [NSError errorWithDomain:@"FlightSim.BSP" code:2 userInfo:@{
        NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Invalid or unsupported BSP collision: %@", url.lastPathComponent]}];
    return asset;
}
@end

void BSPRegister(EngineRegistry *registry) {
    if ([registry registerProvider:[BSPWorldLoader new] identifier:@"corepunch.bsp"
                           interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1])
        [registry addPackage:@"bsp"];
    else NSLog(@"Could not register the corepunch.bsp world loader");
}
