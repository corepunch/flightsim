#import "FinalHUD.h"
#if TARGET_OS_OSX
#import "Common.h"
#import <AppKit/AppKit.h>
#import <MetalKit/MetalKit.h>

_Static_assert(sizeof(FXHUDVertex)==16,"HUD vertex layout must match TriangleHUD.metal");
typedef struct { simd_float4 linear; simd_float2 offset; uint32_t color,mesh; } FXHUDDraw;
_Static_assert(sizeof(FXHUDDraw)==32,"HUD draw layout must match TriangleHUD.metal");
@implementation FXTriangleHUD {
    id<MTLDevice> _device;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _glyphs,_photo;
    __weak NSImage *_evidence;
    FXHUDCanvas *_canvas;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library {
    if(!device || !library || !(self=[super init]))return nil;
    _device=device;
    MTLRenderPipelineDescriptor *pipeline=[MTLRenderPipelineDescriptor new];
    pipeline.vertexFunction=[library newFunctionWithName:@"hudTriangleVertex"];
    pipeline.fragmentFunction=[library newFunctionWithName:@"hudTriangleFragment"];
    if(!pipeline.vertexFunction || !pipeline.fragmentFunction)return nil;
    MTLRenderPipelineColorAttachmentDescriptor *color=pipeline.colorAttachments[0];
    color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    color.blendingEnabled=YES;
    color.sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;
    color.sourceAlphaBlendFactor=MTLBlendFactorOne;
    color.destinationRGBBlendFactor=color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    NSError *error=nil;
    _pipeline=[device newRenderPipelineStateWithDescriptor:pipeline error:&error];
    if(!_pipeline){ NSLog(@"Triangle HUD pipeline failed: %@",error); return nil; }
    FXHUDGlyphs *font=[FXHUDGlyphs new];
    NSData *pixels=[font takePixels];
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:512 height:512 mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead;
    _glyphs=[device newTextureWithDescriptor:d];
    if(!_glyphs || pixels.length!=512*512)return nil;
    [_glyphs replaceRegion:MTLRegionMake2D(0,0,512,512) mipmapLevel:0 withBytes:pixels.bytes bytesPerRow:512];
    _canvas=[[FXHUDCanvas alloc] initWithGlyphs:font device:device];
    return self;
}
- (BOOL)encodeHUD:(id<FXPolygonHUD>)hud buffer:(id<MTLCommandBuffer>)buffer output:(id<MTLTexture>)output {
    CGSize size=hud.size;
    if(size.width<=0 || size.height<=0 || output.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB ||
       output.sampleCount!=1 || output.device!=_device || buffer.device!=_device)return NO;
    [_canvas beginFrame:size];
    [hud drawOn:_canvas];
    _vertexCount=_canvas.vertices.length/sizeof(FXHUDVertex);
    _batchCount=_canvas.runs.length/sizeof(FXHUDRun);
    if(!_batchCount)return YES;
    if(!_canvas.thumbnail){ _photo=nil; _evidence=nil; }
    else if(_evidence!=_canvas.thumbnail){
        CGImageRef image=[_canvas.thumbnail CGImageForProposedRect:NULL context:nil hints:nil];
        if(!image || CGImageGetWidth(image)>512 || CGImageGetHeight(image)>512)return NO;
        MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:_device];
        _photo=[loader newTextureWithCGImage:image options:@{MTKTextureLoaderOptionSRGB:@YES} error:nil];
        if(!_photo)return NO;
        _evidence=_canvas.thumbnail;
    }
    id<MTLBuffer> vertices=nil;
    if(_vertexCount){
        vertices=[_device newBufferWithBytes:_canvas.vertices.bytes length:_canvas.vertices.length options:MTLResourceStorageModeShared];
        if(!vertices)return NO;
    }
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=output;
    pass.colorAttachments[0].loadAction=MTLLoadActionLoad;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLRenderCommandEncoder> encoder=[buffer renderCommandEncoderWithDescriptor:pass];
    if(!encoder)return NO;
    encoder.label=@"HUD triangles";
    simd_float2 viewport={size.width,size.height};
    [encoder setRenderPipelineState:_pipeline];
    [encoder setVertexBytes:&viewport length:sizeof(viewport) atIndex:1];
    [encoder setFragmentTexture:_glyphs atIndex:0];
    [encoder setFragmentTexture:_photo?:_glyphs atIndex:1];
    const FXHUDRun *runs=_canvas.runs.bytes;
    for(NSUInteger i=0;i<_batchCount;i++){
        FXHUDRun run=runs[i];
        if(CGRectIsEmpty(run.clip))continue;
        CGFloat sx=output.width/size.width,sy=output.height/size.height;
        NSUInteger x=floor(CGRectGetMinX(run.clip)*sx),y=floor(CGRectGetMinY(run.clip)*sy);
        NSUInteger X=MIN(output.width,ceil(CGRectGetMaxX(run.clip)*sx));
        NSUInteger Y=MIN(output.height,ceil(CGRectGetMaxY(run.clip)*sy));
        if(X<=x || Y<=y)continue;
        CGAffineTransform t=run.transform;
        FXHUDDraw draw={{t.a,t.b,t.c,t.d},{t.tx,t.ty},run.color,run.mesh};
        if(run.mesh)_vertexCount+=run.count;
        [encoder setVertexBuffer:run.mesh?[_canvas meshForRun:run]:vertices offset:0 atIndex:0];
        [encoder setVertexBytes:&draw length:sizeof(draw) atIndex:2];
        [encoder setScissorRect:(MTLScissorRect){x,output.height-Y,X-x,Y-y}];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:run.start vertexCount:run.count];
    }
    [encoder endEncoding];
    return YES;
}
@end
#endif
