#pragma once
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <Metal/Metal.h>
#import <SpriteKit/SpriteKit.h>

/// Desktop on-screen HUD. The caller owns the display drawable, its command
/// buffer, and present. The HUD owns no viewport-sized color or depth target.
@interface FXFinalHUD : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library;
/// Preflight before encoding the world. A nil pass requests offscreen
/// HUD composition for this frame, including on an unsupported drawable/resize.
- (MTLRenderPassDescriptor *)prepareDrawable:(id<MTLTexture>)color;
/// NO is returned only *before* encoding any HUD operation. World pixels
/// are intact for same-frame offscreen recovery; simulation is never run twice.
- (BOOL)encodeScene:(SKScene *)scene time:(NSTimeInterval)time
             buffer:(id<MTLCommandBuffer>)buffer pass:(MTLRenderPassDescriptor *)pass;
- (BOOL)encodeFallbackScene:(SKScene *)scene time:(NSTimeInterval)time
                      buffer:(id<MTLCommandBuffer>)buffer output:(id<MTLTexture>)output;
@end
#endif

#if TARGET_OS_OSX
@protocol FXPolygonHUD;
@interface FXTriangleHUD : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library;
- (BOOL)encodeHUD:(id<FXPolygonHUD>)hud buffer:(id<MTLCommandBuffer>)buffer output:(id<MTLTexture>)output;
@property(nonatomic,readonly) NSUInteger vertexCount, batchCount;
@end
#endif
