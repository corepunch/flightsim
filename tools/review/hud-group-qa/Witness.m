// Donor-free test of native SceneKit composition vs native final color-only pass.
#import <Cocoa/Cocoa.h>
#import <SpriteKit/SpriteKit.h>
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
extern void HUDStartTextureLedger(id<MTLDevice>,NSUInteger,NSUInteger,NSString *);
extern void HUDTextureLedgerStage(unsigned);
extern BOOL HUDEndTextureLedger(void);
static NSUInteger W=800,H=448;
static const uint8_t art[]={255,0,0,255,255,255,0,255,255,0,255,255,0,255,255,255};
@interface Fixture:NSObject
@property(strong) SKScene *scene;
@property(strong) SKCropNode *crop;
@property(strong) SKShapeNode *mask;
@property(strong) SKSpriteNode *field,*atlas,*flash;
@property(strong) SKLabelNode *label;
@end
@implementation Fixture
- (instancetype)init{
    if(!(self=[super init]))return nil;
    _scene=[SKScene sceneWithSize:CGSizeMake(400,224)];_scene.scaleMode=SKSceneScaleModeAspectFit;_scene.backgroundColor=NSColor.clearColor;
    _crop=[SKCropNode node];_crop.position=CGPointMake(68,62);
    _mask=[SKShapeNode shapeNodeWithCircleOfRadius:38];_mask.fillColor=NSColor.whiteColor;_mask.strokeColor=NSColor.clearColor;_crop.maskNode=_mask;
    _field=[SKSpriteNode spriteNodeWithColor:[NSColor colorWithSRGBRed:.1 green:.3 blue:.7 alpha:1] size:CGSizeMake(150,150)];[_crop addChild:_field];[_scene addChild:_crop];
    CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,art,sizeof(art),NULL);
    CGImageRef image=CGImageCreate(2,2,8,32,8,srgb,kCGImageAlphaLast|kCGBitmapByteOrder32Big,provider,NULL,NO,kCGRenderingIntentDefault);
    _atlas=[SKSpriteNode spriteNodeWithTexture:[SKTexture textureWithCGImage:image]];_atlas.texture.filteringMode=SKTextureFilteringLinear;
    CGImageRelease(image);CGDataProviderRelease(provider);CGColorSpaceRelease(srgb);
    _atlas.size=CGSizeMake(40,20);_atlas.position=_crop.position;_atlas.zPosition=1;[_scene addChild:_atlas];
    _flash=[SKSpriteNode spriteNodeWithColor:[NSColor colorWithSRGBRed:.8 green:.5 blue:.1 alpha:1] size:CGSizeMake(40,24)];_flash.alpha=.5;
    _flash.position=CGPointMake(180,48);_flash.zPosition=2;[_scene addChild:_flash];
    _label=[SKLabelNode node];NSFont *font=[NSFont fontWithName:@"HelveticaNeue" size:21];if(!font)return nil;
    _label.attributedText=[[NSAttributedString alloc]initWithString:@"Harbor • 00:25" attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:[NSColor colorWithSRGBRed:.91 green:.71 blue:.19 alpha:1]}];
    _label.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeLeft;_label.verticalAlignmentMode=SKLabelVerticalAlignmentModeBaseline;
    _label.position=CGPointMake(205,187);_label.zPosition=3;[_scene addChild:_label];return self;
}
@end

// Native color compositor: source pixels+alpha are premultiplied bytes produced by
// the unmodified SpriteKit scene. SceneKit interprets those bytes in display space.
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

// Tile-local previous-world bytes persist for this entire pass. One unorm
// framebuffer attachment, the original SK scene, and no new private texture.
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
static id<MTLTexture> Target(id<MTLDevice>d,MTLPixelFormat format){
    MTLTextureDescriptor *t=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:W height:H mipmapped:NO];
    t.usage=MTLTextureUsageRenderTarget|(format==MTLPixelFormatBGRA8Unorm_sRGB?MTLTextureUsagePixelFormatView:0);t.storageMode=MTLStorageModePrivate;return [d newTextureWithDescriptor:t];
}
static BOOL Bytes(id<MTLCommandQueue> queue,id<MTLTexture> texture,NSUInteger bpp,MTLBlitOption option,NSString *path){
    NSUInteger bytes=W*bpp,stride=(bytes+255)&~255;id<MTLBuffer>b=[queue.device newBufferWithLength:stride*H options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb=[queue commandBuffer];id<MTLBlitCommandEncoder> bl=[cb blitCommandEncoder];
    [bl copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(W,H,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:stride destinationBytesPerImage:stride*H options:option];
    [bl endEncoding];[cb commit];[cb waitUntilCompleted];if(cb.error)return NO;
    NSMutableData *packed=[NSMutableData dataWithCapacity:bytes*H];for(NSUInteger i=0;i<H;i++)[packed appendBytes:(uint8_t*)b.contents+i*stride length:bytes];
    return [packed writeToFile:path atomically:YES];
}
int main(int argc,char **argv){@autoreleasepool {
    if(argc!=4)return 2;NSString *mode=@(argv[1]),*out=@(argv[2]);int s=atoi(argv[3]);if(s<1||s>3)return 2;W=400*s;H=224*s;
    BOOL original=[mode isEqual:@"snapshot"],snapshotWorld=[mode isEqual:@"snapshot-world"],alias=[mode isEqual:@"alias"],srgb=[mode isEqual:@"srgb"],worldOnly=[mode isEqual:@"world"];
    BOOL local=[mode isEqual:@"local"],tile=[mode isEqual:@"tile"], band=[mode isEqual:@"band"], plain=[mode isEqual:@"layer"]; if(!original&&!snapshotWorld&&!alias&&!srgb&&!worldOnly&&!tile&&!band&&!plain&&!local)return 2;
    [NSApplication sharedApplication];NSApp.activationPolicy=NSApplicationActivationPolicyProhibited;
    id<MTLDevice>d=MTLCreateSystemDefaultDevice();id<MTLCommandQueue>q=[d newCommandQueue];if(!q)return 3;
    BOOL ledger=alias&&W==800;if(ledger)HUDStartTextureLedger(d,W,H,mode);
    id<MTLTexture> color=Target(d,MTLPixelFormatBGRA8Unorm_sRGB),ds=Target(d,MTLPixelFormatDepth32Float_Stencil8);
    if(!color||!ds)return 4;
    unsigned long long targetBytes=d.currentAllocatedSize;
    if(ledger)HUDTextureLedgerStage(1);
    id<MTLTexture> overlayColor=alias?[color newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm]:color;
    if(!overlayColor||(alias&&overlayColor.parentTexture!=color))return 5;
    SCNScene *scene=[SCNScene scene];
    SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=3;cam.position=SCNVector3Make(0,0,5);[scene.rootNode addChildNode:cam];
    // Real opaque geometry makes the stock snapshot and explicit native
    // framebuffer have identical world color independent of scene.background.
    SCNNode *background=[SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:30 height:30]];
    background.position=SCNVector3Make(0,0,-2);background.geometry.firstMaterial.lightingModelName=SCNLightingModelConstant;
    background.geometry.firstMaterial.diffuse.contents=[NSColor colorWithSRGBRed:.30 green:.56 blue:.42 alpha:1];
    [scene.rootNode addChildNode:background];

    SCNNode *n=[SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0]];n.geometry.firstMaterial.lightingModelName=SCNLightingModelConstant;n.geometry.firstMaterial.diffuse.contents=[NSColor colorWithSRGBRed:.55 green:.29 blue:.15 alpha:1];[scene.rootNode addChildNode:n];
    SCNRenderer *r=[SCNRenderer rendererWithDevice:d options:nil];r.scene=scene;r.pointOfView=cam;r.playing=YES;
    Fixture *f=[Fixture new];if(!f)return 6;
    if(original||snapshotWorld){
        if(original)r.overlaySKScene=f.scene;
        [SCNTransaction flush];
        NSImage *im=[r snapshotAtTime:1.0 withSize:CGSizeMake(W,H) antialiasingMode:SCNAntialiasingModeNone];
        NSBitmapImageRep *bitmap=im?[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation]:nil;
        NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return png&&[png writeToFile:[out stringByAppendingString:@".png"] atomically:YES]?0:9;
    }
    SKRenderer*sk=nil;if(alias||srgb||tile||band||plain||local){sk=[SKRenderer rendererWithDevice:d];sk.scene=f.scene;sk.ignoresSiblingOrder=NO;}
    id<MTLRenderPipelineState> composite=(tile||band||plain)?HUDPipeline(d,tile):nil;
    if((tile||band||plain)&&!composite)return 10;
    NSUInteger sw=band?MIN(W,256):W,sh=band?MIN(H,256):H;
    MTLTextureDescriptor *sd=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:sw height:sh mipmapped:NO];
    sd.storageMode=tile?MTLStorageModeMemoryless:MTLStorageModePrivate;sd.usage=tile?MTLTextureUsageRenderTarget:(MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead);
    id<MTLTexture> scratch=(tile||band||plain)?[d newTextureWithDescriptor:sd]:nil;
    if((tile||band||plain)&&!scratch)return 11;
    fprintf(stdout,"HUD setup variant=%s scratch %lux%lu storage=%lu allocated=%lu GPU=%llu\n",argv[1],(unsigned long)sw,(unsigned long)sh,(unsigned long)scratch.storageMode,(unsigned long)scratch.allocatedSize,(unsigned long long)d.currentAllocatedSize);
    id<MTLTexture> rawDrawable=local?[color newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm]:nil;
    id<MTLRenderPipelineState> tSave=nil,tMerge=nil;
    if(local){
       NSError *e=nil;id<MTLLibrary> lib=[d newLibraryWithSource:HudTileMSL options:nil error:&e];if(!lib){NSLog(@"%@",e);return 12;}
       tSave=HUDTilePSO(d,lib,@"hudSave");tMerge=HUDTilePSO(d,lib,@"hudMerge");
       if(!rawDrawable||rawDrawable.parentTexture!=color||!tSave||!tMerge)return 13;
    }
    if(ledger)HUDTextureLedgerStage(2);
    for(int warm=0;warm<8;warm++)@autoreleasepool{
        id<MTLCommandBuffer> cb=[q commandBuffer];MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture=color;p.colorAttachments[0].loadAction=MTLLoadActionClear;p.colorAttachments[0].storeAction=MTLStoreActionStore;
        p.depthAttachment.texture=ds;p.depthAttachment.loadAction=MTLLoadActionClear;p.depthAttachment.storeAction=MTLStoreActionStore;p.depthAttachment.clearDepth=1;
        p.stencilAttachment.texture=ds;p.stencilAttachment.loadAction=MTLLoadActionClear;p.stencilAttachment.storeAction=MTLStoreActionStore;p.stencilAttachment.clearStencil=9;
        [r renderAtTime:1+warm/60. viewport:CGRectMake(0,0,W,H) commandBuffer:cb passDescriptor:p];
        if(local){
            [sk updateAtTime:1+warm/60.];MTLRenderPassDescriptor *fp=[MTLRenderPassDescriptor renderPassDescriptor];
            fp.colorAttachments[0].texture=rawDrawable;fp.colorAttachments[0].loadAction=MTLLoadActionLoad;fp.colorAttachments[0].storeAction=MTLStoreActionStore;
            fp.tileWidth=16;fp.tileHeight=16;fp.threadgroupMemoryLength=16*16*4;
            id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:fp];
            fprintf(stderr,"tile %u before initial persistent binding\n",warm);
            [e setRenderPipelineState:tSave];[e setThreadgroupMemoryLength:1024 offset:0 atIndex:0];[e dispatchThreadsPerTile:MTLSizeMake(16,16,1)];
            fprintf(stderr,"tile %u after save\n",warm);
            [sk renderWithViewport:CGRectMake(0,0,W,H) renderCommandEncoder:e renderPassDescriptor:fp commandQueue:q];
            fprintf(stderr,"tile %u before merge without reinterpreting threadgroup memory\n",warm);[e setRenderPipelineState:tMerge];[e dispatchThreadsPerTile:MTLSizeMake(16,16,1)];[e endEncoding];
        }else if(tile||band||plain){
            [sk updateAtTime:1+warm/60.];
            // Reuse a single capped color region; no world rerender, no full-screen depth/stencil.
            for(NSUInteger y=0;y<H;y+=sh)for(NSUInteger x=0;x<W;x+=sw){
                MTLRenderPassDescriptor *hp=[MTLRenderPassDescriptor renderPassDescriptor];
                hp.colorAttachments[0].texture=scratch;hp.colorAttachments[0].loadAction=MTLLoadActionClear;
                hp.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
                hp.colorAttachments[0].storeAction=tile?MTLStoreActionDontCare:MTLStoreActionStore;
                CGRect area=CGRectMake(-(CGFloat)x,-(CGFloat)y,W,H);
                if(tile){
                    hp.colorAttachments[1].texture=color;hp.colorAttachments[1].loadAction=MTLLoadActionLoad;hp.colorAttachments[1].storeAction=MTLStoreActionStore;
                    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:hp];
                    [sk renderWithViewport:area renderCommandEncoder:e renderPassDescriptor:hp commandQueue:q];
                    [e setRenderPipelineState:composite];[e setViewport:(MTLViewport){0,0,W,H,0,1}];[e setScissorRect:(MTLScissorRect){0,0,W,H}];
                    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[e endEncoding];
                }else{
                    [sk renderWithViewport:area commandBuffer:cb renderPassDescriptor:hp];
                    MTLRenderPassDescriptor *fp=[MTLRenderPassDescriptor renderPassDescriptor];fp.colorAttachments[0].texture=color;
                    fp.colorAttachments[0].loadAction=MTLLoadActionLoad;fp.colorAttachments[0].storeAction=MTLStoreActionStore;
                    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:fp];
                    [e setRenderPipelineState:composite];[e setViewport:(MTLViewport){0,0,W,H,0,1}];
                    [e setScissorRect:(MTLScissorRect){x,y,MIN(sw,W-x),MIN(sh,H-y)}];
                    uint32_t origin[2]={(uint32_t)x,(uint32_t)y};[e setFragmentBytes:origin length:sizeof origin atIndex:0];[e setFragmentTexture:scratch atIndex:0];
                    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[e endEncoding];
                }
            }
        }else if(sk){[sk updateAtTime:1+warm/60.];MTLRenderPassDescriptor *load=[MTLRenderPassDescriptor renderPassDescriptor];load.colorAttachments[0].texture=overlayColor;load.colorAttachments[0].loadAction=MTLLoadActionLoad;load.colorAttachments[0].storeAction=MTLStoreActionStore;[sk renderWithViewport:CGRectMake(0,0,W,H) commandBuffer:cb renderPassDescriptor:load];}
        [cb commit];[cb waitUntilCompleted];if(cb.error){NSLog(@"%@",cb.error);return 7;}
    }
    fprintf(stdout,"ALIAS_PROBE %s %lux%lu targets=%llu metal=%llu parent=%d\n",argv[1],(unsigned long)W,(unsigned long)H,targetBytes,(unsigned long long)d.currentAllocatedSize,overlayColor.parentTexture==color);
    if(ledger&&!HUDEndTextureLedger())fprintf(stderr,"ALIAS_LEDGER additional owner observed; inspect allocation labels rather than claiming success\n");
    return Bytes(q,color,4,MTLBlitOptionNone,[out stringByAppendingString:@".bgra"])&&Bytes(q,ds,4,MTLBlitOptionDepthFromDepthStencil,[out stringByAppendingString:@".depth"])&&Bytes(q,ds,1,MTLBlitOptionStencilFromDepthStencil,[out stringByAppendingString:@".stencil"])?0:8;
}}
