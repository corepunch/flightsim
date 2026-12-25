#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
static BOOL HAttachTransientMask(id<MTLDevice> d,id<MTLTexture> output,MTLRenderPassDescriptor *pass,id<MTLTexture> __strong *owner){
 if(![d supportsFamily:MTLGPUFamilyApple4])return NO;
 if(!*owner||(*owner).width!=output.width||(*owner).height!=output.height) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatStencil8 width:output.width height:output.height mipmapped:NO];
    desc.storageMode=MTLStorageModeMemoryless;desc.usage=MTLTextureUsageRenderTarget;
    *owner=[d newTextureWithDescriptor:desc];if(!*owner)return NO;
    (*owner).label=@"Transient native HUD crop bits";
    fprintf(stderr,"TRANSIENT_STENCIL %lux%lu logical=%llu allocated=%llu storage=%lu\n",(unsigned long)output.width,(unsigned long)output.height,(unsigned long long)(output.width*output.height),(unsigned long long)(*owner).allocatedSize,(unsigned long)(*owner).storageMode);
 }
 pass.stencilAttachment.texture=*owner;pass.stencilAttachment.loadAction=MTLLoadActionClear;
 pass.stencilAttachment.clearStencil=0;pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
 return YES;
}
#include "HUDFinalTile.m"
#include "HUDFinalLayer.m"
// Review-only real HSession path. No new UI or game material; only the fixed compositor changes;
// accept ONLY a separate, post-world encoder on final color. Never call from the
// live SCNView delegate or concurrently with the normal SpriteKit frame owner.
#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
#import <Metal/Metal.h>
#import <Cocoa/Cocoa.h>

static id<MTLTexture> ReviewTarget(id<MTLDevice>d,MTLPixelFormat fmt,NSUInteger w,NSUInteger h) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
    desc.storageMode=MTLStorageModePrivate;desc.usage=MTLTextureUsageRenderTarget|(fmt==MTLPixelFormatBGRA8Unorm_sRGB?MTLTextureUsagePixelFormatView:0);return [d newTextureWithDescriptor:desc];
}
static NSData *ReadPixels(id<MTLCommandQueue>q,id<MTLTexture>t,NSUInteger bpp,MTLBlitOption option) {
    NSUInteger row=t.width*bpp,aligned=(row+255)&~255;id<MTLBuffer>b=[q.device newBufferWithLength:aligned*t.height options:MTLResourceStorageModeShared];
    if(!b)return nil;
    id<MTLCommandBuffer> cb=[q commandBuffer];id<MTLBlitCommandEncoder> bl=[cb blitCommandEncoder];
    [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(t.width,t.height,1)
        toBuffer:b destinationOffset:0 destinationBytesPerRow:aligned destinationBytesPerImage:aligned*t.height options:option];
    [bl endEncoding];[cb commit];[cb waitUntilCompleted];if(cb.error)return nil;
    NSMutableData *data=[NSMutableData dataWithCapacity:row*t.height];
    for(NSUInteger y=0;y<t.height;y++)[data appendBytes:(uint8_t*)b.contents+y*aligned length:row];
    return data;
}
// After existing NavigationReview.Save has produced its known-visible reference,
// call here on the SAME HSession tick. Independent readbacks are instrumentation,
// not live memory. Call only when HARBOR_HUD_COLOR_PROBE is explicitly selected.
BOOL HarborNativeColorProbe(SCNRenderer *renderer,SKScene *hud,NSURL *directory,NSString *name,CGSize size) {
    if(!NSThread.isMainThread||!hud || renderer.overlaySKScene!=nil||!directory||size.width<=0||size.height<=0)return NO;
    id<MTLDevice>d=renderer.device;id<MTLCommandQueue>q=renderer.commandQueue;NSUInteger w=lround(size.width),h=lround(size.height);
    id<MTLTexture> color=ReviewTarget(d,MTLPixelFormatBGRA8Unorm_sRGB,w,h),ds=ReviewTarget(d,MTLPixelFormatDepth32Float_Stencil8,w,h);
    if(!color||!ds)return NO;
    NSString *prefix=[directory.path stringByAppendingPathComponent:name];
    NSData *worldDepth=nil,*worldStencil=nil;
    BOOL ok=YES;
    {
        id<MTLCommandBuffer> cb=[q commandBuffer];MTLRenderPassDescriptor *world=[MTLRenderPassDescriptor renderPassDescriptor];
        world.colorAttachments[0].texture=color;world.colorAttachments[0].loadAction=MTLLoadActionClear;world.colorAttachments[0].storeAction=MTLStoreActionStore;
        world.depthAttachment.texture=ds;world.depthAttachment.loadAction=MTLLoadActionClear;world.depthAttachment.storeAction=MTLStoreActionStore;
        world.stencilAttachment.texture=ds;world.stencilAttachment.loadAction=MTLLoadActionClear;world.stencilAttachment.storeAction=MTLStoreActionStore;
        [renderer renderAtTime:0 viewport:CGRectMake(0,0,w,h) commandBuffer:cb passDescriptor:world];
        [cb commit];[cb waitUntilCompleted];if(cb.error)return NO;
        worldDepth=ReadPixels(q,ds,4,MTLBlitOptionDepthFromDepthStencil);
        worldStencil=ReadPixels(q,ds,1,MTLBlitOptionStencilFromDepthStencil);
        NSData *worldColor=ReadPixels(q,color,4,MTLBlitOptionNone);
        if(!worldDepth||!worldStencil||!worldColor||![worldColor writeToFile:[prefix stringByAppendingString:@".world.bgra"] atomically:YES])return NO;
        double started=CACurrentMediaTime();
        static id comp=nil;
        if(!comp)comp=getenv("HARBOR_HUD_QA_COLOR_LAYER")?[[FXHUDLayerComposer alloc]initWithDevice:d]:[[FXHUDTileComposer alloc]initWithDevice:d];
        if(!comp)return NO;
        cb=[q commandBuffer];if(![comp encodeHUD:hud time:0 buffer:cb target:color])return NO;
        dispatch_semaphore_t done=dispatch_semaphore_create(0);
        [cb addCompletedHandler:^(id<MTLCommandBuffer> finished){dispatch_semaphore_signal(done);}];[cb commit];
        if(dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC))!=0){NSLog(@"Timed out in HUD Metal completion at %@ (%zux%zu)",name,w,h);return NO;}
        NSLog(@"HUD_SLOT %@ size=%zux%zu nativeEncodeAndGPU=%.4f",name,w,h,CACurrentMediaTime()-started);
        if(cb.error)return NO;
        NSData *final=ReadPixels(q,color,4,MTLBlitOptionNone);
        ok=final!=nil&&![final isEqualToData:worldColor]&&[final writeToFile:[prefix stringByAppendingString:@".native-overlay.bgra"] atomically:YES]&&
           [worldDepth isEqualToData:ReadPixels(q,ds,4,MTLBlitOptionDepthFromDepthStencil)]&&[worldStencil isEqualToData:ReadPixels(q,ds,1,MTLBlitOptionStencilFromDepthStencil)];
        if(ok)NSLog(@"Actual Harbor native color-only HUD at %@ (%lux%lu): visible delta and exact world depth/stencil. Compare against bundled reference PNG before accepting.",name,(unsigned long)w,(unsigned long)h);
    }
    return ok;
}
