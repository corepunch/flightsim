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
    if(!original&&!snapshotWorld&&!alias&&!srgb&&!worldOnly)return 2;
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
    SKRenderer*sk=nil;if(alias||srgb){sk=[SKRenderer rendererWithDevice:d];sk.scene=f.scene;sk.ignoresSiblingOrder=NO;}
    if(ledger)HUDTextureLedgerStage(2);
    for(int warm=0;warm<8;warm++)@autoreleasepool{
        id<MTLCommandBuffer> cb=[q commandBuffer];MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture=color;p.colorAttachments[0].loadAction=MTLLoadActionClear;p.colorAttachments[0].storeAction=MTLStoreActionStore;
        p.depthAttachment.texture=ds;p.depthAttachment.loadAction=MTLLoadActionClear;p.depthAttachment.storeAction=MTLStoreActionStore;p.depthAttachment.clearDepth=1;
        p.stencilAttachment.texture=ds;p.stencilAttachment.loadAction=MTLLoadActionClear;p.stencilAttachment.storeAction=MTLStoreActionStore;p.stencilAttachment.clearStencil=9;
        [r renderAtTime:1+warm/60. viewport:CGRectMake(0,0,W,H) commandBuffer:cb passDescriptor:p];
        if(sk){[sk updateAtTime:1+warm/60.];MTLRenderPassDescriptor *load=[MTLRenderPassDescriptor renderPassDescriptor];load.colorAttachments[0].texture=overlayColor;load.colorAttachments[0].loadAction=MTLLoadActionLoad;load.colorAttachments[0].storeAction=MTLStoreActionStore;[sk renderWithViewport:CGRectMake(0,0,W,H) commandBuffer:cb renderPassDescriptor:load];}
        [cb commit];[cb waitUntilCompleted];if(cb.error){NSLog(@"%@",cb.error);return 7;}
    }
    fprintf(stdout,"ALIAS_PROBE %s %lux%lu targets=%llu metal=%llu parent=%d\n",argv[1],(unsigned long)W,(unsigned long)H,targetBytes,(unsigned long long)d.currentAllocatedSize,overlayColor.parentTexture==color);
    if(ledger&&!HUDEndTextureLedger())fprintf(stderr,"ALIAS_LEDGER additional owner observed; inspect allocation labels rather than claiming success\n");
    return Bytes(q,color,4,MTLBlitOptionNone,[out stringByAppendingString:@".bgra"])&&Bytes(q,ds,4,MTLBlitOptionDepthFromDepthStencil,[out stringByAppendingString:@".depth"])&&Bytes(q,ds,1,MTLBlitOptionStencilFromDepthStencil,[out stringByAppendingString:@".stencil"])?0:8;
}}
