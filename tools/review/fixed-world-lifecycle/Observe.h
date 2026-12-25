#pragma once
#import <Metal/Metal.h>

// Disposable diagnostic only. Hooks documented MTLDevice methods on the
// actual concrete device class. It cannot observe internal C++/private paths.
// Do not use in production or in physical/heap timing A/B samples.
void ObserveDeviceCreations(id<MTLDevice> device);
void ObserveReceipt(const char *point);
void ObserveSelfTest(id<MTLDevice> device);
