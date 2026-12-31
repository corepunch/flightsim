#import "CityMetal.h"
#import "../src/City.h"
#import "../native/CityPresentation.h"
#import "CityMotion.h"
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
    uint32_t mesh,cell,item;
    simd_float2 shutter;
    float pixelsPerMetre;
    uint16_t firstRange;
    bool shadow:1,camera:1,blocker:1,probe:1,hidden:1,cellProbe:1,rigid:1;
} RCDraw;

@interface RCBuffer : NSObject {
@public
    id<MTLBuffer> data;
    const RCPPart *parts;
    float *texelSize;
    uint32_t vertices,indices;
    uint16_t count,rangeCount;
    uint8_t level;
    BOOL cutout;
    RCBuffer *next;
    NSArray<RCShadowMesh *> *shells;
}
@end
@implementation RCBuffer
- (void)dealloc { free(texelSize); }
@end
typedef struct { uint32_t index,cell; BOOL shadow; } RCJob;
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
        if (!p.noShadow && ([palette material:p.material].flags&RCPCutout)) buffer->cutout=YES;
        if (!step.x) continue;
        if (!buffer->texelSize) {
            buffer->texelSize=calloc(buffer->count,sizeof(float));
            Require(buffer->texelSize!=NULL,@"Cannot allocate texture metrics");
        }
        buffer->texelSize[i]=TexelSize(buffer,p,step);
    }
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

static id<MTLDepthStencilState> Depth(id<MTLDevice> device,MTLCompareFunction compare,BOOL write) {
    MTLDepthStencilDescriptor *desc=[MTLDepthStencilDescriptor new];
    desc.depthCompareFunction=compare; desc.depthWriteEnabled=write;
    return [device newDepthStencilStateWithDescriptor:desc];
}

static id<MTLRenderPipelineState> Pipeline(id<MTLDevice> device,id<MTLLibrary> lib,NSString *vertex) {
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
        LCCityAttachments(p);
        p.colorAttachments[0].writeMask=MTLColorWriteMaskAll;
    }
    p.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
    NSError *error=nil;
    id<MTLRenderPipelineState> result=[device newRenderPipelineStateWithDescriptor:p error:&error];
    if (!result) [NSException raise:@"CityPass" format:@"%@",error];
    return result;
}

@implementation LCMetalCity {
    LCCityMap *_city;
    LCMetalMotion *_motion;
    LCMetalSignals *_signals;
    LCMetalFloorPans *_floor;
    LCMetalView _view;
    simd_float2 _pixels;
    NSInteger _hits;
    uint32_t _rangeQueries,_deferred;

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
    LCMetalLightFrame _local;
    RCPStats _stats;
    simd_int2 _center;
    simd_float3 _lastEye;
    uint8_t *_lod,*_demand;
    NSMutableData *_active,*_draws,*_pending;
    RCBuffer *__strong *_resident;
    NSMutableIndexSet *_used,*_next;
    NSMutableArray<id<MTLHeap>> *_heaps;
    id<MTLRenderPipelineState> _sky,_probeDepth,_buildingDepth;
    id<MTLDepthStencilState> _background,_depth,_transparent;
    id<MTLTexture> _tile;
    id<MTLBuffer> _skyIndices;
    LCVolumePass *_shadows;
    LCActorVolumes *_actors;
    RCShadowBatch *_batch;
    NSMutableArray<RCSunVolume *> *_worldVolumes;
    LCShadowView _receivers;
    NSMutableData *_probes;
    id<MTLBuffer> _visibility;
    BOOL _defer;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device directory:(NSString *)directory
                          city:(LCCityMap *)city gates:(NSArray<id<HCityGate>> *)gates {
    if (!(self=[super init])) return nil;
    _device=device;
    _city=city;
    _motion=[[LCMetalMotion alloc] initWithDirectory:directory city:city gates:gates];
    _signals=[[LCMetalSignals alloc] initWithDirectory:directory city:city];
    _floor=[[LCMetalFloorPans alloc] initWithDevice:device];
    Require(_motion && _signals && _floor,@"Missing city motion or signals");
    _defer=YES;
    _probes=[NSMutableData data];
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
    _plans=[[RCPlanGeometry alloc] initWithDirectory:directory city:city world:_world];
    Require(_world->itemCount<=UINT32_MAX-_world->meshCount,@"Too many city items");
    _resident=(RCBuffer *__strong *)calloc(_world->meshCount+_world->itemCount,sizeof(RCBuffer *));
    _lod=calloc(_world->itemCount,1);
    _demand=calloc(cells,1);
    Require(_resident && _lod && _demand,@"Cannot allocate city working set");
    _active=[NSMutableData data]; _draws=[NSMutableData data]; _pending=[NSMutableData data];
    _used=[NSMutableIndexSet indexSet]; _next=[NSMutableIndexSet indexSet];
    _heaps=[NSMutableArray array];
    _center=(simd_int2){-1,-1};
    _palette=[[RCMetalMaterials alloc] initWithDevice:device directory:directory];
    // Only procedural items can be deferred. Resident model parts already
    // have their own displacement checks when resolving visibility.
    if (_defer && ![_plans canDeferWithMaterials:_palette]) _defer=NO;
    _tile=[_palette texture:_world->sky];
    id<MTLLibrary> lib=_palette.library;
    _sky=Pipeline(device,lib,@"horizonVertex");
    _shadows=[[LCVolumePass alloc] initWithDevice:device library:lib];
    _actors=[LCActorVolumes new];
    _actorBatch=[[LCActorBatch alloc] initWithDevice:device library:lib];
    _worldVolumes=[NSMutableArray array];
    _batch=[[RCShadowBatch alloc] initWithSun:(simd_float3){0,1,0}];
    if (_probes) {
        _buildingDepth=Pipeline(device,lib,@"cityDepth");
        _probeDepth=Pipeline(device,lib,@"probeDepth");
    }
    _background=Depth(device,MTLCompareFunctionAlways,NO);
    _depth=Depth(device,MTLCompareFunctionGreaterEqual,YES);
    _transparent=Depth(device,MTLCompareFunctionGreaterEqual,NO);
    static const uint16_t indices[]={4,5,6,4,6,7,5,1,2,5,2,6,1,0,3,1,3,2,0,4,7,0,7,3,3,7,6,3,6,2,0,1,5,0,5,4};
    _skyIndices=[device newBufferWithBytes:indices length:sizeof(indices) options:MTLResourceStorageModeShared];
    return self;
}

- (void)sky:(id<MTLRenderCommandEncoder>)encoder frame:(RCFrame *)frame {
    static const float points[][3]={{-1,-1,-1},{1,-1,-1},{1,1,-1},{-1,1,-1},
                                    {-1,-1,1},{1,-1,1},{1,1,1},{-1,1,1}};

    [encoder setRenderPipelineState:_sky];
    [encoder setDepthStencilState:_background];
    [encoder setVertexBytes:points length:sizeof(points) atIndex:4];
    [encoder setVertexBytes:frame length:3*sizeof(simd_float4x4) atIndex:0];
    [encoder setFragmentTexture:_tile atIndex:0];
    [encoder setFragmentBytes:_view.sky length:sizeof(_view.sky) atIndex:2];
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

- (RCBuffer *)generate:(uint32_t)index cell:(uint32_t)cell shadow:(BOOL)shadow {
    __block RCBuffer *first=nil,*last=nil;
    NSArray<RCShadowMesh *> *shells=nil;
    [_plans generate:_objects+index cell:cell level:_lod[index] shadows:shadow ? &shells : NULL allocate:^void *(NSUInteger size) {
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
    first->shells=shells;
    for (RCBuffer *buffer=first;buffer;buffer=buffer->next) BindLayout(buffer,_palette);
    return first;
}

- (RCBuffer *)windowShardsAt:(float)time {
    if (!_hits || time-[_city windowHitTime:_hits-1]>=.9f) return nil;
    __block RCBuffer *buffer=nil;
    [_plans generateWindowShardsAt:time allocate:^void *(NSUInteger size) {
        buffer=[RCBuffer new];
        // The command retains this frame's immutable shard geometry.
        buffer->data=[self->_device newBufferWithLength:size options:MTLResourceStorageModeShared];
        Require(buffer->data.contents!=NULL,@"Cannot allocate window shards");
        return buffer->data.contents;
    }];
    if (buffer) BindLayout(buffer,_palette);
    return buffer;
}

// MARK: - Camera-independent cell and building selection
- (void)selectCell:(uint32_t)key detail:(BOOL)detail eye:(simd_float3)eye {
    RCPSlice slice=_cells[key];
    float detailScale=fminf(3.f,525.f/_view.viewDistance);
    Require((uint64_t)slice.first+slice.count<=_world->itemCount,@"Invalid cell span");
    for (uint32_t i=slice.first;i<slice.first+slice.count;i++) {
        const RCPItem *item=&_objects[i];
        if ((item->layer==RCPDetail || item->layer==RCPRoad) && !detail) continue;
        if (item->layer==RCPGround) _receivers.floorY=fminf(_receivers.floorY,item->low[1]);
        if (item->layer==RCPBuilding) {
            simd_float3 point=simd_clamp(eye,RCPVector(item->planLow),RCPVector(item->planHigh));
            _lod[i]=RCPlanLevel(_lod[i],simd_distance(eye,point)*detailScale);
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
        // Use the same near and far demand rings for every display profile.
        for (int z=0;z<height;z++) for (int x=0;x<width;x++) {
            int k=z*width+x;
            LCCityStreamDemand demand=LCCityDemandForView((simd_int2){x,z}-cell,_view.viewDistance);
            uint8_t next=demand&LCStreamDetail ? 2 : demand&LCStreamBase ? 1 : 0;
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
    _receivers.floorY=FLT_MAX;
    [self selectCell:0 detail:YES eye:eye];
    for (int x=MAX(0,cell.x-7);x<MIN(width,cell.x+8);x++)
        for (int z=MAX(0,cell.y-7);z<MIN(height,cell.y+8);z++) {
            int k=z*width+x;
            if (_demand[k]) [self selectCell:k+1 detail:_demand[k]==2 eye:eye];
        }
}

- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom {
    return [_motion fitCamera:focus boom:boom];
}

- (id<MTLLibrary>)library { return _palette.library; }

- (void)updateVehiclePans:(NSData *)pans { [_floor update:pans]; }

- (void)update:(LCMetalView)view {
    _view=view;
    simd_float3 eye=view.eye.columns[3].xyz;
    [_motion updateEye:eye time:view.clock];
    [_signals updateTime:view.clock];
    [self select:eye];
    _frame.inverseViewTransform=view.eye;
    _frame.viewTransform=simd_inverse(view.eye);
    _frame.projection=view.projection;
    _frame.ambient=view.ambient; _frame.sun=view.sun; _frame.fill=view.fill;
    _frame.sunDirection=simd_mul(_frame.viewTransform,simd_make_float4(view.sunDirection,0));
    _frame.sunDirection.w=view.shadowDistance;
    _frame.fillDirection=simd_mul(_frame.viewTransform,view.fillDirection);
    _frame.fog=view.fog; _frame.fogColor=view.fogColor;
    _frame.time=view.clock;
    _frame.night=view.night;
    _frame.reflection=view.reflection;
    _frame.windows=view.windows;
    LCMetalEncodeLights(&view.lamps,_frame.viewTransform,&_local);
    NSInteger hits=_city.windowHitCount;
    // Hits are append-only. A shot need only retire the mesh for its own
    // plan. Newly streamed plans already read current damage on generation.
    while (_hits<hits) {
        LCWindowOwner owner=[_city windowHitOwner:_hits++];
        Require(owner.cell<(NSUInteger)_world->columns*_world->rows,@"Invalid hit cell");
        RCPSlice s=_cells[owner.cell+1];
        Require((uint64_t)s.first+s.count<=_world->itemCount,@"Invalid hit cell span");
        for (uint32_t i=s.first;i<s.first+s.count;i++) {
            if (_objects[i].layer==RCPBuilding && _objects[i].building==owner.building) {
                _resident[_world->meshCount+i]=nil;
                break;
            }
        }
    }
    simd_float4 camera[6];
    Planes(simd_mul(_frame.projection,_frame.viewTransform),camera);
    simd_float3 front=-_frame.inverseViewTransform.columns[2].xyz;
    memcpy(_receivers.planes,camera,sizeof(camera));
    _receivers.planes[4]=simd_make_float4(-front,view.shadowDistance+simd_dot(eye,front));
    _receivers.sun=view.sunDirection;
    // Bound perspective magnification even in the corners of the viewport.
    float focal=_frame.projection.columns[1].y*_pixels.y;
    float projection=.5f*sqrtf(focal*focal+_pixels.x*_pixels.x+_pixels.y*_pixels.y);
    const RCActive *active=_active.bytes;
    _draws.length=0;
    _probes.length=0;
    [_next removeAllIndexes];
    for (NSUInteger i=0;i<_active.length/sizeof(*active);i++) {
        uint32_t ordinal=active[i].index;
        const RCPItem *item=_objects+ordinal;
        simd_float3 center,extent={0};
        RCDraw draw={.cell=active[i].cell,.item=ordinal,.rigid=item->layer<RCPBuilding};
        if (!draw.rigid) {
            simd_float3 low=RCPVector(item->low),high=RCPVector(item->high);
            extent=(high-low)*.5f;
            center=low+extent;
            draw.model=matrix_identity_float4x4;
            draw.mesh=_world->meshCount+ordinal;
            RCBuffer *resident=_resident[draw.mesh];
            if (resident && resident->level!=_lod[ordinal]) _resident[draw.mesh]=nil;
        } else {
            for (int j=0;j<4;j++) draw.model.columns[j]=simd_make_float4(RCPVector(item->transform[j]),j==3);
            if (item->layer==RCPGlobal && ![_motion resolveItem:ordinal model:&draw.model shutter:&draw.shutter]) continue;
            simd_float3 position=draw.model.columns[3].xyz;
            BOOL far=item->distance>0 && simd_dot(position-eye,front)>item->distance;
            uint32_t index=far ? item->farMesh : item->mesh;
            if (index==UINT32_MAX) continue;
            Require(index<_world->meshCount,@"Invalid model reference");
            const RCPMeshHeader *h=&_meshes[index].header;
            simd_float3 half=RCPVector(h->extent)*.5f;
            simd_float3 p=RCPVector(h->low)+half;
            center=position;
            draw.mesh=index;
            for (int j=0;j<3;j++) {
                simd_float3 basis=draw.model.columns[j].xyz;
                center+=p[j]*basis;
                extent+=half[j]*simd_abs(basis);
            }
        }
        draw.camera=InView(center,extent,camera);
        draw.shadow=view.fog.w>0 && item->castsShadow && LCShadowVisible(&_receivers,center,extent);
        if (!draw.camera && !draw.shadow) continue;
        RCPMeshHeader box={0};
        if (draw.camera) {
            float near=simd_dot(front,center-eye)-simd_dot(simd_abs(front),extent);
            draw.pixelsPerMetre=active[i].scale*projection/fmaxf(near,.1f);
            if (_probes && !draw.shutter.y) {
                // Use the nearest street block as occluders. All other
                // camera items, including farther buildings, are candidates.
                draw.blocker=item->layer==RCPBuilding && near<100.f;
                // Terrain spans a whole cell. Preserve the depth slope across it.
                // For smaller models a two-triangle screen bound is cheaper.
                draw.cellProbe=item->layer==RCPGround || item->layer==RCPRoad;
                draw.probe=!draw.blocker && (draw.cellProbe ? ProbeCell(&_frame,center,extent,_pixels,&box)
                                                         : ProbeBox(&_frame,center,extent,_pixels,&box));
            }
        }
        if (_probes) [_probes appendBytes:&box length:sizeof(box)];
        [_next addIndex:draw.mesh];
        [_draws appendBytes:&draw length:sizeof(draw)];
    }
    [_used removeIndexes:_next];
    [_used enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){ self->_resident[i]=nil; }];
    NSMutableIndexSet *old=_used; _used=_next; _next=old;
    for (NSInteger i=(NSInteger)_heaps.count-1;i>=0;i--)
        if (!_heaps[i].usedSize) [_heaps removeObjectAtIndex:i];
    const RCDraw *draws=_draws.bytes;
    _deferred=0;
    _pending.length=0;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        uint32_t index=draws[i].mesh;
        if (_resident[index]) continue;
        if (index<_world->meshCount) _resident[index]=[self load:index];
        else if (_defer && draws[i].probe && !draws[i].shadow) _deferred++;
        else {
            // Generated items occur exactly once in their owning cell.
            RCJob job={index,draws[i].cell,draws[i].shadow};
            [_pending appendBytes:&job length:sizeof(job)];
        }
    }
    [self generatePending];
}

- (void)generatePending {
    NSUInteger count=_pending.length/sizeof(RCJob);
    if (!count) return;
    const RCJob *jobs=_pending.bytes;
    // Each worker builds a different item. Keep the resident table in
    // survey order so scheduling never affects draw order.
    __block atomic_uint cursor=0;
    dispatch_apply(MIN(count,3u),DISPATCH_APPLY_AUTO,^(size_t worker) {
        for (;;) @autoreleasepool {
            unsigned i=atomic_fetch_add_explicit(&cursor,1,memory_order_relaxed);
            if (i>=count) break;
            uint32_t index=jobs[i].index;
            self->_resident[index]=[self generate:index-self->_world->meshCount cell:jobs[i].cell shadow:jobs[i].shadow];
        }
    });
}

static BOOL Blocks(uint8_t flags) {
    return (flags&(RCPWritesDepth|RCPBlend|RCPCutout|RCPDiscard|RCPDisplaced))==RCPWritesDepth;
}

static RCPPart DepthRun(RCBuffer *buffer,unsigned *j,RCMetalMaterials *palette,uint8_t flags) {
    RCPPart run=buffer->parts[*j];
    while (*j+1<buffer->count) {
        RCPPart next=buffer->parts[*j+1];
        if (next.width!=run.width || next.offset!=run.offset+run.count*run.width) break;
        uint8_t other=[palette material:next.material].flags;
        if ((flags^other)&RCPCullMask) break;
        if (!Blocks(other)) break;
        run.count+=next.count;
        (*j)++;
    }
    return run;
}

// MARK: - Current-view building occlusion
// Rasterize an enclosing world-space box. In a diagonal view a screen
// rectangle extends well beyond the nearest street corner. Preserve the
// actual depth variation across a cell and keep near-plane crossings visible.
static BOOL ProbeCell(RCFrame *frame,simd_float3 center,simd_float3 extent,simd_float2 pixels,RCPMeshHeader *box) {
    simd_float4x4 view=frame->viewTransform;
    float depth=-simd_mul(view,simd_make_float4(center,1)).z;
    simd_float3 axis=simd_abs(simd_make_float3(view.columns[0].z,view.columns[1].z,view.columns[2].z));
    float far=depth+simd_dot(axis,extent);
    if (!isfinite(far) || far<=.1f) return NO;
    float pad=.01f+2.f*far/(pixels.y*frame->projection.columns[1].y);
    extent+=pad;
    if (depth-simd_dot(axis,extent)<=.1f) return NO;
    simd_float3 low=center-extent,span=2*extent;
    *box=(RCPMeshHeader){.low={low.x,low.y,low.z},.extent={span.x,span.y,span.z},.stride=6};
    return YES;
}

// Bound the whole draw in view space, not just its centre. Reverse Z maps
// the nearest point to the largest depth. Leave near-plane crossings visible.
// A padded rectangle is conservative even for subpixel and flat geometry.
static BOOL ProbeBox(RCFrame *frame,simd_float3 center,simd_float3 extent,simd_float2 pixels,RCPMeshHeader *box) {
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
    const simd_float2 pixel={2.f/pixels.x,2.f/pixels.y};
    lo=simd_max(lo-pixel,(simd_float2)-1.f);
    hi=simd_min(hi+pixel,(simd_float2)1.f);
    *box=(RCPMeshHeader){.low={lo.x,lo.y,p.columns[3].z/near-p.columns[2].z},
                         .extent={hi.x-lo.x,hi.y-lo.y,0},.stride=6};
    return YES;
}

// A fresh test for this camera. No previous-frame visibility, no feedback
// through shadows and no removal of a partially covered object.
- (id<MTLCommandBuffer>)probeBuildings:(id<MTLCommandQueue>)queue depth:(id<MTLTexture>)depth {
    NSUInteger count=_draws.length/sizeof(RCDraw);
    if (!count) return nil;
    RCDraw *draws=_draws.mutableBytes;
    _rangeQueries=0;
    for (NSUInteger i=0;i<count;i++) {
        RCDraw *d=draws+i;
        // An animated instance can share a model ID and indices while
        // drawing from a different vertex stream. Only static city items
        // are guaranteed to use the resident positions tested below.
        if (!d->camera || !d->rigid || d->shutter.y) continue;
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
                part=DepthRun(b,&j,_palette,state.flags);
                [enc setCullMode:(MTLCullMode)(state.flags&RCPCullMask)];
                [enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:part.count
                    indexType:part.width==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                    indexBuffer:b->data indexBufferOffset:b->indices+part.offset];
            }
        }
    }
    // Test rigid index ranges against the same opaque building depths.
    // These probes never write depth, so neither the order of the models
    // nor skipping a range can change another query or a shadow volume.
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
    for (NSUInteger i=0;i<count;i++) if (draws[i].probe && draws[i].cellProbe) {
        [enc setVisibilityResultMode:MTLVisibilityResultModeBoolean offset:i*sizeof(uint64_t)];
        [enc setVertexBytes:boxes+i length:sizeof(*boxes) atIndex:3];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:sizeof(cube)/sizeof(*cube)];
    }
    // Same packed vertex decoder, four corners of a clip-space rectangle.
    static const uint16_t quad[][3]={{0,0,0},{65535,0,0},{0,65535,0},{65535,65535,0}};
    simd_float4x4 identity=matrix_identity_float4x4;
    [enc setRenderPipelineState:_probeDepth];
    [enc setVertexBytes:quad length:sizeof(quad) atIndex:0];
    [enc setVertexBytes:&identity length:sizeof(identity) atIndex:1];
    for (NSUInteger i=0;i<count;i++) if (draws[i].probe && !draws[i].cellProbe) {
        [enc setVisibilityResultMode:MTLVisibilityResultModeBoolean offset:i*sizeof(uint64_t)];
        [enc setVertexBytes:boxes+i length:sizeof(*boxes) atIndex:3];
        [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
    [enc endEncoding];
    [cb commit];
    return cb;
}

typedef struct { uint64_t indices; uint32_t calls; } RCSubmissions;

static inline void Submit(id<MTLRenderCommandEncoder> encoder,RCBuffer *buffer,RCPPart part,
                          RCSubmissions *work) {
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:part.count
                        indexType:part.width==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32
                      indexBuffer:buffer->data indexBufferOffset:buffer->indices+part.offset];
    work->indices+=part.count;
    work->calls++;
}

- (void)draw:(id<MTLRenderCommandEncoder>)encoder translucent:(BOOL)translucent
      shards:(RCBuffer *)shards {
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    RCSubmissions work={0};
    [encoder setVertexBytes:&_frame length:sizeof(_frame) atIndex:1];
    [encoder setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
    [encoder setFragmentBytes:&_local length:sizeof(_local) atIndex:3];
    [encoder setFragmentBuffer:_palette.uniforms offset:0 atIndex:2];
    NSUInteger stride=_palette.uniformStride;
    __unsafe_unretained id<MTLRenderPipelineState> previous=nil;
    uint32_t lastMaterial=UINT32_MAX;
    unsigned lastCull=UINT_MAX,lastDepth=UINT_MAX,lastSampler=UINT_MAX,lastUniform=UINT_MAX;
    BOOL worldSpace=NO;
    const uint64_t *samples=_rangeQueries ? _visibility.contents : NULL;
    const RCDraw *draws=_draws.bytes;
    NSUInteger count=_draws.length/sizeof(RCDraw);
    RCDraw debris={.model=matrix_identity_float4x4,.mesh=UINT32_MAX,.item=UINT32_MAX,.camera=YES};
    for (NSUInteger i=0;i<count+(shards!=nil);i++) {
        const RCDraw *draw=i==count ? &debris : &draws[i];
        if (!draw->camera || draw->hidden) continue;
        BOOL transformBound=NO;
        const uint64_t *ranges=samples && draw->firstRange ? samples+draw->firstRange : NULL;
        for (RCBuffer *buffer=i==count ? shards : _resident[draw->mesh];buffer;buffer=buffer->next) {
            BOOL bound=NO;
            for (unsigned j=0;j<buffer->count;j++) {
                const RCPPart *part=&buffer->parts[j];
                // Both opaque and blended passes walk the same query slots.
                uint16_t visible=RCVisibleRanges(*part,&ranges);
                if (!visible) continue;
                uint32_t material=part->material;
                if (draw->item<_cells[0].count)
                    material=[_signals resolveMaterial:material item:draw->item];
                RCPMaterial state=[_palette material:material];
                if (!!(state.flags&RCPBlend)!=translucent) continue;
                if (!bound) {
                    // Procedural pieces are in world space. Bind their
                    // shared identity transform once per consecutive run.
                    BOOL world=draw->mesh>=_world->meshCount;
                    if (!transformBound && !(world && worldSpace)) {
                        RCNode node={.shutter=draw->shutter};
                        node.modelViewTransform=simd_mul(_frame.viewTransform,draw->model);
                        node.normalTransform=simd_transpose(simd_inverse(node.modelViewTransform));
                        [encoder setVertexBytes:&node length:sizeof(node) atIndex:2];
                        transformBound=YES;
                        worldSpace=world;
                    }
                    [encoder setVertexBuffer:buffer->data offset:buffer->vertices atIndex:0];
                    [encoder setVertexBuffer:buffer->data offset:0 atIndex:3];
                    bound=YES;
                }
                if (material!=lastMaterial) {
                    lastMaterial=material;
                    unsigned cull=state.flags&RCPCullMask;
                    if (lastCull!=cull) {
                        [encoder setCullMode:(MTLCullMode)cull];
                        lastCull=cull;
                    }
                    RCBindings bindings=[_palette bindings:material];
                    __unsafe_unretained id<MTLRenderPipelineState> pipeline=bindings.pipeline;
                    if (previous!=pipeline) {
                        [encoder setRenderPipelineState:pipeline];
                        previous=pipeline;
                    }
                    unsigned depth=state.flags&RCPWritesDepth;
                    if (lastDepth!=depth) {
                        [encoder setDepthStencilState:depth ? _depth : _transparent];
                        lastDepth=depth;
                    }
                    if (lastUniform!=state.uniforms) {
                        [encoder setFragmentBufferOffset:stride*state.uniforms atIndex:2];
                        lastUniform=state.uniforms;
                    }
                    if (lastSampler!=state.sampler) {
                        [encoder setFragmentSamplerState:bindings.sampler atIndex:0];
                        lastSampler=state.sampler;
                    }
                    for (NSUInteger slot=0;slot<state.mapCount;slot++)
                        [encoder setFragmentTexture:bindings.textures[bindings.maps[slot]] atIndex:slot];
                }
                do {
                    RCPPart span=RCNextRun(*part,&visible);
                    Submit(encoder,buffer,span,&work);
                } while (visible);
            }
        }
    }
    _stats.drawCalls+=work.calls;
    _stats.colorTriangles+=work.indices/3;
}

- (void)flushVolumes:(RCShadowAllocate)allocate {
    RCSunVolume *volume=[_batch upload:allocate];
    if (volume) [_worldVolumes addObject:volume];
    [_batch reset];
}

- (void)prepareVolumes:(RCShadowAllocate)allocate {
    [_worldVolumes removeAllObjects];
    _stats.buildings=_stats.props=0;
    if (_view.fog.w<=0) return;
    [_batch resetWithSun:_view.sunDirection];
    const RCDraw *draws=_draws.bytes;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        const RCDraw *draw=draws+i;
        if (!draw->shadow) continue;
        RCBuffer *b=_resident[draw->mesh];
        const RCPItem *item=&_objects[draw->item];
        if (!b->shells) {
            if (item->layer==RCPBuilding)
                b->shells=[_plans shadowMeshesForItem:item cell:draw->cell level:b->level];
            else {
                RCShadowMesh *mesh=[RCShadowMesh packed:b->data.contents bytes:b->data.length materials:_palette];
                b->shells=mesh ? @[mesh] : @[];
            }
        }
        if (!b->shells.count) continue;
        if (item->layer==RCPBuilding) _stats.buildings++;
        else _stats.props++;
        for (RCShadowMesh *shell in b->shells) {
            if (_batch.vertexCount+shell.vertexCount>32768) [self flushVolumes:allocate];
            [_batch add:shell transform:draw->model shutter:draw->shutter];
        }
    }
    [self flushVolumes:allocate];
}

// Project the authored alpha on the visible receiver. Solid trunks and
// branches are already in the ordinary volume batch.
- (void)drawCutouts:(id<MTLRenderCommandEncoder>)encoder {
    const RCDraw *draws=_draws.bytes;
    BOOL started=NO;
    for (NSUInteger i=0;i<_draws.length/sizeof(*draws);i++) {
        const RCDraw *draw=draws+i;
        if (!draw->shadow) continue;
        RCBuffer *b=_resident[draw->mesh];
        if (!b->cutout) continue;
        if (!started) {
            [_shadows beginLeaves:encoder frame:&_frame];
            float floorY=_receivers.floorY-.25f;
            [encoder setVertexBytes:&floorY length:sizeof(floorY) atIndex:6];
            started=YES;
        }
        simd_float4x4 modelView=simd_mul(_frame.viewTransform,draw->model);
        [encoder setVertexBytes:&modelView length:sizeof(modelView) atIndex:2];
        [encoder setVertexBuffer:b->data offset:b->vertices atIndex:0];
        [encoder setVertexBuffer:b->data offset:0 atIndex:3];
        for (unsigned j=0;j<b->count;j++) {
            RCPPart part=b->parts[j];
            RCPMaterial state=[_palette material:part.material];
            if (part.noShadow || !(state.flags&RCPCutout)) continue;
            RCBindings bindings=[_palette bindings:part.material];
            uint32_t width=part.width;
            [encoder setVertexBuffer:b->data offset:b->indices+part.offset atIndex:4];
            [encoder setVertexBytes:&width length:sizeof(width) atIndex:5];
            [encoder setFragmentBuffer:_palette.uniforms offset:_palette.uniformStride*state.uniforms atIndex:2];
            [encoder setFragmentSamplerState:bindings.sampler atIndex:0];
            [encoder setFragmentTexture:bindings.textures[bindings.maps[0]] atIndex:0];
            [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:part.count*8];
            _stats.shadowCalls++;
            _stats.cutoutTriangles+=part.count/3*8;
        }
    }
    _stats.shadowTriangles+=_stats.cutoutTriangles;
}

- (void)recordVolume:(RCSunVolume *)volume {
    if (!volume) return;
    _stats.shadowCalls++;
    _stats.shadowTriangles+=volume.triangles;
    _stats.volumeBytes+=volume.bytes;
}

- (void)resolveVisibility:(id<MTLCommandBuffer>)visibility {
    [visibility waitUntilCompleted];
    Require(visibility.status==MTLCommandBufferStatusCompleted,
            visibility.error.localizedDescription ?: @"Building visibility failed");
    _visibilityGPUTime=visibility.GPUEndTime-visibility.GPUStartTime;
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

- (void)render:(id<MTLCommandBuffer>)command pass:(MTLRenderPassDescriptor *)pass view:(LCMetalView)view {
    id<MTLTexture> colorTarget=pass.colorAttachments[0].texture;
    _pixels=(simd_float2){colorTarget.width,colorTarget.height};
    [self update:view];
    RCBuffer *shards=[self windowShardsAt:view.clock];
    [_palette beginFrameWithFloor:[_floor textureForCommandBuffer:command] windows:view.windows>0];
    _stats.drawCalls=_stats.shadowCalls=_stats.cutoutTriangles=0;
    _stats.colorTriangles=_stats.shadowTriangles=0;
    _visibilityGPUTime=0;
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
            if (d->hidden) continue;
            RCJob job={d->mesh,d->cell,NO};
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
    // Each upload owns a fresh heap slice until all consuming command
    // buffers complete. Mutable silhouette scratch never reaches the GPU.
    RCShadowAllocate allocate=^id<MTLBuffer>(NSUInteger size){ return [self allocate:size]; };
    [self prepareVolumes:allocate];
    if (visibility) [self resolveVisibility:visibility];
    pass.depthAttachment.clearDepth=0;
    [_actors beginWithView:&_receivers];
    [_actorBatch prepare:command frame:&_frame source:_actorSource shadows:view.fog.w>0 ? _actors : nil allocate:allocate];
    [_shadows prepare:pass];
    id<MTLRenderCommandEncoder> color=[command renderCommandEncoderWithDescriptor:pass];
    [self sky:color frame:&_frame];
    [self draw:color translucent:NO shards:nil];
    [_shadows beginReceivers:color];
    [_actorBatch draw:color transparent:NO];
    [color setStencilReferenceValue:0];
    [self draw:color translucent:YES shards:shards];
    if (view.fog.w>0) {
        [_actors finish:allocate];
        [self drawCutouts:color];
        simd_float4 extrusion=simd_make_float4(view.sunDirection/fmaxf(view.sunDirection.y,.001f),_receivers.floorY-.25f);
        [_shadows resolve:color actors:_actors world:_worldVolumes
                     clip:simd_mul(_frame.projection,_frame.viewTransform) extrusion:extrusion];
    }
    [color setVertexBytes:&_frame length:sizeof(_frame) atIndex:1];
    [color setFragmentBytes:&_frame length:sizeof(_frame) atIndex:1];
    [color setFragmentBytes:&_local length:sizeof(_local) atIndex:3];
    [_actorBatch draw:color transparent:YES];
    [color endEncoding];
    [_palette endFrame];
    _stats.volumeBytes=0;
    _stats.personTriangles=_actors.people.triangles;
    _stats.vehicleTriangles=_actors.vehicles.triangles;
    _stats.people=(uint32_t)_actors.personCount;
    _stats.vehicles=(uint32_t)_actors.vehicleCount;
    for (RCSunVolume *volume in _worldVolumes) [self recordVolume:volume];
    [self recordVolume:_actors.people];
    [self recordVolume:_actors.vehicles];
    _stats.shadow=_stats.volumeBytes;
    _stats.targets=colorTarget.allocatedSize+pass.depthAttachment.texture.allocatedSize;
}

- (RCPStats)stats {
    __block RCPStats stats=_stats;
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
            if (i<self->_world->meshCount) stats.modelBytes+=buffer->data.length;
            stats.activeMeshes++;
        }
    }];
    stats.skyIndices=_skyIndices.allocatedSize;
    stats.drawList=_active.length+_draws.length+_pending.length+_probes.length;
    for (id<MTLHeap> heap in _heaps) stats.heapUsed+=heap.usedSize;
    [_palette collectMemory:&stats];
    return stats;
}
@end
