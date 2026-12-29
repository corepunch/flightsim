#import "TextureImages.h"
#import <ImageIO/ImageIO.h>
#import <Metal/Metal.h>
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#else
#import <UIKit/UIKit.h>
#endif
#import <sys/stat.h>

static CGImageRef DecodeTextureImage(NSURL *url, RenderTextureImageRecipe recipe) CF_RETURNS_RETAINED;
static CGImageRef DecodeTextureImage(NSURL *url, RenderTextureImageRecipe recipe) {
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,
                                                        (__bridge CFDictionaryRef)options);
    if (!source) return NULL;
    CGImageRef image = NULL;
    // Do not infer the texture recipe from its extension. A mislabeled or
    // rotated asset may need the existing platform image path instead.
    CFStringRef type = CGImageSourceGetType(source);
    BOOL jpeg = type && CFEqual(type, CFSTR("public.jpeg"));
    BOOL png = type && CFEqual(type, CFSTR("public.png"));
    BOOL supported = jpeg || (recipe == RenderTextureImageOpaqueColor && png);
    if (supported && CGImageSourceGetCount(source) == 1) {
        NSDictionary *metadata = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
        NSNumber *orientation = metadata[(__bridge NSString *)kCGImagePropertyOrientation];
        if (!orientation || orientation.integerValue == 1) {
            image = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)options);
            if (image) {
                CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
                CGColorSpaceRef space = CGImageGetColorSpace(image);
                if (!CGImageGetWidth(image) || !CGImageGetHeight(image) || !space ||
                    CGColorSpaceGetModel(space) != kCGColorSpaceModelRGB ||
                    (alpha != kCGImageAlphaNone && alpha != kCGImageAlphaNoneSkipFirst && alpha != kCGImageAlphaNoneSkipLast)) {
                    CGImageRelease(image);
                    image = NULL;
                }
            }
        }
    }
    CFRelease(source);
    return image;
}

CGImageRef RenderCopyTextureImage(NSURL *url, RenderTextureImageRecipe recipe) {
    if (recipe != RenderTextureImageOpaqueColor && recipe != RenderTextureImageOpaqueJPEG) return NULL;
    struct stat identity;
    if (!url.fileURL || stat(url.fileSystemRepresentation, &identity) != 0 || !S_ISREG(identity.st_mode)) return NULL;
    // This explicit source-color recipe shares immutable files across
    // material slots and devices. File identity + both timestamps
    // invalidate a replaced source without a process-lifetime image cache.
    NSArray *key = @[@(recipe), @(identity.st_dev), @(identity.st_ino), @(identity.st_size),
                     @(identity.st_mtimespec.tv_sec), @(identity.st_mtimespec.tv_nsec),
                     @(identity.st_ctimespec.tv_sec), @(identity.st_ctimespec.tv_nsec)];
    static NSMapTable<NSArray *, id> *images;
    static NSObject *lock;
    static NSUInteger insertions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [NSObject new];
        images = [NSMapTable strongToWeakObjectsMapTable];
    });
    @synchronized (lock) {
        id existing = [images objectForKey:key];
        if (existing) return CGImageRetain((__bridge CGImageRef)existing);
        CGImageRef image = DecodeTextureImage(url, recipe);
        if (!image) return NULL;
        // Weak-valued tables may retain obsolete keys until their next
        // rehash. Compact the index periodically, not the live textures.
        if (++insertions == 64) {
            NSMapTable *live = [NSMapTable strongToWeakObjectsMapTable];
            for (NSArray *registered in images) {
                id value = [images objectForKey:registered];
                if (value) [live setObject:value forKey:registered];
            }
            images = live;
            insertions = 0;
        }
        [images setObject:(__bridge id)image forKey:key];
        return image;
    }
}

CGImageRef RenderCopyOpaqueJPEG(NSURL *url) {
    return RenderCopyTextureImage(url, RenderTextureImageOpaqueJPEG);
}

RenderTextureRasterKind RenderTextureRasterRepresentation(id contents) {
    if (!contents) return RenderTextureRasterNone;
    if (CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) return RenderTextureRasterCGImage;
    if ([contents conformsToProtocol:@protocol(MTLTexture)]) return RenderTextureRasterMetal;
#if TARGET_OS_OSX
    if ([contents isKindOfClass:NSImage.class]) return RenderTextureRasterPlatformImage;
#else
    if ([contents isKindOfClass:UIImage.class]) return RenderTextureRasterPlatformImage;
#endif
    return RenderTextureRasterNone;
}

CGSize RenderTextureRasterPixelSize(id contents) {
    switch (RenderTextureRasterRepresentation(contents)) {
        case RenderTextureRasterCGImage: {
            CGImageRef image = (__bridge CGImageRef)contents;
            return CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));
        }
        case RenderTextureRasterMetal: {
            id<MTLTexture> texture = contents;
            return CGSizeMake(texture.width, texture.height);
        }
        case RenderTextureRasterPlatformImage: {
#if TARGET_OS_OSX
            NSImage *image = contents;
            // Actual bitmap dimensions, not the logical point size. Do not
            // draw a new snapshot merely to inspect a raster's dimensions.
            NSInteger width=0, height=0;
            for (NSImageRep *rep in image.representations) {
                if (rep.pixelsWide>0 && rep.pixelsHigh>0 &&
                    (double)rep.pixelsWide*rep.pixelsHigh>(double)width*height) {
                    width=rep.pixelsWide;height=rep.pixelsHigh;
                }
            }
            return CGSizeMake(width,height);
#else
            CGImageRef image = ((UIImage *)contents).CGImage;
            return image ? CGSizeMake(CGImageGetWidth(image),CGImageGetHeight(image)) : CGSizeZero;
#endif
        }
        case RenderTextureRasterNone: return CGSizeZero;
    }
    return CGSizeZero;
}
