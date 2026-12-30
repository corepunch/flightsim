#import "CityMetal.h"
#import <CoreGraphics/CoreGraphics.h>
#if TARGET_OS_OSX
#import <AppKit/NSImage.h>
#endif

// Mesh and image keys belong to the live actor assets. The table releases
// retired resources, while Metal retains any referenced by an in-flight draw.
typedef struct {
    simd_float4x4 modelView;
    LCActorSurface surface;
} ActorInstance;
_Static_assert(sizeof(ActorInstance)==192,"Actor shader ABI");
typedef struct {
    __unsafe_unretained id<MTLBuffer> vertices,skin,indices;
    __unsafe_unretained id<MTLTexture> maps[6];
    uint32_t first,count,instance;
    uint8_t receiver,cull,alpha;
    float depth;
} ActorDraw;

static int CompareDraws(const void *pa,const void *pb) {
    const ActorDraw *a=pa,*b=pb;
    if (a->alpha!=b->alpha) return a->alpha-b->alpha;
    if (a->alpha && a->depth!=b->depth) return a->depth<b->depth ? -1 : 1;
    if (a->receiver!=b->receiver) return a->receiver-b->receiver;
    if (a->cull!=b->cull) return a->cull-b->cull;
    if (a->indices!=b->indices) return (uintptr_t)a->indices<(uintptr_t)b->indices ? -1 : 1;
    if (a->first!=b->first) return a->first<b->first ? -1 : 1;
    if (a->count!=b->count) return a->count<b->count ? -1 : 1;
    if (a->vertices!=b->vertices) return (uintptr_t)a->vertices<(uintptr_t)b->vertices ? -1 : 1;
    if (a->skin!=b->skin) return (uintptr_t)a->skin<(uintptr_t)b->skin ? -1 : 1;
    return memcmp(a->maps,b->maps,sizeof(a->maps));
}

@implementation LCActorBatch {
    id<MTLDevice> _device;
    id<MTLRenderPipelineState> _programs[2];
    id<MTLDepthStencilState> _glass;
    id<MTLTexture> _white,_cube;
    NSMapTable *_assets;
    dispatch_group_t _prefetch;
    id _pendingImage;
    id<MTLTexture> _pendingTexture;
    BOOL _wanted;
    id<MTLBlitCommandEncoder> _blit;
    id<MTLCommandBuffer> _commands;
    NSMutableData *_draws,*_rows;
    id<MTLBuffer> _instances;
    RCShadowAllocate _allocate;
    NSUInteger _count,_opaque;
    simd_float4x4 _view;
    simd_float2 _tangent,_normal;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library {
    if (!(self=[super init])) return nil;
    _device=device;
    _assets=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality
                                  valueOptions:NSPointerFunctionsStrongMemory];
    _draws=[NSMutableData data]; _rows=[NSMutableData data];
    for (unsigned alpha=0;alpha<2;alpha++) {
        MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
        LCCityAttachments(d);
        d.vertexFunction=[library newFunctionWithName:@"actorVertex"];
        d.fragmentFunction=[library newFunctionWithName:@"actorFragment"];
        d.colorAttachments[0].writeMask=MTLColorWriteMaskAll;
        if (alpha) {
            d.colorAttachments[0].blendingEnabled=YES;
            d.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorOne;
            d.colorAttachments[0].sourceAlphaBlendFactor=MTLBlendFactorOne;
            d.colorAttachments[0].destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
            d.colorAttachments[0].destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
        } else {
            d.colorAttachments[1].writeMask=MTLColorWriteMaskAll;
            d.colorAttachments[2].writeMask=MTLColorWriteMaskRed;
        }
        NSError *error=nil;
        _programs[alpha]=[device newRenderPipelineStateWithDescriptor:d error:&error];
        if (!_programs[alpha]) [NSException raise:@"CityActors" format:@"%@",error];
    }
    MTLDepthStencilDescriptor *depth=[MTLDepthStencilDescriptor new];
    depth.depthCompareFunction=MTLCompareFunctionGreaterEqual;
    _glass=[device newDepthStencilStateWithDescriptor:depth];
    uint32_t white=UINT32_MAX;
    for (unsigned i=0;i<2;i++) {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
            width:1 height:1 mipmapped:NO];
        if (i) d.textureType=MTLTextureTypeCube;
        d.storageMode=MTLStorageModeShared;
        id<MTLTexture> t=[device newTextureWithDescriptor:d];
        for (int face=0;face<(i?6:1);face++)
            [t replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 slice:face withBytes:&white bytesPerRow:4 bytesPerImage:4];
        if (i) _cube=t; else _white=t;
    }
    return self;
}

- (id<MTLBuffer>)buffer:(NSData *)data {
    id<MTLBuffer> b=[_assets objectForKey:data];
    if (!b) {
        b=_allocate(data.length);
        if (!b) [NSException raise:@"CityActors" format:@"Unable to upload %lu bytes",(unsigned long)data.length];
        memcpy(b.contents,data.bytes,data.length);
        [_assets setObject:b forKey:data];
    }
    return b;
}

static id<MTLTexture> UploadImage(id<MTLDevice> device,id key,BOOL cube) {
    id raster=cube ? [key firstObject] : key;
    CGImageRef ref=(__bridge CGImageRef)raster;
#if TARGET_OS_OSX
    // The character pack can fall back to AppKit for a multi-representation atlas.
    if (!cube && [raster isKindOfClass:NSImage.class])
        ref=[(NSImage *)raster CGImageForProposedRect:NULL context:nil hints:nil];
#endif
    if (!ref || CFGetTypeID(ref)!=CGImageGetTypeID())
        [NSException raise:@"CityActors" format:@"Missing actor image"];
    NSUInteger w=CGImageGetWidth(ref),h=CGImageGetHeight(ref);
    if (!w || !h || (cube && (w!=h || [key count]!=6))) [NSException raise:@"CityActors" format:@"Invalid image"];
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB
        width:w height:h mipmapped:YES];
    if (cube) d.textureType=MTLTextureTypeCube;
    d.storageMode=MTLStorageModeShared;
    d.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> t=[device newTextureWithDescriptor:d];
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(NULL,w,h,8,w*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx || !t) [NSException raise:@"CityActors" format:@"Cannot allocate actor texture"];
    CGContextSetBlendMode(ctx,kCGBlendModeCopy);
    for (NSUInteger i=0;i<(cube?6:1);i++) {
        CGImageRef image=cube ? (__bridge CGImageRef)[key objectAtIndex:i] : ref;
        CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
        [t replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 slice:i withBytes:CGBitmapContextGetData(ctx)
             bytesPerRow:w*4 bytesPerImage:w*h*4];
    }
    CGContextRelease(ctx);
    return t;
}

- (void)prefetchImage:(CGImageRef)image {
    id key=(__bridge id)image;
    if (!key) return;
    if (_pendingImage==key) { _wanted=YES; return; }
    if (_prefetch || [_assets objectForKey:key]) return;
    _pendingImage=key;
    _wanted=YES;
    _prefetch=dispatch_group_create();
    dispatch_group_async(_prefetch,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool { self->_pendingTexture=UploadImage(self->_device,key,NO); }
    });
}

- (id<MTLTexture>)texture:(id)key cube:(BOOL)cube {
    if (!key) return cube?_cube:_white;
    id<MTLTexture> t=[_assets objectForKey:key];
    if (t) return t;
    if ([key conformsToProtocol:@protocol(MTLTexture)]) return key;
    // The worker writes only its own base level. Publish and encode mips on
    // the render thread, in the consuming command buffer. Never wait on a miss.
    if (_pendingImage==key && !dispatch_group_wait(_prefetch,DISPATCH_TIME_NOW))
        t=_pendingTexture;
    if (!t) t=UploadImage(_device,key,cube);
    if (t.mipmapLevelCount>1) {
        if (!_blit) _blit=[_commands blitCommandEncoder];
        [_blit generateMipmapsForTexture:t];
    }
    [_assets setObject:t forKey:key];
    return t;
}

- (BOOL)visible:(simd_float3)center radius:(float)radius {
    simd_float3 p=simd_mul(_view,simd_make_float4(center,1)).xyz;
    simd_float2 d=simd_abs(p.xy)+_tangent*p.z;
    return p.z<=radius && simd_all(d<=_normal*radius);
}

- (void)submit:(NSData *)vertices skin:(id<MTLBuffer>)skin indices:(NSData *)indices range:(NSRange)range
     transform:(simd_float4x4)transform surface:(LCActorSurface)surface maps:(LCActorMaps)maps receiver:(uint32_t)receiver {
    if (!range.length) return;
    NSCAssert(NSMaxRange(range)<=indices.length/2 && range.length%3==0,@"Invalid actor range");
    if (_count==_draws.length/sizeof(ActorDraw)) {
        NSUInteger capacity=MAX(64,_count*2);
        _draws.length=capacity*sizeof(ActorDraw);
        _rows.length=capacity*sizeof(ActorInstance);
    }
    ActorInstance *row=(ActorInstance *)_rows.mutableBytes+_count;
    row->modelView=simd_mul(_view,transform);
    if (skin) surface.flags|=LCActorSkinned;
    row->surface=surface;
    ActorDraw *draw=(ActorDraw *)_draws.mutableBytes+_count;
    *draw=(ActorDraw){.vertices=[self buffer:vertices],.skin=skin,.indices=[self buffer:indices],
        .maps={[self texture:maps.diffuse cube:NO],[self texture:maps.environment cube:YES],
               [self texture:maps.detail cube:NO],[self texture:maps.badge cube:NO],
               [self texture:maps.wear cube:NO],[self texture:maps.shade cube:NO]},
        .first=(uint32_t)range.location,.count=(uint32_t)range.length,.instance=(uint32_t)_count,
        .receiver=receiver,.cull=(surface.flags&LCActorDouble)?MTLCullModeNone:MTLCullModeBack,
        .alpha=(surface.flags&LCActorGlass)!=0,.depth=row->modelView.columns[3].z};
    _count++;
}

- (void)prepare:(id<MTLCommandBuffer>)commands frame:(const RCFrame *)frame
         source:(id<LCActorSource>)source shadows:(LCActorVolumes *)shadows allocate:(RCShadowAllocate)allocate {
    _count=_opaque=_drawCalls=_triangles=0;
    _view=frame->viewTransform;
    _tangent=1.f/(simd_float2){frame->projection.columns[0].x,frame->projection.columns[1].y};
    _normal=(simd_float2){hypotf(1,_tangent.x),hypotf(1,_tangent.y)};
    _commands=commands; _allocate=allocate;
    _wanted=NO;
    [source submitActors:self shadows:shadows];
    if (_prefetch && (!_wanted || [_assets objectForKey:_pendingImage]) &&
        !dispatch_group_wait(_prefetch,DISPATCH_TIME_NOW)) {
        _pendingTexture=nil;
        _pendingImage=nil;
        _prefetch=nil;
    }
    [_blit endEncoding]; _blit=nil; _commands=nil; _allocate=nil;
    if (!_count) return;
    ActorDraw *draws=_draws.mutableBytes;
    qsort(draws,_count,sizeof(*draws),CompareDraws);
    _instances=allocate(_count*sizeof(ActorInstance));
    ActorInstance *out=_instances.contents;
    const ActorInstance *rows=_rows.bytes;
    for (NSUInteger i=0;i<_count;i++) {
        out[i]=rows[draws[i].instance];
        if (!draws[i].alpha) _opaque++;
    }
}

- (void)draw:(id<MTLRenderCommandEncoder>)encoder transparent:(BOOL)transparent {
    NSUInteger start=transparent?_opaque:0,end=transparent?_count:_opaque;
    if (start<end) {
        [encoder setRenderPipelineState:_programs[transparent]];
        if (transparent) [encoder setDepthStencilState:_glass];
        [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
        [encoder setVertexBuffer:_instances offset:0 atIndex:2];
        [encoder setFragmentBuffer:_instances offset:0 atIndex:2];
        const ActorDraw *draws=_draws.bytes,*prev=NULL;
        for (NSUInteger i=start;i<end;) {
            const ActorDraw *d=&draws[i];
            NSUInteger j=i+1;
            while (j<end && !CompareDraws(d,draws+j)) j++;
            if (!prev || prev->receiver!=d->receiver) [encoder setStencilReferenceValue:d->receiver];
            if (!prev || prev->cull!=d->cull) [encoder setCullMode:d->cull];
            if (!prev || prev->vertices!=d->vertices) [encoder setVertexBuffer:d->vertices offset:0 atIndex:0];
            if (!prev || prev->skin!=d->skin || (!d->skin && prev->vertices!=d->vertices))
                [encoder setVertexBuffer:d->skin?:d->vertices offset:0 atIndex:3];
            for (unsigned k=0;k<6;k++) if (!prev || prev->maps[k]!=d->maps[k])
                [encoder setFragmentTexture:d->maps[k] atIndex:k];
            [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:d->count indexType:MTLIndexTypeUInt16
                indexBuffer:d->indices indexBufferOffset:d->first*2 instanceCount:j-i baseVertex:0 baseInstance:i];
            _drawCalls++; _triangles+=d->count/3*(j-i);
            prev=d; i=j;
        }
    }
    if (transparent) _instances=nil;
}
@end
