#pragma once
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <Metal/Metal.h>
#import <SpriteKit/SpriteKit.h>

/// Render one SpriteKit scene after world color is complete, before presenting
/// that same command buffer. The world depth and stencil are never attached.
typedef NS_ENUM(NSUInteger, FXHUDComposition) { FXHUDCompositionLayer, FXHUDCompositionTile };
@interface FXFinalHUD : NSObject
-(instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library mode:(FXHUDComposition)mode;
-(BOOL)encodeScene:(SKScene*)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)buffer target:(id<MTLTexture>)color;
@end
#endif
