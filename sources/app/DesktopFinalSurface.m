#import "DesktopFinalSurface.h"
#if TARGET_OS_OSX
#import "FinalHUD.h"
#import "Render.h"
#import "../world/World.h"
#import <QuartzCore/QuartzCore.h>

@implementation DesktopFinalSurface {
    FXFinalHUD *_composer;
    FXTriangleHUD *_triangles;
    SCNRenderer *_worldRenderer;
    id<MTLCommandQueue> _commandQueue;
    BOOL _offscreenHUD;
}
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device hudLibrary:(id<MTLLibrary>)library {
    if (!device || !(self=[super initWithFrame:frame device:device])) return nil;
    _drawsTriangles=[library.functionNames containsObject:@"hudTriangleVertex"];
    if (_drawsTriangles) _triangles=[[FXTriangleHUD alloc] initWithDevice:device library:library];
    else _composer=[[FXFinalHUD alloc] initWithDevice:device library:library];
    if (!_triangles && !_composer) return nil;
    self.framebufferOnly=_drawsTriangles;
    self.sampleCount=1;
    self.colorPixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    self.depthStencilPixelFormat=MTLPixelFormatDepth32Float;
    self.depthStencilStorageMode=[device supportsFamily:MTLGPUFamilyApple1] ? MTLStorageModeMemoryless : MTLStorageModePrivate;
    CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    self.colorspace=srgb; CGColorSpaceRelease(srgb);
    self.preferredFramesPerSecond=60;
    self.paused=YES; // Host attaches its existing scene and callbacks before starting.
    self.delegate=self;
    return self;
}

- (SCNRenderer *)worldRenderer {
    if (!_worldRenderer) {
        _worldRenderer=[SCNRenderer rendererWithDevice:self.device options:nil];
        _worldRenderer.playing=YES;
    }
    return _worldRenderer;
}

- (id<MTLCommandQueue>)commandQueue {
    if (!_commandQueue) _commandQueue=_worldRenderer.commandQueue ?: [self.device newCommandQueue];
    return _commandQueue;
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}
- (void)drawInMTKView:(MTKView *)view { @autoreleasepool {
    SceneKitRefresh *refresh=_refresh;
    if (!refresh || !self.window) return;
    const CGSize points=self.bounds.size;
    if (points.width<=0 || points.height<=0) return;
    MTLRenderPassDescriptor *world=self.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable=self.currentDrawable;
    if (!world || !drawable) return; // Hidden/minimized: no simulation tick without a destination.
    id<MTLTexture> output=drawable.texture;
    if (world.colorAttachments[0].texture!=output || output.sampleCount!=1) return;
    id<MTLCommandBuffer> cb=[_commandQueue commandBuffer];
    if (!cb) return;
    cb.label=@"World, HUD and present";
    const CGRect bounds=CGRectMake(0,0,output.width,output.height);
    const NSTimeInterval time=CACurrentMediaTime();
    if (_advance) _advance(time,points,bounds.size);
    WorldScene *worldScene=refresh.worldScene;
    SCNRenderer *renderer=nil;
    if (worldScene.rendersCompleteFrame) {
        _worldRenderer=nil;
    } else {
        [worldScene prepareSceneGraph];
        renderer=self.worldRenderer;
        if (!renderer) return;
        if (renderer.scene!=refresh.scene) renderer.scene=refresh.scene;
        if (renderer.pointOfView!=refresh.cameraNode) renderer.pointOfView=refresh.cameraNode;
        if (renderer.usesReverseZ!=worldScene.supportsWorldPass) renderer.usesReverseZ=worldScene.supportsWorldPass;
    }
    MTLRenderPassDescriptor *hud=nil;
    if (_hud && !_offscreenHUD) hud=[_composer prepareDrawable:output];
    world.colorAttachments[0].storeAction=MTLStoreActionStore;
    world.depthAttachment.storeAction=MTLStoreActionDontCare;
    [worldScene renderAtTime:time renderer:renderer bounds:bounds commands:cb pass:world];
    if (_triangles && ![_triangles encodeHUD:_polygonHUD buffer:cb output:output]) {
        NSLog(@"Failed to encode triangle HUD");
    }
    if (_hud && (!hud || ![_composer encodeScene:_hud time:time buffer:cb pass:hud])) {
        // Keep the existing SKRenderer and HUD on fallback. Sharing a live
        // shape node with SceneKit's overlay renderer can stall SpriteKit.
        if (![_composer encodeFallbackScene:_hud time:time buffer:cb output:output]) {
            // Retire any commands already encoded. If the direct path was
            // active, let the next drawable try it again.
            [cb commit];
            return;
        }
        if (!_offscreenHUD) NSLog(@"Direct HUD unavailable; using offscreen HUD composition.");
        _offscreenHUD=YES;
    }
    [cb presentDrawable:drawable];
    [cb commit];
    if (_didEncode) _didEncode(time);
}}
@end
#endif
