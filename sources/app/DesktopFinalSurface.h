#pragma once
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import "FinalHUD.h"
#import <Cocoa/Cocoa.h>
#import <MetalKit/MetalKit.h>
#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>

/// Desktop on-screen frames using one public SCNRenderer and one CAMetalLayer.
/// The game still owns its scene, its single update clock, HUD tree and input.
@interface DesktopFinalSurface : MTKView <MTKViewDelegate>
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device hudLibrary:(id<MTLLibrary>)library mode:(FXHUDComposition)mode;
@property (nonatomic, readonly) SCNRenderer *worldRenderer;
@property (nonatomic, strong) SKScene *hud;
/// QA: stock SceneKit composition with exactly the same world presenter.
@property (nonatomic) BOOL qualifiesStockComposition;
/// Update metrics before SceneKit invokes its authoritative update delegate.
@property (nonatomic, copy) void (^advance)(NSTimeInterval time, CGSize points, CGSize pixels);
@property (nonatomic, copy) void (^didEncode)(NSTimeInterval time);
@property (nonatomic, copy) void (^presentationFailed)(NSString *reason);
@end
#endif