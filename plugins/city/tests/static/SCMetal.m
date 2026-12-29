#import "StaticCity.h"

// MARK: - Static city submission
static id<MTLRenderPipelineState> Pipeline(SCStaticCity *city, BOOL sun) {
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[city->library newFunctionWithName:sun ? @"sunVertex" : @"cityVertex"];
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.layouts[0].stride=sizeof(SCVertex);
    v.attributes[0].format=MTLVertexFormatFloat3;
    if (!sun) {
        v.attributes[1].format=MTLVertexFormatChar3Normalized;
        v.attributes[1].offset=offsetof(SCVertex,normal);
        v.attributes[3].format=MTLVertexFormatUChar4Normalized;
        v.attributes[3].offset=offsetof(SCVertex,color);
        v.attributes[6].format=MTLVertexFormatFloat2;
        v.attributes[6].offset=offsetof(SCVertex,uv);
        p.fragmentFunction=[city->library newFunctionWithName:@"cityPixel"];
        p.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
    }
    p.vertexDescriptor=v;
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError *error=nil;
    id<MTLRenderPipelineState> pipeline=[city->device newRenderPipelineStateWithDescriptor:p error:&error];
    SCRequire(pipeline!=nil,error.localizedDescription);
    return pipeline;
}

static id<MTLDepthStencilState> Depth(id<MTLDevice> device,BOOL sun) {
    MTLDepthStencilDescriptor *desc=[MTLDepthStencilDescriptor new];
    desc.depthCompareFunction=sun ? MTLCompareFunctionLessEqual : MTLCompareFunctionGreaterEqual;
    desc.depthWriteEnabled=YES;
    return [device newDepthStencilStateWithDescriptor:desc];
}

static BOOL Visible(const SCBounds *box, const simd_float4 planes[6]) {
    for (int i=0;i<6;i++) {
        simd_float4 p=planes[i];
        simd_float3 far=simd_select(box->low,box->high,p.xyz>=0);
        if (simd_dot(p.xyz,far)+p.w<0) return NO;
    }
    return YES;
}

static void Draw(SCStaticCity *city,id<MTLRenderCommandEncoder> encoder,SCFrame frame,BOOL sun) {
    simd_float4x4 t=simd_transpose(sun ? frame.light : frame.clip);
    simd_float4 x=t.columns[0],y=t.columns[1],z=t.columns[2],w=t.columns[3];
    simd_float4 planes[]={w+x,w-x,w+y,w-y,z,w-z};
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    [encoder setVertexBytes:&frame length:sizeof(frame) atIndex:2];
    [encoder setVertexBuffer:city->vertices offset:0 atIndex:0];
    if (!sun) [encoder setFragmentTexture:city->shadow atIndex:1];
    uint32_t texture=UINT32_MAX,flags=UINT32_MAX;
    for (uint32_t m=0;m<city->meshCount;m++) {
        const SCBounds *mesh=&city->meshes[m];
        if (!Visible(mesh,planes)) continue;
        [encoder setVertexBufferOffset:mesh->firstVertex*sizeof(SCVertex) atIndex:0];
        for (uint32_t i=mesh->firstDraw;i<mesh->firstDraw+mesh->draws;i++) {
            const SCDraw *draw=&city->draws[i];
            const SCGroup *g=&draw->group;
            if (sun && (g->flags&SCSky)) continue;
            if (flags!=g->flags) {
                flags=g->flags;
                [encoder setCullMode:(flags&SCDoubleSided) ? MTLCullModeNone : MTLCullModeBack];
            }
            if (!sun) {
                [encoder setVertexBytes:&g->flags length:sizeof(*g)-offsetof(SCGroup,flags) atIndex:3];
                if (texture!=g->texture) {
                    texture=g->texture;
                    [encoder setFragmentTexture:city->textures[texture] atIndex:0];
                }
            }
            [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:g->indexCount
                                indexType:g->indexWidth==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                              indexBuffer:city->indices indexBufferOffset:draw->offset];
        }
    }
    [encoder endEncoding];
}

// One camera-independent shadow map for the fixed mount, shared by both tests.
void SCBakeSun(SCStaticCity *city, id<MTLCommandQueue> queue) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
        width:SCShadowSize height:SCShadowSize mipmapped:NO];
    d.storageMode=MTLStorageModePrivate;
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    city->shadow=[city->device newTextureWithDescriptor:d];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.depthAttachment.texture=city->shadow;
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.storeAction=MTLStoreActionStore;
    pass.depthAttachment.clearDepth=1;
    id<MTLCommandBuffer> command=[queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder=[command renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:Pipeline(city,YES)];
    [encoder setDepthStencilState:Depth(city->device,YES)];
    [encoder setDepthBias:1 slopeScale:1.5 clamp:0];
    Draw(city,encoder,SCView(0),YES);
    [command commit];
    [command waitUntilCompleted];
    SCRequire(command.status==MTLCommandBufferStatusCompleted,command.error.localizedDescription);
}

#ifndef CITY_SCENEKIT
@implementation SCCityRenderer {
    SCStaticCity *_city;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLDepthStencilState> _depth;
}
- (instancetype)initWithCity:(SCStaticCity *)city {
    if (!(self=[super init])) return nil;
    _city=city;
    _pipeline=Pipeline(city,NO);
    _depth=Depth(city->device,NO);
    return self;
}
- (void)encode:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass
         angle:(float)angle time:(double)time {
    id<MTLRenderCommandEncoder> encoder=[command renderCommandEncoderWithDescriptor:pass];
    [encoder setRenderPipelineState:_pipeline];
    [encoder setDepthStencilState:_depth];
    Draw(_city,encoder,SCView(angle),NO);
}
@end
#endif
