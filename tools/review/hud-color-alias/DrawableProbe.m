// Test the *actual* CAMetalLayer drawable, independently of private texture
// views. No window is shown; the result is never substituted for the visual gate.
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <SpriteKit/SpriteKit.h>
int main(int argc,char **argv){@autoreleasepool {
    if(argc!=3)return 2;BOOL framebufferOnly=atoi(argv[1])!=0,baseSRGB=atoi(argv[2])!=0;
    [NSApplication sharedApplication];NSApp.activationPolicy=NSApplicationActivationPolicyProhibited;
    id<MTLDevice>d=MTLCreateSystemDefaultDevice();id<MTLCommandQueue>q=[d newCommandQueue];if(!q)return 3;
    CAMetalLayer *layer=[CAMetalLayer layer];layer.device=d;layer.pixelFormat=baseSRGB?MTLPixelFormatBGRA8Unorm_sRGB:MTLPixelFormatBGRA8Unorm;layer.framebufferOnly=framebufferOnly;layer.drawableSize=CGSizeMake(400,224);
    id<CAMetalDrawable> drawable=[layer nextDrawable];if(!drawable){puts("No CAMetalDrawable available in this hosted environment");return 4;}
    id<MTLTexture> texture=drawable.texture;printf("Drawable fbo=%d pixelFormat=%lu usage=%lu storage=%lu allocated=%lu\n",framebufferOnly,(unsigned long)texture.pixelFormat,(unsigned long)texture.usage,(unsigned long)texture.storageMode,(unsigned long)texture.allocatedSize);fflush(stdout);
    id<MTLTexture> view=nil;
    @try{view=[texture newTextureViewWithPixelFormat:baseSRGB?MTLPixelFormatBGRA8Unorm:MTLPixelFormatBGRA8Unorm_sRGB];}
    @catch(NSException *e){NSLog(@"Texture view refused %@ %@",e.name,e.reason);return 5;}
    if(!view||view.parentTexture!=texture){puts("Texture view missing or different owner");return 6;}
    id<MTLTexture> world=baseSRGB?texture:view,HUD=baseSRGB?view:texture;
    id<MTLCommandBuffer> cb=[q commandBuffer];MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=world;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(.1,.2,.3,1);
    id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:pass];[enc endEncoding];
    SKScene*scene=[SKScene sceneWithSize:CGSizeMake(400,224)];scene.backgroundColor=NSColor.clearColor;
    SKSpriteNode *marker=[SKSpriteNode spriteNodeWithColor:[NSColor colorWithSRGBRed:.13 green:.39 blue:.65 alpha:.5] size:CGSizeMake(80,40)];marker.position=CGPointMake(200,112);[scene addChild:marker];
    SKRenderer*renderer=[SKRenderer rendererWithDevice:d];renderer.scene=scene;[renderer updateAtTime:1];
    MTLRenderPassDescriptor*load=[MTLRenderPassDescriptor renderPassDescriptor];
    load.colorAttachments[0].texture=HUD;load.colorAttachments[0].loadAction=MTLLoadActionLoad;load.colorAttachments[0].storeAction=MTLStoreActionStore;
    [renderer renderWithViewport:CGRectMake(0,0,400,224) commandBuffer:cb renderPassDescriptor:load];[cb commit];[cb waitUntilCompleted];
    if(cb.error){NSLog(@"Drawable encode error: %@",cb.error);return 7;}
    // No present request and no additional final target. The drawable stays
    // owned by CAMetalLayer and its view by this frame.
    printf("Drawable alias rendered actual SpriteKit: parent=1 fbo=%d baseSRGB=%d metal=%llu\n",framebufferOnly,baseSRGB,(unsigned long long)d.currentAllocatedSize);return 0;
}}
