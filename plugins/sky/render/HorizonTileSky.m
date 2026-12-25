#import "SkyRender.h"
#import <MetalKit/MetalKit.h>
#import <CommonCrypto/CommonDigest.h>

static BOOL FailSky(NSError **error, NSString *message) {
    if (error) *error=[NSError errorWithDomain:@"HorizonTileSky" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static BOOL SkyRGB(id value, simd_float3 *out) {
    if (![value isKindOfClass:NSArray.class] || [value count]!=3) return NO;
    simd_float3 color=0;
    for (NSUInteger i=0;i<3;i++) {
        id n=value[i];
        if (![n isKindOfClass:NSNumber.class]) return NO;
        double v=[n doubleValue];
        if (!isfinite(v) || v<0 || v>1) return NO;
        color[i]=(float)v;
    }
    *out=color;return YES;
}

static NSData *SkyAssetBytes(NSURL *url, NSUInteger limit) {
    NSNumber *size=nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:nil] ||
        !size || size.unsignedLongLongValue>limit) return nil;
    NSData *data=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
    return data.length>limit ? nil : data;
}

BOOL HorizonTileAssetRead(NSURL *manifest, NSURL **tile, HorizonSkyColors *colors, NSError **error) {
    if (!manifest || !tile || !colors) return FailSky(error,@"Missing horizon asset manifest");
    NSData *bytes=SkyAssetBytes(manifest,16384);
    id doc=bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil] : nil;
    if (![doc isKindOfClass:NSDictionary.class] ||
        ![doc[@"schema"] isEqual:@1] || ![doc[@"id"] isEqual:@"ts_urban_sky/horizon"] ||
        ![doc[@"texture"] isEqual:@"horizon.png"] || ![doc[@"width"] isEqual:@512] || ![doc[@"height"] isEqual:@256] ||
        ![doc[@"sides"] isEqual:@[@"forward",@"mirror",@"forward",@"mirror"]] ||
        ![doc[@"zenith"] isEqual:@"solid"] ||
        ![doc[@"lower"] isEqual:@"mirror same tile if visible"] ||
        ![doc[@"topRGB"] isEqual:@[@150,@184,@212]] ||
        !SkyRGB(doc[@"clearHorizonRGB"],&colors->clear) || !SkyRGB(doc[@"overcastHorizonRGB"],&colors->overcast))
        return FailSky(error,@"Invalid mirrored horizon metadata");
    NSURL *path=[manifest.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"horizon.png"];
    NSData *png=SkyAssetBytes(path,1024*1024);
    const uint8_t header[]={0x89,'P','N','G',13,10,26,10,0,0,0,13,'I','H','D','R',0,0,2,0,0,0,1,0,8,2,0,0,0};
    if (png.length<33 || memcmp(png.bytes,header,sizeof(header))!=0)
        return FailSky(error,@"Horizon tile must be one 512 x 256 RGB8 PNG");
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(png.bytes,(CC_LONG)png.length,digest);
    char hex[65]={0};
    for (NSUInteger i=0;i<sizeof(digest);++i) snprintf(hex+i*2,3,"%02x",digest[i]);
    if (![doc[@"sha256"] isEqual:@(hex)]) return FailSky(error,@"Horizon tile source digest mismatch");
    *tile=path;return YES;
}

NSURL *HorizonTileSkyShaderURL(void) {
    NSURL *url=[NSBundle.mainBundle URLForResource:@"HorizonTileSky" withExtension:@"metal" subdirectory:@"plugins/sky/shaders"];
#if defined(HARBOR_NATIVE_REVIEW)
    // The bare command-line review executable has no app resource bundle.
    // These targets run from the source checkout, never in the game.
    if (!url) url=[NSURL fileURLWithPath:@"plugins/sky/shaders/HorizonTileSky.metal"];
#endif
    return url;
}

static id<MTLLibrary> HorizonSkyLibrary(id<MTLDevice> device,NSURL *shader,NSError **error) {
    static NSMapTable *libraries;
    static dispatch_once_t once;
    dispatch_once(&once,^{libraries=[NSMapTable strongToStrongObjectsMapTable];});
    @synchronized(libraries) {
        NSMutableDictionary *byURL=[libraries objectForKey:device];
        if (!byURL) { byURL=[NSMutableDictionary dictionary];[libraries setObject:byURL forKey:device]; }
        NSURL *key=shader.URLByStandardizingPath;
        id<MTLLibrary> library=byURL[key];
        if (library) return library;
        NSString *source=[NSString stringWithContentsOfURL:shader encoding:NSUTF8StringEncoding error:error];
        if (!source) return nil;
        library=[device newLibraryWithSource:source options:nil error:error];
        if (library) byURL[key]=library;
        return library;
    }
}

typedef struct {simd_float4 scaleAndClouds,liftAndPad,clearHorizon,overcastHorizon;} HorizonParams;
@implementation HorizonTileSky {HorizonParams _params;}
- (instancetype)initWithDevice:(id<MTLDevice>)device tileURL:(NSURL *)tile shaderURL:(NSURL *)shader error:(NSError **)error {
    if(!(self=[super init]))return nil;
    if(!device||!tile||!shader){FailSky(error,@"Metal horizon tile resources unavailable");return nil;}
    _tile=[[[MTKTextureLoader alloc] initWithDevice:device]newTextureWithContentsOfURL:tile
        options:@{MTKTextureLoaderOptionSRGB:@NO,MTKTextureLoaderOptionGenerateMipmaps:@YES,
                  MTKTextureLoaderOptionTextureUsage:@(MTLTextureUsageShaderRead),
                  MTKTextureLoaderOptionTextureStorageMode:@(MTLStorageModePrivate)} error:error];
    if(!_tile||_tile.textureType!=MTLTextureType2D||_tile.width!=512||_tile.height!=256){FailSky(error,@"Invalid native horizon tile");return nil;}
    _tile.label=@"HorizonTileSky/shared-upper";
    id<MTLLibrary> lib=HorizonSkyLibrary(device,shader,error);if(!lib)return nil;
    SCNProgram* p=[SCNProgram new];p.library=lib;p.vertexFunctionName=@"horizonVertex";p.fragmentFunctionName=@"horizonPixel";p.opaque=YES;
    __weak HorizonTileSky*weakSelf=self;
    [p handleBindingOfBufferNamed:@"params" frequency:SCNBufferFrequencyPerFrame usingBlock:^(id<SCNBufferStream>s,SCNNode*n,id<SCNShadable>sh,SCNRenderer*r){HorizonTileSky*owner=weakSelf;if(owner){HorizonParams v=owner->_params;[s writeBytes:&v length:sizeof(v)];}}];
    SCNMaterial*m=[SCNMaterial material];m.program=p;m.doubleSided=YES;m.blendMode=SCNBlendModeReplace;
    m.readsFromDepthBuffer=NO;m.writesToDepthBuffer=NO;
    [m setValue:[SCNMaterialProperty materialPropertyWithContents:_tile] forKey:@"horizonTile"];
    // Geometry provides direction, never holds bitmap backing; all six faces use one texture/material.
    float c[][3]={{-1,-1,-1},{1,-1,-1},{1,1,-1},{-1,1,-1},{-1,-1,1},{1,-1,1},{1,1,1},{-1,1,1}};
    const uint16_t inds[]={4,5,6,4,6,7,5,1,2,5,2,6,1,0,3,1,3,2,0,4,7,0,7,3,3,7,6,3,6,2,0,1,5,0,5,4};
    SCNGeometrySource*s=[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:c length:sizeof(c)] semantic:SCNGeometrySourceSemanticVertex vectorCount:8 floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12];
    SCNGeometryElement*e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:inds length:sizeof(inds)] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:12 bytesPerIndex:2];
    SCNGeometry*g=[SCNGeometry geometryWithSources:@[s] elements:@[e]];g.materials=@[m];
    _node=[SCNNode nodeWithGeometry:g];_node.name=@"HorizonTileSky";_node.castsShadow=NO;_node.categoryBitMask=RenderCategoryBackground;_node.renderingOrder=-1000;
    [self setClearHorizon:(simd_float3){153,174,195}/255.f overcastHorizon:(simd_float3){121,124,132}/255.f];[self setColorScale:(simd_float3){1,1,1} horizonLift:0 cloudCover:0];return self;
}
- (void)setClearHorizon:(simd_float3)clear overcastHorizon:(simd_float3)overcast { _params.clearHorizon=simd_make_float4(clear,0);_params.overcastHorizon=simd_make_float4(overcast,0); }
- (void)setColorScale:(simd_float3)s horizonLift:(simd_float3)l cloudCover:(float)c { _params.scaleAndClouds=simd_make_float4(s,fminf(1,fmaxf(0,c)));_params.liftAndPad=simd_make_float4(l,0); }
- (void)trackCamera:(SCNNode *)camera { _node.simdWorldPosition=camera.simdWorldPosition; }
@end
