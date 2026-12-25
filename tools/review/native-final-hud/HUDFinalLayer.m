#import <SpriteKit/SpriteKit.h>
#import <Metal/Metal.h>
static NSString *const HudMSL = @"#include <metal_stdlib>\nusing namespace metal;\n"
@"vertex float4 hudV(uint i[[vertex_id]]){float2 p=float2((i<<1)&2,i&2);return float4(p*2.-1.,0.,1.);}\n"
@"float4 tolinear(float4 v){return select(v/12.92,pow((v+.055)/1.055,float4(2.4)),v>float4(.04045));}\n"
@"struct Out {float4 pixel[[color(1)]];};fragment Out hudT(float4 layer[[color(0)]]){return {tolinear(layer)};}\n"
@"fragment float4 hudS(float4 p[[position]], texture2d<float,access::read> layer[[texture(0)]],constant uint2 &origin[[buffer(0)]]){return tolinear(layer.read(uint2(p.xy)-origin));}\n";
static id<MTLRenderPipelineState> HUDPipeline(id<MTLDevice>d,BOOL tile){
    NSError *err=nil;id<MTLLibrary> lib=[d newLibraryWithSource:HudMSL options:nil error:&err];if(!lib){NSLog(@"%@",err);return nil;}
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];p.vertexFunction=[lib newFunctionWithName:@"hudV"];
    p.fragmentFunction=[lib newFunctionWithName:tile?@"hudT":@"hudS"];NSUInteger i=tile?1:0;
    if(tile){p.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;p.colorAttachments[0].writeMask=MTLColorWriteMaskNone;}
    MTLRenderPipelineColorAttachmentDescriptor *a=p.colorAttachments[i];a.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    a.blendingEnabled=YES;a.sourceRGBBlendFactor=MTLBlendFactorOne;a.destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    a.sourceAlphaBlendFactor=MTLBlendFactorOne;a.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    id<MTLRenderPipelineState>s=[d newRenderPipelineStateWithDescriptor:p error:&err];if(!s)NSLog(@"%@",err);return s;
}

@interface FXHUDLayerComposer : NSObject
-(instancetype)initWithDevice:(id<MTLDevice>)device;
-(BOOL)encodeHUD:(SKScene*)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)cb target:(id<MTLTexture>)color;
@end
@implementation FXHUDLayerComposer {
    SKRenderer *_renderer;
    id<MTLTexture> _cropStencil;
    id<MTLRenderPipelineState> _composite;
    id<MTLTexture> _layer;
}
-(instancetype)initWithDevice:(id<MTLDevice>)d {
    if(!(self=[super init]))return nil;
    _renderer=[SKRenderer rendererWithDevice:d];_renderer.ignoresSiblingOrder=NO;
    _composite=HUDPipeline(d,NO);
    return (_composite&&_renderer)?self:nil;
}
-(BOOL)encodeHUD:(SKScene*)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)cb target:(id<MTLTexture>)color {
    if(!scene||color.device!=cb.device||color.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB||color.sampleCount!=1)return NO;
    NSUInteger w=color.width,h=color.height;
    if(!_layer||_layer.width!=w||_layer.height!=h){
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
        desc.storageMode=MTLStorageModePrivate;desc.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
        _layer=[cb.device newTextureWithDescriptor:desc];_layer.label=@"Native HUD color (no depth or stencil)";
        if(!_layer)return NO;
    }
    if(_renderer.scene!=scene)_renderer.scene=scene;
    [_renderer updateAtTime:time];
    MTLRenderPassDescriptor *hp=[MTLRenderPassDescriptor renderPassDescriptor];
    if(!HAttachTransientMask(cb.device,color,hp,&_cropStencil))return NO;
    hp.colorAttachments[0].texture=_layer;hp.colorAttachments[0].loadAction=MTLLoadActionClear;hp.colorAttachments[0].storeAction=MTLStoreActionStore;
    hp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    [_renderer renderWithViewport:CGRectMake(0,0,w,h) commandBuffer:cb renderPassDescriptor:hp];
    MTLRenderPassDescriptor *fp=[MTLRenderPassDescriptor renderPassDescriptor];fp.colorAttachments[0].texture=color;fp.colorAttachments[0].loadAction=MTLLoadActionLoad;fp.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:fp];
    [e setRenderPipelineState:_composite];[e setViewport:(MTLViewport){0,0,w,h,0,1}]; [e setScissorRect:(MTLScissorRect){0,0,w,h}];
    uint32_t origin[2]={0,0};[e setFragmentBytes:origin length:sizeof origin atIndex:0];[e setFragmentTexture:_layer atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[e endEncoding];return YES;
}
@end
