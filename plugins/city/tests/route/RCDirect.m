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
    bool shadow,camera;
} RCDraw;

@interface RCBuffer : NSObject {
@public
    id<MTLBuffer> data;
    RCPDecode decode;
    const RCPPart *parts;
    uint32_t vertices,indices;
    uint16_t count;
    uint8_t level;
    RCBuffer *next;
}
@end
@implementation RCBuffer @end
typedef struct { uint32_t index,cell; } RCActive;

static void BindLayout(RCBuffer *buffer) {
    const RCPMeshHeader *h=buffer->data.contents;
    buffer->count=h->partCount;
    buffer->parts=(const RCPPart *)(h+1);
    buffer->vertices=(uint32_t)(sizeof(*h)+h->partCount*sizeof(RCPPart));
    buffer->indices=(buffer->vertices+h->vertices*h->stride+3)&~3u;
    Require((uint64_t)buffer->indices+h->indexBytes==buffer->data.length,@"Invalid buffer layout");
    buffer->decode=(RCPDecode){.low=simd_make_float4(RCPVector(h->low),0),
        .extent=simd_make_float4(RCPVector(h->extent),0),
        .uv={h->uvLow[0],h->uvLow[1],h->uvExtent[0],h->uvExtent[1]},.stride=h->stride,.flags=h->flags};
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

static id<MTLRenderPipelineState> Pipeline(id<MTLDevice> device,id<MTLLibrary> lib,BOOL sky) {
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[lib newFunctionWithName:sky ? @"horizonVertex" : @"castShadow"];
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.layouts[4].stride=3*sizeof(float);
    v.attributes[0].bufferIndex=4;
    v.attributes[0].format=MTLVertexFormatFloat3;
    if (sky) p.vertexDescriptor=v;
    if (sky) {
        p.fragmentFunction=[lib newFunctionWithName:@"horizonPixel"];
        p.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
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
    id<MTLRenderPipelineState> _sky,_caster;
    id<MTLDepthStencilState> _background,_depth,_transparent,_shadow;
    id<MTLTexture> _tile,_sunMap;
    id<MTLBuffer> _skyIndices;
    MTLRenderPassDescriptor *_shadowPass;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue directory:(NSString *)directory
                           map:(NSString *)map {
    if (!(self=[super init])) return nil;
    _device=device;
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
    _palette=[[RCMetalMaterials alloc] initWithDevice:device queue:queue directory:directory];
    _tile=[_palette texture:_world->sky];
    NSString *source=[NSString stringWithContentsOfFile:@"plugins/sky/shaders/HorizonTileSky.metal" encoding:NSUTF8StringEncoding error:NULL];
    NSString *packed=[NSString stringWithContentsOfFile:@"plugins/city/tests/route/Packed.metal" encoding:NSUTF8StringEncoding error:NULL];
    source=[source stringByAppendingString:packed];
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&error];
    if (!lib) [NSException raise:@"CitySky" format:@"%@",error];
    _sky=Pipeline(device,lib,YES); _caster=Pipeline(device,lib,NO);
    _background=Depth(device,MTLCompareFunctionAlways,NO);
    _depth=Depth(device,MTLCompareFunctionGreaterEqual,YES);
    _transparent=Depth(device,MTLCompareFunctionGreaterEqual,NO);
    _shadow=Depth(device,MTLCompareFunctionLessEqual,YES);
    static const uint16_t indices[]={4,5,6,4,6,7,5,1,2,5,2,6,1,0,3,1,3,2,0,4,7,0,7,3,3,7,6,3,6,2,0,1,5,0,5,4};
    _skyIndices=[device newBufferWithBytes:indices length:sizeof(indices) options:MTLResourceStorageModeShared];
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
    desc.size=MAX(1u<<20,layout.size);
    id<MTLHeap> heap=[_device newHeapWithDescriptor:desc];
    Require(heap!=nil,@"Cannot allocate city heap");
    [_heaps addObject:heap];
    return [heap newBufferWithLength:size options:options];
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
    for (size_t read=0;read<info->bytes;) {
        ssize_t n=pread(_file.fileDescriptor,base+read,info->bytes-read,info->offset+read);
        if (n<0 && errno==EINTR) continue;
        Require(n>0,@"Incomplete geometry file");
        read+=n;
    }
    Require(!memcmp(base,h,sizeof(*h)),@"Mismatched geometry and world index");
    BindLayout(buffer);
    for (unsigned i=0;i<buffer->count;i++) {
        RCPPart p=buffer->parts[i];
        Require((p.width==2 || p.width==4) && p.offset<=h->indexBytes &&
                p.count<=(h->indexBytes-p.offset)/p.width,@"Invalid packed draw");
    }
    return buffer;
}

- (RCBuffer *)generate:(uint32_t)index cell:(uint32_t)cell {
    __block RCBuffer *first=nil,*last=nil;
    [_plans generate:_objects+index cell:cell level:_lod[index] allocate:^void *(NSUInteger size) {
        RCBuffer *buffer=[RCBuffer new];
        @synchronized (self->_heaps) { buffer->data=[self allocate:size]; }
        Require(buffer->data.contents!=NULL,@"Cannot allocate generated mesh");
        if (last) last->next=buffer;
        else first=buffer;
        last=buffer;
        return buffer->data.contents;
    }];
    Require(first!=nil,@"Empty procedural city item");
    first->level=_lod[index];
    for (RCBuffer *buffer=first;buffer;buffer=buffer->next) BindLayout(buffer);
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
        RCActive entry={i,key-1};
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
        if (!initial) [_palette beginCellChange];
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
    const RCActive *active=_active.bytes;
    _draws.length=0;
    [_next removeAllIndexes];
    for (NSUInteger i=0;i<_active.length/sizeof(*active);i++) {
        uint32_t ordinal=active[i].index;
        const RCPItem *item=_objects+ordinal;
        simd_float3 center,extent={0};
        RCDraw draw={.cell=active[i].cell};
        if (item->layer>=RCPBuilding) {
            simd_float3 low=RCPVector(item->low),high=RCPVector(item->high);
            extent=(high-low)*.5f;
            center=low+extent;
            draw.model=matrix_identity_float4x4;
            draw.mesh=_world->meshCount+ordinal;
            RCBuffer *resident=_resident[draw.mesh];
            if (resident && resident->level!=_lod[ordinal]) _resident[draw.mesh]=nil;
        } else {
            simd_float3 position=RCPVector(item->transform[3]);
            BOOL far=item->distance>0 && simd_dot(position-pose.eye,front)>item->distance;
            uint32_t index=far ? item->farMesh : item->mesh;
            if (index==UINT32_MAX) continue;
            Require(index<_world->meshCount,@"Invalid model reference");
            const RCPMeshHeader *h=&_meshes[index].header;
            simd_float3 half=RCPVector(h->extent)*.5f;
            simd_float3 p=RCPVector(h->low)+half;
            center=position;
            draw.mesh=index;
            for (int j=0;j<3;j++) {
                simd_float3 basis=RCPVector(item->transform[j]);
                draw.model.columns[j]=simd_make_float4(basis,0);
                center+=p[j]*basis;
                extent+=half[j]*simd_abs(basis);
            }
            draw.model.columns[3]=simd_make_float4(position,1);
        }
        draw.camera=InView(center,extent,camera);
        draw.shadow=item->castsShadow && InView(center,extent,sun);
        if (!draw.camera && !draw.shadow) continue;
        [_next addIndex:draw.mesh];
        [_draws appendBytes:&draw length:sizeof(draw)];
    }
    [_used removeIndexes:_next];
    [_used enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){ self->_resident[i]=nil; }];
    NSMutableIndexSet *old=_used; _used=_next; _next=old;
    for (NSInteger i=(NSInteger)_heaps.count-1;i>=0;i--)
        if (!_heaps[i].usedSize) [_heaps removeObjectAtIndex:i];
    const RCDraw *draws=_draws.bytes;
    _pending.length=0;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        uint32_t index=draws[i].mesh;
        if (_resident[index]) continue;
        if (index<_world->meshCount) _resident[index]=[self load:index];
        else {
            // Generated items occur exactly once in their owning cell.
            RCActive job={index,draws[i].cell};
            [_pending appendBytes:&job length:sizeof(job)];
        }
    }
    NSUInteger count=_pending.length/sizeof(RCActive);
    if (!count) return;
    const RCActive *jobs=_pending.bytes;
    // Keep at most three scratch meshes in flight. Work stays off the
    // submission path once an item is resident. Preserve draw order.
    __block atomic_uint cursor=0;
    dispatch_apply(MIN(count,3u),DISPATCH_APPLY_AUTO,^(size_t worker) {
        for (;;) @autoreleasepool {
            unsigned i=atomic_fetch_add_explicit(&cursor,1,memory_order_relaxed);
            if (i>=count) break;
            uint32_t index=jobs[i].index;
            self->_resident[index]=[self generate:index-self->_world->meshCount cell:jobs[i].cell];
        }
    });
}

// MARK: - Draw submission
- (void)draw:(id<MTLRenderCommandEncoder>)encoder shadow:(BOOL)shadow translucent:(BOOL)translucent {
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    if (shadow) {
        [encoder setDepthStencilState:_shadow];
        [encoder setDepthBias:1 slopeScale:1.5 clamp:0];
    } else {
        [encoder setVertexBytes:&_frame length:sizeof(_frame) atIndex:1];
        [encoder setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
        [encoder setFragmentTexture:_sunMap atIndex:1];
    }
    id<MTLRenderPipelineState> previous=nil;
    const RCDraw *draws=_draws.bytes;
    NSUInteger count=_draws.length/sizeof(RCDraw);
    for (NSUInteger i=0;i<count;i++) {
        const RCDraw *draw=&draws[i];
        if (shadow ? !draw->shadow : !draw->camera) continue;
        for (RCBuffer *buffer=_resident[draw->mesh];buffer;buffer=buffer->next) {
            BOOL bound=NO;
            for (unsigned j=0;j<buffer->count;j++) {
                const RCPPart *part=&buffer->parts[j];
                if (shadow && part->noShadow) continue;
                RCSurface *surface=[_palette surface:part->material];
                if (!shadow && surface->blend!=translucent) continue;
                if (!bound) {
                    if (shadow) {
                        simd_float4x4 clip=simd_mul(_frame.light,draw->model);
                        [encoder setVertexBytes:&clip length:sizeof(clip) atIndex:1];
                    } else {
                        RCNode node={0};
                        node.modelViewTransform=simd_mul(_frame.viewTransform,draw->model);
                        node.normalTransform=simd_transpose(simd_inverse(node.modelViewTransform));
                        [encoder setVertexBytes:&node length:sizeof(node) atIndex:2];
                    }
                    [encoder setVertexBuffer:buffer->data offset:buffer->vertices atIndex:0];
                    [encoder setVertexBytes:&buffer->decode length:sizeof(RCPDecode) atIndex:3];
                    bound=YES;
                }
                [encoder setCullMode:surface->doubleSided ? MTLCullModeNone :
                          surface->cullFront ? MTLCullModeFront : MTLCullModeBack];
                id<MTLRenderPipelineState> pipeline=shadow ? (surface->alphaTest ? surface->cutout : _caster) : surface->pipeline;
                if (previous!=pipeline) {
                    [encoder setRenderPipelineState:pipeline];
                    previous=pipeline;
                }
                if (!shadow) [encoder setDepthStencilState:surface->writesDepth ? _depth : _transparent];
                if (!shadow || surface->alphaTest) {
                    [encoder setFragmentBytes:&surface->uniforms length:sizeof(RCUniforms) atIndex:2];
                    [encoder setFragmentSamplerState:surface->sampler atIndex:0];
                    NSUInteger slot=0;
                    for (id<MTLTexture> texture in surface->maps) {
                        [encoder setFragmentTexture:texture atIndex:slot ? slot+1 : 0];
                        if (shadow) break;
                        slot++;
                    }
                }
                [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:part->count
                                    indexType:part->width==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                                  indexBuffer:buffer->data indexBufferOffset:buffer->indices+part->offset];
            }
        }
    }
}

- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass {
    id<MTLRenderCommandEncoder> sun=[command renderCommandEncoderWithDescriptor:_shadowPass];
    [self draw:sun shadow:YES translucent:NO];
    [sun endEncoding];
    pass.depthAttachment.clearDepth=0;
    id<MTLRenderCommandEncoder> color=[command renderCommandEncoderWithDescriptor:pass];
    [self sky:color frame:&_frame];
    [self draw:color shadow:NO translucent:NO];
    [self draw:color shadow:NO translucent:YES];
    [color endEncoding];
    [_palette endCellChange];
    _stats.targets=_sunMap.allocatedSize+pass.colorAttachments[0].texture.allocatedSize+pass.depthAttachment.texture.allocatedSize;
}

- (RCPStats)stats {
    __block RCPStats stats=_stats;
    _stats.entered=_stats.exited=0;
    stats.textures=_palette.textureBytes;
    stats.indexFile=_index.length;
    for (id<MTLHeap> heap in _heaps) stats.heaps+=heap.size;
    [_used enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){
        for (RCBuffer *buffer=self->_resident[i];buffer;buffer=buffer->next) {
            const RCPMeshHeader *h=buffer->data.contents;
            stats.vertices+=(uint64_t)h->vertices*h->stride;
            stats.indices+=h->indexBytes;
            stats.activeMeshes++;
        }
    }];
    return stats;
}
@end
