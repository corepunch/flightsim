#import "WorldFixed.h"

static id<MTLTexture> Neutral(id<MTLDevice> device,uint8_t rgb) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                  width:1 height:1 mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> t=[device newTextureWithDescriptor:d];
    uint8_t bytes[]={rgb,rgb,rgb,255};
    [t replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:bytes bytesPerRow:4];
    return t;
}
@implementation WorldFixedPass {
    id<MTLRenderPipelineState> _pipeline;
    id<MTLDepthStencilState> _depth;
    id<MTLTexture> _white,_black;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library
                   colorFormat:(MTLPixelFormat)colorFormat depthFormat:(MTLPixelFormat)depthFormat
                      blending:(BOOL)blending error:(NSError **)error {
    if (!(self=[super init])) return nil;
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.label=blending?@"Fixed world blended":@"Fixed world opaque/cutout";
    d.vertexFunction=[library newFunctionWithName:@"worldFixedVertex"];
    d.fragmentFunction=[library newFunctionWithName:@"worldFixedPixel"];
    if (!d.vertexFunction || !d.fragmentFunction) {
        if(error)*error=[NSError errorWithDomain:@"WorldFixed" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Missing immutable fixed-world program"}];
        return nil;
    }
    // Different blend/depth-write state genuinely requires another pipeline.
    // Material tint, cutout threshold, fog, sampler, vertex-layout and baked
    // lighting data do not enter this descriptor.
    d.colorAttachments[0].pixelFormat=colorFormat;
    if(blending){
        d.colorAttachments[0].blendingEnabled=YES;
        d.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
        d.colorAttachments[0].destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
        d.colorAttachments[0].sourceAlphaBlendFactor=MTLBlendFactorOne;
        d.colorAttachments[0].destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    }
    d.depthAttachmentPixelFormat=depthFormat;
    _pipeline=[device newRenderPipelineStateWithDescriptor:d error:error];
    MTLDepthStencilDescriptor *depth=[MTLDepthStencilDescriptor new];
    depth.depthCompareFunction=MTLCompareFunctionLessEqual;depth.depthWriteEnabled=!blending;
    _depth=[device newDepthStencilStateWithDescriptor:depth];
    _white=Neutral(device,255);_black=Neutral(device,0);
    if (!_pipeline || !_depth || !_white || !_black) return nil;
    return self;
}
- (NSUInteger)pipelineCount {return _pipeline?1:0;}
- (void)begin:(id<MTLRenderCommandEncoder>)encoder frame:(WorldFixedFrame)frame {
    [encoder setRenderPipelineState:_pipeline];
    [encoder setDepthStencilState:_depth];
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    [encoder setVertexBytes:&frame length:sizeof(frame) atIndex:1];
    [encoder setFragmentBytes:&frame length:sizeof(frame) atIndex:1];
}
- (void)draw:(WorldFixedDraw)draw encoder:(id<MTLRenderCommandEncoder>)encoder
     vertices:(id<MTLBuffer>)vertices indices:(id<MTLBuffer>)indices
    indexType:(MTLIndexType)type indexCount:(NSUInteger)count base:(id<MTLTexture>)base
        light:(id<MTLTexture>)light emission:(id<MTLTexture>)emission
  baseSampler:(id<MTLSamplerState>)baseSampler lightSampler:(id<MTLSamplerState>)lightSampler
 emissionSampler:(id<MTLSamplerState>)emissionSampler doubleSided:(BOOL)doubleSided {
    [encoder setCullMode:doubleSided?MTLCullModeNone:MTLCullModeBack];
    [encoder setVertexBuffer:vertices offset:0 atIndex:0];
    [encoder setVertexBytes:&draw length:sizeof(draw) atIndex:2];
    [encoder setFragmentBytes:&draw length:sizeof(draw) atIndex:2];
    [encoder setFragmentTexture:base?:_white atIndex:0];
    [encoder setFragmentTexture:light?:_white atIndex:1];
    [encoder setFragmentTexture:emission?:_black atIndex:2];
    [encoder setFragmentSamplerState:baseSampler atIndex:0];
    [encoder setFragmentSamplerState:lightSampler atIndex:1];
    [encoder setFragmentSamplerState:emissionSampler atIndex:2];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:count indexType:type indexBuffer:indices indexBufferOffset:0];
}
@end
