#import "TrackRender.h"
#import "../../mesh/Mesh.h"

// MARK: - Directional stencil pass

// Bit 7 excludes non-road receivers from the approximate car hulls.
// The low seven bits count oriented intersections behind the visible surface.
enum { OutsideDeck=128, Crossings=127, Leases=3 };

static id<MTLRenderPipelineState> Program(id<MTLLibrary> lib, NSString *vertex, NSString *fragment) {
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.label=vertex;
    d.vertexFunction=[lib newFunctionWithName:vertex];
    d.stencilAttachmentPixelFormat=d.depthAttachmentPixelFormat=TrackShadowFormat;
    MTLRenderPipelineColorAttachmentDescriptor *color=d.colorAttachments[0];
    color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    color.writeMask=MTLColorWriteMaskNone;
    if (fragment) {
        d.fragmentFunction=[lib newFunctionWithName:fragment];
        color.writeMask=MTLColorWriteMaskAlpha;
        color.blendingEnabled=YES;
        color.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    }
    NSError *error=nil;
    id<MTLRenderPipelineState> state=[lib.device newRenderPipelineStateWithDescriptor:d error:&error];
    if (!state) NSLog(@"Circuit stencil pipeline %@: %@",vertex,error);
    return state;
}

typedef NS_ENUM(unsigned, ShadowStep) { MarkDeck, WorldCount, CarCount, Resolve, StepCount };
static id<MTLDepthStencilState> State(id<MTLDevice> device, ShadowStep step) {
    MTLDepthStencilDescriptor *d=[MTLDepthStencilDescriptor new];
    d.depthCompareFunction=step==Resolve ? MTLCompareFunctionAlways : MTLCompareFunctionGreaterEqual;
    MTLStencilDescriptor *front=[MTLStencilDescriptor new];
    if (step==MarkDeck) {
        front.writeMask=OutsideDeck;
        front.depthStencilPassOperation=MTLStencilOperationReplace;
        d.frontFaceStencil=d.backFaceStencil=front;
    } else if (step==Resolve) {
        front.readMask=Crossings;
        front.stencilCompareFunction=MTLCompareFunctionNotEqual;
        d.frontFaceStencil=d.backFaceStencil=front;
    } else {
        front.writeMask=Crossings;
        if (step==CarCount) {
            front.readMask=OutsideDeck;
            front.stencilCompareFunction=MTLCompareFunctionEqual;
        }
        MTLStencilDescriptor *back=[front copy];
        front.depthFailureOperation=MTLStencilOperationDecrementWrap;
        back.depthFailureOperation=MTLStencilOperationIncrementWrap;
        d.frontFaceStencil=front;
        d.backFaceStencil=back;
    }
    return [device newDepthStencilStateWithDescriptor:d];
}

@implementation TrackVolumes {
    id<MTLDevice> _device;
    id<MTLTexture> _depth;
    id<MTLRenderPipelineState> _mark,_count,_resolve;
    id<MTLDepthStencilState> _states[StepCount];
    NSArray<MeshSunVolume *> *_spans;
    simd_float4 *_bounds;
    simd_float3 _sun;
    NSMutableArray<SCNNode *> *_cars;
    NSMutableArray<MeshShadowHull *> *_hulls;
    MeshShadowBatch *_moving;
    id<MTLBuffer> _storage[Leases];
    dispatch_semaphore_t _idle[Leases];
    unsigned _next;
}

- (void)dealloc { free(_bounds); }

- (instancetype)initWithLibrary:(id<MTLLibrary>)library sun:(simd_float3)sun
                            mesh:(MeshBuilder *)mesh ends:(NSData *)ends lampPairs:(NSData *)pairs {
    if (!(self=[super init])) return nil;
    _device=library.device;
    _sun=sun;
    _mark=Program(library,@"trackReceiver",nil);
    _count=Program(library,@"trackVolume",nil);
    _resolve=Program(library,@"trackScreen",@"trackShadeShadow");
    if (!_mark || !_count || !_resolve) return nil;
    for (unsigned i=0;i<StepCount;i++)
        if (!(_states[i]=State(_device,i))) return nil;
    if (![self bake:mesh ends:ends lampPairs:pairs]) return nil;
    _moving=[[MeshShadowBatch alloc] initWithSun:sun];
    _cars=[NSMutableArray array];
    _hulls=[NSMutableArray array];
    for (unsigned i=0;i<Leases;i++) _idle[i]=dispatch_semaphore_create(1);
    return self;
}

// MARK: - Static circuit
// All posts and arms reuse one sealed box during construction. The thin
// emissive strips belong to the same silhouette and need no extra caster.
static MeshShadowHull *SparHull(void) {
    const simd_float3 points[]={
        {-.5,-.5,-.5},{.5,-.5,-.5},{.5,-.5,.5},{-.5,-.5,.5},
        {-.5,.5,-.5},{.5,.5,-.5},{.5,.5,.5},{-.5,.5,.5},
    };
    const MeshShadowFace faces[]={
        {4,7,6},{4,6,5},{0,1,2},{0,2,3},{0,4,5},{0,5,1},
        {3,2,6},{3,6,7},{0,3,7},{0,7,4},{1,5,6},{1,6,2},
    };
    return [MeshShadowHull points:points count:8 faces:faces count:12 closed:YES];
}

// Each material's index stream follows construction order. Rejoin coincident
// seams within a span, then discard the topology once the sun volume is baked.
- (BOOL)bake:(MeshBuilder *)mesh ends:(NSData *)ends lampPairs:(NSData *)pairs {
    const simd_float3 *positions=mesh.positions.bytes;
    NSArray<NSData *> *groups=mesh.indices;
    NSUInteger cursor[CourseSlotCount]={0}, count=ends.length/sizeof(uint32_t);
    const uint32_t *end=ends.bytes;
    if (!count || groups.count!=CourseSlotCount ||
        end[count-1]!=mesh.positions.length/sizeof(*positions)) return NO;
    _bounds=calloc(count,sizeof(*_bounds));
    if (!_bounds) return NO;
    id<MTLDevice> device=_device;
    MeshShadowBatch *batch=[[MeshShadowBatch alloc] initWithSun:_sun];
    NSMutableArray *spans=[NSMutableArray arrayWithCapacity:count];
    NSMutableData *triangles=[NSMutableData data];
    const TrackLampPair *lamps=pairs.bytes;
    NSUInteger lamp=0, lampCount=pairs.length/sizeof(*lamps);
    MeshShadowHull *spar=SparHull();
    if (!spar) return NO;
    NSUInteger bytes=0;
    for (NSUInteger i=0;i<count;i++) @autoreleasepool {
        uint32_t first=i ? end[i-1] : 0, n=end[i]-first;
        if (!n || n>=UINT16_MAX) return NO;
        triangles.length=0;
        for (unsigned slot=0;slot<CourseSlotCount;slot++) {
            NSData *group=groups[slot];
            const uint32_t *indices=group.bytes;
            NSUInteger total=group.length/sizeof(*indices);
            while (cursor[slot]<total && indices[cursor[slot]]<end[i]) {
                const uint32_t *f=indices+cursor[slot];
                if (total-cursor[slot]<3 || f[0]<first || f[1]-first>=n || f[2]-first>=n) return NO;
                MeshShadowFace face={f[0]-first,f[1]-first,f[2]-first};
                [triangles appendBytes:&face length:sizeof(face)];
                cursor[slot]+=3;
            }
        }
        MeshShadowHull *hull=[MeshShadowHull weldedPoints:positions+first count:n faces:triangles.bytes
                                                   count:triangles.length/sizeof(MeshShadowFace)];
        if (!hull) return NO;
        [batch reset];
        [batch add:hull transform:matrix_identity_float4x4];
        simd_float3 low=positions[first],high=low;
        for (unsigned j=first+1;j<end[i];j++) {
            low=simd_min(low,positions[j]);
            high=simd_max(high,positions[j]);
        }
        for (;lamp<lampCount && lamps[lamp].span==i;lamp++) {
            for (unsigned j=0;j<4;j++) {
                simd_float4x4 pose=lamps[lamp].spars[j];
                [batch add:spar transform:pose];
                simd_float3 extent=.5f*(simd_abs(pose.columns[0].xyz)+simd_abs(pose.columns[1].xyz)+
                                        simd_abs(pose.columns[2].xyz));
                low=simd_min(low,pose.columns[3].xyz-extent);
                high=simd_max(high,pose.columns[3].xyz+extent);
            }
        }
        MeshSunVolume *volume=[batch upload:^id<MTLBuffer>(NSUInteger length) {
            return [device newBufferWithLength:length options:MTLResourceStorageModeShared];
        }];
        if (!volume) return NO;
        _bounds[i]=simd_make_float4(.5f*(low+high),.5f*simd_length(high-low));
        [spans addObject:volume];
        bytes+=volume.bufferByteCount;
    }
    for (unsigned slot=0;slot<CourseSlotCount;slot++)
        if (cursor[slot]*sizeof(uint32_t)!=groups[slot].length) return NO;
    if (lamp!=lampCount) return NO;
    _spans=spans;
    NSLog(@"Circuit stencil shadows: %lu spans, %lu bytes",(unsigned long)count,(unsigned long)bytes);
    return YES;
}

// MARK: - Moving cars
- (void)registerHull:(MeshShadowHull *)hull node:(SCNNode *)node {
    [_cars addObject:node];
    [_hulls addObject:hull];
}

- (MeshSunVolume *)cars:(id<MTLCommandBuffer>)commands eye:(simd_float3)eye {
    [_moving reset];
    for (NSUInteger i=0;i<_cars.count;i++) {
        SCNNode *node=_cars[i];
        if (node.hidden || !node.parentNode) continue;
        simd_float4x4 pose=node.presentationNode.simdWorldTransform;
        if (simd_length_squared(pose.columns[3].xyz-eye)>160*160) continue;
        [_moving add:_hulls[i] transform:pose];
    }
    if (!_moving.vertexCount) return nil;
    // A command buffer owns this slot until completion, including GPU errors.
    unsigned slot=_next;
    _next=(_next+1)%Leases;
    dispatch_semaphore_t idle=_idle[slot];
    dispatch_semaphore_wait(idle,DISPATCH_TIME_FOREVER);
    [commands addCompletedHandler:^(id<MTLCommandBuffer> finished) { dispatch_semaphore_signal(idle); }];
    return [_moving upload:^id<MTLBuffer>(NSUInteger length) {
        if (self->_storage[slot].length<length)
            self->_storage[slot]=[self->_device newBufferWithLength:(length+4095)&~(NSUInteger)4095
                                                            options:MTLResourceStorageModeShared];
        return self->_storage[slot];
    }];
}

// MARK: - Tile-local depth and stencil
- (BOOL)prepare:(MTLRenderPassDescriptor *)pass {
    id<MTLTexture> target=pass.colorAttachments[0].texture;
    if (_depth.width!=target.width || _depth.height!=target.height) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:TrackShadowFormat
            width:target.width height:target.height mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget;
#if TARGET_OS_SIMULATOR
        d.storageMode=MTLStorageModePrivate;
#else
        d.storageMode=MTLStorageModeMemoryless;
#endif
        _depth=[_device newTextureWithDescriptor:d];
        if (!_depth) return NO;
    }
    pass.depthAttachment.texture=pass.stencilAttachment.texture=_depth;
    pass.depthAttachment.loadAction=MTLLoadActionDontCare;
    pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.stencilAttachment.clearStencil=OutsideDeck;
    pass.depthAttachment.storeAction=pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
    return YES;
}

- (void)markDeck:(id<MTLRenderCommandEncoder>)encoder {
    [encoder setStencilReferenceValue:0];
    [encoder setRenderPipelineState:_mark];
    [encoder setDepthStencilState:_states[MarkDeck]];
    [encoder setDepthBias:2 slopeScale:.1f clamp:0];
}

- (void)encode:(id<MTLRenderCommandEncoder>)encoder commands:(id<MTLCommandBuffer>)commands
           eye:(simd_float3)eye {
    [encoder setDepthBias:0 slopeScale:0 clamp:0];
    // Finite extrusions and the swept-sphere cutoff keep the far caps
    // inside the race camera's 2400 m far plane. Z-fail counts only
    // crossings behind a visible sample, so near clipping is safe.
    [encoder setRenderPipelineState:_count];
    [encoder setDepthStencilState:_states[WorldCount]];
    // Conservative swept bounds include casters outside the camera frustum.
    for (NSUInteger i=0;i<_spans.count;i++) {
        simd_float3 toCaster=_bounds[i].xyz-eye;
        float reach=simd_clamp(simd_dot(toCaster,_sun),0.f,(float)TrackShadowExtrusion);
        float radius=_bounds[i].w+TrackShadowReach;
        if (simd_length_squared(toCaster-_sun*reach)<=radius*radius) [_spans[i] draw:encoder];
    }
    [encoder setDepthStencilState:_states[CarCount]];
    [[self cars:commands eye:eye] draw:encoder];
    [encoder setRenderPipelineState:_resolve];
    [encoder setDepthStencilState:_states[Resolve]];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
}
@end
