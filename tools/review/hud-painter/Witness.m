// Test-only: the same SpriteKit model, real attributed font glyphs and sprite art
// feed both runs. This fixture is NOT evidence about production Harbor memory.
#import <Cocoa/Cocoa.h>
#import <SpriteKit/SpriteKit.h>
#import "../../../sources/render/hud-painter/HUDPainter.h"
extern void HUDStartTextureLedger(id<MTLDevice>,NSUInteger,NSUInteger,NSString *);
extern void HUDTextureLedgerStage(unsigned);
extern BOOL HUDEndTextureLedger(void);
static NSUInteger W=800,H=448;
static const uint8_t art[]={255,0,0,255,255,255,0,255,255,0,255,255,0,255,255,255}; // image top row first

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
    _field=[SKSpriteNode spriteNodeWithColor:NSColor.redColor size:CGSizeMake(150,150)];[_crop addChild:_field];[_scene addChild:_crop];
    CGColorSpaceRef srgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,art,sizeof(art),NULL);
    CGImageRef image=CGImageCreate(2,2,8,32,8,srgb,kCGImageAlphaLast|kCGBitmapByteOrder32Big,provider,NULL,NO,kCGRenderingIntentDefault);
    _atlas=[SKSpriteNode spriteNodeWithTexture:[SKTexture textureWithCGImage:image]];_atlas.texture.filteringMode=SKTextureFilteringLinear;
    CGImageRelease(image);CGDataProviderRelease(provider);CGColorSpaceRelease(srgb);
    _atlas.size=CGSizeMake(40,20);_atlas.position=_crop.position;_atlas.zPosition=1;[_scene addChild:_atlas];
    _flash=[SKSpriteNode spriteNodeWithColor:NSColor.whiteColor size:CGSizeMake(40,24)];_flash.alpha=.5;
    _flash.position=CGPointMake(180,48);_flash.zPosition=2;[_scene addChild:_flash];
    _label=[SKLabelNode node];NSFont *font=[NSFont fontWithName:@"HelveticaNeue" size:21];if(!font)return nil;
    _label.attributedText=[[NSAttributedString alloc]initWithString:@"Harbor • 00:25" attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:NSColor.yellowColor}];
    _label.horizontalAlignmentMode=SKLabelHorizontalAlignmentModeLeft;_label.verticalAlignmentMode=SKLabelVerticalAlignmentModeBaseline;
    _label.position=CGPointMake(205,187);_label.zPosition=3;[_scene addChild:_label];return self;
}
@end
// The donor-free fixture binds the original CPU sprite art and CoreText font.
// Geometry, traversal, z, crop and alpha come exclusively from the live scene.
@interface FixtureAssets:NSObject<HUDSceneAssets>
- (instancetype)initWithFixture:(Fixture*)f device:(id<MTLDevice>)d;
@end
@implementation FixtureAssets {
    Fixture *_fixture;
    id<MTLTexture> _sprite;
    HUDGlyphPage *_page;
    CTLineRef _line;
}
- (instancetype)initWithFixture:(Fixture*)f device:(id<MTLDevice>)d {
    if(!(self=[super init]))return nil;_fixture=f;
    MTLTextureDescriptor *t=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:2 height:2 mipmapped:NO];
    t.usage=MTLTextureUsageShaderRead;_sprite=[d newTextureWithDescriptor:t];if(!_sprite)return nil;
    [_sprite replaceRegion:MTLRegionMake2D(0,0,2,2) mipmapLevel:0 withBytes:art bytesPerRow:8];
    _line=CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)f.label.attributedText);
    CGRect ink=CTLineGetBoundsWithOptions(_line,kCTLineBoundsUseGlyphPathBounds),metric=CTLineGetBoundsWithOptions(_line,0);
    NSLog(@"Label metrics: node frame=%@ origin=%@ CoreText ink=%@ metric=%@",
          NSStringFromRect(f.label.frame),NSStringFromPoint(f.label.position),NSStringFromRect(ink),NSStringFromRect(metric));
    CFArrayRef runs=CTLineGetGlyphRuns(_line);if(CFArrayGetCount(runs)!=1)return nil;
    CTRunRef run=CFArrayGetValueAtIndex(runs,0);CGGlyph glyphs[64];CFIndex n=CTRunGetGlyphCount(run);
    if(n<=0||n>64)return nil;
    CTRunGetGlyphs(run,CFRangeMake(0,n),glyphs);CTFontRef font=CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName);
    _page=[[HUDGlyphPage alloc]initWithDevice:d font:font glyphs:glyphs count:n pixelScale:2 strokeWidth:0];
    return _page?self:nil;
}
- (BOOL)resolveTexture:(SKTexture *)texture index:(uint32_t*)page uv:(CGRect*)uv {
    if(texture!=_fixture.atlas.texture)return NO;*page=0;*uv=CGRectMake(0,0,1,1);return YES;
}
- (NSArray<id<MTLTexture>> *)packetTextures{return @[_sprite,_page.texture];}
- (BOOL)appendLabel:(SKLabelNode*)label alpha:(CGFloat)alpha clip:(HUDClip)c to:(HUDList*)list {
    if(label!=_fixture.label)return NO;
    CTRunRef run=CFArrayGetValueAtIndex(CTLineGetGlyphRuns(_line),0);
    uint32_t color=0x0000ffff|((uint32_t)lround(alpha*255)<<24);
    return [_page appendRun:run atBaseline:CGPointZero pageIndex:1 rgba:color clip:c to:list];
}
- (BOOL)appendShape:(SKShapeNode*)shape alpha:(CGFloat)alpha clip:(HUDClip)c to:(HUDList*)list{return NO;}
- (void)dealloc{if(_line)CFRelease(_line);}
@end
static HUDPacket *Packet(Fixture *f,id<MTLDevice>d){
    FixtureAssets *assets=[[FixtureAssets alloc]initWithFixture:f device:d];HUDSceneSnapshot *snapshot=[HUDSceneSnapshot new];
    HUDPacket *packet=[snapshot capture:f.scene assets:assets];if(!packet)NSLog(@"Snapshot rejected: %@",snapshot.unsupported);return packet;
}
static id<MTLTexture> Target(id<MTLDevice>d,MTLPixelFormat format){
    MTLTextureDescriptor *t=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:W height:H mipmapped:NO];
    t.usage=MTLTextureUsageRenderTarget;t.storageMode=MTLStorageModePrivate;return [d newTextureWithDescriptor:t];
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
    if(argc!=4&&argc!=5)return 2;BOOL ledger=argc==5;
    if(ledger){int scale=atoi(argv[4]);if(scale<1||scale>3)return 2;W=400*scale;H=224*scale;}
    [NSApplication sharedApplication];NSString *mode=@(argv[1]),*out=@(argv[3]);BOOL nocrop=ledger&&[mode isEqual:@"legacy-nocrop"];BOOL largeChart=ledger&&[mode isEqual:@"legacy-large-chart"];BOOL legacy=[mode isEqual:@"legacy"]||nocrop||largeChart,direct=[mode isEqual:@"direct"];
    if(!legacy&&!direct&&![mode isEqual:@"world"])return 2;
    id<MTLDevice>d=MTLCreateSystemDefaultDevice();id<MTLCommandQueue> q=[d newCommandQueue];if(!q){fprintf(stderr,"NO METAL DEVICE/QUEUE on this runner\n");return 3;}
    BOOL trace=ledger&&W==800;if(trace)HUDStartTextureLedger(d,W,H,mode);
    NSError *err=nil;id<MTLLibrary> lib=[d newLibraryWithURL:[NSURL fileURLWithPath:@(argv[2])] error:&err];if(!lib){NSLog(@"%@",err);return 4;}
    id<MTLTexture> color=Target(d,MTLPixelFormatBGRA8Unorm_sRGB),ds=Target(d,MTLPixelFormatDepth32Float_Stencil8);if(!color||!ds)return 5;
    if(trace)HUDTextureLedgerStage(1);
    unsigned long long targetBytes=(unsigned long long)d.currentAllocatedSize;
    __attribute__((objc_precise_lifetime)) Fixture *f=nil;__attribute__((objc_precise_lifetime)) HUDPacket *packet=nil;
    __attribute__((objc_precise_lifetime)) HUDPainter *p=nil;__attribute__((objc_precise_lifetime)) SKRenderer *sk=nil;
    if(legacy||direct){f=[Fixture new];if(!f)return 6;}
    if(largeChart)f.field.size=CGSizeMake(2200,2200); // same visible circular result; Harbor chart greatly exceeds radar bounds.
    if(nocrop){ // allocation isolation only: keep same field sprite and atlas/label; replace crop group with ordinary parent.
        [f.field removeFromParent];SKNode *plain=[SKNode node];plain.position=f.crop.position;
        [plain addChild:f.field];[f.crop removeFromParent];[f.scene addChild:plain];
    }
    if(legacy){sk=[SKRenderer rendererWithDevice:d];sk.scene=f.scene;sk.ignoresSiblingOrder=NO;}
    if(direct){packet=Packet(f,d);p=[[HUDPainter alloc]initWithDevice:d compiledLibrary:lib];if(!packet||!p)return 7;}
    if(trace)HUDTextureLedgerStage(2);
    double gpuMS[8]={0};
    for(int warm=0;warm<8;warm++)@autoreleasepool {
    id<MTLCommandBuffer> cb=[q commandBuffer];
    MTLRenderPassDescriptor *world=[MTLRenderPassDescriptor renderPassDescriptor];
    world.colorAttachments[0].texture=color;world.colorAttachments[0].loadAction=MTLLoadActionClear;world.colorAttachments[0].storeAction=MTLStoreActionStore;
    world.colorAttachments[0].clearColor=MTLClearColorMake(.063,.22,.11,1);
    world.depthAttachment.texture=ds;world.depthAttachment.loadAction=MTLLoadActionClear;world.depthAttachment.storeAction=MTLStoreActionStore;world.depthAttachment.clearDepth=.37;
    world.stencilAttachment.texture=ds;world.stencilAttachment.loadAction=MTLLoadActionClear;world.stencilAttachment.storeAction=MTLStoreActionStore;world.stencilAttachment.clearStencil=93;
    id<MTLRenderCommandEncoder> w=[cb renderCommandEncoderWithDescriptor:world];[w endEncoding];
    if(legacy){[sk updateAtTime:1+warm/60.0];MTLRenderPassDescriptor *load=[MTLRenderPassDescriptor renderPassDescriptor];load.colorAttachments[0].texture=color;
        load.colorAttachments[0].loadAction=MTLLoadActionLoad;load.colorAttachments[0].storeAction=MTLStoreActionStore;
        [sk renderWithViewport:CGRectMake(0,0,W,H) commandBuffer:cb renderPassDescriptor:load];}
    if(direct&&![p encodePacket:packet intoColor:color commandBuffer:cb error:&err]){NSLog(@"%@",err);return 8;}
    [cb commit];[cb waitUntilCompleted];if(cb.error){NSLog(@"%@",cb.error);return 9;}
    gpuMS[warm]=1000*(cb.GPUEndTime-cb.GPUStartTime);
    }
    unsigned long long live=(unsigned long long)d.currentAllocatedSize;
    printf("HUD_LEDGER mode=%s size=%lux%lu after_targets=%llu warmed=%llu difference=%lld device=%s\n",argv[1],(unsigned long)W,(unsigned long)H,targetBytes,live,(long long)live-(long long)targetBytes,d.name.UTF8String);
    printf("HUD_GPU_LAST_MS %.4f %.4f %.4f %.4f (fixture only)\n",gpuMS[4],gpuMS[5],gpuMS[6],gpuMS[7]);
    if(trace&&!HUDEndTextureLedger()){fprintf(stderr,"Texture ledger missed positive controls or observed another viewport-sized render target\n");return 11;}
    if(ledger)return 0;
    return Bytes(q,color,4,MTLBlitOptionNone,[out stringByAppendingString:@".bgra"])&&
        Bytes(q,ds,4,MTLBlitOptionDepthFromDepthStencil,[out stringByAppendingString:@".depth"])&&
        Bytes(q,ds,1,MTLBlitOptionStencilFromDepthStencil,[out stringByAppendingString:@".stencil"])?0:10;
}}
