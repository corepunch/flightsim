#pragma once
#import <Metal/Metal.h>
#include <simd/simd.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

// The simple opaque/cutout/blended world pass deliberately does not own any
// material-specific programs. These typed values and bound textures are the
// fixed-function inputs. RGB is linear; fog is view-space distance in metres.
// A separately stored clear/reflector/depth/lighting policy is not a switch
// for synthesizing shader text. Dynamic/shadow/reflection passes need their
// own explicit renderer until independently qualified.
typedef struct {
    simd_float4x4 viewProjection, view;
    simd_float4 fogColor;
    simd_float4 fogRange; // start, end, exponent, enabled (0 or 1)
    simd_float4 effectPosition, effectColor; // one shared optional eye-space point light, radius in w
} WorldFixedFrame;
typedef struct {
    simd_float4x4 model;
    // Existing interleaved float source, offsets in floats. Optional channels
    // use UINT32_MAX and their neutral values. Vertex pulling avoids a new
    // shader/pipeline for each source layout, without requiring a second
    // vertex ABI or a repacked CPU array in this adapter.
    simd_uint4 layout; // stride, position XYZ, UV0, UV1 (optional)
    simd_uint4 channels; // RGBA offset (optional), normal XYZ offset (optional), reserved
    simd_float4 tint;
    simd_float4 values; // alpha cut (-1 disabled), emission scale, lightmap scale, reserved
    simd_float4 emissionAdd; // separate constant emitted radiance, not lightmapped
} WorldFixedDraw;
_Static_assert(sizeof(WorldFixedFrame)==192,"Fixed frame layout");
_Static_assert(sizeof(WorldFixedDraw)==144,"Fixed draw layout");

// Program/pipeline creation is explicit, never from material or draw calls.
// The caller loads one immutable library, creates this once per compatible
// render-target format, and owns the frame command encoder/resources.
@interface WorldFixedPass : NSObject
@property(nonatomic,readonly) NSUInteger pipelineCount;
- (nullable instancetype)initWithDevice:(id<MTLDevice>)device
                               library:(id<MTLLibrary>)library
                           colorFormat:(MTLPixelFormat)colorFormat
                           depthFormat:(MTLPixelFormat)depthFormat
                              blending:(BOOL)blending error:(NSError * _Nullable * _Nullable)error;
- (void)begin:(id<MTLRenderCommandEncoder>)encoder frame:(WorldFixedFrame)frame;
// Index/vertex ranges and texture residency are validated by the map loader.
// Nil texture stages bind a single neutral resource (white, white, black).
// Pass blend/depth policy is fixed. Caller orders transparent draws.
- (void)draw:(WorldFixedDraw)draw encoder:(id<MTLRenderCommandEncoder>)encoder
     vertices:(id<MTLBuffer>)vertices indices:(id<MTLBuffer>)indices
    indexType:(MTLIndexType)type indexCount:(NSUInteger)count
         base:(nullable id<MTLTexture>)base light:(nullable id<MTLTexture>)light
     emission:(nullable id<MTLTexture>)emission
  baseSampler:(id<MTLSamplerState>)baseSampler lightSampler:(id<MTLSamplerState>)lightSampler
 emissionSampler:(id<MTLSamplerState>)emissionSampler doubleSided:(BOOL)doubleSided;
@end

NS_ASSUME_NONNULL_END
