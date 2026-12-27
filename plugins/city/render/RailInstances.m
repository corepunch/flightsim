#import "RailInstances.h"
#import "../../mesh/MeshPickableAttributes.h"

id<MTLLibrary> LCRailInstanceLibrary(id<MTLDevice> device) {
    NSBundle *bundle=NSBundle.mainBundle;
    NSURL *url=[bundle URLForResource:@"RailInstances" withExtension:@"metallib" subdirectory:@"shaders"];
    if(!url) {
        NSURL *bin=bundle.executableURL.URLByDeletingLastPathComponent;
        url=[bin URLByAppendingPathComponent:@"shaders/RailInstances.metallib"];
        if(![NSFileManager.defaultManager fileExistsAtPath:url.path])return nil;
    }
    return [device newLibraryWithURL:url error:NULL];
}

_Static_assert(sizeof(LCRailCover)==32,"Rail cover Metal instance ABI");

BOOL LCRailDrawCovers(id<MTLTexture> target,NSData *covers,simd_float2 origin) {
    id<MTLDevice> device=target.device;
    NSUInteger count=covers.length/sizeof(LCRailCover),width=target.width,height=target.height;
    if(!device||!count||!width||!height)return NO;
    id<MTLLibrary> library=LCRailInstanceLibrary(device);
    if(!library)return NO;
    id<MTLFunction> vertex=[library newFunctionWithName:@"RailCoverVS"];
    id<MTLFunction> fragment=[library newFunctionWithName:@"RailCoverPS"];
    if(!vertex||!fragment)return NO;
    MTLRenderPipelineDescriptor *pipelineDescriptor=[MTLRenderPipelineDescriptor new];
    pipelineDescriptor.vertexFunction=vertex;
    pipelineDescriptor.fragmentFunction=fragment;
    pipelineDescriptor.colorAttachments[0].pixelFormat=MTLPixelFormatR8Unorm;
    id<MTLRenderPipelineState> pipeline=[device newRenderPipelineStateWithDescriptor:pipelineDescriptor error:NULL];
    if(!pipeline)return NO;
    id<MTLBuffer> instances=[device newBufferWithBytes:covers.bytes length:covers.length options:MTLResourceStorageModeShared];
    simd_float4 frame={origin.x,origin.y,width,height};
    id<MTLCommandQueue> queue=[device newCommandQueue];
    id<MTLCommandBuffer> command=[queue commandBuffer];
    if(!instances || !command)return NO;
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=target;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    id<MTLRenderCommandEncoder> encoder=[command renderCommandEncoderWithDescriptor:pass];
    if(!encoder)return NO;
    [encoder setRenderPipelineState:pipeline];
    [encoder setViewport:(MTLViewport){0,0,(double)width,(double)height,0,1}];
    [encoder setVertexBuffer:instances offset:0 atIndex:0];
    [encoder setVertexBytes:&frame length:sizeof(frame) atIndex:1];
    [encoder setFragmentBytes:&frame length:sizeof(frame) atIndex:1];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:count];
    [encoder endEncoding];
    [command commit];
    [command waitUntilCompleted];
    return command.status==MTLCommandBufferStatusCompleted;
}

@implementation LCRailInstances {
    id<MTLRenderPipelineState> _pipeline;
    id<MTLCommandQueue> _queue;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if(!(self=[super init]))return nil;
    id<MTLLibrary> library=LCRailInstanceLibrary(device);
    MTLRenderPipelineDescriptor *desc=[MTLRenderPipelineDescriptor new];
    desc.vertexFunction=[library newFunctionWithName:@"railSurface"];
    desc.fragmentFunction=[library newFunctionWithName:@"railStore"];
    if(!desc.vertexFunction || !desc.fragmentFunction)return nil;
    desc.colorAttachments[0].pixelFormat=MTLPixelFormatR8Unorm;
    desc.inputPrimitiveTopology=MTLPrimitiveTopologyClassPoint;
    _pipeline=[device newRenderPipelineStateWithDescriptor:desc error:NULL];
    if(!_pipeline)return nil;
    _queue=[device newCommandQueueWithMaxCommandBufferCount:1];
    return _queue ? self : nil;
}

// The shader derives the grid analytically. Templates with equal vertex
// counts share a draw, even when they have different dimensions or caps.
static int CompareGrid(const void *a,const void *b) {
    uint32_t x=((const RailInstance *)a)->count,y=((const RailInstance *)b)->count;
    return (x>y)-(x<y);
}

- (id<MTLBuffer>)encode:(NSData *)section encoder:(id<MTLRenderCommandEncoder>)encoder {
    const RailMember *members=section.bytes;
    NSUInteger n=section.length/sizeof(*members);
    if(!n || n>UINT32_MAX)return nil;
    id<MTLDevice> device=_queue.device;
    id<MTLBuffer> data=[device newBufferWithLength:n*sizeof(RailInstance) options:MTLResourceStorageModeShared];
    if(!data)return nil;
    RailInstance *items=data.contents;
    NSUInteger total=0;
    for(NSUInteger i=0;i<n;++i) {
        RailMember m=members[i];
        simd_int3 d=m.divisions;
        if(simd_any(d<1) || simd_any(d>UINT16_MAX))return nil;
        uint64_t x=d.x+1,y=d.y+1,z=d.z+1;
        uint64_t vertices=2*(x*z+y*z+(m.capped ? x*y : 0));
        if(total+vertices>UINT16_MAX+1u)return nil;
        if(m.mitred && (m.capped || m.slot!=LCRailGirder || m.startAcross.y!=0 || m.endAcross.y!=0 || m.axes.columns[0].y!=0))return nil;
        int mode=m.mitred ? RailCurve : m.slot==LCRailWall ? RailWallUV : m.slot==LCRailTile ? RailTileUV : RailStraight;
        items[i]=(RailInstance){
            simd_make_float4(m.center,0),
            simd_make_float4(m.axes.columns[0],m.size.x),
            simd_make_float4(m.axes.columns[1],m.size.y),
            simd_make_float4(m.axes.columns[2],m.size.z),
            simd_make_float4(m.startAcross.xz,m.endAcross.xz),
            {(uint16_t)d.x,(uint16_t)d.y,(uint16_t)d.z,(uint16_t)mode},
            (uint32_t)total,(uint32_t)vertices
        };
        total+=vertices;
    }
    qsort(items,n,sizeof(*items),CompareGrid);
    id<MTLBuffer> surface=[device newBufferWithLength:total*sizeof(MeshPickableVertex) options:MTLResourceStorageModeShared];
    if(!surface)return nil;
    [encoder setFragmentBuffer:surface offset:0 atIndex:0];
    for(NSUInteger first=0;first<n;) {
        uint32_t vertices=items[first].count;
        NSUInteger next=first+1;
        while(next<n && items[next].count==vertices)++next;
        [encoder setVertexBuffer:data offset:first*sizeof(*items) atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:vertices instanceCount:next-first];
        first=next;
    }
    return surface;
}

- (NSArray<NSData *> *)surfaces:(NSArray<NSData *> *)sections {
    id<MTLCommandBuffer> commands=[_queue commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                                                      width:256 height:256 mipmapped:NO];
    descriptor.usage=MTLTextureUsageRenderTarget;
    descriptor.storageMode=MTLStorageModePrivate;
    id<MTLTexture> scratch=[_queue.device newTextureWithDescriptor:descriptor];
    if(!scratch)return nil;
    pass.colorAttachments[0].texture=scratch;
    pass.colorAttachments[0].loadAction=MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction=MTLStoreActionDontCare;
    id<MTLRenderCommandEncoder> encoder=[commands renderCommandEncoderWithDescriptor:pass];
    if(!encoder)return nil;
    [encoder setRenderPipelineState:_pipeline];
    NSMutableArray *results=[NSMutableArray arrayWithCapacity:sections.count];
    for(NSData *section in sections) {
        id<MTLBuffer> output=[self encode:section encoder:encoder];
        if(!output)break;
        // A separate lease per section lets any one of them retire first.
        NSData *bytes=[[NSData alloc] initWithBytesNoCopy:output.contents length:output.length
            deallocator:^(void *p,NSUInteger size){ (void)output; }];
        [results addObject:bytes];
    }
    [encoder endEncoding];
    if(results.count!=sections.count)return nil;
    [commands commit];
    [commands waitUntilCompleted];
    return commands.status==MTLCommandBufferStatusCompleted ? results : nil;
}
@end
