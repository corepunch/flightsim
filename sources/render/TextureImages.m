#import "TextureImages.h"
#import <ImageIO/ImageIO.h>
#import <sys/stat.h>

static CGImageRef DecodeOpaqueJPEG(NSURL *url) CF_RETURNS_RETAINED;
static CGImageRef DecodeOpaqueJPEG(NSURL *url) {
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,
                                                        (__bridge CFDictionaryRef)options);
    if (!source) return NULL;
    CGImageRef image = NULL;
    // Do not infer the texture recipe from its extension. A mislabeled or
    // rotated asset may need the existing platform image path instead.
    CFStringRef type = CGImageSourceGetType(source);
    if (type && CFEqual(type, CFSTR("public.jpeg")) && CGImageSourceGetCount(source) == 1) {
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

CGImageRef RenderCopyOpaqueJPEG(NSURL *url) {
    struct stat identity;
    if (!url.fileURL || stat(url.fileSystemRepresentation, &identity) != 0 || !S_ISREG(identity.st_mode)) return NULL;
    // This single explicit source-JPEG recipe shares the same immutable file
    // across material slots and devices. File identity + both timestamps
    // invalidate a replaced source without a process-lifetime image cache.
    NSArray *key = @[@(identity.st_dev), @(identity.st_ino), @(identity.st_size),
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
        CGImageRef image = DecodeOpaqueJPEG(url);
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
