#pragma once
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
typedef NSColor LCColor;
typedef NSImage LCImage;
static inline LCImage *LCWrapImage(CGImageRef image) {
    return [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
}
#else
#import <UIKit/UIKit.h>
typedef UIColor LCColor;
typedef UIImage LCImage;
static inline LCImage *LCWrapImage(CGImageRef image) {
    return [UIImage imageWithCGImage:image];
}
#endif
