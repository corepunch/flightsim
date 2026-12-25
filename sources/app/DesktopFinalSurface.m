#import "DesktopFinalSurface.h"
#if TARGET_OS_OSX
#import "FinalHUD.h"
#import <QuartzCore/QuartzCore.h>

@implementation DesktopFinalSurface {
    FXFinalHUD *_composer;
}
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device hudLibrary:(id<MTLLibrary>)library {
    if (!device || !(self=[super initWithFrame:frame device:device])) return nil;
    _composer=[[FXFinalHUD alloc] initWithDevice:device library:library];
    if (!_composer) return nil; // App uses the original SCNView, before creating game state.
    self.framebufferOnly=NO; // Only the final display drawable needs a BGRA8 byte-view alias.
    self.sampleCount=1;
    self.colorPixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    self.depthStencilPixelFormat=MTLPixelFormatDepth32Float;
    self.depthStencilStorageMode=MTLStorageModeMemoryless;
    CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    self.colorspace=srgb; CGColorSpaceRelease(srgb);
    _worldRenderer=[SCNRenderer rendererWithDevice:device options:nil];
    if (!_worldRenderer) return nil;
    _worldRenderer.playing=YES;
    self.preferredFramesPerSecond=60;
    self.paused=YES; // Host attaches its existing scene and callbacks before starting.
    self.delegate=self;
    return self;
}

- (void)useStockHUD {
    // Keep the *same* renderer, scene, camera, receiver, game and display loop.
    // In particular, resizing cannot restart the game or drop the current HUD.
    if (_composer) NSLog(@"Final HUD unavailable on this drawable; using SceneKit composition.");
    _composer=nil;
    _worldRenderer.overlaySKScene=_hud;
}
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}
- (void)drawInMTKView:(MTKView *)view { @autoreleasepool {
    if (!_worldRenderer.scene || !self.window) return;
    const CGSize points=self.bounds.size;
    if (points.width<=0 || points.height<=0) return;
    MTLRenderPassDescriptor *world=self.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable=self.currentDrawable;
    if (!world || !drawable) return; // Hidden/minimized: no simulation tick without a destination.
    id<MTLTexture> output=drawable.texture;
    if (world.colorAttachments[0].texture!=output || output.sampleCount!=1) return;
    id<MTLCommandBuffer> cb=[_worldRenderer.commandQueue commandBuffer];
    if (!cb) return;
    cb.label=@"World, HUD and present";
    const CGRect bounds=CGRectMake(0,0,output.width,output.height);
    const NSTimeInterval time=CACurrentMediaTime();
    if (_advance) _advance(time,points,bounds.size);
    MTLRenderPassDescriptor *hud=nil;
    if (_composer && _hud) {
        hud=[_composer prepareDrawable:output];
        if (!hud) [self useStockHUD];
    }
    if (!_composer && _worldRenderer.overlaySKScene!=_hud) _worldRenderer.overlaySKScene=_hud;
    world.colorAttachments[0].storeAction=MTLStoreActionStore;
    world.depthAttachment.storeAction=MTLStoreActionDontCare;
    [_worldRenderer renderAtTime:time viewport:bounds commandBuffer:cb passDescriptor:world];
    if (hud && ![_composer encodeScene:_hud time:time buffer:cb pass:hud]) {
        // Only a late failure to obtain the Metal encoder can reach here. No HUD
        // draw was encoded. Recover this one display frame at the SAME timestamp;
        // the normal simulation delegate is not called again. All future frames use stock.
        [self useStockHUD];
        world.colorAttachments[0].loadAction=MTLLoadActionClear;
        if (world.depthAttachment.texture) world.depthAttachment.loadAction=MTLLoadActionClear;
        [_worldRenderer renderAtTime:time viewport:bounds commandBuffer:cb passDescriptor:world];
    }
    [cb presentDrawable:drawable];
    [cb commit];
    if (_didEncode) _didEncode(time);
}}
@end
#endif
