#pragma once
#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import "FinalHUD.h"
#import <Cocoa/Cocoa.h>
#import <MetalKit/MetalKit.h>
#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>

@class SceneKitRefresh;

/// One CAMetalLayer presents the world and HUD. SceneKit renders only frames
/// whose world needs its scene graph.
@interface DesktopFinalSurface : MTKView <MTKViewDelegate>
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device hudLibrary:(id<MTLLibrary>)library;
@property (nonatomic, readonly) SCNRenderer *worldRenderer;
@property (nonatomic, readonly) id<MTLCommandQueue> commandQueue;
@property (nonatomic, weak) SceneKitRefresh *refresh;
@property (nonatomic, strong) SKScene *hud;
@property (nonatomic, strong) id<FXPolygonHUD> polygonHUD;
@property (nonatomic, readonly) BOOL drawsTriangles;
/// The one frame owner updates viewport metrics and runs the normal simulation clock.
@property (nonatomic, copy) void (^advance)(NSTimeInterval time, CGSize points, CGSize pixels);
@property (nonatomic, copy) void (^didEncode)(NSTimeInterval time);
@end
#endif
