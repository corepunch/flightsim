#import "TrackRender.h"
#import "../../mesh/Mesh.h"
#import <MetalKit/MetalKit.h>

// MARK: - Immutable course data

// Keep the simulation's metre coordinates exact at adjoining banks and portals.
// UVs tile outside [0,1]. Normals and UVs together use eight bytes.
typedef struct { float p[3]; int8_t n[4]; __fp16 uv[2]; } TrackVertex;
_Static_assert(sizeof(TrackVertex)==20,"Track.metal vertex stride");
typedef struct {
    simd_float4x4 view;
    simd_float4 shadowProjection;
    simd_float2 shadowRange;
    simd_float4 projection, sun, radiance, atmosphere, horizon, lamps[24];
} TrackFrame;
typedef struct { uint32_t first, count, base, slot; simd_float4 sphere; } TrackRange;
typedef NS_ENUM(unsigned, TrackPass) { ReceiverPass, SurfacePass, ReflectionPass };

static BOOL Deck(unsigned slot) { return slot<CourseWallSlot || slot==CourseApronBoostSlot; }
static id<MTLRenderPipelineState> Pipeline(id<MTLLibrary> lib, NSString *vs, NSString *fs,
                                           MTLPixelFormat depth, MTLBlendFactor destination) {
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.label=fs ?: vs;
    d.vertexFunction=[lib newFunctionWithName:vs];
    d.depthAttachmentPixelFormat=depth;
    if (depth==TrackShadowFormat) d.stencilAttachmentPixelFormat=depth;
    if (fs) {
        d.fragmentFunction=[lib newFunctionWithName:fs];
        MTLRenderPipelineColorAttachmentDescriptor *c=d.colorAttachments[0];
        c.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
        if (destination!=MTLBlendFactorZero) {
            c.blendingEnabled=YES;
            c.destinationRGBBlendFactor=destination;
            // Reflection coverage combines with shadow occlusion in the same alpha byte.
            if (destination==MTLBlendFactorOne) c.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
            else c.writeMask=MTLColorWriteMaskRed|MTLColorWriteMaskGreen|MTLColorWriteMaskBlue;
        }
    }
    NSError *error=nil;
    id<MTLRenderPipelineState> state=[lib.device newRenderPipelineStateWithDescriptor:d error:&error];
    if (!state) NSLog(@"Track pipeline %@: %@",d.label,error);
    return state;
}
static id<MTLTexture> Target(id<MTLDevice> device, MTLPixelFormat format, NSUInteger w, NSUInteger h) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    d.storageMode=MTLStorageModePrivate;
    return [device newTextureWithDescriptor:d];
}

@interface TrackWorldMetal : NSObject <TrackCourseRenderer>
@property(nonatomic,readonly) SCNNode *node;
@end

@implementation TrackWorldMetal {
    SCNMaterial *_startSignal;
    __weak SCNNode *_root;
    id<MTLDevice> _device;
    id<MTLRenderPipelineState> _skyPSO,_surface,_trace,_highlights,_combine;
    id<MTLDepthStencilState> _worldDepth,_copyDepth,_noDepth;
    id<MTLBuffer> _vertices,_indices;
    id<MTLTexture> _albedo[CourseSlotCount],_glow[CourseSlotCount],_bump[CourseSlotCount];
    id<MTLTexture> _sky,_reflection,_aggregate;
    NSData *_ranges;
    TrackVolumes *_shadows;
    simd_float3 _eye;
    TrackFrame _frame;
    BOOL _reflect;
    id<MTLRenderPipelineState> _rain;
    TrackRainBand _bands[TrackRainBandCount];
    unsigned _bandCount;
    simd_float3 _lastEye, _velocity;
    float _rainStep;
    BOOL _hasEye;
    NSArray<SCNNode *> *_projectors;
}

- (BOOL)upload:(MeshBuilder *)mesh shelteredRows:(NSData *)rows {
    const simd_float3 *positions=mesh.positions.bytes,*normals=mesh.normals.bytes;
    const simd_float2 *uv=mesh.uvs.bytes;
    NSUInteger count=mesh.positions.length/sizeof(*positions);
    _vertices=[_device newBufferWithLength:count*sizeof(TrackVertex) options:MTLResourceStorageModeShared];
    if (!_vertices) return NO;
    TrackVertex *v=_vertices.contents;
    for (NSUInteger i=0;i<count;i++) {
        memcpy(v[i].p,positions+i,12);
        for (int j=0;j<3;j++) v[i].n[j]=(int8_t)lrintf(normals[i][j]*127);
        v[i].n[3]=0;
        v[i].uv[0]=uv[i].x; v[i].uv[1]=uv[i].y;
    }
    const uint32_t *covered=rows.bytes;
    for (NSUInteger i=0;i<rows.length/sizeof(*covered);i++) {
        NSUInteger first=covered[i];
        if (first+1>=count) return NO;
        v[first].n[3]=v[first+1].n[3]=127;
    }
    NSArray<NSData *> *groups=mesh.indices;
    NSUInteger bytes=0;
    for (NSData *group in groups) bytes+=group.length/2;
    _indices=[_device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!_indices || groups.count!=CourseSlotCount) return NO;
    uint16_t *out=_indices.contents;
    NSMutableData *ranges=[NSMutableData data];
    unsigned cursor=0;
    for (unsigned slot=0;slot<groups.count;slot++) {
        NSData *data=groups[slot];
        if (data.length%(6*sizeof(uint32_t))) return NO;
        const uint32_t *idx=data.bytes;
        unsigned length=(unsigned)(data.length/sizeof(*idx));
        // Material runs follow the course. Split at spatial gaps and keep
        // indices local even on long, procedurally generated tracks.
        for (unsigned i=0;i<length;) {
            uint32_t base=UINT32_MAX, last=0;
            simd_float3 low=positions[idx[i]],high=low;
            unsigned begin=i;
            while (i<length) {
                uint32_t lo=base,hi=last;
                simd_float3 a=low,b=high;
                for (int k=0;k<6;k++) {
                    unsigned j=idx[i+k];
                    lo=MIN(lo,j); hi=MAX(hi,j);
                    a=simd_min(a,positions[j]); b=simd_max(b,positions[j]);
                }
                if (hi-lo>UINT16_MAX || (i>begin && simd_length_squared(b-a)>128*128)) break;
                low=a; high=b; base=lo; last=hi; i+=6;
            }
            if (i==begin) return NO;
            TrackRange range={cursor,i-begin,base,slot,simd_make_float4((low+high)*.5f,simd_length(high-low)*.5f)};
            [ranges appendBytes:&range length:sizeof(range)];
            for (unsigned j=begin;j<i;j++) out[cursor++]=(uint16_t)(idx[j]-base);
        }
    }
    _ranges=ranges;
    return YES;
}

// TextureSet's generated CGImages are RGBX8. Put roughness and metalness in
// spare alpha bytes, avoiding a separate surface sampler and duplicate maps.
- (id<MTLTexture>)map:(CGImageRef)image surface:(const uint8_t *)surface channel:(int)c
                 blit:(id<MTLBlitCommandEncoder>)blit {
    NSUInteger w=CGImageGetWidth(image),h=CGImageGetHeight(image);
    if (!w || !h || CGImageGetBytesPerRow(image)!=w*4) return nil;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
        surface ? MTLPixelFormatRGBA8Unorm_sRGB : MTLPixelFormatRG8Unorm width:w height:h mipmapped:YES];
    d.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> result=[_device newTextureWithDescriptor:d];
    if (!result) return nil;
    NSData *src=CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    const uint8_t *rgba=src.bytes;
    NSUInteger stride=surface ? 4 : 2;
    uint8_t *dst=malloc(w*h*stride);
    if (!dst || src.length<w*h*4) { free(dst); return nil; }
    for (NSUInteger i=0;i<w*h;i++) {
        memcpy(dst+i*stride,rgba+i*4,surface ? 3 : 2);
        if (surface) dst[i*4+3]=surface[i*4+c];
    }
    [result replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:dst bytesPerRow:w*stride];
    free(dst);
    if (result.mipmapLevelCount>1) [blit generateMipmapsForTexture:result];
    return result;
}
// A single linear tile for the entire course. Independent stone and porous
// surface channels can be sampled at different physical scales across seams.
- (id<MTLTexture>)aggregate:(id<MTLBlitCommandEncoder>)blit {
    enum { side=256 };
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm
        width:side height:side mipmapped:YES];
    d.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[_device newTextureWithDescriptor:d];
    if (!texture) return nil;
    uint8_t *pixels=malloc(side*side*2);
    if (!pixels) return nil;
    Noise2D *noise=[[Noise2D alloc] initWithSeed:91];
    SplitMix64 rng=SplitMix64Make(725);
    for (unsigned y=0;y<side;y++) for (unsigned x=0;x<side;x++) {
        unsigned offset=(y*side+x)*2;
        float pores=[noise fbm:(x+.5f)*8/side y:(y+.5f)*8/side octaves:5 period:8 gain:.59f];
        pixels[offset]=(uint8_t)SplitMix64Next(&rng);
        pixels[offset+1]=(uint8_t)fminf(255,fmaxf(0,128+pores*395));
    }
    [texture replaceRegion:MTLRegionMake2D(0,0,side,side) mipmapLevel:0 withBytes:pixels bytesPerRow:side*2];
    free(pixels);
    [blit generateMipmapsForTexture:texture];
    return texture;
}
- (BOOL)textures:(TrackPath *)path queue:(id<MTLCommandQueue>)queue {
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    if (!blit) return NO;
    const TrackRange *ranges=_ranges.bytes;
    TrackSurfaceBaker *surfaces = [[TrackSurfaceBaker alloc] initWithTrack:path.definition];
    _aggregate=[self aggregate:blit];
    BOOL ok=_aggregate!=nil;
    for (NSUInteger i=0;i<_ranges.length/sizeof(*ranges);i++) @autoreleasepool {
        unsigned slot=ranges[i].slot;
        if (_albedo[slot]) continue;
        TextureSet *set=[TrackMeshBuilder courseTexture:slot path:path surfaces:surfaces];
        if (!set && slot==CourseGutterSlot) {
            set=[ProceduralTextures bakeWidth:1 height:1 bump:0 shade:^Texel(float u,float v) {
                return (Texel){.albedo={.62f,.62f,.62f},.rough=.6f};
            }];
        }
        if (!set) { ok=NO; break; }
        NSData *surface=CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(set.surface.CGImage)));
        size_t width=CGImageGetWidth(set.albedo.CGImage),height=CGImageGetHeight(set.albedo.CGImage);
        if (surface.length!=width*height*4 || CGImageGetWidth(set.emission.CGImage)!=width ||
            CGImageGetHeight(set.emission.CGImage)!=height) { ok=NO; break; }
        _albedo[slot]=[self map:set.albedo.CGImage surface:surface.bytes channel:1 blit:blit];
        _glow[slot]=[self map:set.emission.CGImage surface:surface.bytes channel:0 blit:blit];
        if (set.normal) _bump[slot]=[self map:set.normal.CGImage surface:NULL channel:0 blit:blit];
        if (!_albedo[slot] || !_glow[slot] || (set.normal && !_bump[slot])) { ok=NO; break; }
    }
    [blit endEncoding];
    [commands commit];
    // The first world draw follows this mip build on the same display queue.
    return ok;
}

- (instancetype)initWithPath:(TrackPath *)path theme:(TrackTheme)t sky:(UIImage *)sky
                      queue:(id<MTLCommandQueue>)queue root:(SCNNode *)root {
    if (!(self=[super init])) return nil;
    id<MTLDevice> device=_device=queue.device;
    _root=root;
    NSURL *url=[NSBundle.mainBundle URLForResource:@"Track" withExtension:@"metallib" subdirectory:@"shaders"];
    NSError *error=nil;
    id<MTLLibrary> lib=url ? [device newLibraryWithURL:url error:&error] : nil;
    if (!lib) { NSLog(@"Track library unavailable: %@",error); return nil; }
    _skyPSO=Pipeline(lib,@"trackScreen",@"trackSky",MTLPixelFormatDepth32Float,MTLBlendFactorZero);
    _surface=Pipeline(lib,@"trackSurface",@"trackShade",MTLPixelFormatDepth32Float,MTLBlendFactorZero);
    _trace=Pipeline(lib,@"trackSurface",@"trackReflection",TrackShadowFormat,MTLBlendFactorOne);
    _highlights=Pipeline(lib,@"trackScreen",@"trackHighlights",TrackShadowFormat,MTLBlendFactorZero);
    _rain=Pipeline(lib,@"trackDrop",@"trackRain",MTLPixelFormatInvalid,MTLBlendFactorOneMinusSourceAlpha);
    _combine=Pipeline(lib,@"trackScreen",@"trackComposite",MTLPixelFormatInvalid,MTLBlendFactorOneMinusSourceAlpha);
    MTLDepthStencilDescriptor *depth=[MTLDepthStencilDescriptor new];
    depth.depthWriteEnabled=YES;
    depth.depthCompareFunction=MTLCompareFunctionGreaterEqual;
    _worldDepth=[device newDepthStencilStateWithDescriptor:depth];
    depth.depthCompareFunction=MTLCompareFunctionAlways;
    _copyDepth=[device newDepthStencilStateWithDescriptor:depth];
    depth.depthWriteEnabled=NO;
    _noDepth=[device newDepthStencilStateWithDescriptor:depth];
    MTKTextureLoader *loader=[[MTKTextureLoader alloc] initWithDevice:device];
    _sky=[loader newTextureWithCGImage:sky.CGImage options:@{MTKTextureLoaderOptionSRGB:@YES} error:&error];
    if (!_rain || !_skyPSO || !_surface || !_trace || !_highlights || !_combine || !_sky || !_worldDepth ||
        !_copyDepth || !_noDepth) return nil;
    float x=t.sunAngles.x,y=t.sunAngles.y;
    _frame.sun=(simd_float4){sinf(y)*cosf(x),-sinf(x),cosf(y)*cosf(x),0};
    @autoreleasepool {
        NSMutableData *pairs=[NSMutableData data];
        if (path.definition.signDirectory) _startSignal = [SCNMaterial material];
        _node=[CityScenery buildPath:path lampPairs:pairs startSignal:_startSignal];
        NSMutableData *rows=[NSMutableData data],*ends=[NSMutableData data];
        MeshBuilder *mesh=[TrackMeshBuilder courseMesh:path shelteredRows:rows shadowEnds:ends];
        _shadows=[[TrackVolumes alloc] initWithLibrary:lib sun:_frame.sun.xyz mesh:mesh ends:ends lampPairs:pairs];
        if (!_shadows) return nil;
        if (![self upload:mesh shelteredRows:rows]) return nil;
    }
    if (![self textures:path queue:queue]) return nil;
    _frame.radiance=simd_make_float4(t.sunColor*(float)(t.sunIntensity*.001f),.36f+t.ambient*.001f);
    _frame.atmosphere=(simd_float4){t.fogStart*.36f,t.fogEnd*.55f,0,0};
    // The alpha component controls both distance fog and rain haze.
    _frame.horizon=simd_make_float4(t.skyHorizon*t.skyHorizon,1);
    _reflect=![NSUserDefaults.standardUserDefaults objectForKey:@"trackSSR"] ||
        [NSUserDefaults.standardUserDefaults boolForKey:@"trackSSR"];
    NSLog(@"Metal circuit ready, %lu vertices, %lu triangles, SSR %@", (unsigned long)(_vertices.length/sizeof(TrackVertex)),
          (unsigned long)(_indices.length/6), _reflect ? @"on" : @"off");
    return self;
}

- (SCNMaterial *)startSignal { return _startSignal; }

// MARK: - Race weather

- (BOOL)isFogEnabled { return _frame.horizon.w != 0; }
- (void)setFogEnabled:(BOOL)enabled { _frame.horizon.w = enabled ? 1 : 0; }

- (void)beginRaceWithRain:(float)intensity {
    // xy are the fog distances. zw hold rainfall and its simulation clock.
    _frame.atmosphere.z=intensity;
    _frame.atmosphere.w=0;
    _hasEye=NO;
    _velocity=simd_make_float3(0,0,0);
    _rainStep=0;
    _bandCount=0;
}
- (void)advanceRain:(float)dt track:(TrackPath *)track sections:(const TrackSection *)sections distance:(float)s {
    if (_frame.atmosphere.z<=0) return;
    _frame.atmosphere.w=fmodf(_frame.atmosphere.w+dt,8.f);
    _rainStep+=dt;
    _bandCount=TrackRainBands(track,sections,s,_bands);
}

// MARK: - World and shadow passes

- (void)registerHull:(MeshShadowHull *)hull node:(SCNNode *)node {
    [_shadows registerHull:hull node:node];
}

- (void)draw:(id<MTLRenderCommandEncoder>)encoder pass:(TrackPass)pass {
    [encoder setVertexBuffer:_vertices offset:0 atIndex:0];
    [encoder setVertexBytes:&_frame length:sizeof(_frame) atIndex:1];
    if (pass!=ReceiverPass) {
        [encoder setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
        [encoder setFragmentTexture:_aggregate atIndex:4];
    }
    const TrackRange *ranges=_ranges.bytes;
    unsigned previous=UINT_MAX;
    simd_float2 scale=_frame.projection.xy;
    simd_float2 plane=simd_make_float2(hypotf(scale.x,1),hypotf(scale.y,1));
    for (NSUInteger i=0;i<_ranges.length/sizeof(*ranges);i++) {
        TrackRange r=ranges[i];
        unsigned s=r.slot;
        if (pass!=SurfacePass && !Deck(s)) continue;
        float radius=r.sphere.w;
        simd_float4 center=simd_make_float4(r.sphere.xyz,1);
        simd_float3 v=simd_mul(_frame.view,center).xyz;
        if (v.z>radius || (pass==ReflectionPass && -v.z>68+radius) ||
            (pass==ReceiverPass && -v.z>TrackShadowReach+radius) ||
            simd_any(simd_abs(v.xy)*scale+v.z>radius*plane)) continue;
        if (pass!=ReceiverPass && previous!=s) {
            [encoder setFragmentTexture:_albedo[s] atIndex:0];
            if (pass==ReflectionPass) [encoder setFragmentTexture:_glow[s] atIndex:5];
            if (pass==SurfacePass) {
                float glow=Deck(s) || s==CourseTunnelLightSlot ? 3.2f :
                           (s==CourseTunnelWallSlot || s==CourseGutterSlot) ? 2.2f : s==CourseBellySlot ? 1.6f : 1;
                simd_float4 mat={glow,Deck(s),_bump[s]!=nil,0};
                [encoder setFragmentBytes:&mat length:sizeof(mat) atIndex:2];
                [encoder setFragmentTexture:_glow[s] atIndex:1];
                [encoder setFragmentTexture:_bump[s] ?: _albedo[s] atIndex:2];
            }
            previous=s;
        }
        [encoder setVertexBufferOffset:r.base*sizeof(TrackVertex) atIndex:0];
        [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:r.count indexType:MTLIndexTypeUInt16
            indexBuffer:_indices indexBufferOffset:r.first*sizeof(uint16_t)];
    }
}

- (void)encodeWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass camera:(SCNNode *)camera {
    id<MTLTexture> target=pass.colorAttachments[0].texture;
    SCNCamera *lens=camera.camera;
    float aspect=(float)target.width/target.height;
    float half=tanf((float)lens.fieldOfView*((float)M_PI/360));
    float y=lens.projectionDirection==SCNCameraProjectionDirectionVertical ? half : half/aspect;
    float z=lens.zNear,far=lens.zFar;
    _frame.projection=(simd_float4){1/(y*aspect),1/y,z/(far-z),z*far/(far-z)};
    simd_float4x4 eye=camera.simdWorldTransform;
    _frame.view=simd_inverse(eye);
    if (_frame.atmosphere.z>0 && _rainStep>0) {
        simd_float3 delta=eye.columns[3].xyz-_lastEye;
        // A camera cut is not motion. Keep the last streaks still while paused.
        _velocity=_hasEye && simd_length_squared(delta)<powf(160*_rainStep,2)
            ? delta/_rainStep : simd_make_float3(0,0,0);
        _lastEye=eye.columns[3].xyz;
        _hasEye=YES;
        _rainStep=0;
    }
    _eye=eye.columns[3].xyz;
    // Sample 2i+1 in the stored scene depth. The last row/column of an
    // odd-sized drawable must not stretch the rest of the stencil image.
    simd_float2 full={(float)target.width,(float)target.height};
    simd_float2 paired={(float)(target.width+(target.width&1)),(float)(target.height+(target.height&1))};
    _frame.shadowProjection.xy=_frame.projection.xy*full/paired;
    _frame.shadowProjection.zw=(full-paired-1)/paired*(simd_float2){1,-1};
    _frame.shadowRange=(simd_float2){TrackShadowExtrusion,TrackShadowReach};
    SCNNode *root=_root;
    // The race roster and light mounts are fixed when the scene is installed.
    if (!_projectors) {
        NSMutableArray *lights=[NSMutableArray array];
        for (SCNNode *actor in root.childNodes) {
            if (!actor.physicsBody) continue;
            for (SCNNode *child in actor.childNodes)
                if ((child.light.categoryBitMask & TrackMeshBuilderHeadlightReceiverMask) &&
                    [child.light.type isEqual:SCNLightTypeSpot]) [lights addObject:child];
        }
        _projectors=lights;
    }
    unsigned count=0;
    for (SCNNode *lamp in _projectors) {
        if (!lamp.parentNode || lamp.parentNode.hidden || lamp.hidden) continue;
        simd_float4x4 pose=lamp.presentationNode.simdWorldTransform;
        _frame.lamps[3*count]=pose.columns[3];
        _frame.lamps[3*count+1]=-pose.columns[2];
        _frame.lamps[3*count+2]=pose.columns[0];
        if (++count==sizeof(_frame.lamps)/sizeof(_frame.lamps[0])/3) break;
    }
    _frame.sun.w=count;
    pass.depthAttachment.clearDepth=0;
    id<MTLRenderCommandEncoder> enc=[commands renderCommandEncoderWithDescriptor:pass];
    enc.label=@"Circuit";
    [enc setRenderPipelineState:_skyPSO];
    [enc setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
    [enc setFragmentTexture:_sky atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc setRenderPipelineState:_surface];
    [enc setDepthStencilState:_worldDepth];
    [self draw:enc pass:SurfacePass];
    [enc endEncoding];
}

// MARK: - Screen-space reflection resolve

- (void)resolveWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass {

    id<MTLTexture> target=pass.colorAttachments[0].texture;
    NSUInteger w=(target.width+1)/2,h=(target.height+1)/2;
    if (_reflection.width!=w || _reflection.height!=h)
        _reflection=Target(_device,MTLPixelFormatBGRA8Unorm_sRGB,w,h);
    if (!_reflection) return;
    MTLRenderPassDescriptor *out=MTLRenderPassDescriptor.renderPassDescriptor;
    out.colorAttachments[0].texture=_reflection;
    out.colorAttachments[0].loadAction=MTLLoadActionDontCare;
    out.colorAttachments[0].storeAction=MTLStoreActionStore;
    if (![_shadows prepare:out]) return;
    id<MTLRenderCommandEncoder> enc=[commands renderCommandEncoderWithDescriptor:out];
    enc.label=@"Circuit shadow volumes and road reflections";
    [enc setDepthStencilState:_copyDepth];
    [enc setRenderPipelineState:_highlights];
    [enc setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
    [enc setFragmentTexture:target atIndex:0];
    [enc setFragmentTexture:pass.depthAttachment.texture atIndex:2];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [_shadows markDeck:enc];
    [self draw:enc pass:ReceiverPass];
    [_shadows encode:enc commands:commands eye:_eye];
    if (_reflect) {
        [enc setDepthStencilState:_noDepth];
        [enc setRenderPipelineState:_trace];
        [enc setFragmentTexture:target atIndex:1];
        [enc setFragmentTexture:_sky atIndex:6];
        [self draw:enc pass:ReflectionPass];
    }
    [enc endEncoding];
    out.depthAttachment.texture=out.stencilAttachment.texture=nil;
    out.colorAttachments[0].texture=target;
    out.colorAttachments[0].loadAction=MTLLoadActionLoad;
    enc=[commands renderCommandEncoderWithDescriptor:out];
    enc.label=@"Reflection blend";
    [enc setRenderPipelineState:_combine];
    [enc setFragmentTexture:_reflection atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    if (_bandCount) {
        // One instanced draw in the existing composite encoder. No per-drop
        // buffers or colour copies. The stored scene depth occludes streaks.
        simd_float4 motion=simd_make_float4(_velocity,2.f/target.height);
        [enc setRenderPipelineState:_rain];
        [enc setVertexBytes:_bands length:_bandCount*sizeof(*_bands) atIndex:0];
        [enc setVertexBytes:&_frame length:sizeof(_frame) atIndex:1];
        [enc setVertexBytes:&motion length:sizeof(motion) atIndex:2];
        [enc setFragmentTexture:pass.depthAttachment.texture atIndex:1];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4
              instanceCount:_bandCount*1024];
    }
    [enc endEncoding];
}
@end

id<TrackCourseRenderer> TrackMetalWorld(TrackPath *path,TrackTheme theme,UIImage *sky,id<MTLCommandQueue> queue,SCNNode *root) {
    TrackWorldMetal *world=[[TrackWorldMetal alloc] initWithPath:path theme:theme sky:sky queue:queue root:root];
    if (!world) NSLog(@"Could not initialize Metal circuit");
    return world;
}
