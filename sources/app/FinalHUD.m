#import "FinalHUD.h"
#if TARGET_OS_OSX
enum { HUDTileSide = 16, HUDTileBytes = HUDTileSide * HUDTileSide * 4 };

static id<MTLRenderPipelineState> HUDPipeline(id<MTLDevice> device, id<MTLLibrary> library, NSString *name) {
    id<MTLFunction> function=[library newFunctionWithName:name];
    if (!function) return nil;
    MTLTileRenderPipelineDescriptor *d=[MTLTileRenderPipelineDescriptor new];
    d.tileFunction=function;
    d.rasterSampleCount=1;
    d.threadgroupSizeMatchesTileSize=YES;
    d.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
    NSError *error=nil;
    id<MTLRenderPipelineState> pipeline=[device newRenderPipelineStateWithTileDescriptor:d
                      options:MTLPipelineOptionNone reflection:NULL error:&error];
    if (!pipeline) NSLog(@"Cannot create final HUD pipeline %@: %@",name,error);
    return pipeline;
}

@implementation FXFinalHUD {
    id<MTLDevice> _device;
    id<MTLRenderPipelineState> _save, _merge;
    id<MTLTexture> _cropStencil;
    SKRenderer *_renderer;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library {
    if (!(self=[super init]) || !device || !library || library.device!=device ||
        ![device supportsFamily:MTLGPUFamilyApple4]) return nil;
    _device=device;
    _save=HUDPipeline(device,library,@"hudSave");
    _merge=HUDPipeline(device,library,@"hudMerge");
    _renderer=[SKRenderer rendererWithDevice:device];
    if (!_save || !_merge || !_renderer) return nil;
    _renderer.ignoresSiblingOrder=NO;
    return self;
}
- (MTLRenderPassDescriptor *)prepareDrawable:(id<MTLTexture>)color {
    if (!color || color.device!=_device || color.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB ||
        color.sampleCount!=1 || color.textureType!=MTLTextureType2D || color.framebufferOnly) return nil;
    id<MTLTexture> raw=[color newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
    if (!raw || raw.parentTexture!=color) return nil;
    if (!_cropStencil || _cropStencil.width!=color.width || _cropStencil.height!=color.height) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatStencil8
                        width:color.width height:color.height mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget; d.storageMode=MTLStorageModeMemoryless;
        id<MTLTexture> stencil=[_device newTextureWithDescriptor:d];
        if (!stencil) return nil;
        stencil.label=@"HUD crop bits (tile memory only)";
        _cropStencil=stencil;
    }
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=raw;
    pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.stencilAttachment.texture=_cropStencil;
    pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
    pass.stencilAttachment.clearStencil=0;
    pass.tileWidth=HUDTileSide; pass.tileHeight=HUDTileSide;
    pass.threadgroupMemoryLength=HUDTileBytes;
    return pass;
}
- (BOOL)encodeScene:(SKScene *)scene time:(NSTimeInterval)time
             buffer:(id<MTLCommandBuffer>)buffer pass:(MTLRenderPassDescriptor *)pass {
    if (!scene || !pass || !buffer || buffer.device!=_device) return NO;
    id<MTLRenderCommandEncoder> encoder=[buffer renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    id<MTLTexture> color=pass.colorAttachments[0].texture;
    encoder.label=@"HUD on final display color";
    if (_renderer.scene!=scene) _renderer.scene=scene;
    [_renderer updateAtTime:time];
    // Load/store only the display color. Never attach the world's depth or
    // persist the UI stencil. Save one BGRA8 world pixel per tile thread.
    [encoder setRenderPipelineState:_save];
    [encoder setThreadgroupMemoryLength:HUDTileBytes offset:0 atIndex:0];
    const MTLSize tile=MTLSizeMake(HUDTileSide,HUDTileSide,1);
    [encoder dispatchThreadsPerTile:tile];
    [_renderer renderWithViewport:CGRectMake(0,0,color.width,color.height)
             renderCommandEncoder:encoder renderPassDescriptor:pass commandQueue:buffer.commandQueue];
    [encoder setRenderPipelineState:_merge];
    [encoder dispatchThreadsPerTile:tile];
    [encoder endEncoding];
    return YES;
}
@end
#endif
