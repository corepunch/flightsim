#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// A renderer-owned, source-sized diffuse raster, not an AppKit/UIKit image
// or a GPU upload. Decode the actual JPEG without resize, color conversion,
// alpha remapping or orientation assumptions. SceneKit owns the consumer's
// retained reference and applies the material's existing sampler/mip state.
// This recipe is device independent; unlike an MTLTexture no device-bound
// object is cached here. The weak identity index does not keep abandoned
// scene materials or their pixels alive. Unsupported input returns NULL.
CGImageRef _Nullable RenderCopyOpaqueJPEG(NSURL * _Nullable url) CF_RETURNS_RETAINED;

NS_ASSUME_NONNULL_END
