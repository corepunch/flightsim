#import "../../sources/render/TextureImages.h"
#import <ImageIO/ImageIO.h>
#import <SceneKit/SceneKit.h>
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); return 1; } } while (0)

static BOOL WriteJPEG(NSURL *url, size_t width, size_t height, NSInteger orientation) {
    NSMutableData *data = [NSMutableData dataWithLength:width * height * 4];
    memset(data.mutableBytes, 129, data.length);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef bytes = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, space,
                                     (CGBitmapInfo)kCGImageAlphaNoneSkipLast, bytes, NULL, NO, kCGRenderingIntentDefault);
    CGImageDestinationRef output = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.jpeg"), 1, NULL);
    BOOL ok = image && output;
    if (ok) {
        CGImageDestinationAddImage(output, image, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImagePropertyOrientation: @(orientation)});
        ok = CGImageDestinationFinalize(output);
    }
    if (output) CFRelease(output);
    if (image) CGImageRelease(image);
    CGDataProviderRelease(bytes);
    CGColorSpaceRelease(space);
    return ok;
}

int main(void) { @autoreleasepool {
    NSURL *cwd = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath isDirectory:YES];
    NSURL *source = [cwd URLByAppendingPathComponent:@"games/driftline/textures/prop-galley.jpg"];
    __weak id weakImage;
    @autoreleasepool {
        CGImageRef a = RenderCopyTextureImage(source,RenderTextureImageOpaqueColor);
        CGImageRef b = RenderCopyTextureImage(source,RenderTextureImageOpaqueColor);
        CHECK(a && a == b);
        CHECK(CGImageGetWidth(a) == 1024 && CGImageGetHeight(a) == 512);
        CGImageSourceRef decoder = CGImageSourceCreateWithURL((__bridge CFURLRef)source, NULL);
        CGImageRef original = CGImageSourceCreateImageAtIndex(decoder, 0, NULL);
        CHECK(original && CGImageGetBitsPerPixel(a) == CGImageGetBitsPerPixel(original));
        CHECK(CFEqual(CGImageGetColorSpace(a), CGImageGetColorSpace(original)));
        CHECK(CGImageGetAlphaInfo(a) == CGImageGetAlphaInfo(original));
        CFDataRef actual = CGDataProviderCopyData(CGImageGetDataProvider(a));
        CFDataRef expected = CGDataProviderCopyData(CGImageGetDataProvider(original));
        CHECK(actual && expected && CFEqual(actual, expected));
        CFRelease(actual); CFRelease(expected); CGImageRelease(original); CFRelease(decoder);
        weakImage = (__bridge id)a;
        CGImageRelease(a); CGImageRelease(b);
    }
    CHECK(weakImage == nil);
    @autoreleasepool {
        CGImageRef image = RenderCopyTextureImage(source,RenderTextureImageOpaqueColor);
        CHECK(image);
        SCNMaterial *material = [SCNMaterial material];
        material.diffuse.contents = (__bridge id)image;
        material.diffuse.wrapS = SCNWrapModeRepeat;
        material.diffuse.mipFilter = SCNFilterModeLinear;
        weakImage = (__bridge id)image;
        CGImageRelease(image);
        CHECK(weakImage && material.diffuse.contents == weakImage);
        CHECK(material.diffuse.wrapS == SCNWrapModeRepeat && material.diffuse.mipFilter == SCNFilterModeLinear);
        material.diffuse.contents = nil;
    }
    // The same exact source-sized RGB color recipe accepts opaque PNGs,
    // including the actual authored display and emission charts, not just JPEG.
    for (NSString *path in @[@"games/driftline/textures/prop-screens.png",@"games/driftline/textures/prop-screen-foundry.png",
                            @"games/driftline/textures/prop-details.png",@"games/driftline/textures/prop-labels.png",
                            @"resources/industrial-surfaces/prop-detail.png",
                            @"resources/industrial-surfaces/fixture-amber-emit.png",@"resources/industrial-surfaces/fixture-blue-emit.png",
                            @"resources/industrial-surfaces/fixture-exit-emit.png",@"resources/industrial-surfaces/fixture-gate-emit.png",
                            @"resources/industrial-surfaces/fixture-guide-amber-emit.png",@"resources/industrial-surfaces/fixture-guide-blue-emit.png",
                            @"resources/industrial-surfaces/fixture-panel-cyan-emit.png",@"resources/industrial-surfaces/fixture-strip-amber-emit.png",
                            @"resources/industrial-surfaces/fixture-strip-cyan-emit.png",@"resources/industrial-surfaces/fixture-strip-magenta-emit.png",
                            @"resources/industrial-surfaces/fixture-work-emit.png"]) @autoreleasepool {
        NSURL *url=[cwd URLByAppendingPathComponent:path];
        CGImageRef image=RenderCopyTextureImage(url,RenderTextureImageOpaqueColor);
        CGImageRef shared=RenderCopyTextureImage(url,RenderTextureImageOpaqueColor);
        CHECK(image && image==shared && RenderCopyOpaqueJPEG(url)==NULL);
        CGImageSourceRef decoder=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
        CGImageRef source=CGImageSourceCreateImageAtIndex(decoder,0,NULL);
        CHECK(source && CGImageGetWidth(image)==CGImageGetWidth(source) && CGImageGetHeight(image)==CGImageGetHeight(source));
        CHECK(CFEqual(CGImageGetColorSpace(image),CGImageGetColorSpace(source)));
        CHECK(CGImageGetAlphaInfo(image)==CGImageGetAlphaInfo(source));
        CFDataRef a=CGDataProviderCopyData(CGImageGetDataProvider(image));
        CFDataRef b=CGDataProviderCopyData(CGImageGetDataProvider(source));
        CHECK(a&&b&&CFEqual(a,b));CFRelease(a);CFRelease(b);
        id native=(__bridge id)image;CGSize size=RenderTextureRasterPixelSize(native);
        CHECK(RenderTextureRasterRepresentation(native)==RenderTextureRasterCGImage && size.width==CGImageGetWidth(image) && size.height==CGImageGetHeight(image));
        NSImage *platform=[[NSImage alloc] initWithContentsOfURL:url];
        CHECK(RenderTextureRasterRepresentation(platform)==RenderTextureRasterPlatformImage && CGSizeEqualToSize(RenderTextureRasterPixelSize(platform),size));
        CGImageRelease(source);CFRelease(decoder);CGImageRelease(image);CGImageRelease(shared);
    }
    CHECK(RenderTextureRasterRepresentation(NSColor.whiteColor)==RenderTextureRasterNone);
    CHECK(RenderTextureRasterRepresentation(@.7)==RenderTextureRasterNone);
    CHECK(CGSizeEqualToSize(RenderTextureRasterPixelSize(NSColor.whiteColor),CGSizeZero));
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if(device) {
        MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:12 height:8 mipmapped:NO];
        id<MTLTexture> texture=[device newTextureWithDescriptor:descriptor];
        CHECK(texture && RenderTextureRasterRepresentation(texture)==RenderTextureRasterMetal);
        CHECK(CGSizeEqualToSize(RenderTextureRasterPixelSize(texture),CGSizeMake(12,8)));
    }
    // Alpha PNG and missing resources never enter this opaque recipe.
    for (NSString *path in @[@"games/driftline/textures/prop-shadows.png",@"games/driftline/textures/signs_drift_station.png",@"resources/industrial-surfaces/service-panels.png"])
        CHECK(RenderCopyTextureImage([cwd URLByAppendingPathComponent:path],RenderTextureImageOpaqueColor)==NULL);
    CHECK(RenderCopyOpaqueJPEG([cwd URLByAppendingPathComponent:@"games/driftline/textures/prop-shadows.png"]) == NULL);
    CHECK(RenderCopyOpaqueJPEG([cwd URLByAppendingPathComponent:@"nonexistent-opaque-jpeg.jpg"]) == NULL);
    NSURL *temporary = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[NSUUID UUID].UUIDString isDirectory:YES];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:temporary withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSURL *file = [temporary URLByAppendingPathComponent:@"source.jpg"];
    NSURL *replacement = [temporary URLByAppendingPathComponent:@"other.jpg"];
    CHECK(WriteJPEG(file, 8, 12, 1) && WriteJPEG(replacement, 12, 8, 1));
    CGImageRef first = RenderCopyOpaqueJPEG(file);
    CHECK(first && CGImageGetWidth(first) == 8 && CGImageGetHeight(first) == 12);
    CHECK([NSFileManager.defaultManager removeItemAtURL:file error:NULL]);
    CHECK([NSFileManager.defaultManager moveItemAtURL:replacement toURL:file error:NULL]);
    CGImageRef second = RenderCopyOpaqueJPEG(file);
    CHECK(second && second != first && CGImageGetWidth(second) == 12 && CGImageGetHeight(second) == 8);
    CGImageRelease(first); CGImageRelease(second);
    CHECK(WriteJPEG(replacement, 8, 12, 6));
    CGImageSourceRef rotated = CGImageSourceCreateWithURL((__bridge CFURLRef)replacement, NULL);
    CHECK(rotated);
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(rotated, 0, NULL));
    CHECK([properties[(__bridge NSString *)kCGImagePropertyOrientation] integerValue] == 6);
    CFRelease(rotated);
    CHECK(RenderCopyOpaqueJPEG(replacement) == NULL);
    CHECK([NSFileManager.defaultManager removeItemAtURL:temporary error:NULL]);
    puts("PASS exact source JPEG and opaque emission/diffuse PNG bytes/profile, native raster representation/dimensions, SceneKit source identity/sampler, weak last-owner and replacement, alpha/orientation rejection");
    return 0;
} }
