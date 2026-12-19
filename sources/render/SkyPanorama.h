#pragma once

#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <string.h>

// SceneKit expects a 2:1 panorama. Store the sky from zenith to horizon
// once and reflect its rows for directions below the horizon at load time.
static inline CGImageRef _Nullable SkyPanoramaCreate(CGImageRef _Nonnull upper) CF_RETURNS_RETAINED {
    size_t width = CGImageGetWidth(upper), rows = CGImageGetHeight(upper);
    if (width != 4 * rows) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, rows * 2, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    CGContextDrawImage(context, CGRectMake(0, rows, width, rows), upper);
    unsigned char *pixels = CGBitmapContextGetData(context);
    size_t stride = CGBitmapContextGetBytesPerRow(context);
    for (size_t y = 0; y < rows; y++) {
        memcpy(pixels + (2 * rows - 1 - y) * stride, pixels + y * stride, stride);
    }
    CGImageRef result = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return result;
}

static inline CGImageRef _Nullable SkyPanoramaCreateFromURL(CFURLRef _Nonnull url) CF_RETURNS_RETAINED {
    CGImageSourceRef source = CGImageSourceCreateWithURL(url, NULL);
    if (!source) return NULL;
    CGImageRef upper = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!upper) return NULL;
    CGImageRef result = SkyPanoramaCreate(upper);
    CGImageRelease(upper);
    return result;
}
