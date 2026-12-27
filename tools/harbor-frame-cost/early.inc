// Early texture-only diagnostic substitution. Include after the normal imports.
// Call EarlyStart(device) before constructing the SCNView/scene/session and
// EarlyReport() after the first rendered frame.
#import <objc/runtime.h>
#import <stdatomic.h>
#import <CoreGraphics/CoreGraphics.h>
#import <AppKit/AppKit.h>

static IMP EarlySetContentsOriginal;
static IMP EarlyFactoryOriginal;
static CGImageRef EarlySharedImage;
static id<MTLTexture> EarlySharedTexture2D;
static id<MTLTexture> EarlySharedTexture3D;
static atomic_uint_fast64_t EarlySeen, EarlyReplacedImages, EarlyReplacedTextures;
static atomic_uint_fast64_t EarlySkippedURLs, EarlySkippedTargets, EarlySkippedFloatMaps;

static BOOL EarlyIsCGImage(id value) {
    return value && RenderTextureRasterRepresentation(value)==RenderTextureRasterCGImage;
}

static CGImageRef EarlyMakeImage(void) {
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef context=CGBitmapContextCreate(NULL,1,1,8,4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    if (!context) { CGColorSpaceRelease(space); return NULL; }
    CGContextSetRGBFillColor(context,1,1,1,1);
    CGContextFillRect(context,CGRectMake(0,0,1,1));
    CGImageRef image=CGBitmapContextCreateImage(context);
    CGContextRelease(context); CGColorSpaceRelease(space);
    return image;
}

static id<MTLTexture> EarlyMakeTexture(id<MTLDevice> device, MTLTextureType type) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor new];
    d.textureType=type; d.pixelFormat=MTLPixelFormatRGBA8Unorm;
    d.width=d.height=d.depth=1; d.mipmapLevelCount=1; d.usage=MTLTextureUsageShaderRead;
    d.storageMode=MTLStorageModeShared;
    id<MTLTexture> texture=[device newTextureWithDescriptor:d];
    if (texture) {
        uint32_t white=UINT32_MAX;
        [texture replaceRegion:MTLRegionMake3D(0,0,0,1,1,1) mipmapLevel:0 slice:0
                     withBytes:&white bytesPerRow:4 bytesPerImage:4];
    }
    return texture;
}

static id EarlyContents(id source) {
    if (!source) return nil;
    atomic_fetch_add_explicit(&EarlySeen,1,memory_order_relaxed);
    if ([source isKindOfClass:NSURL.class] || [source isKindOfClass:NSString.class]) {
        atomic_fetch_add_explicit(&EarlySkippedURLs,1,memory_order_relaxed); return source; // Let SceneKit resolve/load it normally.
    }
    if ([source isKindOfClass:NSColor.class]) return source;
    if ([source isKindOfClass:NSArray.class]) {
        NSMutableArray *faces=[NSMutableArray arrayWithCapacity:[source count]];
        for (id face in source) [faces addObject:EarlyContents(face) ?: NSNull.null];
        return [faces copy]; // Keep cube-face count and ordering intact.
    }
    if (EarlyIsCGImage(source) || [source isKindOfClass:NSImage.class]) {
        if (EarlySharedImage) { atomic_fetch_add_explicit(&EarlyReplacedImages,1,memory_order_relaxed); return (__bridge id)EarlySharedImage; }
        return source;
    }
    if ([source conformsToProtocol:@protocol(MTLTexture)]) {
        id<MTLTexture> texture=source;
        if (texture.pixelFormat==MTLPixelFormatRGBA32Float) {
            atomic_fetch_add_explicit(&EarlySkippedFloatMaps,1,memory_order_relaxed); return source; // floorPans carries packed links/matrices.
        }
        if (texture.usage & MTLTextureUsageRenderTarget) {
            atomic_fetch_add_explicit(&EarlySkippedTargets,1,memory_order_relaxed); return source;
        }
        if (texture.textureType==MTLTextureType2D && EarlySharedTexture2D) {
            atomic_fetch_add_explicit(&EarlyReplacedTextures,1,memory_order_relaxed); return EarlySharedTexture2D;
        }
        if (texture.textureType==MTLTextureType3D && EarlySharedTexture3D) {
            atomic_fetch_add_explicit(&EarlyReplacedTextures,1,memory_order_relaxed); return EarlySharedTexture3D;
        }
    }
    return source;
}

static void EarlySetContents(id self, SEL selector, id contents) {
    id replacement=EarlyContents(contents);
    ((void(*)(id,SEL,id))EarlySetContentsOriginal)(self,selector,replacement);
}

static id EarlyMaterialPropertyWithContents(id cls, SEL selector, id contents) {
    id replacement=EarlyContents(contents);
    return ((id(*)(id,SEL,id))EarlyFactoryOriginal)(cls,selector,replacement);
}

static void EarlyStart(id<MTLDevice> device) {
    EarlySharedImage=EarlyMakeImage();
    EarlySharedTexture2D=EarlyMakeTexture(device,MTLTextureType2D);
    EarlySharedTexture3D=EarlyMakeTexture(device,MTLTextureType3D);
    HCheck(EarlySharedImage && EarlySharedTexture2D && EarlySharedTexture3D);
    Method setter=class_getInstanceMethod(SCNMaterialProperty.class,@selector(setContents:));
    Method factory=class_getClassMethod(SCNMaterialProperty.class,@selector(materialPropertyWithContents:));
    if (setter) EarlySetContentsOriginal=method_setImplementation(setter,(IMP)EarlySetContents);
    if (factory) EarlyFactoryOriginal=method_setImplementation(factory,(IMP)EarlyMaterialPropertyWithContents);
    HCheck(EarlySetContentsOriginal && EarlyFactoryOriginal);
    printf("EARLY_TEXTURE_HOOKS enabled=%d image=%d tex2d=%d tex3d=%d\n",
           EarlySetContentsOriginal!=NULL && EarlyFactoryOriginal!=NULL,EarlySharedImage!=NULL,
           EarlySharedTexture2D!=nil,EarlySharedTexture3D!=nil);
}

static void EarlyReport(void) {
    printf("EARLY_TEXTURES seen=%llu image=%llu texture=%llu skipped_urls=%llu skipped_targets=%llu skipped_rgba32float=%llu\n",
           (unsigned long long)atomic_load_explicit(&EarlySeen,memory_order_relaxed),
           (unsigned long long)atomic_load_explicit(&EarlyReplacedImages,memory_order_relaxed),
           (unsigned long long)atomic_load_explicit(&EarlyReplacedTextures,memory_order_relaxed),
           (unsigned long long)atomic_load_explicit(&EarlySkippedURLs,memory_order_relaxed),
           (unsigned long long)atomic_load_explicit(&EarlySkippedTargets,memory_order_relaxed),
           (unsigned long long)atomic_load_explicit(&EarlySkippedFloatMaps,memory_order_relaxed));
}
