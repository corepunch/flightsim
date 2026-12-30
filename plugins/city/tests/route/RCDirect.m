#import "Route.h"
#include <stdatomic.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// MARK: - Packed resources
static void Require(BOOL valid,NSString *reason) {
    if (!valid) [NSException raise:@"CityPack" format:@"%@",reason];
}

typedef struct {
    simd_float4x4 model;
    uint32_t mesh,cell;
    float pixelsPerMetre;
    uint16_t firstRange;
    uint8_t actor;
    bool shadow:1,camera:1,blocker:1,probe:1,hidden:1,volume:1,rigid:1;
} RCDraw;

// One directional light. Translation does not change the silhouette, so all
// matching linear transforms of a model use the same light interaction.
@interface RCPropInteraction : NSObject {
@public
    uint32_t mesh,model;
    BOOL lamp;
    simd_float4x4 basis;
    RCSunVolume *volume;
    NSMutableData *origins;
    simd_float2 low,high;
}
@end
@implementation RCPropInteraction
@end
enum { RCShadowInstances=4096/sizeof(simd_float3) };

@interface RCBuffer : NSObject {
@public
    id<MTLBuffer> data;
    const RCPPart *parts;
    float *texelSize;
    uint32_t vertices,indices;
    uint16_t count,rangeCount;
    uint8_t level;
    RCBuffer *next;
    RCSunVolume *volume;
    uint32_t slabs;
}
@end
@implementation RCBuffer
- (void)dealloc { free(texelSize); }
@end
typedef struct { uint32_t index,cell; } RCJob;
typedef struct { uint32_t index,cell; float scale; } RCActive;

// Upper bound on metres per texel across a whole draw. Use the actual
// packed triangles once on load, including the shader's UV quantization.
static float TexelSize(RCBuffer *buffer,RCPPart part,simd_float2 step) {
    const uint8_t *base=buffer->data.contents;
    const RCPMeshHeader *h=(const RCPMeshHeader *)base;
    const uint8_t *src=base+buffer->indices+part.offset;
    simd_float3 extent=RCPVector(h->extent);
    simd_float2 uvExtent={h->uvExtent[0],h->uvExtent[1]};
    float maximum=0;
    for (uint32_t i=0;i<part.count;i+=3) {
        simd_float3 p[3];
        simd_float2 uv[3];
        for (int j=0;j<3;j++) {
            uint32_t index=part.width==2 ? ((const uint16_t *)src)[i+j] : ((const uint32_t *)src)[i+j];
            if (index>=h->vertices) Require(NO,@"Invalid triangle index");
            const uint8_t *row=base+buffer->vertices+(size_t)index*h->stride;
            const uint16_t *q=(const uint16_t *)row;
            p[j]=(simd_float3){q[0],q[1],q[2]}*(extent/65535.f);
            if (h->flags&RCPWideUV) memcpy(&uv[j],row+12,sizeof(uv[j]));
            else uv[j]=(simd_float2){q[5],q[6]}*(uvExtent/65535.f);
        }
        simd_float3 a=p[1]-p[0],b=p[2]-p[0];
        simd_float2 u=uv[1]-uv[0],v=uv[2]-uv[0];
        float det=u.x*v.y-u.y*v.x;
        if (fabsf(det)<1e-10f) return INFINITY;
        simd_float3 du=(a*v.y-b*u.y)*(step.x/det),dv=(b*u.x-a*v.x)*(step.y/det);
        float bound=fmaxf(simd_length_squared(du),simd_length_squared(dv))+fabsf(simd_dot(du,dv));
        if (!isfinite(bound)) return INFINITY;
        maximum=fmaxf(maximum,bound);
    }
    return maximum>0 ? sqrtf(maximum) : INFINITY;
}

static void BindLayout(RCBuffer *buffer,RCMetalMaterials *palette) {
    const RCPMeshHeader *h=buffer->data.contents;
    buffer->count=h->partCount;
    buffer->parts=(const RCPPart *)(h+1);
    buffer->vertices=(uint32_t)(sizeof(*h)+h->partCount*sizeof(RCPPart));
    buffer->indices=(buffer->vertices+h->vertices*h->stride+3)&~3u;
    if (h->flags&RCPIndexedColor) {
        Require((h->stride==16 || h->stride==20) && (uint64_t)buffer->indices+h->indexBytes<buffer->data.length &&
                buffer->data.length<=UINT32_MAX,@"Invalid indexed vertex layout");
        buffer->indices=(uint32_t)(buffer->data.length-h->indexBytes);
    }
    Require((uint64_t)buffer->indices+h->indexBytes==buffer->data.length,@"Invalid buffer layout");
    for (unsigned i=0;i<buffer->count;i++) {
        RCPPart p=buffer->parts[i];
        Require((p.width==2 || p.width==4) && !(p.count%3) && p.offset<=h->indexBytes &&
                p.count<=(h->indexBytes-p.offset)/p.width,@"Invalid packed draw");
        simd_float2 step=[palette uvPerTexel:p.material];
        if (!step.x) continue;
        if (!buffer->texelSize) {
            buffer->texelSize=calloc(buffer->count,sizeof(float));
            Require(buffer->texelSize!=NULL,@"Cannot allocate texture metrics");
        }
        buffer->texelSize[i]=TexelSize(buffer,p,step);
    }
}

static simd_float4x4 Camera(SCPose pose) {
    simd_float3 back=simd_normalize(pose.eye-pose.target);
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back));
    simd_float3 up=simd_cross(back,right);
    return (simd_float4x4){.columns={simd_make_float4(right,0),simd_make_float4(up,0),
                                     simd_make_float4(back,0),simd_make_float4(pose.eye,1)}};
}

static void Planes(simd_float4x4 clip,simd_float4 planes[6]) {
    simd_float4x4 t=simd_transpose(clip);
    simd_float4 x=t.columns[0],y=t.columns[1],z=t.columns[2],w=t.columns[3];
    planes[0]=w+x; planes[1]=w-x; planes[2]=w+y; planes[3]=w-y; planes[4]=z; planes[5]=w-z;
}

static BOOL InView(simd_float3 center,simd_float3 extent,const simd_float4 planes[6]) {
    for (int i=0;i<6;i++) {
        simd_float4 p=planes[i];
        if (simd_dot(p.xyz,center)+simd_dot(simd_abs(p.xyz),extent)+p.w<0) return NO;
    }
    return YES;
}

// Intersect the distance intervals for which the swept caster bounds can
// reach each camera half-space. A post outside the view may still cast in.
static BOOL ShadowInView(simd_float3 center,simd_float3 extent,simd_float3 ray,float limit,
                         const simd_float4 planes[6]) {
    float enter=0,exit=limit;
    for (int i=0;i<6;i++) {
        simd_float4 p=planes[i];
        float distance=simd_dot(p.xyz,center)+simd_dot(simd_abs(p.xyz),extent)+p.w;
        float rate=simd_dot(p.xyz,ray);
        if (rate<0) exit=fminf(exit,-distance/rate);
        else if (distance<0) {
            if (rate==0) return NO;
            enter=fmaxf(enter,-distance/rate);
        }
        if (enter>exit) return NO;
    }
    return YES;
}

static simd_float4x4 ModelTransform(const RCPItem *item) {
    simd_float4x4 model;
    for (int j=0;j<4;j++) model.columns[j]=simd_make_float4(RCPVector(item->transform[j]),j==3);
    return model;
}

// Choose once by camera depth, including for offscreen objects whose
// shadows can reach a receiver. Both passes must agree at the LOD switch.
static uint32_t ModelMesh(const RCPItem *item,simd_float3 eye,simd_float3 front) {
    simd_float3 delta=RCPVector(item->transform[3])-eye;
    return item->distance>0 && simd_dot(delta,front)>item->distance ? item->farMesh : item->mesh;
}

static void ModelBounds(const RCPMeshHeader *h,simd_float4x4 model,simd_float3 *center,simd_float3 *extent) {
    simd_float3 half=RCPVector(h->extent)*.5f;
    simd_float3 p=RCPVector(h->low)+half;
    *center=model.columns[3].xyz;
    *extent=(simd_float3){0};
    for (int j=0;j<3;j++) {
        simd_float3 basis=model.columns[j].xyz;
        *center+=p[j]*basis;
        *extent+=half[j]*simd_abs(basis);
    }
}

// MARK: - View and directional shadow volume
static simd_float4x4 Projection(void) {
    float z=.1f,f=900.f,sy=1/tanf(57*M_PI/360.f);
    return (simd_float4x4){.columns={{sy*SCHeight/SCWidth,0,0,0},{0,sy,0,0},
        {0,0,z/(f-z),-1},{0,0,z*f/(f-z),0}}};
}

// Enclose the visible first 84 metres in light space. Keep the receiver
// volume on whole shadow texels to avoid crawling along stationary edges.
static simd_float4x4 SunClip(const RCPWorld *world,simd_float4x4 camera,simd_float4x4 projection) {
    simd_float4x4 light=simd_inverse(world->sunWorld);
    simd_float4x4 basis=simd_mul(light,camera);
    simd_float3 low=(simd_float3)FLT_MAX,high=(simd_float3)-FLT_MAX;
    for (int i=0;i<8;i++) {
        float z=i&1 ? world->shadowDistance : .1f;
        float x=z/projection.columns[0].x,y=z/projection.columns[1].y;
        simd_float3 p=simd_mul(basis,(simd_float4){i&2?x:-x,i&4?y:-y,-z,1}).xyz;
        low=simd_min(low,p); high=simd_max(high,p);
    }
    simd_float3 extent=(high-low)*.5f;
    extent.xy+=.5f;
    extent.z+=150;
    simd_float3 center=(low+high)*.5f;
    simd_float2 units=extent.xy*2.f/SCShadowSize;
    center.x=roundf(center.x/units.x)*units.x; center.y=roundf(center.y/units.y)*units.y;
    simd_float4x4 ortho={.columns={{1/extent.x,0,0,0},{0,1/extent.y,0,0},{0,0,-.5f/extent.z,0},
        {-center.x/extent.x,-center.y/extent.y,.5f+center.z*.5f/extent.z,1}}};
    return simd_mul(ortho,light);
}

static id<MTLDepthStencilState> Depth(id<MTLDevice> device,MTLCompareFunction compare,BOOL write) {
    MTLDepthStencilDescriptor *desc=[MTLDepthStencilDescriptor new];
    desc.depthCompareFunction=compare; desc.depthWriteEnabled=write;
    return [device newDepthStencilStateWithDescriptor:desc];
}

static id<MTLRenderPipelineState> Pipeline(id<MTLDevice> device,id<MTLLibrary> lib,NSString *vertex,BOOL volumes) {
    BOOL sky=[vertex isEqual:@"horizonVertex"];
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:vertex];
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.layouts[4].stride=3*sizeof(float);
    v.attributes[0].bufferIndex=4;
    v.attributes[0].format=MTLVertexFormatFloat3;
    if (sky) p.vertexDescriptor=v;
    if (sky) {
        p.fragmentFunction=[lib newFunctionWithName:@"horizonPixel"];
        p.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    }
    if (volumes) {
        p.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;
        p.colorAttachments[0].pixelFormat=p.colorAttachments[1].pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
        if ([vertex isEqual:@"resolveVertex"]) p.fragmentFunction=[lib newFunctionWithName:@"resolveShadow"];
        if (!sky && !p.fragmentFunction) p.colorAttachments[0].writeMask=MTLColorWriteMaskNone;
        p.colorAttachments[1].writeMask=MTLColorWriteMaskNone;
    }
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError *error=nil;
    id<MTLRenderPipelineState> result=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if (!result) [NSException raise:@"CityPass" format:@"%@",error];
    return result;
}

@implementation RCDirect {
    id<MTLDevice> _device;
    NSData *_index;
    const RCPWorld *_world;
    const RCPSlice *_cells;
    const RCPMeshInfo *_meshes;
    const RCPItem *_objects;
    NSFileHandle *_file;
    RCMetalMaterials *_palette;
    RCPlanGeometry *_plans;
    RCFrame _frame;
    RCPStats _stats;
    simd_int2 _center;
    simd_float3 _lastEye;
    uint8_t *_lod,*_demand;
    NSMutableData *_active,*_draws,*_pending;
    RCBuffer *__strong *_resident;
    NSMutableIndexSet *_used,*_next;
    NSMutableArray<id<MTLHeap>> *_heaps;
    id<MTLRenderPipelineState> _sky,_caster,_buildingDepth;
    id<MTLDepthStencilState> _background,_depth,_transparent,_shadow;
    id<MTLTexture> _tile,_sunMap;
    id<MTLBuffer> _skyIndices;
    MTLRenderPassDescriptor *_shadowPass;
    NSMutableData *_probes;
    id<MTLBuffer> _visibility;
    double _probeMS;
    BOOL _defer,_buildingsOnly,_volumes,_crowd,_combined;
    id<MTLRenderPipelineState> _volumePipeline,_resolvePipeline;
    id<MTLDepthStencilState> _countFaces,_inShadow,_clearOwnShadow;
    id<MTLTexture> _stencil,_shaded;
    RCSunVolume *_parked;
    NSMutableArray<RCPropInteraction *> *_interactions;
    NSUInteger _lampInstances,_propInstances;
    NSMutableData *_timings;
    uint64_t _generationNS,_waitNS;
    uint32_t _generated,_deferred,_avoided;
    uint32_t _blockerCalls,_blockerTriangles,_rangeQueries,_rangeTriangles;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory
                           map:(NSString *)map {
    if (!(self=[super init])) return nil;
    _device=device;
    NSString *experiment=NSProcessInfo.processInfo.environment[@"CITY_BUILDING_SHADOWS"];
    _buildingsOnly=experiment!=nil;
    _volumes=[experiment isEqual:@"volume"];
    Require(!_buildingsOnly || _volumes || [experiment isEqual:@"map"],@"Expected map or volume");
    NSString *occlusion=NSProcessInfo.processInfo.environment[@"CITY_OCCLUSION"];
    _defer=!occlusion || [occlusion isEqual:@"stream"];
    Require([occlusion isEqual:@"off"] || [occlusion isEqual:@"buildings"] || _defer,@"Invalid CITY_OCCLUSION");
    if (_defer || [occlusion isEqual:@"buildings"]) _probes=[NSMutableData data];
    _index=[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"world.bin"]
                                  options:NSDataReadingMappedAlways error:NULL];
    _file=[NSFileHandle fileHandleForReadingAtPath:[directory stringByAppendingPathComponent:@"geometry.bin"]];
    Require(_file && _index.length>=sizeof(RCPWorld),@"Missing city pack");
    _world=_index.bytes;
    NSUInteger cells=(NSUInteger)_world->columns*_world->rows;
    Require(_world->magic==RCPMagic && cells && cells<UINT32_MAX && _world->meshCount &&
            _index.length==sizeof(RCPWorld)+(cells+1)*sizeof(RCPSlice)+
                _world->meshCount*sizeof(RCPMeshInfo)+_world->itemCount*sizeof(RCPItem),@"Invalid city index");
    _cells=(const RCPSlice *)(_world+1);
    _meshes=(const RCPMeshInfo *)(_cells+cells+1);
    _objects=(const RCPItem *)(_meshes+_world->meshCount);
    _plans=[[RCPlanGeometry alloc] initWithDirectory:directory map:map world:_world];
    Require(_world->itemCount<=UINT32_MAX-_world->meshCount,@"Too many city items");
    _resident=(RCBuffer *__strong *)calloc(_world->meshCount+_world->itemCount,sizeof(RCBuffer *));
    _lod=calloc(_world->itemCount,1);
    _demand=calloc(cells,1);
    Require(_resident && _lod && _demand,@"Cannot allocate city working set");
    _active=[NSMutableData data]; _draws=[NSMutableData data]; _pending=[NSMutableData data];
    _used=[NSMutableIndexSet indexSet]; _next=[NSMutableIndexSet indexSet];
    _heaps=[NSMutableArray array];
    _center=(simd_int2){-1,-1};
    _palette=[[RCMetalMaterials alloc] initWithDevice:device directory:directory volumes:_volumes];
    // A missing mesh cannot be inspected for displaced vertices until it is built.
    // Fall back to the full generation path if the pack contains such programs.
    if (_defer && [_palette hasDisplacement]) _defer=NO;
    _tile=[_palette texture:_world->sky];
    id<MTLLibrary> lib=_palette.library;
    _sky=Pipeline(device,lib,@"horizonVertex",_volumes);
    _caster=Pipeline(device,lib,@"castShadow",NO); // Also used for visibility rectangles.
    if (_probes) _buildingDepth=Pipeline(device,lib,@"cityDepth",NO);
    _background=Depth(device,MTLCompareFunctionAlways,NO);
    _depth=Depth(device,MTLCompareFunctionGreaterEqual,YES);
    _transparent=Depth(device,MTLCompareFunctionGreaterEqual,NO);
    static const uint16_t indices[]={4,5,6,4,6,7,5,1,2,5,2,6,1,0,3,1,3,2,0,4,7,0,7,3,3,7,6,3,6,2,0,1,5,0,5,4};
    _skyIndices=[device newBufferWithBytes:indices length:sizeof(indices) options:MTLResourceStorageModeShared];
    if (_volumes) {
        [self prepareVolumes:lib];
        return self;
    }
    _shadow=Depth(device,MTLCompareFunctionLessEqual,YES);
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
        width:SCShadowSize height:SCShadowSize mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    d.storageMode=MTLStorageModePrivate;
    _sunMap=[device newTextureWithDescriptor:d];
    _shadowPass=[MTLRenderPassDescriptor renderPassDescriptor];
    _shadowPass.depthAttachment.texture=_sunMap;
    _shadowPass.depthAttachment.loadAction=MTLLoadActionClear;
    _shadowPass.depthAttachment.storeAction=MTLStoreActionStore;
    _shadowPass.depthAttachment.clearDepth=1;
    return self;
}

// MARK: - Tile-local directional shadow volumes
- (void)prepareVolumes:(id<MTLLibrary>)lib {
    Require([_device supportsFamily:MTLGPUFamilyApple1] && _world->sunWorld.columns[2].y>0,
            @"Shadow test requires an Apple GPU and daylight");
    _volumePipeline=Pipeline(_device,lib,@"volumeVertex",YES);
    _resolvePipeline=Pipeline(_device,lib,@"resolveVertex",YES);
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatStencil8
        width:SCWidth height:SCHeight mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;
    d.storageMode=MTLStorageModeMemoryless;
    _stencil=[_device newTextureWithDescriptor:d];
    d.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    _shaded=[_device newTextureWithDescriptor:d];
    MTLDepthStencilDescriptor *state=[MTLDepthStencilDescriptor new];
    state.depthCompareFunction=MTLCompareFunctionGreaterEqual;
    MTLStencilDescriptor *front=[MTLStencilDescriptor new],*back=[MTLStencilDescriptor new];
    front.depthFailureOperation=MTLStencilOperationDecrementWrap;
    back.depthFailureOperation=MTLStencilOperationIncrementWrap;
    state.frontFaceStencil=front;
    state.backFaceStencil=back;
    _countFaces=[_device newDepthStencilStateWithDescriptor:state];
    MTLStencilDescriptor *test=[MTLStencilDescriptor new];
    test.stencilCompareFunction=MTLCompareFunctionNotEqual;
    state.depthCompareFunction=MTLCompareFunctionAlways;
    state.frontFaceStencil=state.backFaceStencil=test;
    _inShadow=[_device newDepthStencilStateWithDescriptor:state];
    Require(_stencil && _shaded && _countFaces && _inShadow,@"Cannot prepare shadow volumes");
}

- (void)prepareParkedShadows:(NSString *)directory {
    Require(_volumes && !_parked,@"Expected a daylight volume test");
    NSData *poses=[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"parked.bin"]];
    _parked=RCParkedVolume(poses,_world->sunWorld.columns[2].xyz,
        ^id<MTLBuffer>(NSUInteger bytes){return [self allocate:bytes];});
}
- (NSUInteger)parkedBytes { return _parked.bytes; }
- (NSUInteger)parkedTriangles { return _parked.triangles; }

- (void)prepareWalker:(NSString *)directory crowd:(NSUInteger)count combined:(BOOL)combined {
    Require(combined ? _buildingsOnly : _volumes,@"Select CITY_BUILDING_SHADOWS for the requested comparison");
    _combined=combined;
    if (_volumes) [self prepareParkedShadows:directory];
    _parkedShadows=_volumes;
    _propShadows=YES;
    _walker=[[RCWalker alloc] initWithDirectory:directory sun:_world->sunWorld.columns[2].xyz crowd:count
        load:^id<MTLBuffer>(uint32_t mesh) {
            Require(mesh<self->_world->meshCount && !self->_resident[mesh],@"Invalid walk geometry");
            self->_resident[mesh]=[self load:mesh];
            return self->_resident[mesh]->data;
        } allocate:^id<MTLBuffer>(NSUInteger bytes){return [self allocate:bytes];}];
    _crowd=count>0;
}

- (SCPose)walkFrame:(unsigned)frame shadows:(BOOL)shadows verify:(BOOL)verify {
    [_walker frame:frame shadows:shadows && _volumes verify:verify
           allocate:^id<MTLBuffer>(NSUInteger bytes){return [self allocate:bytes];}];
    if (_combined) {
        // One continuous pass along the crossing. Both renderers replay
        // the same camera and animation time, independent of GPU speed.
        float t=frame/(RCWalkFrames-1.f);
        return (SCPose){{-68.f-7.f*t,4.f+5.f*t,117.f+6.f*t},{-100.f,1.f,120.f}};
    }
    if (_crowd) {
        if (frame<RCWalkFrames/2)
            return (SCPose){{-95.8f,4.45f,132.5f},{-95.45f,.68f,120.f}};
        return (SCPose){{-89.f,11.4f,127.6f},{-95.f,.38f,119.3f}};
    }
    simd_float3 p=_walker.draws[0].model.columns[3].xyz;
    if (frame<RCWalkFrames/2)
        return (SCPose){p+(simd_float3){-.5f,1.9f,3.8f},p+(simd_float3){1.25f,.76f,-.5f}};
    return (SCPose){p+(simd_float3){4.65f,3.85f,2.4f},p+(simd_float3){1.85f,.37f,-1.23f}};
}

- (void)beginVolumes:(id<MTLRenderCommandEncoder>)encoder {
    [encoder setRenderPipelineState:_volumePipeline];
    [encoder setDepthStencilState:_countFaces];
    [encoder setCullMode:MTLCullModeNone];
    [encoder setDepthClipMode:MTLDepthClipModeClamp];
    simd_float4x4 clip=simd_mul(_frame.projection,_frame.viewTransform);
    simd_float3 sun=_world->sunWorld.columns[2].xyz;
    [encoder setVertexBytes:&clip length:sizeof(clip) atIndex:1];
    [encoder setVertexBytes:&sun length:sizeof(sun) atIndex:2];
    simd_float3 origin={0};
    [encoder setVertexBytes:&origin length:sizeof(origin) atIndex:3];
}

- (void)resolveVolumes:(id<MTLRenderCommandEncoder>)encoder {
    [self beginVolumes:encoder];
    const RCDraw *draws=_draws.bytes;
    if (!(_omit&RCOmitBuildings)) for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) if (draws[i].shadow) {
        RCBuffer *b=_resident[draws[i].mesh];
        Require(b && b->volume,@"Missing building volume");
        [b->volume draw:encoder instances:1];
    }
    if (_parkedShadows && !(_omit&RCOmitParked)) {
        Require(_parked!=nil,@"No parked volumes");
        [_parked draw:encoder instances:1];
    }
    if (_propShadows && !(_omit&RCOmitProps)) for (RCPropInteraction *item in _interactions) {
        if (_omit & (item->lamp ? RCOmitLamps : RCOmitOtherProps)) continue;
        if (_omitPropModel && item->model+1==_omitPropModel) continue;
        NSUInteger left=(1+item->low.x)*(.5f*SCWidth),top=(1-item->high.y)*(.5f*SCHeight);
        NSUInteger right=ceilf((1+item->high.x)*(.5f*SCWidth)),bottom=ceilf((1-item->low.y)*(.5f*SCHeight));
        [encoder setScissorRect:(MTLScissorRect){left,top,right-left,bottom-top}];
        const simd_float3 *p=item->origins.bytes;
        NSUInteger n=item->origins.length/sizeof(*p);
        for (NSUInteger i=0;i<n;i+=RCShadowInstances) {
            NSUInteger count=MIN(n-i,RCShadowInstances);
            [encoder setVertexBytes:p+i length:count*sizeof(*p) atIndex:3];
            [item->volume draw:encoder instances:count];
        }
    }
    if (_propShadows) [encoder setScissorRect:(MTLScissorRect){0,0,SCWidth,SCHeight}];
    if (_omit&RCOmitResolve) return;
    [encoder setRenderPipelineState:_resolvePipeline];
    [encoder setDepthStencilState:_inShadow];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
}

// MARK: - Resident geometry
- (void)sky:(id<MTLRenderCommandEncoder>)encoder frame:(RCFrame *)frame {
    static const float points[][3]={{-1,-1,-1},{1,-1,-1},{1,1,-1},{-1,1,-1},
                                    {-1,-1,1},{1,-1,1},{1,1,1},{-1,1,1}};
    simd_float4 grade[]={{1,1,1,0},{0},_world->horizon,{0}};
    [encoder setRenderPipelineState:_sky];
    [encoder setDepthStencilState:_background];
    [encoder setVertexBytes:points length:sizeof(points) atIndex:4];
    [encoder setVertexBytes:frame length:3*sizeof(simd_float4x4) atIndex:0];
    [encoder setFragmentTexture:_tile atIndex:0];
    [encoder setFragmentBytes:grade length:sizeof(grade) atIndex:2];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:36 indexType:MTLIndexTypeUInt16
                       indexBuffer:_skyIndices indexBufferOffset:0];
}

- (void)dealloc {
    if (_resident) {
        for (uint32_t i=0;i<_world->meshCount+_world->itemCount;i++) _resident[i]=nil;
        free(_resident);
    }
    free(_lod); free(_demand);
}

- (id<MTLBuffer>)allocate:(NSUInteger)size {
    MTLResourceOptions options=MTLResourceStorageModeShared;
    MTLSizeAndAlign layout=[_device heapBufferSizeAndAlignWithLength:size options:options];
    for (id<MTLHeap> heap in _heaps)
        if ([heap maxAvailableSizeWithAlignment:layout.align]>=layout.size)
            return [heap newBufferWithLength:size options:options];
    MTLHeapDescriptor *desc=[MTLHeapDescriptor new];
    desc.storageMode=MTLStorageModeShared;
    // Bound stranded space as 100 m cells turn over. Large meshes get
    // their own full allocation when no existing free range will fit.
    desc.size=MAX(1u<<19,layout.size);
    id<MTLHeap> heap=[_device newHeapWithDescriptor:desc];
    Require(heap!=nil,@"Cannot allocate city heap");
    [_heaps addObject:heap];
    return [heap newBufferWithLength:size options:options];
}

- (void)readMesh:(const RCPMeshInfo *)info into:(uint8_t *)base {
    for (size_t read=0;read<info->bytes;) {
        ssize_t n=pread(_file.fileDescriptor,base+read,info->bytes-read,info->offset+read);
        if (n<0 && errno==EINTR) continue;
        Require(n>0,@"Incomplete geometry file");
        read+=n;
    }
    Require(!memcmp(base,&info->header,sizeof(info->header)),@"Mismatched geometry and world index");
}

// MARK: - Static prop/light interactions
- (void)addProp:(const RCPItem *)item mesh:(uint32_t)mesh floorY:(float)floorY
            sun:(const simd_float4 *)sun camera:(const simd_float4 *)camera {
    if (mesh==UINT32_MAX) return;
    Require(mesh<_world->meshCount,@"Invalid prop LOD");
    simd_float4x4 model=ModelTransform(item);
    simd_float3 center,extent;
    ModelBounds(&_meshes[mesh].header,model,&center,&extent);
    // Nothing below the lowest visible receiver can affect the image.
    // Clip only the raster work. Z-fail still counts complete infinite sides.
    simd_float3 ray=-_world->sunWorld.columns[2].xyz;
    float reach=(center.y+extent.y-floorY)/-ray.y;
    if (reach<=0 || !InView(center,extent,sun) ||
        !ShadowInView(center,extent,ray,reach,camera)) return;
    _lampInstances+=item->shadowKind==RCLamp;
    _propInstances++;
    if (!_volumes) {
        // Use the same mesh and swept bounds for the map and stencil passes.
        RCDraw caster={.mesh=mesh,.model=model,.shadow=YES,.rigid=YES};
        [_next addIndex:mesh];
        [_draws appendBytes:&caster length:sizeof(caster)];
        [_probes increaseLengthBy:sizeof(RCPMeshHeader)];
        return;
    }
    simd_float3 origin=model.columns[3].xyz;
    model.columns[3]=matrix_identity_float4x4.columns[3];
    if (!_interactions) _interactions=[NSMutableArray array];
    RCPropInteraction *hit=nil;
    for (RCPropInteraction *entry in _interactions)
        if (entry->mesh==mesh && entry->model==item->mesh && entry->lamp==(item->shadowKind==RCLamp) &&
            simd_equal(entry->basis,model)) { hit=entry; break; }
    if (!hit) @autoreleasepool {
        const RCPMeshInfo *info=_meshes+mesh;
        RCBuffer *resident=_resident[mesh];
        NSMutableData *staging=nil;
        if (!resident) {
            staging=[NSMutableData dataWithLength:info->bytes];
            [self readMesh:info into:staging.mutableBytes];
        }
        const RCPMeshHeader *header=resident ? resident->data.contents : staging.bytes;
        RCShadowMesh *surface=[RCShadowMesh packed:header bytes:info->bytes];
        RCShadowBatch *batch=[[RCShadowBatch alloc] initWithSun:_world->sunWorld.columns[2].xyz];
        [batch add:surface transform:model];
        hit=[RCPropInteraction new];
        hit->mesh=mesh;
        hit->model=item->mesh;
        hit->lamp=item->shadowKind==RCLamp;
        hit->basis=model;
        hit->origins=[NSMutableData data];
        hit->volume=[batch upload:^id<MTLBuffer>(NSUInteger bytes){return [self allocate:bytes];}];
        Require(hit->volume!=nil,@"Empty prop silhouette");
        [_interactions addObject:hit];
    }
    simd_float3 sweep=ray*(reach*.5f);
    simd_float2 lo=(simd_float2)-1.f,hi=(simd_float2)1.f;
    RCPMeshHeader box;
    if (ProbeBox(&_frame,center+sweep,extent+simd_abs(sweep),&box)) {
        lo=RCPVector(box.low).xy;
        hi=simd_min(lo+RCPVector(box.extent).xy,hi);
    }
    hit->low=hit->origins.length ? simd_min(hit->low,lo) : lo;
    hit->high=hit->origins.length ? simd_max(hit->high,hi) : hi;
    [hit->origins appendBytes:&origin length:sizeof(origin)];
}
- (NSUInteger)propInstances { return _propInstances; }
// Group both LODs and all orientations by the catalog's close mesh index.
- (NSData *)propCosts {
    NSMutableData *rows=[NSMutableData data];
    for (RCPropInteraction *item in _interactions) if (!item->lamp) {
        RCPropCost *row=rows.mutableBytes;
        NSUInteger i=0;
        while (i<rows.length/sizeof(*row) && row[i].model!=item->model) i++;
        if (i==rows.length/sizeof(*row)) {
            [rows increaseLengthBy:sizeof(*row)];
            row=rows.mutableBytes;
            row[i].model=item->model;
        }
        NSUInteger n=item->origins.length/sizeof(simd_float3);
        row[i].instances+=n;
        row[i].draws+=(n+RCShadowInstances-1)/RCShadowInstances;
        row[i].triangles+=n*item->volume.triangles;
        row[i].sides+=n*item->volume.sideTriangles;
        row[i].bytes+=item->volume.bytes;
    }
    return rows;
}
- (NSUInteger)lampInstances { return _lampInstances; }
- (NSUInteger)lampTriangles {
    NSUInteger n=0;
    for (RCPropInteraction *item in _interactions) if (item->lamp)
        n+=item->volume.triangles*(item->origins.length/sizeof(simd_float3));
    return n;
}
- (NSUInteger)lampSides {
    NSUInteger n=0;
    for (RCPropInteraction *item in _interactions) if (item->lamp)
        n+=item->volume.sideTriangles*(item->origins.length/sizeof(simd_float3));
    return n;
}
- (NSUInteger)propBytes {
    NSUInteger n=0;
    for (RCPropInteraction *item in _interactions) n+=item->volume.bytes;
    return n;
}
- (NSUInteger)propDraws {
    NSUInteger n=0;
    for (RCPropInteraction *item in _interactions)
        n+=(item->origins.length/sizeof(simd_float3)+RCShadowInstances-1)/RCShadowInstances;
    return n;
}
- (NSUInteger)propTriangles {
    NSUInteger n=0;
    for (RCPropInteraction *item in _interactions) n+=item->volume.triangles*(item->origins.length/sizeof(simd_float3));
    return n;
}

// Read each visible mesh directly into its final shared allocation. No
// expanded CPU vertex arrays, per-frame copies or GPU readback.
- (RCBuffer *)load:(uint32_t)index {
    const RCPMeshInfo *info=&_meshes[index];
    const RCPMeshHeader *h=&info->header;
    NSUInteger vertices=sizeof(*h)+h->partCount*sizeof(RCPPart);
    NSUInteger indices=(vertices+(NSUInteger)h->vertices*h->stride+3)&~(NSUInteger)3;
    Require(h->stride>=14 && info->bytes==indices+h->indexBytes,@"Invalid packed mesh length");
    RCBuffer *buffer=[RCBuffer new];
    buffer->data=[self allocate:info->bytes];
    uint8_t *base=buffer->data.contents;
    Require(base!=NULL,@"Cannot allocate mesh buffer");
    [self readMesh:info into:base];
    BindLayout(buffer,_palette);
    if (_probes && h->indexBytes>=2*RCRangeIndices*sizeof(uint16_t)) {
        unsigned ranges=0;
        for (unsigned j=0;j<buffer->count;j++) {
            RCPPart p=buffer->parts[j];
            unsigned n=RCRangeCount(p);
            if (!n) continue;
            if ([_palette material:p.material].flags&RCPDisplaced) return buffer;
            ranges+=n;
        }
        if (ranges<=RCRangeBudget) buffer->rangeCount=(uint16_t)ranges;
    }
    return buffer;
}

- (RCBuffer *)generate:(uint32_t)index cell:(uint32_t)cell timing:(RCJobTiming *)timing {
    if (timing) *timing=(RCJobTiming){.start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
        .item=index,.cell=cell,.layer=_objects[index].layer,.level=_lod[index]};
    __block RCBuffer *first=nil,*last=nil;
    __block RCSunVolume *volume=nil;
    RCVolumeUpload upload=nil;
    if (_volumes) upload=^(RCShadowBatch *batch) {
        volume=[batch upload:^id<MTLBuffer>(NSUInteger bytes) {
            @synchronized (self->_heaps) { return [self allocate:bytes]; }
        }];
    };
    uint32_t slabs=[_plans generate:_objects+index cell:cell level:_lod[index] timing:timing volume:upload allocate:^void *(NSUInteger size) {
        RCBuffer *buffer=[RCBuffer new];
        @synchronized (self->_heaps) { buffer->data=[self allocate:size]; }
        Require(buffer->data.contents!=NULL,@"Cannot allocate generated mesh");
        if (last) last->next=buffer;
        else first=buffer;
        last=buffer;
        return buffer->data.contents;
    }];
    Require(first!=nil,@"Empty procedural city item");
    if (timing) timing->packed=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    first->level=_lod[index];
    first->volume=volume; first->slabs=slabs;
    for (RCBuffer *buffer=first;buffer;buffer=buffer->next) BindLayout(buffer,_palette);
    if (timing) timing->done=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return first;
}

// MARK: - Camera-independent cell and building selection
- (void)selectCell:(uint32_t)key detail:(BOOL)detail eye:(simd_float3)eye {
    RCPSlice slice=_cells[key];
    Require((uint64_t)slice.first+slice.count<=_world->itemCount,@"Invalid cell span");
    for (uint32_t i=slice.first;i<slice.first+slice.count;i++) {
        const RCPItem *item=&_objects[i];
        if ((item->layer==RCPDetail || item->layer==RCPRoad) && !detail) continue;
        if (item->layer==RCPBuilding) {
            simd_float3 point=simd_clamp(eye,RCPVector(item->planLow),RCPVector(item->planHigh));
            _lod[i]=RCPlanLevel(_lod[i],simd_distance(eye,point));
        }
        RCActive entry={i,key-1,1};
        if (item->layer<RCPBuilding) {
            // Maximum row sum of M^T M bounds the largest stretch squared.
            // Rigid transforms have unit stretch. Reuse it until the cell changes.
            simd_float3 a=RCPVector(item->transform[0]),b=RCPVector(item->transform[1]),c=RCPVector(item->transform[2]);
            float ab=fabsf(simd_dot(a,b)),ac=fabsf(simd_dot(a,c)),bc=fabsf(simd_dot(b,c));
            entry.scale=sqrtf(fmaxf(simd_length_squared(a)+ab+ac,
                fmaxf(simd_length_squared(b)+ab+bc,simd_length_squared(c)+ac+bc)));
        }
        [_active appendBytes:&entry length:sizeof(entry)];
    }
}

- (void)select:(simd_float3)eye {
    int width=_world->columns,height=_world->rows;
    simd_float2 q=simd_clamp((eye.xz-_world->origin)/100,(simd_float2){0},(simd_float2){width-1,height-1});
    simd_int2 cell={(int)q.x,(int)q.y};
    BOOL initial=_center.x<0,changed=simd_any(cell!=_center);
    if (!changed && simd_distance_squared(eye,_lastEye)<16) return;
    if (changed) {
        _stats.terrain=_stats.detail=0;
        // The 525 m daylight profile uses the game's two demand rings.
        for (int z=0;z<height;z++) for (int x=0;x<width;x++) {
            int k=z*width+x;
            int dx=x-cell.x,dz=z-cell.y,r2=dx*dx+dz*dz;
            uint8_t next=r2<=8 ? 2 : r2<=43 ? 1 : 0;
            if (_demand[k] && !next) {
                RCPSlice s=_cells[k+1];
                Require((uint64_t)s.first+s.count<=_world->itemCount,@"Invalid retired cell");
                memset(_lod+s.first,0,s.count);
                _stats.exited++;
            }
            if (!initial && !_demand[k] && next) _stats.entered++;
            _demand[k]=next;
            _stats.terrain+=next!=0;
            _stats.detail+=next==2;
        }
        _center=cell;
    }
    _lastEye=eye;
    _active.length=0;
    [self selectCell:0 detail:YES eye:eye];
    for (int x=MAX(0,cell.x-7);x<MIN(width,cell.x+8);x++)
        for (int z=MAX(0,cell.y-7);z<MIN(height,cell.y+8);z++) {
            int k=z*width+x;
            if (_demand[k]) [self selectCell:k+1 detail:_demand[k]==2 eye:eye];
        }
}

- (void)update:(SCPose)pose {
    [self select:pose.eye];
    _frame.inverseViewTransform=Camera(pose);
    _frame.viewTransform=simd_inverse(_frame.inverseViewTransform);
    _frame.projection=Projection();
    _frame.light=SunClip(_world,_frame.inverseViewTransform,_frame.projection);
    _frame.ambient=_world->ambient; _frame.sun=_world->sun; _frame.fill=_world->fill;
    _frame.sunDirection=simd_mul(_frame.viewTransform,_world->sunWorld.columns[2]);
    _frame.fillDirection=simd_mul(_frame.viewTransform,_world->fillDirection);
    _frame.fog=_world->fog; _frame.fogColor=_world->fogColor;
    simd_float4 camera[6],sun[6];
    Planes(simd_mul(_frame.projection,_frame.viewTransform),camera);
    Planes(_frame.light,sun);
    simd_float3 front=-_frame.inverseViewTransform.columns[2].xyz;
    // Bound perspective magnification even in the corners of the viewport.
    float focal=_frame.projection.columns[1].y*SCHeight;
    float projection=.5f*sqrtf(focal*focal+SCWidth*SCWidth+SCHeight*SCHeight);
    const RCActive *active=_active.bytes;
    float floorY=FLT_MAX;
    _draws.length=0;
    _propInstances=_lampInstances=0;
    unsigned sedans=0;
    for (RCPropInteraction *item in _interactions) item->origins.length=0;
    _probes.length=0;
    [_next removeAllIndexes];
    for (NSUInteger i=0;i<_active.length/sizeof(*active);i++) {
        uint32_t ordinal=active[i].index;
        const RCPItem *item=_objects+ordinal;
        simd_float3 center,extent={0};
        RCDraw draw={.cell=active[i].cell,.rigid=item->layer<RCPBuilding};
        if (!draw.rigid) {
            simd_float3 low=RCPVector(item->low),high=RCPVector(item->high);
            extent=(high-low)*.5f;
            center=low+extent;
            draw.model=matrix_identity_float4x4;
            draw.mesh=_world->meshCount+ordinal;
            RCBuffer *resident=_resident[draw.mesh];
            if (resident && resident->level!=_lod[ordinal]) _resident[draw.mesh]=nil;
        } else {
            uint32_t index=ModelMesh(item,pose.eye,front);
            if (index==UINT32_MAX) continue;
            Require(index<_world->meshCount,@"Invalid model reference");
            draw.mesh=index;
            draw.model=ModelTransform(item);
            ModelBounds(&_meshes[index].header,draw.model,&center,&extent);
        }
        draw.camera=InView(center,extent,camera);
        draw.shadow=item->castsShadow && (!_buildingsOnly || item->layer==RCPBuilding) && InView(center,extent,sun);
        if (_combined && item->layer==RCPGlobal && item->shadowKind>=RCFirstSedan && item->castsShadow) {
            unsigned car=item->shadowKind-RCFirstSedan;
            Require(car<RCNumberOfSedans,@"Invalid parked car index");
            BOOL lit=InView(center,extent,sun);
            if (lit && draw.camera) sedans|=1u<<car;
            draw.shadow=lit && !_volumes;
        }
        if (!draw.camera && !draw.shadow) continue;
        RCPMeshHeader box={0};
        if (draw.camera) {
            if (_propShadows) floorY=fminf(floorY,center.y-extent.y);
            float near=simd_dot(front,center-pose.eye)-simd_dot(simd_abs(front),extent);
            draw.pixelsPerMetre=active[i].scale*projection/fmaxf(near,.1f);
            if (_probes) {
                // Use the nearest street block as occluders. All other
                // camera items, including farther buildings, are candidates.
                draw.blocker=item->layer==RCPBuilding && near<100.f;
                // Terrain spans a whole cell. Preserve the depth slope across it.
                // For smaller models a two-triangle screen bound is cheaper.
                draw.volume=item->layer==RCPGround || item->layer==RCPRoad;
                draw.probe=!draw.blocker && (draw.volume ? ProbeCell(&_frame,center,extent,&box)
                                                         : ProbeBox(&_frame,center,extent,&box));
            }
        }
        if (_probes) [_probes appendBytes:&box length:sizeof(box)];
        [_next addIndex:draw.mesh];
        [_draws appendBytes:&draw length:sizeof(draw)];
    }
    if (_combined) Require(sedans==(1u<<RCNumberOfSedans)-1,@"Expected four parked cars in the crossing view");
    for (unsigned i=0;i<_walker.count;i++) {
        const RCWalkDraw *d=_walker.draws+i;
        RCDraw actor={.mesh=d->mesh,.model=d->model,.camera=YES,.actor=i+1};
        const RCPMeshHeader *h=d->header;
        simd_float3 center,extent;
        ModelBounds(h,actor.model,&center,&extent);
        if (_combined) {
            Require(InView(center,extent,camera) && InView(center,extent,sun),@"Pedestrian outside the comparison");
            actor.shadow=!_volumes;
        }
        floorY=fminf(floorY,center.y-extent.y);
        float near=simd_dot(front,center-pose.eye)-simd_dot(simd_abs(front),extent);
        actor.pixelsPerMetre=projection/fmaxf(near,.1f);
        [_next addIndex:actor.mesh];
        [_draws appendBytes:&actor length:sizeof(actor)];
        [_probes increaseLengthBy:sizeof(RCPMeshHeader)];
    }
    if (_propShadows) for (NSUInteger i=0;i<_active.length/sizeof(*active);i++) {
        const RCPItem *item=_objects+active[i].index;
        if (item->layer<RCPBuilding && (item->shadowKind==RCLamp || item->shadowKind==RCStreetProp) && item->castsShadow)
            [self addProp:item mesh:ModelMesh(item,pose.eye,front) floorY:floorY-.01f sun:sun camera:camera];
    }
    for (NSInteger i=(NSInteger)_interactions.count-1;i>=0;i--)
        if (!_interactions[i]->origins.length) [_interactions removeObjectAtIndex:i];
    [_used removeIndexes:_next];
    [_used enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){ self->_resident[i]=nil; }];
    NSMutableIndexSet *old=_used; _used=_next; _next=old;
    for (NSInteger i=(NSInteger)_heaps.count-1;i>=0;i--)
        if (!_heaps[i].usedSize) [_heaps removeObjectAtIndex:i];
    const RCDraw *draws=_draws.bytes;
    _generated=_deferred=_avoided=0;
    if (_timings) {
        _timings.length=0;
        _generationNS=_waitNS=0;
        [_palette beginFrameProfile];
    }
    _pending.length=0;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        uint32_t index=draws[i].mesh;
        if (_resident[index]) continue;
        if (index<_world->meshCount) _resident[index]=[self load:index];
        else if (_defer && draws[i].probe && !draws[i].shadow) _deferred++;
        else {
            // Generated items occur exactly once in their owning cell.
            RCJob job={index,draws[i].cell};
            [_pending appendBytes:&job length:sizeof(job)];
        }
    }
    [self generatePending];
}

- (void)generatePending {
    NSUInteger count=_pending.length/sizeof(RCJob);
    if (!count) return;
    RCJobTiming *times=NULL;
    uint64_t start=0;
    if (_timings) {
        [_timings increaseLengthBy:count*sizeof(RCJobTiming)];
        times=(RCJobTiming *)_timings.mutableBytes+_generated;
        start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    }
    _generated+=(uint32_t)count;
    const RCJob *jobs=_pending.bytes;
    // Each worker builds a different item. Keep the resident table in
    // survey order so scheduling never affects draw order.
    __block atomic_uint cursor=0;
    dispatch_apply(MIN(count,3u),DISPATCH_APPLY_AUTO,^(size_t worker) {
        for (;;) @autoreleasepool {
            unsigned i=atomic_fetch_add_explicit(&cursor,1,memory_order_relaxed);
            if (i>=count) break;
            uint32_t index=jobs[i].index;
            self->_resident[index]=[self generate:index-self->_world->meshCount cell:jobs[i].cell
                                              timing:times ? times+i : NULL];
        }
    });
    if (times) _generationNS+=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
}

- (void)enableProfile { _timings=[NSMutableData data]; }

- (NSDictionary *)generationProfile {
    NSMutableArray *jobs=[NSMutableArray arrayWithCapacity:_generated];
    const RCJobTiming *t=_timings.bytes;
    for (uint32_t i=0;i<_generated;i++,t++) {
        [jobs addObject:@{@"item":@(t->item),@"cell":@(t->cell),@"layer":@(t->layer),@"level":@(t->level),
            @"decode_us":@((t->decoded-t->start)/1000),@"build_us":@((t->built-t->decoded)/1000),
            @"pack_us":@((t->packed-t->built)/1000),@"bind_us":@((t->done-t->packed)/1000)}];
    }
    return @{@"generation_ms":@(_generationNS*1e-6),@"wait_ms":@(_waitNS*1e-6),
             @"upload_ms":@(_palette.uploadMS),@"jobs":jobs};
}

// Combine only adjacent, depth-only ranges using the same index layout
// and face winding. Cutouts still sample their own material in the sun pass.
static BOOL Blocks(uint8_t flags) {
    return (flags&(RCPWritesDepth|RCPBlend|RCPCutout|RCPDiscard|RCPDisplaced))==RCPWritesDepth;
}

static RCPPart DepthRun(RCBuffer *buffer,unsigned *j,RCMetalMaterials *palette,uint8_t flags,BOOL sun) {
    RCPPart run=buffer->parts[*j];
    while (*j+1<buffer->count) {
        RCPPart next=buffer->parts[*j+1];
        if (next.width!=run.width || next.offset!=run.offset+run.count*run.width) break;
        uint8_t other=[palette material:next.material].flags;
        if ((flags^other)&RCPCullMask) break;
        if (sun ? (next.noShadow || (other&RCPCutout)) : !Blocks(other)) break;
        run.count+=next.count;
        (*j)++;
    }
    return run;
}

// MARK: - Current-view building occlusion
// Rasterize an enclosing world-space box. In a diagonal view a screen
// rectangle extends well beyond the nearest street corner. Preserve the
// actual depth variation across a cell and keep near-plane crossings visible.
static BOOL ProbeCell(RCFrame *frame,simd_float3 center,simd_float3 extent,RCPMeshHeader *box) {
    simd_float4x4 view=frame->viewTransform;
    float depth=-simd_mul(view,simd_make_float4(center,1)).z;
    simd_float3 axis=simd_abs(simd_make_float3(view.columns[0].z,view.columns[1].z,view.columns[2].z));
    float far=depth+simd_dot(axis,extent);
    if (!isfinite(far) || far<=.1f) return NO;
    float pad=.01f+2.f*far/(SCHeight*frame->projection.columns[1].y);
    extent+=pad;
    if (depth-simd_dot(axis,extent)<=.1f) return NO;
    simd_float3 low=center-extent,span=2*extent;
    *box=(RCPMeshHeader){.low={low.x,low.y,low.z},.extent={span.x,span.y,span.z},.stride=6};
    return YES;
}

// Bound the whole draw in view space, not just its centre. Reverse Z maps
// the nearest point to the largest depth. Leave near-plane crossings visible.
// A padded rectangle is conservative even for subpixel and flat geometry.
static BOOL ProbeBox(RCFrame *frame,simd_float3 center,simd_float3 extent,RCPMeshHeader *box) {
    simd_float4x4 view=frame->viewTransform;
    simd_float3 c=simd_mul(view,simd_make_float4(center,1)).xyz;
    simd_float3 e=simd_abs(view.columns[0].xyz)*extent.x+
                  simd_abs(view.columns[1].xyz)*extent.y+
                  simd_abs(view.columns[2].xyz)*extent.z+.01f;
    float near=-c.z-e.z,far=-c.z+e.z;
    if (near<=.1f || !isfinite(far)) return NO;
    simd_float4x4 p=frame->projection;
    simd_float2 scale={p.columns[0].x,p.columns[1].y};
    simd_float2 a=(c.xy-e.xy)*scale,b=(c.xy+e.xy)*scale;
    simd_float2 lo=simd_min(a/near,a/far),hi=simd_max(b/near,b/far);
    if (simd_any(lo>=1) || simd_any(hi<=-1)) return NO;
    const simd_float2 pixel={2.f/SCWidth,2.f/SCHeight};
    lo=simd_max(lo-pixel,(simd_float2)-1.f);
    hi=simd_min(hi+pixel,(simd_float2)1.f);
    *box=(RCPMeshHeader){.low={lo.x,lo.y,p.columns[3].z/near-p.columns[2].z},
                         .extent={hi.x-lo.x,hi.y-lo.y,0},.stride=6};
    return YES;
}

// A fresh test for this camera. No previous-frame visibility, no feedback
// through the sun map and no removal of a partially covered object.
- (id<MTLCommandBuffer>)probeBuildings:(id<MTLCommandQueue>)queue depth:(id<MTLTexture>)depth {
    NSUInteger count=_draws.length/sizeof(RCDraw);
    if (!count) return nil;
    RCDraw *draws=_draws.mutableBytes;
    _rangeQueries=_rangeTriangles=0;
    for (NSUInteger i=0;i<count;i++) {
        RCDraw *d=draws+i;
        // An animated instance can share a model ID and indices while
        // drawing from a different vertex stream. Only static city items
        // are guaranteed to use the resident positions tested below.
        if (!d->camera || !d->rigid) continue;
        unsigned n=_resident[d->mesh]->rangeCount;
        if (!n || n>RCRangeBudget-_rangeQueries || count+_rangeQueries>UINT16_MAX) continue;
        d->firstRange=(uint16_t)(count+_rangeQueries);
        _rangeQueries+=n;
    }
    NSUInteger bytes=(count+_rangeQueries)*sizeof(uint64_t);
    if (_visibility.length<bytes)
        _visibility=[_device newBufferWithLength:(bytes+4095)&~4095UL options:MTLResourceStorageModeShared];
    Require(_visibility!=nil,@"Cannot allocate visibility queries");
    memset(_visibility.contents,0,bytes);
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.depthAttachment.texture=depth;
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.clearDepth=0;
    pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    pass.visibilityResultBuffer=_visibility;
    id<MTLCommandBuffer> cb=[queue commandBuffer];
    id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:pass];
    [enc setRenderPipelineState:_buildingDepth];
    [enc setFrontFacingWinding:MTLWindingCounterClockwise];
    [enc setDepthStencilState:_depth];
    [enc setVertexBytes:&_frame.viewTransform length:sizeof(simd_float4x4) atIndex:1];
    [enc setVertexBytes:&_frame.projection length:sizeof(simd_float4x4) atIndex:2];
    _blockerCalls=0;
    _blockerTriangles=0;
    for (NSUInteger i=0;i<count;i++) {
        const RCDraw *d=draws+i;
        if (!d->blocker) continue;
        for (RCBuffer *b=_resident[d->mesh];b;b=b->next) {
            [enc setVertexBuffer:b->data offset:b->vertices atIndex:0];
            [enc setVertexBuffer:b->data offset:0 atIndex:3];
            for (unsigned j=0;j<b->count;j++) {
                RCPPart part=b->parts[j];
                RCPMaterial state=[_palette material:part.material];
                if (!Blocks(state.flags)) continue;
                part=DepthRun(b,&j,_palette,state.flags,NO);
                [enc setCullMode:(MTLCullMode)(state.flags&RCPCullMask)];
                [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:part.count
                    indexType:part.width==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                    indexBuffer:b->data indexBufferOffset:b->indices+part.offset];
                _blockerCalls++;
                _blockerTriangles+=part.count/3;
            }
        }
    }
    // Test rigid index ranges against the same opaque building depths.
    // These probes never write depth, so neither the order of the models
    // nor skipping a range can change another query or the sun map.
    [enc setDepthStencilState:_transparent];
    for (NSUInteger i=0;i<count;i++) {
        const RCDraw *d=draws+i;
        if (!d->firstRange) continue;
        RCBuffer *b=_resident[d->mesh];
        NSUInteger slot=d->firstRange;
        simd_float4x4 view=simd_mul(_frame.viewTransform,d->model);
        [enc setVertexBytes:&view length:sizeof(view) atIndex:1];
        [enc setVertexBuffer:b->data offset:b->vertices atIndex:0];
        [enc setVertexBuffer:b->data offset:0 atIndex:3];
        for (unsigned j=0;j<b->count;j++) {
            RCPPart part=b->parts[j];
            if (!RCRangeCount(part)) continue;
            _rangeTriangles+=part.count/3;
            [enc setCullMode:(MTLCullMode)([_palette material:part.material].flags&RCPCullMask)];
            for (unsigned k=0;k<part.count;k+=RCRangeIndices) {
                [enc setVisibilityResultMode:MTLVisibilityResultModeBoolean offset:slot++*sizeof(uint64_t)];
                [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:MIN(RCRangeIndices,part.count-k)
                    indexType:part.width==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                    indexBuffer:b->data indexBufferOffset:b->indices+part.offset+k*part.width];
            }
        }
    }
    if (_rangeQueries)
        [enc setVertexBytes:&_frame.viewTransform length:sizeof(simd_float4x4) atIndex:1];
    // Twelve triangles, no depth writes. Keep the same transforms as the
    // building geometry and accept either side of the inflated bounds.
    static const uint16_t cube[][3]={
        {0,0,0},{65535,0,0},{0,65535,0},{65535,65535,0},
        {65535,65535,65535},{65535,0,0},{65535,0,65535},{0,0,0},
        {0,0,65535},{0,65535,0},{0,65535,65535},{65535,65535,65535},
        {0,0,65535},{65535,0,65535}};
    [enc setCullMode:MTLCullModeNone];
    [enc setVertexBytes:cube length:sizeof(cube) atIndex:0];
    const RCPMeshHeader *boxes=_probes.bytes;
    for (NSUInteger i=0;i<count;i++) if (draws[i].probe && draws[i].volume) {
        [enc setVisibilityResultMode:MTLVisibilityResultModeBoolean offset:i*sizeof(uint64_t)];
        [enc setVertexBytes:boxes+i length:sizeof(*boxes) atIndex:3];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:sizeof(cube)/sizeof(*cube)];
    }
    // Same packed vertex decoder, four corners of a clip-space rectangle.
    static const uint16_t quad[][3]={{0,0,0},{65535,0,0},{0,65535,0},{65535,65535,0}};
    simd_float4x4 identity=matrix_identity_float4x4;
    [enc setRenderPipelineState:_caster];
    [enc setVertexBytes:quad length:sizeof(quad) atIndex:0];
    [enc setVertexBytes:&identity length:sizeof(identity) atIndex:1];
    for (NSUInteger i=0;i<count;i++) if (draws[i].probe && !draws[i].volume) {
        [enc setVisibilityResultMode:MTLVisibilityResultModeBoolean offset:i*sizeof(uint64_t)];
        [enc setVertexBytes:boxes+i length:sizeof(*boxes) atIndex:3];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
    [enc endEncoding];
    [cb commit];
    return cb;
}

- (double)visibilityGPUTime { return _probeMS; }

// Called only after completion by the untimed frame audit.
- (NSDictionary *)visibilityAudit {
    const RCDraw *draws=_draws.bytes;
    NSUInteger objects=0,hidden=0,queries=0,calls=0,skipped=0,triangles=0,probeTriangles=0;
    const uint64_t *samples=_visibility.contents;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        const RCDraw *d=draws+i;
        objects+=d->camera;
        hidden+=d->hidden;
        queries+=d->probe;
        if (d->probe) probeTriangles+=d->volume ? 12 : 2;
        const uint64_t *ranges=d->firstRange ? samples+d->firstRange : NULL;
        for (RCBuffer *b=_resident[d->mesh];b;b=b->next) {
            for (unsigned j=0;j<b->count;j++) {
                RCPPart p=b->parts[j];
                if (!d->camera) continue;
                calls++; triangles+=p.count/3;
                if (d->hidden || !RCVisibleRanges(p,&ranges)) skipped++;
            }
        }
    }
    return @{@"objects":@(objects),@"hidden":@(hidden),@"queries":@(queries),
             @"generated":@(_generated),@"deferred":@(_deferred),@"avoided":@(_avoided),
             @"draws":@(calls),@"skipped":@(skipped),@"triangles":@(triangles),
             @"removed":@(triangles-_stats.colorTriangles),@"submitted":@(_stats.drawCalls),
             @"rangeQueries":@(_rangeQueries),@"rangeTriangles":@(_rangeTriangles),
             @"probeTriangles":@(probeTriangles),@"shadowTriangles":@(_stats.shadowTriangles),
             @"shadows":@(_stats.shadowCalls),@"depthDraws":@(_blockerCalls),
             @"depthTriangles":@(_blockerTriangles),@"probeBytes":@(_visibility.length+_probes.length)};
}

// MARK: - Draw submission
typedef struct { uint64_t indices; uint32_t calls; } RCSubmissions;

static inline void Submit(id<MTLRenderCommandEncoder> encoder,RCBuffer *buffer,RCPPart part,
                          RCSubmissions *work) {
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:part.count
                        indexType:part.width==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                      indexBuffer:buffer->data indexBufferOffset:buffer->indices+part.offset];
    work->indices+=part.count;
    work->calls++;
}

#ifdef RC_QUEUE_STUDY
// Separate diagnostic binary only. Keep the same bindings and draw order.
// A zero percentage retains one triangle per nonempty draw. Slices start
// on triangle pairs so even uint16 index offsets stay four-byte aligned.
typedef struct { unsigned percent,slices; } RCStudy;
static RCStudy Study(BOOL shadow) {
    const char *option=getenv(shadow ? "CITY_QUEUE_SHADOW" : "CITY_QUEUE_COLOR");
    RCStudy test={100,1};
    if (option) {
        char tail;
        Require(sscanf(option,"%u,%u%c",&test.percent,&test.slices,&tail)==2 &&
                test.percent<=100 && test.slices>=1 && test.slices<=16,@"Invalid queue study");
    }
    return test;
}

static void StudyDraw(id<MTLRenderCommandEncoder> encoder,RCBuffer *buffer,RCPPart part,
                      RCSubmissions *work,RCStudy test) {
    uint64_t triangles=part.count/3;
    if (!triangles) return;
    triangles=1+(triangles-1)*test.percent/100;
    uint32_t start=0;
    for (unsigned i=1;i<=test.slices;i++) {
        uint32_t end=i==test.slices ? triangles : (triangles*i/test.slices)&~1ull;
        if (end==start) continue;
        RCPPart slice=part;
        slice.offset+=3*start*part.width;
        slice.count=3*(end-start);
        Submit(encoder,buffer,slice,work);
        start=end;
    }
}
#endif

- (void)draw:(id<MTLRenderCommandEncoder>)encoder shadow:(BOOL)shadow translucent:(BOOL)translucent
      walker:(BOOL)walker {
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    RCSubmissions work={0};
#ifdef RC_QUEUE_STUDY
    RCStudy test=Study(shadow);
#endif
    if (shadow) {
        [encoder setDepthStencilState:_shadow];
        [encoder setDepthBias:1 slopeScale:1.5 clamp:0];
    } else {
        [encoder setVertexBytes:&_frame length:sizeof(_frame) atIndex:1];
        [encoder setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
        [encoder setFragmentTexture:_sunMap atIndex:1];
    }
    [encoder setFragmentBuffer:_palette.uniforms offset:0 atIndex:2];
    NSUInteger stride=_palette.uniformStride;
    __unsafe_unretained id<MTLRenderPipelineState> previous=nil;
    uint32_t lastMaterial=UINT32_MAX;
    unsigned lastCull=UINT_MAX,lastDepth=UINT_MAX,lastSampler=UINT_MAX,lastUniform=UINT_MAX;
    BOOL worldSpace=NO;
    const uint64_t *samples=!shadow && _rangeQueries ? _visibility.contents : NULL;
    const RCDraw *draws=_draws.bytes;
    NSUInteger count=_draws.length/sizeof(RCDraw);
    // The pedestrian group is last. Its opaque pixels discard only the
    // group's stencil count, before the environment volumes are drawn.
    NSUInteger first=walker ? count-_walker.count : 0;
    if (!walker && !translucent && _walker.volume) count-=_walker.count;
    for (NSUInteger i=first;i<count;i++) {
        const RCDraw *draw=&draws[i];
        if (shadow ? !draw->shadow : (!draw->camera || draw->hidden)) continue;
        if (shadow && _omit) {
            // Only the combined map appends the common prop LODs at the end.
            RCShadowOmission group=draw->actor ? RCOmitPeople :
                draw->mesh>=_world->meshCount ? RCOmitBuildings :
                i>=count-_propInstances ? RCOmitProps : RCOmitParked;
            if (_omit&group) continue;
        }
        BOOL transformBound=NO;
        const uint64_t *ranges=samples && draw->firstRange ? samples+draw->firstRange : NULL;
        for (RCBuffer *buffer=_resident[draw->mesh];buffer;buffer=buffer->next) {
            BOOL bound=NO;
            for (unsigned j=0;j<buffer->count;j++) {
                const RCPPart *part=&buffer->parts[j];
                if (shadow && part->noShadow) continue;
                // Both opaque and blended passes walk the same query slots.
                uint16_t visible=RCVisibleRanges(*part,&ranges);
                if (!visible) continue;
                RCPMaterial state=[_palette material:part->material];
                if (!shadow && !!(state.flags&RCPBlend)!=translucent) continue;
                BOOL sampled=!shadow || (state.flags&RCPCutout);
                RCPPart run;
                if (!sampled) {
                    run=DepthRun(buffer,&j,_palette,state.flags,YES);
                    part=&run;
                }
                if (!bound) {
                    // Procedural pieces are in world space. Bind their
                    // shared identity transform once per consecutive run.
                    BOOL world=draw->mesh>=_world->meshCount;
                    if (!transformBound && !(world && worldSpace)) {
                        if (shadow) {
                            simd_float4x4 clip=simd_mul(_frame.light,draw->model);
                            [encoder setVertexBytes:&clip length:sizeof(clip) atIndex:1];
                        } else {
                            RCNode node={0};
                            node.modelViewTransform=simd_mul(_frame.viewTransform,draw->model);
                            node.normalTransform=simd_transpose(simd_inverse(node.modelViewTransform));
                            [encoder setVertexBytes:&node length:sizeof(node) atIndex:2];
                        }
                        transformBound=YES;
                        worldSpace=world;
                    }
                    uint32_t offset=draw->actor ? _walker.draws[draw->actor-1].offset : UINT32_MAX;
                    if (offset==UINT32_MAX) {
                        [encoder setVertexBuffer:buffer->data offset:buffer->vertices atIndex:0];
                        [encoder setVertexBuffer:buffer->data offset:0 atIndex:3];
                    } else {
                        [encoder setVertexBuffer:_walker.streams offset:offset+sizeof(RCPMeshHeader) atIndex:0];
                        [encoder setVertexBuffer:_walker.streams offset:offset atIndex:3];
                    }
                    bound=YES;
                }
                if (part->material!=lastMaterial) {
                    lastMaterial=part->material;
                    unsigned cull=state.flags&RCPCullMask;
                    if (lastCull!=cull) {
                        [encoder setCullMode:(MTLCullMode)cull];
                        lastCull=cull;
                    }
                    RCBindings bindings={0};
                    if (sampled) bindings=[_palette bindings:part->material shadow:shadow];
                    __unsafe_unretained id<MTLRenderPipelineState> pipeline=shadow ? (sampled ? bindings.cutout : _caster) : bindings.pipeline;
                    if (previous!=pipeline) {
                        [encoder setRenderPipelineState:pipeline];
                        previous=pipeline;
                    }
                    unsigned depth=state.flags&RCPWritesDepth;
                    if (!shadow && lastDepth!=depth) {
                        [encoder setDepthStencilState:depth ? (walker ? _clearOwnShadow : _depth) : _transparent];
                        lastDepth=depth;
                    }
                    if (sampled) {
                        if (lastUniform!=state.uniforms) {
                            [encoder setFragmentBufferOffset:stride*state.uniforms atIndex:2];
                            lastUniform=state.uniforms;
                        }
                        if (lastSampler!=state.sampler) {
                            [encoder setFragmentSamplerState:bindings.sampler atIndex:0];
                            lastSampler=state.sampler;
                        }
                        NSUInteger count=shadow ? 1 : state.mapCount;
                        for (NSUInteger slot=0;slot<count;slot++)
                            [encoder setFragmentTexture:bindings.textures[bindings.maps[slot]] atIndex:slot ? slot+1 : 0];
                    }
                }
                do {
                    RCPPart span=RCNextRun(*part,&visible);
#ifdef RC_QUEUE_STUDY
                    StudyDraw(encoder,buffer,span,&work,test);
#else
                    Submit(encoder,buffer,span,&work);
#endif
                } while (visible);
            }
        }
    }
    if (shadow) {
        _stats.shadowCalls+=work.calls;
        _stats.shadowTriangles+=work.indices/3;
    } else {
        _stats.drawCalls+=work.calls;
        _stats.colorTriangles+=work.indices/3;
    }
}

- (void)resolveVisibility:(id<MTLCommandBuffer>)visibility {
    uint64_t start=_timings ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
    [visibility waitUntilCompleted];
    if (_timings) _waitNS=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
    Require(visibility.status==MTLCommandBufferStatusCompleted,
            visibility.error.localizedDescription ?: @"Building visibility failed");
    _probeMS=(visibility.GPUEndTime-visibility.GPUStartTime)*1000;
    const uint64_t *samples=_visibility.contents;
    RCDraw *items=_draws.mutableBytes;
    for (NSUInteger i=0;i<_draws.length/sizeof(*items);i++) {
        RCDraw *d=items+i;
        if (!d->probe || samples[i]) continue;
        d->hidden=true;
        for (RCBuffer *b=_resident[d->mesh];b;b=b->next)
            for (unsigned j=0;j<b->count;j++)
                if ([_palette material:b->parts[j].material].flags&RCPDisplaced) d->hidden=false;
    }
}

- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass {
    _stats.drawCalls=_stats.shadowCalls=0;
    _stats.colorTriangles=_stats.shadowTriangles=0;
    id<MTLCommandBuffer> visibility=_probes ? [self probeBuildings:command.commandQueue depth:pass.depthAttachment.texture] : nil;
    if (_deferred) {
        // Only camera-only, missing procedural items reach this point.
        // Generate every survivor now, before resolving shared mip demand.
        Require(visibility!=nil,@"Deferred geometry requires a visibility result");
        [self resolveVisibility:visibility];
        visibility=nil;
        _pending.length=0;
        const RCDraw *items=_draws.bytes;
        for (NSUInteger i=0;i<_draws.length/sizeof(*items);i++) {
            const RCDraw *d=items+i;
            if (_resident[d->mesh]) continue;
            if (d->hidden) { _avoided++; continue; }
            RCJob job={d->mesh,d->cell};
            [_pending appendBytes:&job length:sizeof(job)];
        }
        [self generatePending];
    }
    // Otherwise overlap visibility with texture requests and shadow commands.
    // Resolve the most demanding instance before binding a shared surface.
    const RCDraw *draws=_draws.bytes;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        if (!draws[i].camera) continue;
        for (RCBuffer *b=_resident[draws[i].mesh];b;b=b->next) {
            if (!b->texelSize) continue;
            for (unsigned j=0;j<b->count;j++) if (b->texelSize[j])
                [_palette request:b->parts[j].material texelPixels:b->texelSize[j]*draws[i].pixelsPerMetre];
        }
    }
    if (_volumes) {
        pass.stencilAttachment.texture=_stencil;
        pass.stencilAttachment.loadAction=MTLLoadActionClear;
        pass.stencilAttachment.storeAction=MTLStoreActionDontCare;
        pass.colorAttachments[1].texture=_shaded;
        pass.colorAttachments[1].loadAction=MTLLoadActionDontCare;
        pass.colorAttachments[1].storeAction=MTLStoreActionDontCare;
    } else {
        id<MTLRenderCommandEncoder> sun=[command renderCommandEncoderWithDescriptor:_shadowPass];
        [self draw:sun shadow:YES translucent:NO walker:NO];
        [sun endEncoding];
    }
    if (visibility) [self resolveVisibility:visibility];
    pass.depthAttachment.clearDepth=0;
    id<MTLRenderCommandEncoder> color=[command renderCommandEncoderWithDescriptor:pass];
    [self sky:color frame:&_frame];
    [self draw:color shadow:NO translucent:NO walker:NO];
    if (_walker.volume) {
        // A simplified proxy can protrude through the visible skin. Count
        // it against the street first, then clear only where the visible
        // actor wins depth. All other volumes still shade the actor.
        if (!_clearOwnShadow) {
            MTLDepthStencilDescriptor *state=[MTLDepthStencilDescriptor new];
            state.depthCompareFunction=MTLCompareFunctionGreaterEqual;
            state.depthWriteEnabled=YES;
            MTLStencilDescriptor *clear=[MTLStencilDescriptor new];
            clear.depthStencilPassOperation=MTLStencilOperationZero;
            state.frontFaceStencil=state.backFaceStencil=clear;
            _clearOwnShadow=[_device newDepthStencilStateWithDescriptor:state];
        }
        [self beginVolumes:color];
        if (_omit&RCProbePeopleScissor) [color setScissorRect:(MTLScissorRect){0,0,1,1}];
        if (!(_omit&RCOmitPeople)) [_walker.volume draw:color instances:1];
        if (_omit&RCProbePeopleScissor) [color setScissorRect:(MTLScissorRect){0,0,SCWidth,SCHeight}];
        [color setDepthClipMode:MTLDepthClipModeClip];
        [self draw:color shadow:NO translucent:NO walker:YES];
    }
    [self draw:color shadow:NO translucent:YES walker:NO];
    if (_volumes) [self resolveVolumes:color];
    [color endEncoding];
    [_palette endFrame];
    _stats.targets=_sunMap.allocatedSize+pass.colorAttachments[0].texture.allocatedSize+pass.depthAttachment.texture.allocatedSize;
}

// Inspect the completed frame without creating new materials or changing
// residency. The benchmark never runs this pass or reads back color.
- (NSDictionary *)textureAudit {
    NSMutableIndexSet *color=[NSMutableIndexSet indexSet],*shadows=[NSMutableIndexSet indexSet];
    const RCDraw *draws=_draws.bytes;
    const uint64_t *samples=_visibility.contents;
    for (NSUInteger i=0;i<_draws.length/sizeof(RCDraw);i++) {
        const RCDraw *draw=&draws[i];
        const uint64_t *ranges=draw->firstRange ? samples+draw->firstRange : NULL;
        for (RCBuffer *buffer=_resident[draw->mesh];buffer;buffer=buffer->next) {
            for (unsigned j=0;j<buffer->count;j++) {
                RCPPart part=buffer->parts[j];
                if (draw->camera && !draw->hidden && RCVisibleRanges(part,&ranges)) [color addIndex:part.material];
                if (draw->shadow && !part.noShadow) [shadows addIndex:part.material];
            }
        }
    }
    return [_palette textureAudit:color shadows:shadows sky:_world->sky];
}

- (RCPStats)stats {
    RCPStats stats=[self resourceStats];
    _stats.entered=_stats.exited=0;
    return stats;
}

- (RCPStats)resourceStats {
    __block RCPStats stats=_stats;
    stats.geometry+=_walker.streams.length;
    stats.modelBytes+=_walker.streams.length;
    for (unsigned i=0;i<_walker.count;i++) {
        const RCWalkDraw *d=_walker.draws+i;
        if (d->offset!=UINT32_MAX) {
            stats.vertices+=(uint64_t)d->header->vertices*d->header->stride;
            stats.vertexCount+=d->header->vertices;
        }
    }
    stats.textures=_palette.textureBytes;
    stats.indexFile=_index.length;
    for (id<MTLHeap> heap in _heaps) stats.heaps+=heap.size;
    [_used enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){
        for (RCBuffer *buffer=self->_resident[i];buffer;buffer=buffer->next) {
            const RCPMeshHeader *h=buffer->data.contents;
            stats.vertices+=(uint64_t)h->vertices*h->stride;
            stats.indices+=h->indexBytes;
            stats.vertexCount+=h->vertices;
            for (unsigned j=0;j<h->partCount;j++) stats.indexCount+=buffer->parts[j].count;
            if (h->flags&RCPIndexedColor)
                stats.colorTables+=buffer->indices-buffer->vertices-(uint64_t)h->vertices*h->stride;
            stats.geometry+=buffer->data.length;
            stats.shadow+=buffer->volume.bytes;
            if (i<self->_world->meshCount) stats.modelBytes+=buffer->data.length;
            stats.activeMeshes++;
        }
    }];
    return stats;
}

// Diagnostic pass only. Do not retain resources, issue commands or consume
// the streaming counters used by the timed route.
- (RCPStats)memoryStats {
    RCPStats stats=[self resourceStats];
    stats.skyIndices=_skyIndices.allocatedSize;
    stats.shadow+=_parked.bytes+self.propBytes+_walker.volume.bytes;
    stats.shadowCalls+=_parkedShadows+self.propDraws+(_walker.volume!=nil);
    stats.shadow+=_sunMap.allocatedSize+_stencil.allocatedSize+_shaded.allocatedSize;
    stats.drawList=_active.length+_draws.length+_pending.length+_probes.length;
    for (id<MTLHeap> heap in _heaps) stats.heapUsed+=heap.usedSize;
    [_palette collectMemory:&stats];
    if (_volumes || _combined) {
        stats.shadowTriangles+=_walker.volume.triangles;
        if (_parkedShadows) stats.shadowTriangles+=_parked.triangles;
        if (_propShadows) stats.shadowTriangles+=self.propTriangles;
        const RCDraw *draws=_draws.bytes;
        for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
            const RCDraw *draw=&draws[i];
            if (!draw->shadow || draw->mesh<_world->meshCount) continue;
            RCBuffer *buffer=_resident[draw->mesh];
            if (_volumes) {
                stats.shadowCalls++;
                stats.shadowTriangles+=buffer->volume.triangles;
            }
            stats.slabs+=buffer->slabs;
        }
    }
    return stats;
}
@end
