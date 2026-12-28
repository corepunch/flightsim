#import "Review.h"
#import "../../mesh/Mesh.h"

// Keep two different junctions in view on opposite sides of a page break.
// The intervening off-camera heads exercise the same publication path.
@interface SignalTestMap : NSObject
@end
@implementation SignalTestMap
- (NSArray *)signals {
    NSMutableArray *result=[NSMutableArray array];
    for (NSUInteger i=0;i<25;i++) {
        float x=i==0 ? -1 : i==24 ? 1 : 100+i;
        [result addObject:@{@"heads":@[
            @{@"point":@[@(x),@0],@"travel":@[@0,@(-1)],@"stage":@0},
            @{@"point":@[@(x),@0],@"travel":@[@0,@(-1)],@"stage":@(-1)}]}];
    }
    return result;
}
- (LCSignalCycle)signalCycle:(NSInteger)index { return (LCSignalCycle){1,index ? 12 : 0,1}; }
- (float)bed:(simd_float2)point { return 0; }
@end

enum { Side=256 };
static NSData *Frame(SCNRenderer *renderer,id<MTLCommandQueue> queue,float time) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                             width:Side height:Side mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;
    d.storageMode=MTLStorageModeShared;
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    id<MTLTexture> color=[queue.device newTextureWithDescriptor:d];
    pass.colorAttachments[0].texture=color;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    d.pixelFormat=MTLPixelFormatDepth32Float;
    d.storageMode=MTLStorageModePrivate;
    pass.depthAttachment.texture=[queue.device newTextureWithDescriptor:d];
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.clearDepth=1;
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    [renderer renderAtTime:time viewport:CGRectMake(0,0,Side,Side) commandBuffer:commands passDescriptor:pass];
    [commands commit];
    [commands waitUntilCompleted];
    ReviewRequire(color && commands.status==MTLCommandBufferStatusCompleted,@"Signal render failed");
    NSMutableData *pixels=[NSMutableData dataWithLength:Side*Side*4];
    [color getBytes:pixels.mutableBytes bytesPerRow:Side*4 fromRegion:MTLRegionMake2D(0,0,Side,Side) mipmapLevel:0];
    return pixels;
}

int main(void) { @autoreleasepool {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(MeshSurfaceLibrary(device)!=nil,@"Native Metal and MeshSurface library required");
    id<MTLCommandQueue> queue=[device newCommandQueue];
    NSMutableArray *street=[NSMutableArray array];
    for (int i=0;i<60;i++) [street addObject:LCCityMaterial(0x171717,YES)];
    SCNRenderer *renderers[2];
    LCSignalRenderer *signals[2];
    for (int i=0;i<2;i++) {
        SCNRenderer *r=renderers[i]=[SCNRenderer rendererWithDevice:device options:nil];
        SCNScene *scene=r.scene=SCNScene.scene;
        SCNNode *eye=SCNNode.node;
        eye.camera=SCNCamera.camera;
        eye.camera.usesOrthographicProjection=YES;
        eye.camera.orthographicScale=3.4;
        eye.position=SCNVector3Make(0,2.8,5);
        [scene.rootNode addChildNode:eye];
        r.pointOfView=eye;
        signals[i]=[[LCSignalRenderer alloc] initWithCity:(id)[SignalTestMap new] parent:scene.rootNode
                                                  street:street device:i ? device : nil];
        NSMutableSet *pages=[NSMutableSet set];
        for (SCNNode *node in scene.rootNode.childNodes)
            for (SCNMaterial *m in node.geometry.materials) if (m.program) [pages addObject:m];
        ReviewRequire(pages.count==(i ? 2 : 0),@"Missing surface page or broken fallback");
    }
    const float times[]={0,5,17,23,32};
    NSData *previous=nil;
    for (NSUInteger step=0;step<sizeof(times)/sizeof(*times);step++) @autoreleasepool {
        float time=times[step];
        for (int i=0;i<2;i++) {
            [signals[i] update:time];
            SCNScene *scene=renderers[i].scene;
            scene.fogColor=LCCityPaint(0x789abc,1);
            scene.fogStartDistance=step==4 ? 1 : 20;
            scene.fogEndDistance=step==4 ? 10 : 30;
            scene.fogDensityExponent=2;
            [signals[i] setFogStart:scene.fogStartDistance end:scene.fogEndDistance exponent:2];
        }
        NSMutableSet *paints=[NSMutableSet set];
        for (SCNNode *node in renderers[0].scene.rootNode.childNodes)
            for (SCNMaterial *m in node.geometry.materials) if (![street containsObject:m]) [paints addObject:m];
        ReviewRequire(paints.count>1 && paints.count<=5,@"Expected shared native off and lit finishes");
        [SCNTransaction flush];
        NSData *a=Frame(renderers[0],queue,time),*b=Frame(renderers[1],queue,time);
        const uint8_t *old=a.bytes,*now=b.bytes;
        int worst=0,changed=0;
        for (NSUInteger j=0;j<a.length;j++) {
            int delta=abs(old[j]-now[j]);
            worst=MAX(worst,delta);
            if (delta>2) changed++;
        }
        printf("SIGNALS t=%.0f channels>2=%d max=%d\n",time,changed,worst);
        ReviewRequire(changed==0,@"Signal color changed by more than two quantization steps");
        ReviewRequire(![previous isEqualToData:a],@"Control did not change phase");
        previous=a;
    }
    return 0;
}}
