// Developer-only measurement of actual calls issued on SceneKit's supplied
// Metal command buffer. No private selectors, swizzling or in-game hooks.
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
@interface ColdMetalCounts : NSObject
@property NSUInteger draws,triangles,indirect;
@property(nonatomic,strong) NSMutableArray *encoders;
@end
@implementation ColdMetalCounts
@end
@interface ColdMetalObserver : NSProxy {
    id _real;
    __weak ColdMetalCounts *_counts;
    BOOL _encoder;
}
+ (id)observe:(id)obj counts:(ColdMetalCounts *)c encoder:(BOOL)encoder;
@end
@implementation ColdMetalObserver
+ (id)observe:(id)obj counts:(ColdMetalCounts *)c encoder:(BOOL)encoder {
    ColdMetalObserver *p=[ColdMetalObserver alloc];p->_real=obj;p->_counts=c;p->_encoder=encoder;return p;
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [_real methodSignatureForSelector:s]; }
- (BOOL)respondsToSelector:(SEL)s {return [_real respondsToSelector:s];}
- (BOOL)conformsToProtocol:(Protocol *)p {return [_real conformsToProtocol:p];}
- (Class)class {return [_real class];}
- (void)forwardInvocation:(NSInvocation *)inv {
    NSString *sel=NSStringFromSelector(inv.selector);
    if (!_encoder && [sel isEqual:@"renderCommandEncoderWithDescriptor:"]) {
        [inv invokeWithTarget:_real];__unsafe_unretained id native=nil;[inv getReturnValue:&native];
        if (!native) return;
        id proxy=[ColdMetalObserver observe:native counts:_counts encoder:YES];
        [_counts.encoders addObject:proxy];__unsafe_unretained id ret=proxy;[inv setReturnValue:&ret];return;
    }
    if (_encoder && ([sel hasPrefix:@"draw"] || [sel hasPrefix:@"executeCommandsInBuffer:"])) {
        _counts.draws++;
        if ([sel containsString:@"indirect"] || [sel hasPrefix:@"executeCommands"] || [sel containsString:@"Patches:"]) {
            _counts.indirect++;
        } else if ([sel hasPrefix:@"drawPrimitives:vertexStart:vertexCount:"] ||
                   [sel hasPrefix:@"drawIndexedPrimitives:indexCount:"]) {
            BOOL indexed=[sel hasPrefix:@"drawIndexed"];NSUInteger n=0,instances=1;MTLPrimitiveType t;
            [inv getArgument:&t atIndex:2];[inv getArgument:&n atIndex:indexed?3:4];
            if ([sel containsString:@"instanceCount:"]) [inv getArgument:&instances atIndex:indexed?7:5];
            if (t==MTLPrimitiveTypeTriangle) _counts.triangles+=(n/3)*instances;
            if (t==MTLPrimitiveTypeTriangleStrip && n>2) _counts.triangles+=(n-2)*instances;
        } else _counts.indirect++;
    }
    [inv invokeWithTarget:_real];
}
@end
static id<MTLTexture> ReviewTarget(id<MTLDevice> d,MTLPixelFormat format,CGSize size) {
    MTLTextureDescriptor *x=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:(NSUInteger)size.width height:(NSUInteger)size.height mipmapped:NO];
    x.usage=MTLTextureUsageRenderTarget;x.storageMode=MTLStorageModePrivate;return [d newTextureWithDescriptor:x];
}
static BOOL BenchRender(SCNRenderer *r,CGSize size,NSString *name) {
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=ReviewTarget(r.device,MTLPixelFormatBGRA8Unorm_sRGB,size);
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLTexture> z=ReviewTarget(r.device,MTLPixelFormatDepth32Float_Stencil8,size);
    pass.depthAttachment.texture=z;pass.stencilAttachment.texture=z;
    pass.depthAttachment.loadAction=pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.clearDepth=1;
    if (!z || !pass.colorAttachments[0].texture) return NO;
    NSMutableArray *cpus=[NSMutableArray array],*gpus=[NSMutableArray array];NSUInteger calls=0,tris=0,indirect=0;
    for (int i=0;i<18;i++) { @autoreleasepool {
        id<MTLCommandBuffer> cb=[r.commandQueue commandBuffer];ColdMetalCounts *once=nil;id<MTLCommandBuffer> sink=cb;
        if (i==17) {
            once=[ColdMetalCounts new];once.encoders=[NSMutableArray array];
            sink=[ColdMetalObserver observe:cb counts:once encoder:NO];
        }
        double t=CACurrentMediaTime();
        [r renderAtTime:2 viewport:(CGRect){CGPointZero,size} commandBuffer:sink passDescriptor:pass];
        double cpu=(CACurrentMediaTime()-t)*1000;
        [cb commit];[cb waitUntilCompleted];
        if (cb.status!=MTLCommandBufferStatusCompleted) { NSLog(@"%@ command buffer: %@",name,cb.error);return NO; }
        if (i>=5 && i<17) {
            [cpus addObject:@(cpu)];
            if (cb.GPUEndTime>cb.GPUStartTime && cb.GPUStartTime>0) [gpus addObject:@((cb.GPUEndTime-cb.GPUStartTime)*1000)];
        }
        if (once) {calls=once.draws;tris=once.triangles;indirect=once.indirect;}
    }}
    NSArray *c=[cpus sortedArrayUsingSelector:@selector(compare:)],*g=[gpus sortedArrayUsingSelector:@selector(compare:)];
    printf("METAL pose=%s draws=%lu directTriangles=%lu unknownIndirect=%lu warmSamples=%lu cpuEncodeMedianMs=%.3f gpuCommandMedianMs=%.3f gpuSamples=%lu\n",
           name.UTF8String,(unsigned long)calls,(unsigned long)tris,(unsigned long)indirect,(unsigned long)c.count,
           [c[c.count/2] doubleValue],g.count?[g[g.count/2] doubleValue]:-1.,(unsigned long)g.count);
    // A renderer/driver may use internal buffers; a zero is not a real draw count.
    if (!calls) NSLog(@"No draws observed in the supplied command buffer: draw count unavailable");
    return YES;
}

