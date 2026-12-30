#import "Route.h"
#import "../../../../sources/skeletal/SkeletalCharacterMotion.h"

static void Check(BOOL ok,NSString *reason) {
    if (!ok) [NSException raise:@"CityWalk" format:@"%@",reason];
}

// MARK: - Shared clip and skin sources
@interface RCWalkSkin : NSObject {
@public
    uint32_t mesh,rig;
    SkeletalOffsetClip *walk;
    SkeletalOffsetSkin *skin;
    NSData *supportVertices;
}
@end
@implementation RCWalkSkin
@end

// The driver completes the preceding command before changing either stream.
// Keep the original material table and index buffer for every instance.
static float Skin(RCPMeshHeader *h,SkeletalOffsetSkin *_skin,NSData *_support,NSData *pose) {
    NSData *positions=nil,*normals=nil;
    Check([_skin evaluate:pose positions:&positions normals:&normals],@"Cannot skin walk");
    Check(h && h->vertices==_skin.vertexCount,@"Unexpected walk geometry");
    const float *p=positions.bytes,*n=normals.bytes;
    const uint16_t *feet=_support.bytes;
    float support=INFINITY;
    for (unsigned i=0;i<_support.length/2;i++) support=fminf(support,p[feet[i]*3+1]);
    simd_float3 low=(simd_float3)INFINITY,high=(simd_float3)-INFINITY;
    for (unsigned i=0;i<h->vertices;i++) {
        simd_float3 v=RCPVector(p+i*3);
        low=simd_min(low,v);
        high=simd_max(high,v);
    }
    simd_float3 extent=high-low;
    Check(simd_all(extent>0),@"Empty walk bounds");
    simd_float3 anchored=low-(simd_float3){0,support,0};
    memcpy(h->low,&anchored,12);
    memcpy(h->extent,&extent,12);
    simd_float3 scale=65535.f/extent;
    uint8_t *row=(uint8_t *)((RCPPart *)(h+1)+h->partCount);
    for (unsigned i=0;i<h->vertices;i++,row+=h->stride) {
        simd_float3 q=(RCPVector(p+i*3)-low)*scale;
        for (int j=0;j<3;j++) {
            uint16_t v=lrintf(q[j]);
            memcpy(row+j*2,&v,2);
            row[6+j]=(uint8_t)(int8_t)lrintf(n[i*3+j]*127.f);
        }
    }
    return support;
}

static void PoseProxy(RCWalkerProxy *proxy,SkeletalOffsetSkin *_skin,SkeletalOffsetClip *_walk,
                      NSData *pose,float support) {
    simd_float3 joints[_walk.rig.names.count];
    for (NSUInteger i=0;i<_walk.rig.names.count;i++) {
        simd_double4 translation;
        memcpy(&translation,(const uint8_t *)pose.bytes+i*sizeof(simd_double4x4)+3*sizeof(translation),sizeof(translation));
        simd_double4 center=simd_mul(_skin.basis,translation);
        joints[i]=__builtin_convertvector(center.xyz,simd_float3);
        joints[i].y-=support;
    }
    [proxy pose:joints];
}

// MARK: - Independent actors, one directional shadow batch
@implementation RCWalker {
    NSArray<RCWalkSkin *> *_skins;
    RCWalkerProxy *_proxies[2][RCWalkLimit];
    NSData *_paths;
    RCWalkDraw *_actors;
    RCShadowBatch *_batch;
    id<MTLBuffer> _storage;
    simd_float3 _sun;
}
- (void)dealloc { free(_actors); }
- (const RCWalkDraw *)draws { return _actors; }

- (instancetype)initWithDirectory:(NSString *)directory sun:(simd_float3)sun crowd:(NSUInteger)count
                             load:(id<MTLBuffer> (^)(uint32_t))load allocate:(RCShadowAllocate)allocate {
    if (!(self=[super init])) return nil;
    NSDictionary *data=[NSDictionary dictionaryWithContentsOfFile:[directory stringByAppendingPathComponent:@"walker.plist"]];
    _paths=data[@"paths"];
    _count=count ?: 1;
    NSString *proxy=NSProcessInfo.processInfo.environment[@"CITY_WALKER_PROXY"];
    _simpleProxy=[proxy isEqual:@"simple"];
    Check(!proxy || _simpleProxy || [proxy isEqual:@"full"],@"Expected CITY_WALKER_PROXY=full or simple");
    _sun=sun;
    Check(_count<=RCWalkLimit && _paths.length==(count ? RCWalkLimit : 1)*sizeof(RCWalkPath),
          @"Cook with CITY_WALKER=1 for --walk or CITY_WALKER=crowd for --crowd");
    NSArray *sources=data[@"skins"],*rigs=data[@"rigs"];
    Check(sources.count && sources.count<=RCWalkLimit && rigs.count && rigs.count<=RCWalkLimit,
          @"Invalid walk catalog");
    SkeletalOffsetClip *clips[RCWalkLimit]={nil};
    NSMutableArray *skins=[NSMutableArray array];
    RCPMeshHeader *templates[RCWalkLimit]={0};
    for (unsigned i=0;i<MIN(sources.count,_count);i++) {
        NSDictionary *row=sources[i];
        RCWalkSkin *model=[RCWalkSkin new];
        model->rig=[row[@"rig"] unsignedIntValue];
        Check(model->rig<rigs.count,@"Invalid walk rig");
        if (!clips[model->rig]) {
            NSDictionary *r=rigs[model->rig];
            SkeletalOffsetRig *rig=[[SkeletalOffsetRig alloc] initWithNames:r[@"names"] parents:r[@"parents"]
                                                                 bindWorld:r[@"bind"]];
            SkeletalOffsetClip *walk=[[SkeletalOffsetClip alloc] initWithSemantic:@"walk" rig:rig record:r[@"walk"]];
            Check(walk.continuousGroundContact && walk.looping && walk.distanceMetresPerCycle>0 &&
                  rig.names.count<=256,@"Invalid walk clip");
            clips[model->rig]=walk;
        }
        model->walk=clips[model->rig];
        model->skin=[[SkeletalOffsetSkin alloc] initCompactWithRig:model->walk.rig starts:row[@"starts"]
            records:row[@"records"] basis:row[@"basis"] vertexCount:[row[@"count"] unsignedIntValue]];
        model->supportVertices=row[@"support"];
        NSData *support=model->supportVertices;
        Check(model->skin && support.length && !(support.length%2),@"Invalid walk skin");
        const uint16_t *feet=support.bytes;
        for (unsigned j=0;j<support.length/2;j++) Check(feet[j]<model->skin.vertexCount,@"Bad support vertex");
        model->mesh=[row[@"mesh"] unsignedIntValue];
        templates[i]=load(model->mesh).contents;
        Check(templates[i] && templates[i]->vertices==model->skin.vertexCount,@"Missing skinned geometry");
        [skins addObject:model];
    }
    _skins=skins;
    _actors=calloc(_count,sizeof(*_actors));
    Check(_actors!=NULL,@"Cannot allocate walk draws");
    const RCWalkPath *paths=_paths.bytes;
    NSUInteger bytes=0;
    uint32_t used=0;
    for (unsigned i=0;i<_count;i++) {
        const RCWalkPath *p=paths+i;
        Check(p->skin<skins.count && p->step!=0,@"Invalid walk path");
        RCWalkDraw *draw=_actors+i;
        draw->model=matrix_identity_float4x4;
        if (p->step<0) draw->model.columns[0].x=draw->model.columns[2].z=-1;
        draw->mesh=_skins[p->skin]->mesh;
        draw->header=templates[p->skin];
        draw->offset=UINT32_MAX;
        // The first actor uses the resident mesh's own vertex stream. Only
        // repeated appearances need a slice for independently posed vertices.
        if (used&(1u<<p->skin)) {
            draw->offset=(uint32_t)bytes;
            bytes+=sizeof(RCPMeshHeader)+(size_t)draw->header->vertices*draw->header->stride;
            bytes=(bytes+15)&~(NSUInteger)15;
        }
        used|=1u<<p->skin;
    }
    if (bytes) {
        _streams=allocate(bytes);
        Check(_streams.length>=bytes,@"Cannot allocate walk streams");
        for (unsigned i=0;i<_count;i++) if (_actors[i].offset!=UINT32_MAX) {
            RCWalkDraw *draw=_actors+i;
            RCPMeshHeader *h=draw->header;
            draw->header=(RCPMeshHeader *)((uint8_t *)_streams.contents+draw->offset);
            *draw->header=*h;
            draw->header->partCount=0; // Part ranges stay in the shared mesh.
            memcpy(draw->header+1,(RCPPart *)(h+1)+h->partCount,(size_t)h->vertices*h->stride);
        }
    }
    return self;
}

- (void)frame:(unsigned)frame shadows:(BOOL)shadows verify:(BOOL)verify allocate:(RCShadowAllocate)allocate {
    Check(frame<RCWalkFrames,@"Walk frame out of bounds");
    const RCWalkPath *paths=_paths.bytes;
    _volume=nil;
    _shadowMS=0;
    if (shadows) {
        if (!_batch) _batch=[[RCShadowBatch alloc] initWithSun:_sun];
        [_batch reset];
    }
    uint64_t ns=0;
    for (unsigned i=0;i<_count;i++) @autoreleasepool {
        const RCWalkPath *p=paths+i;
        RCWalkDraw *draw=_actors+i;
        draw->model.columns[3]=(simd_float4){p->x,p->ground[frame],p->z+frame*p->step,1};
        RCWalkSkin *m=_skins[p->skin];
        double phase=p->phase+frame*fabs(p->step)/m->walk.distanceMetresPerCycle;
        NSData *pose=[m->walk samplePhase:phase];
        float support=Skin(draw->header,m->skin,m->supportVertices,pose);
        if (!shadows) continue;
        uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        RCWalkerProxy *proxy=_proxies[_simpleProxy][m->rig];
        if (!proxy) {
            proxy=[[RCWalkerProxy alloc] initWithJointNames:m->walk.rig.names simple:_simpleProxy];
            Check(proxy!=nil,@"Expected humanoid joints");
            _proxies[_simpleProxy][m->rig]=proxy;
            NSUInteger capacity=_count*proxy.mesh.volumeCapacity;
            if (_storage.length<capacity) _storage=allocate(capacity);
        }
        PoseProxy(proxy,m->skin,m->walk,pose,support);
        [_batch add:proxy.mesh transform:draw->model];
        ns+=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
    }
    if (!shadows) return;
    if (verify) Check(_batch.isClosed,@"Open shadow in walk cycle");
    uint64_t start=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    _volume=[_batch upload:^id<MTLBuffer>(NSUInteger bytes){return self->_storage;}];
    Check(_volume!=nil,@"Empty walker shadow");
    _shadowMS=(ns+clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start)*1e-6;
}
@end
