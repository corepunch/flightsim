#pragma once
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <Metal/Metal.h>
#import <SpriteKit/SpriteKit.h>

/// Desktop on-screen HUD. The caller owns the display drawable, its command
/// buffer, and present. The HUD owns no viewport-sized color or depth target.
@interface FXFinalHUD : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library;
/// Preflight before encoding the world. A nil pass requests ordinary SceneKit
/// HUD composition for this frame, including on an unsupported drawable/resize.
- (MTLRenderPassDescriptor *)prepareDrawable:(id<MTLTexture>)color;
/// NO is returned only *before* encoding any HUD operation. World pixels
/// are intact for same-frame stock recovery; simulation is never run twice.
- (BOOL)encodeScene:(SKScene *)scene time:(NSTimeInterval)time
             buffer:(id<MTLCommandBuffer>)buffer pass:(MTLRenderPassDescriptor *)pass;
@end
#endif
