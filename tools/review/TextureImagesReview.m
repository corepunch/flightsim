#import "../../sources/render/TextureImages.h"
#import <ImageIO/ImageIO.h>
#import <SceneKit/SceneKit.h>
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
        CGImageRef a = RenderCopyOpaqueJPEG(source);
        CGImageRef b = RenderCopyOpaqueJPEG(source);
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
        CGImageRef image = RenderCopyOpaqueJPEG(source);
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
    // Alpha PNG and missing resources never enter this opaque recipe.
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
    puts("PASS exact 1024x512 JPEG bytes/profile, SceneKit source identity and sampler, weak last-owner retirement, replacement identity, alpha/orientation rejection");
    return 0;
} }
