#import "FinalHUD.h"
#if TARGET_OS_OSX
#import <SpriteKit/SpriteKit.h>
#import <Metal/Metal.h>
static id<MTLRenderPipelineState> HUDTilePSO(id<MTLDevice>d,id<MTLLibrary>lib,NSString *fn){
 NSError *e=nil;MTLTileRenderPipelineDescriptor *desc=[MTLTileRenderPipelineDescriptor new];
 desc.tileFunction=[lib newFunctionWithName:fn];desc.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
 desc.rasterSampleCount=1;desc.threadgroupSizeMatchesTileSize=YES;
 id<MTLRenderPipelineState> p=[d newRenderPipelineStateWithTileDescriptor:desc options:0 reflection:NULL error:&e];if(!p)NSLog(@"%@",e);return p;
}


static id<MTLRenderPipelineState> HUDLayerPipeline(id<MTLDevice>d,id<MTLLibrary>lib) {
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:@"hudScreenTriangle"];p.fragmentFunction=[lib newFunctionWithName:@"hudLinearLayer"];
    if(!p.vertexFunction||!p.fragmentFunction)return nil;
    MTLRenderPipelineColorAttachmentDescriptor *a=p.colorAttachments[0]; a.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    a.blendingEnabled=YES; a.sourceRGBBlendFactor=MTLBlendFactorOne; a.sourceAlphaBlendFactor=MTLBlendFactorOne;
    a.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha; a.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    NSError *err=nil; id<MTLRenderPipelineState> state=[d newRenderPipelineStateWithDescriptor:p error:&err]; if(!state)NSLog(@"Final HUD: %@",err); return state;
}
@implementation FXFinalHUD {
    id<MTLRenderPipelineState> _save,_restore,_compose;
    id<MTLTexture> _layer,_cropStencil;
    SKRenderer *_renderer;
}
-(instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)lib mode:(FXHUDComposition)mode {
    if(!(self=[super init])||!lib||lib.device!=device)return nil;
    if(mode==FXHUDCompositionTile) {
        if(![device supportsFamily:MTLGPUFamilyApple4])return nil;
        _save=HUDTilePSO(device,lib,@"hudSave"); _restore=HUDTilePSO(device,lib,@"hudMerge");
        if(!_save||!_restore)return nil;
    } else {
        _compose=HUDLayerPipeline(device,lib); if(!_compose)return nil;
    }
    _renderer=[SKRenderer rendererWithDevice:device];_renderer.ignoresSiblingOrder=NO;return _renderer?self:nil;
}
-(BOOL)encodeScene:(SKScene*)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)cb target:(id<MTLTexture>)color {
    if(!scene||color.device!=cb.device||color.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB||color.sampleCount!=1)return NO;
    if(_renderer.scene!=scene)_renderer.scene=scene; [_renderer updateAtTime:time];
    const CGRect bounds=CGRectMake(0,0,color.width,color.height);
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    // SpriteKit can implement existing crop nodes with stencil. The HUD has no
    // depth history, and this pass never samples, loads or stores prior stencil.
    // Tile memory only; never silently allocate a stand-alone persistent depth/stencil.
    if(![cb.device supportsFamily:MTLGPUFamilyApple4])return NO;
    if(!_cropStencil || _cropStencil.width!=color.width || _cropStencil.height!=color.height) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatStencil8 width:color.width height:color.height mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget; d.storageMode=MTLStorageModeMemoryless;
        _cropStencil=[cb.device newTextureWithDescriptor:d];if(!_cropStencil)return NO;
        _cropStencil.label=@"Native HUD crop bits (transient tile memory only)";
    }
    pass.stencilAttachment.texture=_cropStencil;pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.stencilAttachment.clearStencil=0;pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
    if(_save) {
        id<MTLTexture> raw=[color newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
        if(!raw||raw.parentTexture!=color)return NO;
        pass.colorAttachments[0].texture=raw;pass.colorAttachments[0].loadAction=MTLLoadActionLoad;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        pass.tileWidth=16;pass.tileHeight=16;pass.threadgroupMemoryLength=1024;
        id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];if(!e)return NO;
        e.label=@"Native HUD on final drawable";
        [e setRenderPipelineState:_save];[e setThreadgroupMemoryLength:1024 offset:0 atIndex:0];[e dispatchThreadsPerTile:MTLSizeMake(16,16,1)];
        [_renderer renderWithViewport:bounds renderCommandEncoder:e renderPassDescriptor:pass commandQueue:cb.commandQueue];
        [e setRenderPipelineState:_restore];[e dispatchThreadsPerTile:MTLSizeMake(16,16,1)];[e endEncoding];
        return YES;
    }
    if(!_layer||_layer.width!=color.width||_layer.height!=color.height) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:color.width height:color.height mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;d.storageMode=MTLStorageModePrivate;
        _layer=[cb.device newTextureWithDescriptor:d];if(!_layer)return NO;
        _layer.label=@"HUD display colors (no depth or stencil)";
    }
    pass.colorAttachments[0].texture=_layer; pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore; pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    [_renderer renderWithViewport:bounds commandBuffer:cb renderPassDescriptor:pass];
    MTLRenderPassDescriptor *final=[MTLRenderPassDescriptor renderPassDescriptor];final.colorAttachments[0].texture=color;
    final.colorAttachments[0].loadAction=MTLLoadActionLoad;final.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:final]; if(!e)return NO;
    [e setRenderPipelineState:_compose]; [e setFragmentTexture:_layer atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[e endEncoding];return YES;
}
@end
#endif