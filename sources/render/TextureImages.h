#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "ColorKTX.h"

NS_ASSUME_NONNULL_BEGIN

// Source color semantics are chosen by the material's slot, not the filename.
// A data/normal or translucent source is not an opaque RGB recipe. The
// provider returns NULL for unsupported source formats/alpha/orientation;
// callers retain their established fallback until that recipe is verified.
typedef NS_ENUM(NSUInteger, RenderTextureImageRecipe) {
    RenderTextureImageOpaqueColor, // upright single-image opaque RGB JPEG/PNG
    RenderTextureImageOpaqueJPEG,  // stricter JPEG-only source contract
};

// A renderer-owned, source-sized raster, not an AppKit/UIKit image or a GPU
// upload. No resize, color conversion, alpha remapping or orientation guess.
// SceneKit owns the consumer reference and existing sampler/mip state.
// This recipe is device independent; no device-bound object is cached here.
// The weak identity index does not keep abandoned materials or pixels alive.
CGImageRef _Nullable RenderCopyTextureImage(NSURL * _Nullable url, RenderTextureImageRecipe recipe) CF_RETURNS_RETAINED;

// Explicit narrow source contract retained for existing JPEG-only consumers.
CGImageRef _Nullable RenderCopyOpaqueJPEG(NSURL * _Nullable url) CF_RETURNS_RETAINED;

// The representation is independent of the material's role (diffuse,
// emission, normal, mask). Recognize supported raster objects, never infer
// texture semantics from arbitrary selectors such as 'size'.
typedef NS_ENUM(NSUInteger, RenderTextureRasterKind) {
    RenderTextureRasterNone,
    RenderTextureRasterCGImage,
    RenderTextureRasterMetal,
    RenderTextureRasterPlatformImage,
};
RenderTextureRasterKind RenderTextureRasterRepresentation(id _Nullable contents);
CGSize RenderTextureRasterPixelSize(id _Nullable contents);


// One immutable build mount on the actual rendering device. Nil means the
// caller must take its unchanged source-image path. Never pass data/normal
// maps, tiled/rescaled source variants, masked or translucent material slots.
@protocol MTLDevice, MTLTexture;
@interface RenderCookedColorLibrary : NSObject
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device sourceRoot:(NSURL *)sourceRoot cookedRoot:(NSURL *)cookedRoot;
- (BOOL)hasCandidateForOpaqueSRGB:(NSURL *)url;
- (BOOL)hasCandidate:(NSURL *)url role:(RenderColorRole)role;
- (nullable id<MTLTexture>)textureForURL:(NSURL *)url role:(RenderColorRole)role extent:(CGSize)extent;
- (nullable id<MTLTexture>)textureForOpaqueSRGB:(NSURL *)url;
@end

NS_ASSUME_NONNULL_END
