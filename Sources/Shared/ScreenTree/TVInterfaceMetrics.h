#pragma once
#include <TargetConditionals.h>
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>

#if TARGET_OS_TV
// Keep the game interface a consistent fraction of the TV at every output resolution.
static inline CGFloat TVInterfaceScale(CGSize size) { return fmax(1.0, size.height / 600.0); }
static inline CGSize TVInterfaceSize(CGSize size) {
    CGFloat scale = TVInterfaceScale(size);
    return CGSizeMake(size.width / scale, size.height / scale);
}
#endif
