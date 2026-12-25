#import <SpriteKit/SpriteKit.h>
#import <Metal/Metal.h>
static NSString *const HudTileMSL=@"#include <metal_stdlib>\nusing namespace metal;\n"
@"struct Pixel {float4 c[[color(0)]];};\n"
@"float4 de(float4 v){return select(v/12.92,pow((v+.055)/1.055,float4(2.4)),v>float4(.04045));}\n"
@"float3 en(float3 v){v=clamp(v,0.f,1.f);return select(v*12.92,1.055*pow(v,float3(1./2.4))-.055,v>float3(.0031308));}\n"
@"kernel void hudSave(imageblock<Pixel,imageblock_layout_implicit> b,threadgroup uchar4* saved[[threadgroup(0)]],ushort2 tid[[thread_position_in_threadgroup]]){"
@"float4 c=b.read(tid).c;saved[tid.y*16+tid.x]=uchar4(rint(saturate(c)*255.));Pixel z;z.c=0.;b.write(z,tid);}\n"
@"kernel void hudMerge(imageblock<Pixel,imageblock_layout_implicit> b,threadgroup uchar4* saved[[threadgroup(0)]],ushort2 tid[[thread_position_in_threadgroup]]){"
@"float4 w=float4(saved[tid.y*16+tid.x])/255.;float4 h=b.read(tid).c;if(all(h==0.)){Pixel c;c.c=w;b.write(c,tid);return;}"
@"float4 L=de(h);float3 c=en(L.rgb+de(w).rgb*(1.-L.a));Pixel o;o.c=float4(c,L.a+w.a*(1.-L.a));b.write(o,tid);}\n";
static id<MTLRenderPipelineState> HUDTilePSO(id<MTLDevice>d,id<MTLLibrary>lib,NSString *fn){
 NSError *e=nil;MTLTileRenderPipelineDescriptor *desc=[MTLTileRenderPipelineDescriptor new];
 desc.tileFunction=[lib newFunctionWithName:fn];desc.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
 desc.rasterSampleCount=1;desc.threadgroupSizeMatchesTileSize=YES;
 id<MTLRenderPipelineState> p=[d newRenderPipelineStateWithTileDescriptor:desc options:0 reflection:NULL error:&e];if(!p)NSLog(@"%@",e);return p;
}

@interface FXHUDTileComposer : NSObject
-(instancetype)initWithDevice:(id<MTLDevice>)device;
-(BOOL)encodeHUD:(SKScene*)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)cb target:(id<MTLTexture>)color;
@end
@implementation FXHUDTileComposer {
    SKRenderer *_renderer;
    id<MTLTexture> _cropStencil;
    id<MTLRenderPipelineState> _save,_restore;
}
-(instancetype)initWithDevice:(id<MTLDevice>)d {
    if(!(self=[super init]) || ![d supportsFamily:MTLGPUFamilyApple4])return nil;
    NSError *err=nil;id<MTLLibrary> lib=[d newLibraryWithSource:HudTileMSL options:nil error:&err];
    if(!lib){ NSLog(@"HUD tile library: %@",err);return nil;}
    _save=HUDTilePSO(d,lib,@"hudSave");_restore=HUDTilePSO(d,lib,@"hudMerge");_renderer=[SKRenderer rendererWithDevice:d];
    _renderer.ignoresSiblingOrder=NO;
    if(!_save||!_restore||!_renderer)return nil;
    return self;
}
-(BOOL)encodeHUD:(SKScene*)scene time:(NSTimeInterval)time buffer:(id<MTLCommandBuffer>)cb target:(id<MTLTexture>)color {
    // One world color, never a new texture allocation. SceneKit must have stored
    // display-ready pixels. Explicit command-buffer ownership orders us before present.
    if(!scene||color.device!=cb.device||color.pixelFormat!=MTLPixelFormatBGRA8Unorm_sRGB||color.sampleCount!=1)return NO;
    id<MTLTexture> raw=[color newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
    if(!raw||raw.parentTexture!=color)return NO;
    if(_renderer.scene!=scene)_renderer.scene=scene;
    [_renderer updateAtTime:time];
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    if(!HAttachTransientMask(cb.device,color,p,&_cropStencil))return NO;
    p.colorAttachments[0].texture=raw;p.colorAttachments[0].loadAction=MTLLoadActionLoad;p.colorAttachments[0].storeAction=MTLStoreActionStore;
    p.tileWidth=16;p.tileHeight=16;p.threadgroupMemoryLength=1024;
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:p];if(!e)return NO;
    e.label=@"Native HUD on final drawable";
    [e setRenderPipelineState:_save];[e setThreadgroupMemoryLength:1024 offset:0 atIndex:0];[e dispatchThreadsPerTile:MTLSizeMake(16,16,1)];
    [_renderer renderWithViewport:CGRectMake(0,0,color.width,color.height) renderCommandEncoder:e renderPassDescriptor:p commandQueue:cb.commandQueue];
    [e setRenderPipelineState:_restore];[e dispatchThreadsPerTile:MTLSizeMake(16,16,1)];
    [e endEncoding];return YES;
}
@end
