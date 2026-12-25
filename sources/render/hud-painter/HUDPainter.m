#import "HUDPainter.h"

@implementation HUDPacket {
@package
    HUDCanvas _canvas;
    NSData *_quads,*_batches;
    NSArray<id<MTLTexture>> *_textures;
}
+ (instancetype)packetFromList:(const HUDList *)l textures:(NSArray<id<MTLTexture>> *)textures {
    if (!l||l->invalid||!l->quads||!l->batches||l->quadCount>l->quadLimit||l->batchCount>l->batchLimit) return nil;
    NSUInteger consumed=0;
    for(uint32_t i=0;i<l->batchCount;i++){
        HUDBatch b=l->batches[i];
        if(b.first!=consumed||!b.count||b.count>l->quadCount-consumed||
            (b.state.kind!=HUDSolid && b.texture>=textures.count)) return nil;
        consumed+=b.count;
    }
    if(consumed!=l->quadCount)return nil;
    HUDPacket *p=[self new];p->_canvas=l->canvas;
    p->_quads=[NSData dataWithBytes:l->quads length:sizeof(HUDQuad)*l->quadCount];
    p->_batches=[NSData dataWithBytes:l->batches length:sizeof(HUDBatch)*l->batchCount];
    p->_textures=[textures copy];return p;
}
@end

@implementation HUDPainter {
    id<MTLDevice> _device;
    id<MTLFunction> _vertex,_fragment;
    id<MTLDepthStencilState> _readOnlyDepth;
    id<MTLTexture> _white;
    NSMutableDictionary<NSNumber *,id<MTLRenderPipelineState>> *_pipelines;
}
- (instancetype)initWithDevice:(id<MTLDevice>)d compiledLibrary:(id<MTLLibrary>)library {
    if(!(self=[super init])||!d||d!=library.device)return nil;
    _device=d; _vertex=[library newFunctionWithName:@"hudVertex"];_fragment=[library newFunctionWithName:@"hudFragment"];
    _pipelines=[NSMutableDictionary dictionary];
    MTLDepthStencilDescriptor *depth=[MTLDepthStencilDescriptor new];depth.depthCompareFunction=MTLCompareFunctionAlways;
    depth.depthWriteEnabled=NO;_readOnlyDepth=[d newDepthStencilStateWithDescriptor:depth];
    MTLTextureDescriptor *t=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:1 height:1 mipmapped:NO];
    t.usage=MTLTextureUsageShaderRead;_white=[d newTextureWithDescriptor:t];uint8_t one=255;
    [_white replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&one bytesPerRow:1];
    return _vertex&&_fragment&&_readOnlyDepth&&_white?self:nil;
}
- (id<MTLRenderPipelineState>)pipeline:(MTLPixelFormat)format error:(NSError **)error {
    id<MTLRenderPipelineState> p=_pipelines[@(format)];if(p)return p;
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];d.label=@"HUD/over-final-color";
    d.vertexFunction=_vertex;d.fragmentFunction=_fragment;
    MTLRenderPipelineColorAttachmentDescriptor *a=d.colorAttachments[0];a.pixelFormat=format;
    a.blendingEnabled=YES;a.sourceRGBBlendFactor=a.sourceAlphaBlendFactor=MTLBlendFactorOne;
    a.destinationRGBBlendFactor=a.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    p=[_device newRenderPipelineStateWithDescriptor:d error:error];if(p)_pipelines[@(format)]=p;return p;
}
- (BOOL)encodePacket:(HUDPacket *)p intoColor:(id<MTLTexture>)color commandBuffer:(id<MTLCommandBuffer>)cb error:(NSError **)error {
    if(!p||color.device!=_device||cb.commandQueue.device!=_device||color.textureType!=MTLTextureType2D||
       color.sampleCount!=1||color.storageMode==MTLStorageModeMemoryless||
       (color.usage!=MTLTextureUsageUnknown&&!(color.usage&MTLTextureUsageRenderTarget)))return NO;
    if(fabs((double)color.width-(double)color.height*p->_canvas.width/p->_canvas.height)>1.0)return NO;
    if(!p->_quads.length)return YES;
    for(id<MTLTexture> t in p->_textures)if(t.device!=_device||t.textureType!=MTLTextureType2D||
        (t.usage!=MTLTextureUsageUnknown&&!(t.usage&MTLTextureUsageShaderRead)))return NO;
    id<MTLRenderPipelineState> pipeline=[self pipeline:color.pixelFormat error:error];if(!pipeline)return NO;
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=color;pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore; // intentionally no depth or stencil attachment
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];if(!e)return NO;
    e.label=@"HUD on final color (no depth or stencil)";[e setRenderPipelineState:pipeline];[e setDepthStencilState:_readOnlyDepth];
    [e setViewport:(MTLViewport){0,0,color.width,color.height,0,1}];[e setCullMode:MTLCullModeNone];
    [e setVertexBytes:&p->_canvas length:sizeof(HUDCanvas) atIndex:HUDProjection];
    const HUDQuad *q=p->_quads.bytes;const HUDBatch *batches=p->_batches.bytes;
    for(NSUInteger i=0;i<p->_batches.length/sizeof(HUDBatch);i++){
        const HUDBatch *b=batches+i;[e setFragmentBytes:&b->state length:sizeof(HUDState) atIndex:HUDPaintState];
        [e setFragmentTexture:b->state.kind==HUDSolid?_white:p->_textures[b->texture] atIndex:HUDAtlas];
        // Encoder copies small inline packets. No per-draw MTLBuffer and no CPU
        // writes into an in-flight allocation. Stay below Metal's 4 KiB limit.
        for(uint32_t n=0;n<b->count;){uint32_t run=MIN(b->count-n,4096/sizeof(*q));
            [e setVertexBytes:q+b->first+n length:run*sizeof(*q) atIndex:HUDInstances];
            [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:run];n+=run;}
    }
    [e endEncoding];return YES;
}
@end
