#import "CityMetal.h"

// The high two bits identify the visible receiver. The other six bits
// count signed boundary crossings behind the nearest receiver, modulo 64.
enum { Count=0xff^LCShadowActor };

static id<MTLRenderPipelineState> Program(id<MTLDevice> device,id<MTLLibrary> library,NSString *fragment) {
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    LCCityAttachments(p);
    NSString *vertex=[fragment isEqual:@"leafCoverage"] ? @"leafVolume" : fragment ? @"resolveVertex" : @"volumeVertex";
    p.vertexFunction=[library newFunctionWithName:vertex];
    if (fragment) p.fragmentFunction=[library newFunctionWithName:fragment];
    if ([fragment isEqual:@"resolveShadow"]) {
        p.colorAttachments[0].writeMask=MTLColorWriteMaskAll;
        p.colorAttachments[3].writeMask=MTLColorWriteMaskRed;
    }
    NSError *error=nil;
    id<MTLRenderPipelineState> result=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if (!result) [NSException raise:@"CityShadows" format:@"%@",error];
    return result;
}

static id<MTLDepthStencilState> Crossings(id<MTLDevice> device,uint32_t exclude,BOOL cutout) {
    MTLDepthStencilDescriptor *state=[MTLDepthStencilDescriptor new];
    state.depthCompareFunction=MTLCompareFunctionGreaterEqual;
    MTLStencilDescriptor *front=[MTLStencilDescriptor new];
    front.readMask=exclude;
    front.writeMask=Count;
    // The proxy encloses a moving model. It shades the street without
    // darkening the model inside it. World casters affect both surfaces.
    front.stencilCompareFunction=exclude ? MTLCompareFunctionEqual : MTLCompareFunctionAlways;
    MTLStencilDescriptor *back=[front copy];
    if (cutout) {
        // The inverse depth test runs the alpha fragment only for the
        // crossings that matter. A discarded sample cannot change stencil.
        state.depthCompareFunction=MTLCompareFunctionLess;
        front.depthStencilPassOperation=MTLStencilOperationDecrementWrap;
        back.depthStencilPassOperation=MTLStencilOperationIncrementWrap;
    } else {
        front.depthFailureOperation=MTLStencilOperationDecrementWrap;
        back.depthFailureOperation=MTLStencilOperationIncrementWrap;
    }
    state.frontFaceStencil=front;
    state.backFaceStencil=back;
    return [device newDepthStencilStateWithDescriptor:state];
}

static id<MTLDepthStencilState> Select(id<MTLDevice> device,uint32_t mask,BOOL writeDepth) {
    MTLDepthStencilDescriptor *state=[MTLDepthStencilDescriptor new];
    state.depthCompareFunction=MTLCompareFunctionAlways;
    state.depthWriteEnabled=writeDepth;
    MTLStencilDescriptor *test=[MTLStencilDescriptor new];
    test.stencilCompareFunction=MTLCompareFunctionNotEqual;
    test.readMask=mask;
    state.frontFaceStencil=state.backFaceStencil=test;
    return [device newDepthStencilStateWithDescriptor:state];
}

@implementation LCVolumePass {
    id<MTLDevice> _device;
    id<MTLTexture> _stencil,_shaded,_worldDepth,_actorDepth;
    id<MTLRenderPipelineState> _volume,_leaves,_resolve,_restore;
    id<MTLDepthStencilState> _mark,_people,_vehicles,_world,_cutout,_inShadow,_onActor;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library {
    if (!(self=[super init])) return nil;
    _device=device;
    _volume=Program(device,library,nil);
    _leaves=Program(device,library,@"leafCoverage");
    _resolve=Program(device,library,@"resolveShadow");
    _restore=Program(device,library,@"restoreWorldDepth");
    MTLDepthStencilDescriptor *mark=[MTLDepthStencilDescriptor new];
    mark.depthCompareFunction=MTLCompareFunctionGreaterEqual;
    mark.depthWriteEnabled=YES;
    MTLStencilDescriptor *hit=[MTLStencilDescriptor new];
    hit.depthStencilPassOperation=MTLStencilOperationReplace;
    mark.frontFaceStencil=mark.backFaceStencil=hit;
    _mark=[device newDepthStencilStateWithDescriptor:mark];
    _people=Crossings(device,LCShadowPerson,NO);
    _vehicles=Crossings(device,LCShadowVehicle,NO);
    _world=Crossings(device,0,NO);
    _cutout=Crossings(device,0,YES);
    _inShadow=Select(device,Count,NO);
    _onActor=Select(device,LCShadowActor,YES);
    return self;
}

- (void)prepare:(MTLRenderPassDescriptor *)pass {
    id<MTLTexture> target=pass.colorAttachments[0].texture;
    if (_coverage.width!=target.width || _coverage.height!=target.height) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatStencil8
            width:target.width height:target.height mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget;
        d.storageMode=[_device supportsFamily:MTLGPUFamilyApple1] ? MTLStorageModeMemoryless : MTLStorageModePrivate;
        _stencil=[_device newTextureWithDescriptor:d];
        d.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
        _shaded=[_device newTextureWithDescriptor:d];
        d.pixelFormat=MTLPixelFormatR32Float;
        _worldDepth=[_device newTextureWithDescriptor:d];
        d.pixelFormat=MTLPixelFormatR16Float;
        _actorDepth=[_device newTextureWithDescriptor:d];
        d.pixelFormat=MTLPixelFormatR8Unorm;
        d.storageMode=MTLStorageModePrivate;
        d.usage|=MTLTextureUsageShaderRead;
        _coverage=[_device newTextureWithDescriptor:d];
        if (!_stencil || !_shaded || !_worldDepth || !_actorDepth || !_coverage)
            [NSException raise:@"CityShadows" format:@"Cannot allocate city render attachments"];
    }
    pass.stencilAttachment.texture=_stencil;
    pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
    pass.stencilAttachment.clearStencil=0;
    pass.colorAttachments[1].texture=_shaded;
    pass.colorAttachments[2].texture=_worldDepth;
    pass.colorAttachments[3].texture=_coverage;
    pass.colorAttachments[4].texture=_actorDepth;
    for (unsigned i=1;i<=4;i++) {
        pass.colorAttachments[i].loadAction=MTLLoadActionClear;
        pass.colorAttachments[i].clearColor=MTLClearColorMake(0,0,0,0);
        pass.colorAttachments[i].storeAction=i==3 ? MTLStoreActionStore : MTLStoreActionDontCare;
    }
}

- (void)beginReceivers:(id<MTLRenderCommandEncoder>)encoder {
    [encoder setCullMode:MTLCullModeNone];
    [encoder setDepthStencilState:_mark];
}

- (void)beginLeaves:(id<MTLRenderCommandEncoder>)encoder frame:(const RCFrame *)frame {
    [encoder setStencilReferenceValue:0];
    [encoder setDepthStencilState:_cutout];
    [encoder setRenderPipelineState:_leaves];
    [encoder setDepthClipMode:MTLDepthClipModeClamp];
    [encoder setVertexBytes:frame length:sizeof(*frame) atIndex:1];
    float x=1/frame->projection.columns[0].x,y=1/frame->projection.columns[1].y;
    simd_float4 ray={2*x/_coverage.width,-2*y/_coverage.height,-x,y};
    [encoder setFragmentBytes:&ray length:sizeof(ray) atIndex:0];
    [encoder setFragmentBytes:frame length:sizeof(*frame) atIndex:1];
}

- (void)resolve:(id<MTLRenderCommandEncoder>)encoder actors:(LCActorVolumes *)actors
          world:(NSArray<RCSunVolume *> *)world clip:(simd_float4x4)clip extrusion:(simd_float4)extrusion {
    [encoder setStencilReferenceValue:0];
    [encoder setRenderPipelineState:_volume];
    [encoder setDepthClipMode:MTLDepthClipModeClamp];
    [encoder setVertexBytes:&clip length:sizeof(clip) atIndex:1];
    [encoder setVertexBytes:&extrusion length:sizeof(extrusion) atIndex:2];
    [encoder setDepthStencilState:_people];
    [actors.people draw:encoder];
    [encoder setDepthStencilState:_vehicles];
    [actors.vehicles draw:encoder];
    [encoder setDepthStencilState:_world];
    for (RCSunVolume *volume in world) [volume draw:encoder];
    [encoder setDepthClipMode:MTLDepthClipModeClip];
    [encoder setRenderPipelineState:_resolve];
    [encoder setDepthStencilState:_inShadow];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder setRenderPipelineState:_restore];
    [encoder setDepthStencilState:_onActor];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
}
@end
