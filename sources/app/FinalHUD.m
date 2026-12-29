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
    id<MTLTexture> _cropStencil, _fallbackColor;
    id<MTLRenderPipelineState> _fallbackPipeline;
    SKRenderer *_renderer;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library {
    if (!(self=[super init]) || !device || !library || library.device!=device ||
        ![device supportsFamily:MTLGPUFamilyApple4]) return nil;
    _device=device;
    _save=HUDPipeline(device,library,@"hudSave");
    _merge=HUDPipeline(device,library,@"hudMerge");
    MTLRenderPipelineDescriptor *fallback=[MTLRenderPipelineDescriptor new];
    fallback.vertexFunction=[library newFunctionWithName:@"hudFallbackVertex"];
    fallback.fragmentFunction=[library newFunctionWithName:@"hudFallbackFragment"];
    if (!fallback.vertexFunction || !fallback.fragmentFunction) return nil;
    MTLRenderPipelineColorAttachmentDescriptor *blend=fallback.colorAttachments[0];
    blend.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    blend.blendingEnabled=YES;
    blend.sourceRGBBlendFactor=MTLBlendFactorOne;
    blend.sourceAlphaBlendFactor=MTLBlendFactorOne;
    blend.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    blend.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    _fallbackPipeline=[device newRenderPipelineStateWithDescriptor:fallback error:NULL];
    _renderer=[SKRenderer rendererWithDevice:device];
    if (!_save || !_merge || !_fallbackPipeline || !_renderer) return nil;
    _renderer.ignoresSiblingOrder=NO;
    return self;
}
- (MTLRenderPassDescriptor *)overlayPass:(id<MTLTexture>)color {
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
    pass.colorAttachments[0].texture=color;
    pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.stencilAttachment.texture=_cropStencil;
    pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
    pass.stencilAttachment.clearStencil=0;
    return pass;
}
- (MTLRenderPassDescriptor *)prepareDrawable:(id<MTLTexture>)color {
    if (!color || color.device!=_device || color.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB ||
        color.sampleCount!=1 || color.textureType!=MTLTextureType2D || color.framebufferOnly) return nil;
    id<MTLTexture> raw=[color newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
    if (!raw || raw.parentTexture!=color) return nil;
    MTLRenderPassDescriptor *pass=[self overlayPass:raw];
    if (!pass) return nil;
    pass.tileWidth=HUDTileSide; pass.tileHeight=HUDTileSide;
    pass.threadgroupMemoryLength=HUDTileBytes;
    return pass;
}
- (void)drawScene:(SKScene *)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)buffer
          encoder:(id<MTLRenderCommandEncoder>)encoder pass:(MTLRenderPassDescriptor *)pass {
    id<MTLTexture> color=pass.colorAttachments[0].texture;
    if (_renderer.scene!=scene) _renderer.scene=scene;
    [_renderer updateAtTime:time];
    [_renderer renderWithViewport:CGRectMake(0,0,color.width,color.height)
             renderCommandEncoder:encoder renderPassDescriptor:pass commandQueue:buffer.commandQueue];
}
- (BOOL)encodeScene:(SKScene *)scene time:(NSTimeInterval)time
             buffer:(id<MTLCommandBuffer>)buffer pass:(MTLRenderPassDescriptor *)pass {
    if (!scene || !pass || !buffer || buffer.device!=_device) return NO;
    id<MTLRenderCommandEncoder> encoder=[buffer renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    encoder.label=@"HUD on final display color";
    // Save the display color in tile memory while SpriteKit paints the HUD.
    [encoder setRenderPipelineState:_save];
    [encoder setThreadgroupMemoryLength:HUDTileBytes offset:0 atIndex:0];
    const MTLSize tile=MTLSizeMake(HUDTileSide,HUDTileSide,1);
    [encoder dispatchThreadsPerTile:tile];
    [self drawScene:scene time:time buffer:buffer encoder:encoder pass:pass];
    [encoder setRenderPipelineState:_merge];
    [encoder dispatchThreadsPerTile:tile];
    [encoder endEncoding];
    return YES;
}
- (BOOL)encodeFallbackScene:(SKScene *)scene time:(NSTimeInterval)time
                      buffer:(id<MTLCommandBuffer>)buffer output:(id<MTLTexture>)output {
    if (!_fallbackColor || _fallbackColor.width!=output.width || _fallbackColor.height!=output.height) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                        width:output.width height:output.height mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        d.storageMode=MTLStorageModePrivate;
        _fallbackColor=[_device newTextureWithDescriptor:d];
        _fallbackColor.label=@"Offscreen HUD fallback color";
    }
    if (!_fallbackColor) return NO;
    MTLRenderPassDescriptor *hud=[self overlayPass:_fallbackColor];
    if (!hud) return NO;
    hud.colorAttachments[0].loadAction=MTLLoadActionClear;
    hud.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    id<MTLRenderCommandEncoder> encoder=[buffer renderCommandEncoderWithDescriptor:hud];
    if (!encoder) return NO;
    encoder.label=@"HUD in offscreen color";
    [self drawScene:scene time:time buffer:buffer encoder:encoder pass:hud];
    [encoder endEncoding];

    MTLRenderPassDescriptor *composite=[MTLRenderPassDescriptor renderPassDescriptor];
    composite.colorAttachments[0].texture=output;
    composite.colorAttachments[0].loadAction=MTLLoadActionLoad;
    composite.colorAttachments[0].storeAction=MTLStoreActionStore;
    encoder=[buffer renderCommandEncoderWithDescriptor:composite];
    if (!encoder) return NO;
    encoder.label=@"Composite offscreen HUD onto display";
    [encoder setRenderPipelineState:_fallbackPipeline];
    [encoder setFragmentTexture:_fallbackColor atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    return YES;
}
@end
#endif
