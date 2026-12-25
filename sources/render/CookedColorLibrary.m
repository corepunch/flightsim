#import "TextureImages.h"
#import "ColorKTX.h"
#import <MetalKit/MetalKit.h>
#import <CommonCrypto/CommonDigest.h>

@implementation RenderCookedColorLibrary {
    MTKTextureLoader *_loader;
    NSURL *_sourceRoot,*_cookedRoot;
    NSMapTable<NSString *,id<MTLTexture>> *_index;
    id<MTLDevice> _device;
    NSSet<NSString *> *_candidateNames;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device sourceRoot:(NSURL *)sourceRoot cookedRoot:(NSURL *)cookedRoot {
    if(!(self=[super init])) return nil;
    // Mac Intel/AMD and old/simulator backends keep their source-image path.
    if(!device || ![device supportsFamily:MTLGPUFamilyApple2] || !sourceRoot.fileURL || !cookedRoot.fileURL) return nil;
    _device=device;_sourceRoot=sourceRoot.URLByStandardizingPath;_cookedRoot=cookedRoot.URLByStandardizingPath;
    _loader=[[MTKTextureLoader alloc] initWithDevice:device];
    NSArray *names=[NSFileManager.defaultManager contentsOfDirectoryAtPath:_cookedRoot.path error:NULL];
    _candidateNames=[NSSet setWithArray:names?:@[]]; // immutable build mount, filenames only
    _index=[NSMapTable strongToWeakObjectsMapTable];
    return self;
}
static NSString *Candidate(NSURL *url,RenderColorRole role) {
    return [url.lastPathComponent stringByAppendingPathExtension:role==RenderColorCalibratedPlate?@"plate.ktx":@"ktx"];
}
- (BOOL)hasCandidateForOpaqueSRGB:(NSURL *)url {return [self hasCandidate:url role:RenderColorSurface];}
- (BOOL)hasCandidate:(NSURL *)url role:(RenderColorRole)role {
    return url.fileURL && [url.URLByDeletingLastPathComponent.URLByStandardizingPath.path isEqual:_sourceRoot.path]
        && [_candidateNames containsObject:Candidate(url,role)];
}
- (id<MTLTexture>)textureForOpaqueSRGB:(NSURL *)url {return [self textureForURL:url role:RenderColorSurface extent:CGSizeZero];}
- (id<MTLTexture>)textureForURL:(NSURL *)url role:(RenderColorRole)role extent:(CGSize)extent {
    if(role!=RenderColorSurface && role!=RenderColorCalibratedPlate)return nil;
    if(role==RenderColorCalibratedPlate && (extent.width<1 || extent.height<1 || extent.width>512 || extent.height>512))return nil;
    if(!url.fileURL || ![url.URLByDeletingLastPathComponent.URLByStandardizingPath.path isEqual:_sourceRoot.path]) return nil;
    // A library is scoped to one immutable staged mount and the rendering device.
    // The material owns the MTLTexture. No pixels, raw source or global cache is retained.
    @synchronized(self) { @autoreleasepool {
        NSString *leaf=Candidate(url,role);
        id<MTLTexture> tex=[_index objectForKey:leaf];
        if(tex)return role==RenderColorSurface || (tex.width==extent.width && tex.height==extent.height)?tex:nil;
        NSURL *candidate=[_cookedRoot URLByAppendingPathComponent:leaf];
        NSData *bytes=[[NSData alloc] initWithContentsOfURL:candidate options:NSDataReadingMappedIfSafe error:NULL];
        RenderColorKTX k;
        if(!bytes || !RenderReadColorKTX(bytes.bytes,bytes.length,&k) || k.role!=role) return nil;
        if(role==RenderColorCalibratedPlate && (k.width!=extent.width || k.height!=extent.height))return nil;
        // A stale local cook must not silently replace amended art. Only inspect the
        // encoded JPEG bytes, never invoke ImageIO or produce a CPU raster here.
        NSData *src=[[NSData alloc] initWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
        if(!src.length || src.length>UINT32_MAX) return nil;
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(src.bytes,(CC_LONG)src.length,digest);
        const char *hex="0123456789abcdef";
        for(unsigned i=0;i<sizeof(digest);i++)
            if(k.source[2*i]!=hex[digest[i]>>4] || k.source[2*i+1]!=hex[digest[i]&15]) return nil;
        // Fixed orientation is already present in compressed blocks. MetalKit
        // explicitly doesn't support the Origin option for compressed textures.
        NSDictionary *opts=@{MTKTextureLoaderOptionTextureUsage:@(MTLTextureUsageShaderRead),
            MTKTextureLoaderOptionTextureStorageMode:@(MTLStorageModePrivate),MTKTextureLoaderOptionGenerateMipmaps:@NO};
        tex=[_loader newTextureWithData:bytes options:opts error:NULL];
        if(tex.device!=_device || tex.pixelFormat!=MTLPixelFormatASTC_4x4_sRGB ||
           tex.width!=k.width || tex.height!=k.height || tex.mipmapLevelCount!=k.mips ||
           tex.textureType!=MTLTextureType2D || tex.storageMode!=MTLStorageModePrivate) return nil;
        tex.label=[@"cooked-color/" stringByAppendingString:leaf];
        [_index setObject:tex forKey:leaf];return tex;
    } }
}
@end

