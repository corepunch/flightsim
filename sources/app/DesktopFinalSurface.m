#import "DesktopFinalSurface.h"
#if TARGET_OS_OSX
#import "FinalHUD.h"
#import <QuartzCore/QuartzCore.h>

@implementation DesktopFinalSurface {
    FXFinalHUD *_hudComposer;
}
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device hudLibrary:(id<MTLLibrary>)library mode:(FXHUDComposition)mode {
    if (!device || !(self=[super initWithFrame:frame device:device])) return nil;
    _hudComposer=[[FXFinalHUD alloc] initWithDevice:device library:library mode:mode];
    if(!_hudComposer)return nil;
    // The tile path creates a temporary raw-format view of this same drawable.
    self.framebufferOnly=(mode!=FXHUDCompositionTile);
    self.sampleCount=1;
    self.colorPixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    self.depthStencilPixelFormat=MTLPixelFormatDepth32Float;
    self.depthStencilStorageMode=MTLStorageModeMemoryless;
    CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    self.colorspace=srgb;CGColorSpaceRelease(srgb);
    _worldRenderer=[SCNRenderer rendererWithDevice:device options:nil];
    if(!_worldRenderer)return nil;_worldRenderer.playing=YES;
    self.preferredFramesPerSecond=60;
    self.paused=YES; // No concealed or duplicate frame loop during initialization.
    self.delegate=self;
    return self;
}
- (void)mtkView:(MTKView*)v drawableSizeWillChange:(CGSize)size {}
- (void)drawInMTKView:(MTKView*)v {@autoreleasepool {
    if(!_worldRenderer.scene || !self.window)return;
    const CGSize points=self.bounds.size;
    if(points.width<=0 || points.height<=0)return;
    MTLRenderPassDescriptor *worldPass=self.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable=self.currentDrawable;
    if(!worldPass||!drawable)return; // Minimized/inactive: don't advance gameplay.
    id<MTLTexture> output=drawable.texture;
    if(worldPass.colorAttachments[0].texture!=output || output.sampleCount!=1)return;
    CGSize pixels=CGSizeMake(output.width,output.height);
    NSTimeInterval time=CACurrentMediaTime();
    if(_advance)_advance(time,points,pixels);
    id<MTLCommandBuffer> cb=[_worldRenderer.commandQueue commandBuffer];
    cb.label=@"World, final HUD and present";
    worldPass.colorAttachments[0].storeAction=MTLStoreActionStore;
    worldPass.depthAttachment.storeAction=MTLStoreActionDontCare;
    if(self.qualifiesStockComposition && _worldRenderer.overlaySKScene!=_hud) _worldRenderer.overlaySKScene=_hud;
    [_worldRenderer renderAtTime:time viewport:(CGRect){.size=pixels} commandBuffer:cb passDescriptor:worldPass];
    if(!self.qualifiesStockComposition && _hud && ![_hudComposer encodeScene:_hud time:time buffer:cb target:output]){
        [cb commit];self.paused=YES;
        if(_presentationFailed)_presentationFailed(@"Unsupported final HUD drawable");return;
    }
    [cb presentDrawable:drawable]; [cb commit];if(_didEncode)_didEncode(time);
}}
@end
#endif
