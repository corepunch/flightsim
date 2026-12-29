#import "RailInstances.h"
#import "CityRender.h"
#import "../../mesh/Mesh.h"
#import "../../mesh/MeshPickableAttributes.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"

// Each volume shares the transform of a visible rail member.
typedef struct {
    simd_float3 center, half;
    simd_float3x3 worldToMember;
} HarborRailOccluder;

static const float HarborRailContactRadius = 0.94f;

static inline float HarborRailVisibility(simd_float3 p, simd_float3 n,
                                         const HarborRailOccluder *members,const uint32_t *indices,NSUInteger count) {
    static const simd_float3 samples[] = {
        { .22361f,  .00000f, .97468f}, {-.28558f,  .26162f, .92195f},
        { .04371f, -.49809f, .86603f}, { .35996f,  .46950f, .80623f},
        {-.66057f, -.11684f, .74162f}, { .62575f, -.39805f, .67082f},
        {-.20930f,  .77858f, .59161f}, {-.39916f, -.76855f, .50000f},
        { .86601f,  .31627f, .38730f}, {-.90094f,  .37190f, .22361f},
    };
    const float radius = HarborRailContactRadius;
    simd_float3 tangent = simd_normalize(simd_cross(n, fabsf(n.y) < .94f
        ? (simd_float3){0,1,0} : (simd_float3){1,0,0}));
    simd_float3 bitangent = simd_cross(n,tangent);
    simd_float3 origin = p+n*.004f;
    simd_float3 rays[10];
    float reach[10];
    for (int j=0; j<10; ++j) {
        simd_float3 s = samples[j];
        rays[j] = tangent*s.x+bitangent*s.y+n*s.z;
        // Include the opaque street plane underneath the column footings.
        reach[j] = rays[j].y < -.0001f
            ? fminf(radius, fmaxf(.001f,-origin.y/rays[j].y)) : radius;
    }
    for (NSUInteger i=0; i<count; ++i) {
        const HarborRailOccluder box = members[indices[i]];
        simd_float3 offset = simd_mul(box.worldToMember,origin-box.center);
        simd_float3 separation = simd_max(simd_max(offset,-offset)-box.half,(simd_float3){0,0,0});
        if (simd_length_squared(separation)>=radius*radius) continue;
        simd_float3 lo = -box.half-offset, hi = box.half-offset;
        for (int j=0; j<10; ++j) {
            simd_float3 d = simd_mul(box.worldToMember,rays[j]);
            // A parallel ray uses an epsilon of the same sign. The slab
            // interval still rejects points outside that axis of the box.
            simd_float3 inverse = 1/(simd_float3){
                copysignf(fmaxf(fabsf(d.x),.000001f),d.x),
                copysignf(fmaxf(fabsf(d.y),.000001f),d.y),
                copysignf(fmaxf(fabsf(d.z),.000001f),d.z)
            };
            simd_float3 a = lo*inverse, b = hi*inverse;
            float entry = fmaxf(.001f,simd_reduce_max(simd_min(a,b)));
            if (entry<reach[j] && entry<simd_reduce_min(simd_max(a,b))) reach[j] = entry;
        }
    }
    float blocked = 0;
    for (int j=0; j<10; ++j) {
        float weight = 1-reach[j]/radius;
        blocked += weight*weight;
    }
    // The diffuse sky occupies the upper hemisphere. Only a small
    // indirect fill reaches faces that look straight down.
    float sky = .5f*(1+simd_clamp(n.y,-1.f,1.f));
    return (.20f+.80f*sky)*(1-.076f*blocked);
}

typedef struct {
    simd_float3 normal,u,v;
    float depth,width,height;
    int columns,rows;
} RailFace;

static NSNumber *RailSection(int x,int z) {
    return @((int64_t)z*INT64_C(0x100000000)+(uint32_t)x);
}

static NSNumber *MemberSection(RailMember m) {
    return RailSection(floorf(m.center.x/40),floorf(m.center.z/40));
}

// A long girder touches hundreds of 2 m bins. Store its transform once
// per build and place only a 32-bit reference in each occupied bin.
@interface LCRailOcclusion : NSObject {
@public
    NSMutableData *boxes;
    NSMutableDictionary<NSNumber *,NSMutableData *> *bins;
    simd_float2 minimum,maximum;
}
@end
@implementation LCRailOcclusion
- (instancetype)init {
    if(!(self=[super init]))return nil;
    boxes=[NSMutableData new];
    bins=[NSMutableDictionary dictionary];
    minimum=(simd_float2){-INFINITY,-INFINITY};
    maximum=-minimum;
    return self;
}
@end

static float RailLight(LCRailOcclusion *grid,simd_float3 p,simd_float3 n) {
    NSData *ids=grid->bins[RailSection(floorf(p.x/2),floorf(p.z/2))];
    return HarborRailVisibility(p,n,grid->boxes.bytes,ids.bytes,ids.length/sizeof(uint32_t));
}

static void RailFaces(RailMember m,void (^visit)(RailFace,LCRailFinish,float)) {
    simd_float3 x = m.axes.columns[0], y = m.axes.columns[1], z = m.axes.columns[2];
    simd_float3 size = m.size;
    simd_int3 d = m.divisions;
    const RailFace faces[] = {
        {x,y,z,size.x,size.y,size.z,d.y,d.z},{-x,-y,z,size.x,size.y,size.z,d.y,d.z},
        {y,z,x,size.y,size.z,size.x,d.z,d.x},{-y,-z,x,size.y,size.z,size.x,d.z,d.x},
        {z,x,y,size.z,size.x,size.y,d.x,d.y},{-z,-x,y,size.z,size.x,size.y,d.x,d.y},
    };
    for (unsigned i=0;i<6;++i) {
        RailFace f = faces[i];
        if (!m.capped && fabsf(simd_dot(f.normal,z))>.99f) continue;
        float side = simd_dot(f.normal,x);
        BOOL painted = m.slot==LCRailWall && fabsf(side)>.99f;
        LCRailFinish slot = m.slot;
        if (slot==LCRailWall && !painted) slot = LCRailTile;
        if (slot==LCRailTread && simd_dot(f.normal,y)<.99f) slot = LCRailBoards;
        visit(f,slot,side);
    }
}

static void DrawMember(RailMember m,LCMeshBatch *batch,LCRailOcclusion *grid) {
    simd_float3 x=m.axes.columns[0],z=m.axes.columns[2],size=m.size;
    RailFaces(m,^(RailFace f,LCRailFinish slot,float side) {
        simd_float3 origin = m.center+(f.normal*f.depth-f.u*f.width-f.v*f.height)/2;
        uint32_t first = batch.vertexCount, stride = f.columns+1;
        for (int row=0;row<=f.rows;++row) {
            float b = (float)row*f.height/f.rows;
            for (int col=0;col<=f.columns;++col) {
                float a = (float)col*f.width/f.columns;
                simd_float3 p = origin+f.u*a+f.v*b;
                if (m.mitred) {
                    BOOL vertical=fabsf(side)>.99f;
                    BOOL reverse=vertical ? side<0 : simd_dot(f.u,z)<0;
                    float t=RailCurveWeight(vertical,reverse,col,row,f.columns,f.rows);
                    simd_float3 across = m.startAcross+(m.endAcross-m.startAcross)*t;
                    p += (across-x)*RailCurveOffset(vertical,reverse,b,size.x);
                }
                simd_float2 uv = {a,b};
                if (slot==LCRailWall) {
                    float s = b/f.height, t = a/f.width;
                    uv = side>0 ? (simd_float2){1-s,(1-t)/2} : (simd_float2){s,(1+t)/2};
                } else if (slot==LCRailTile && fabsf(side)>.99f) {
                    uv = (simd_float2){b,a};
                }
                [batch vertex:p normal:f.normal uv:uv light:RailLight(grid,p,f.normal)];
            }
        }
        for (int row=0;row<f.rows;++row) {
            for (int col=0;col<f.columns;++col) {
                uint32_t a = first+row*stride+col;
                [batch triangle:slot a:a b:a+1 c:a+stride+1];
                [batch triangle:slot a:a b:a+stride+1 c:a+stride];
            }
        }
    });
}

// Normals and baked visibility are the only non-pickable attributes of
// steelwork. Share one immutable shading stream across all 40 m sections.
// Keep each section's float positions and tiled UVs local for CPU picking.
static NSUInteger RailShadingCount(const RailMember *members,NSUInteger count) {
    NSUInteger total=0;
    for (NSUInteger i=0;i<count;++i) {
        RailMember m=members[i];
        if (m.divisions.x<=0 || m.divisions.y<=0 || m.divisions.z<=0) return 0;
        uint64_t x=(uint64_t)m.divisions.x+1,y=(uint64_t)m.divisions.y+1,z=(uint64_t)m.divisions.z+1;
        // The two end faces are absent on uncapped girders.
        uint64_t pairs=x*z+y*z+(m.capped?x*y:0);
        if (pairs>UINT32_MAX/2 || total>NSUIntegerMax/sizeof(MeshShadingVertex)-pairs*2) return 0;
        total+=pairs*2;
    }
    return total;
}

static SCNNode *RailSectionNode(LCMesh *mesh,NSArray<SCNMaterial *> *palette,
                                id<MTLBuffer> shading,NSUInteger first,NSHashTable<NSData *> *pool) {
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    if (!shading || !count || mesh.vertices.length%LCMeshStride || mesh.colors.length!=count*sizeof(simd_float4) ||
        first>shading.length/sizeof(MeshShadingVertex) || count>shading.length/sizeof(MeshShadingVertex)-first) return nil;
    MeshPickableVertex *cpu=malloc(count*sizeof(*cpu));
    if (!cpu) return nil;
    MeshShadingVertex *gpu=(MeshShadingVertex *)shading.contents+first;
    const float *v=mesh.vertices.bytes,*color=mesh.colors.bytes;
    for (NSUInteger i=0;i<count;++i,v+=8,color+=4) {
        if (!(color[0]>=0 && color[0]<=1 && color[1]==color[0] && color[2]==color[0] && color[3]==1)) {
            free(cpu);return nil;
        }
        memcpy(cpu[i].xyz,v,sizeof(cpu[i].xyz));
        memcpy(cpu[i].uv,v+6,sizeof(cpu[i].uv));
        for (NSUInteger j=0;j<3;++j) {
            if (!(fabsf(v[j+3])<=1.000001f)) { free(cpu);return nil; }
            gpu[i].normal[j]=(int8_t)lrintf(v[j+3]*127);
        }
        gpu[i].ambientVisibility=(uint8_t)lrintf(color[0]*255);
    }
    NSData *surface=[NSData dataWithBytesNoCopy:cpu length:count*sizeof(*cpu) freeWhenDone:YES];
    NSMutableArray *elements=[NSMutableArray arrayWithCapacity:mesh.groups.count];
    NSMutableArray *materials=[NSMutableArray arrayWithCapacity:mesh.groups.count];
    for (LCMeshGroup *group in mesh.groups) {
        SCNGeometryElement *element=MeshCompactTriangleElementInPool(group.indices,count,pool);
        if (!element || group.slot<0 || (NSUInteger)group.slot>=palette.count) return nil;
        [elements addObject:element];
        [materials addObject:palette[group.slot]];
    }
    SCNGeometry *geometry=MeshPickableGeometryRange(surface,0,shading,first,count,elements);
    if (!geometry) return nil;
    geometry.materials=materials;
    return [SCNNode nodeWithGeometry:geometry];
}

// Keep SceneKit's survey order for hit triangle IDs and all material
// boundaries. Shading reads the finished pick surface directly. There is
// no float normal/color scratch stream or 32-bit index conversion here.
static SCNNode *FinishInstances(NSData *surface,NSData *members,LCRailOcclusion *grid,
                                 NSArray<SCNMaterial *> *palette,id<MTLDevice> device,NSHashTable *pool) {
    const MeshPickableVertex *points=surface.bytes;
    NSUInteger count=surface.length/sizeof(*points);
    if(!count || count>UINT16_MAX+1u)return nil;
    id<MTLBuffer> shading=[device newBufferWithLength:count*sizeof(MeshShadingVertex) options:MTLResourceStorageModeShared];
    if(!shading)return nil;
    MeshShadingVertex *values=shading.contents;
    NSMutableDictionary<NSNumber *,NSMutableData *> *groups=[NSMutableDictionary dictionary];
    const RailMember *items=members.bytes;
    __block NSUInteger at=0;
    for(NSUInteger i=0;i<members.length/sizeof(*items);++i) {
        RailFaces(items[i],^(RailFace f,LCRailFinish slot,float side) {
            NSUInteger first=at,stride=f.columns+1,end=first+stride*(f.rows+1);
            if(end>count) { at=count+1;return; }
            MeshShadingVertex value={0};
            for(int j=0;j<3;++j)value.normal[j]=(int8_t)lrintf(f.normal[j]*127);
            for(;at<end;++at) {
                const float *xyz=points[at].xyz;
                simd_float3 p={xyz[0],xyz[1],xyz[2]};
                value.ambientVisibility=(uint8_t)lrintf(RailLight(grid,p,f.normal)*255);
                values[at]=value;
            }
            NSMutableData *indices=groups[@(slot)];
            if(!indices)groups[@(slot)]=indices=[NSMutableData data];
            for(int row=0;row<f.rows;++row)for(int col=0;col<f.columns;++col) {
                uint16_t a=first+row*stride+col,b=a+1,c=b+stride,d=a+stride;
                uint16_t quad[]={a,b,c,a,c,d};
                [indices appendBytes:quad length:sizeof(quad)];
            }
        });
    }
    if(at!=count)return nil;
    NSMutableArray *elements=[NSMutableArray arrayWithCapacity:groups.count];
    NSMutableArray *materials=[NSMutableArray arrayWithCapacity:groups.count];
    for(NSNumber *slot in [groups.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if(slot.unsignedIntegerValue>=palette.count)return nil;
        SCNGeometryElement *element=MeshPooledTriangleElement16(pool,groups[slot]);
        if(!element)return nil;
        [elements addObject:element];
        [materials addObject:palette[slot.unsignedIntegerValue]];
    }
    SCNGeometry *geometry=MeshPickableGeometry(surface,shading,0,count,elements);
    if(!geometry)return nil;
    geometry.materials=materials;
    return [SCNNode nodeWithGeometry:geometry];
}

static simd_float3 RailExtent(RailMember m) {
    return (simd_abs(m.axes.columns[0])*m.size.x+simd_abs(m.axes.columns[1])*m.size.y+
            simd_abs(m.axes.columns[2])*m.size.z)/2;
}

static void RailIndexOccluder(RailMember m,LCRailOcclusion *grid) {
    simd_float3 extent=RailExtent(m)+HarborRailContactRadius;
    simd_float2 low = LCFloor2((m.center.xz-extent.xz)/2), high = LCFloor2((m.center.xz+extent.xz)/2);
    low=simd_max(low,grid->minimum);
    high=simd_min(high,grid->maximum);
    if(simd_any(low>high))return;
    HarborRailOccluder box = {m.center,m.size/2,simd_transpose(m.axes)};
    uint32_t index=(uint32_t)(grid->boxes.length/sizeof(box));
    [grid->boxes appendBytes:&box length:sizeof(box)];
    for (int x=low.x;x<=high.x;++x) {
        for (int z=low.y;z<=high.y;++z) {
            NSNumber *key = RailSection(x,z);
            NSMutableData *bin = grid->bins[key];
            if (!bin) grid->bins[key] = bin = [NSMutableData data];
            [bin appendBytes:&index length:sizeof(index)];
        }
    }
}

@implementation LCRailSteelwork {
    NSMutableData *_members,*_covers;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _members = [NSMutableData data];
    _covers = [NSMutableData data];
    return self;
}

- (NSData *)covers { return _covers; }

- (void)repeat:(NSUInteger)count translation:(simd_float3)translation build:(void (^)(void))build {
    if (!count) return;
    NSUInteger first = _members.length, firstCover = _covers.length;
    build();
    NSUInteger end = _members.length, endCover = _covers.length;
    for (NSUInteger i=1;i<count;++i) {
        simd_float3 delta = translation*(float)i;
        for (NSUInteger at=first;at<end;at+=sizeof(RailMember)) {
            RailMember m;
            [_members getBytes:&m range:NSMakeRange(at,sizeof(m))];
            m.center += delta;
            [_members appendBytes:&m length:sizeof(m)];
        }
        for (NSUInteger at=firstCover;at<endCover;at+=sizeof(LCRailCover)) {
            LCRailCover cover;
            [_covers getBytes:&cover range:NSMakeRange(at,sizeof(cover))];
            cover.center += delta.xz;
            cover.underside += delta.y;
            [_covers appendBytes:&cover length:sizeof(cover)];
        }
    }
}

- (void)box:(simd_float3)center along:(simd_float3)forward size:(simd_float3)size
       slot:(LCRailFinish)slot divisions:(simd_int3)divisions capped:(BOOL)capped overhead:(BOOL)overhead {
    simd_float3 z = simd_normalize(forward);
    simd_float3 x = simd_normalize(simd_cross((simd_float3){0,1,0},z));
    RailMember m = {.center=center,.size=size,.axes={x,simd_cross(z,x),z},.divisions=divisions,.slot=slot,.capped=capped};
    [_members appendBytes:&m length:sizeof(m)];
    if (overhead && _covers) {
        LCRailCover cover = {center.xz,z.xz,size.xz/2,center.y-size.y/2};
        [_covers appendBytes:&cover length:sizeof(cover)];
    }
}

- (void)beam:(simd_float3)a to:(simd_float3)b width:(float)width depth:(float)depth
        slot:(LCRailFinish)slot segments:(int)segments capped:(BOOL)capped overhead:(BOOL)overhead {
    float length = simd_distance(a,b);
    if (length<=.01f) return;
    [self box:(a+b)/2 along:b-a size:(simd_float3){width,depth,length} slot:slot
      divisions:(simd_int3){1,1,segments} capped:capped overhead:overhead];
}

- (void)strip:(simd_float3)a to:(simd_float3)b startAcross:(simd_float3)startAcross endAcross:(simd_float3)endAcross
        width:(float)width depth:(float)depth overhead:(BOOL)overhead {
    float length = simd_distance(a,b);
    if (length<=.01f) return;
    simd_float3 z = (b-a)/length, y = {0,1,0}, x = simd_cross(y,z);
    RailMember m = {.center=(a+b)/2,.size={width,depth,length},.startAcross=startAcross,.endAcross=endAcross,
                    .axes={x,y,z},.divisions={1,1,1},.slot=LCRailGirder,.mitred=YES};
    [_members appendBytes:&m length:sizeof(m)];
    if (overhead && _covers) {
        float side = fmaxf(fabsf(simd_dot(x,startAcross)),fabsf(simd_dot(x,endAcross)));
        float end = fmaxf(fabsf(simd_dot(z,startAcross)),fabsf(simd_dot(z,endAcross)));
        LCRailCover cover = {(a.xz+b.xz)/2,z.xz,{side*width/2,(length+end*width)/2},a.y-depth/2};
        [_covers appendBytes:&cover length:sizeof(cover)];
    }
}

- (NSMutableData *)members { return _members; }

// The initial pass already supplied every clearance volume.
- (instancetype)initForReplay {
    if(!(self=[self init]))return nil;
    _covers=nil;
    return self;
}

- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette {
    return [self nodeWithPalette:palette device:nil];
}

- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette device:(id<MTLDevice>)device {
    LCRailOcclusion *neighbors=[LCRailOcclusion new];
    NSMutableDictionary<NSNumber *,NSMutableData *> *sections = [NSMutableDictionary dictionary];
    const RailMember *members = _members.bytes;
    for (NSUInteger i=0;i<_members.length/sizeof(*members);++i) {
        RailMember m = members[i];
        RailIndexOccluder(m,neighbors);
        NSNumber *key = MemberSection(m);
        NSMutableData *section = sections[key];
        if (!section) sections[key] = section = [NSMutableData data];
        uint32_t index=(uint32_t)i;
        [section appendBytes:&index length:sizeof(index)];
    }
    SCNNode *root = [SCNNode node];
    root.name = @"Elevated steelwork";
    NSUInteger total=device ? RailShadingCount(members,_members.length/sizeof(*members)) : 0;
    id<MTLBuffer> shading=total ? [device newBufferWithLength:total*sizeof(MeshShadingVertex)
                                                     options:MTLResourceStorageModeShared] : nil;
    shading.label=@"Rail steelwork: normals and sky visibility";
    NSUInteger first=0;
    NSHashTable *indices=MeshCreateIndexPool16();
    for (NSData *section in sections.allValues) @autoreleasepool {
        LCMeshBatch *batch = [LCMeshBatch new];
        const uint32_t *group = section.bytes;
        for (NSUInteger i=0;i<section.length/sizeof(*group);++i) DrawMember(members[group[i]],batch,neighbors);
        LCMesh *mesh = batch.mesh;
        if (!mesh) continue;
        SCNNode *node=RailSectionNode(mesh,palette,shading,first,indices);
        if (node) first+=mesh.vertices.length/LCMeshStride;
        [root addChildNode:node ?: LCSceneMeshNodeWithIndexPool(mesh,palette,indices)];
    }
    return root;
}
@end

// MARK: - Repeated steelwork

// Checkpoint the actual float accumulator. Replacing it by start+i*step
// displaces sleepers on long curves and changes both light and section IDs.
typedef struct {
    float first,step;
    uint32_t pattern,count;
} RailRun;
_Static_assert(sizeof(RailRun)==16,"Unexpected rail run layout");

@interface LCRailSection : NSObject {
@public
    simd_float2 low,high;
    NSMutableIndexSet *runs;
    NSMutableData *members; // scratch for this mount only
    SCNNode *node;
}
@end
@implementation LCRailSection
@end

static void EmitRun(RailRun run,LCRailPattern pattern,LCRailSteelwork *builder) {
    float sample=run.first;
    for(uint32_t i=0;i<run.count;++i,sample+=run.step)pattern(builder,sample);
}

@implementation LCRailAssembly {
    LCRailSteelwork *_builder;
    LCRailInstances *_instances;
    __weak id<MTLDevice> _instanceDevice;
    NSMutableArray<LCRailPattern> *_patterns;
    NSMutableData *_runs;
    NSMutableDictionary<NSNumber *,LCRailSection *> *_groups;
    NSArray<LCRailSection *> *_sections;
    simd_float2 _lastEye;
    float _lastDistance;
}

- (instancetype)initStreaming:(BOOL)streaming {
    if(!(self=[super init]))return nil;
    _builder=[LCRailSteelwork new];
    if(streaming) {
        _patterns=[NSMutableArray array];
        _runs=[NSMutableData data];
        _groups=[NSMutableDictionary dictionary];
    }
    return self;
}

// One run may touch several sections. Keep it once and record its ID in
// each affected section, including parts whose centres cross a cell edge.
- (void)indexRun:(RailRun)run {
    NSUInteger index=_runs.length/sizeof(run);
    [_runs appendBytes:&run length:sizeof(run)];
    NSMutableData *scratch=_builder.members;
    const RailMember *members=scratch.bytes;
    for(NSUInteger i=0;i<scratch.length/sizeof(*members);++i) {
        RailMember m=members[i];
        NSNumber *key=MemberSection(m);
        LCRailSection *section=_groups[key];
        if(!section) {
            _groups[key]=section=[LCRailSection new];
            section->low=section->high=m.center.xz;
            section->runs=[NSMutableIndexSet indexSet];
        }
        simd_float2 extent=RailExtent(m).xz;
        if(m.mitred)extent+=simd_max(simd_abs(m.startAcross.xz),simd_abs(m.endAcross.xz))*m.size.x*.5f;
        section->low=simd_min(section->low,m.center.xz-extent);
        section->high=simd_max(section->high,m.center.xz+extent);
        [section->runs addIndex:index];
    }
    scratch.length=0;
}

- (void)sweepFrom:(float)start to:(float)limit step:(float)step build:(LCRailPattern)pattern {
    NSParameterAssert(_builder && pattern);
    if(!(start<limit))return;
    // Both endpoints must admit a forward step in float precision.
    if(!isfinite(start) || !isfinite(limit) || !isfinite(step) || !(start+step>start && limit+step>limit))
        [NSException raise:NSInvalidArgumentException format:@"Invalid rail sample range"];
    if(!_patterns) {
        for(float d=start;d<limit;d+=step)pattern(_builder,d);
        return;
    }
    uint32_t identifier=(uint32_t)_patterns.count;
    [_patterns addObject:[pattern copy]];
    for(float d=start;d<limit;) @autoreleasepool {
        RailRun run={d,step,identifier,0};
        // Bound both the scratch space and the extra work at a section edge.
        while(d<limit && run.count<16) {
            ++run.count;
            d+=step;
        }
        EmitRun(run,pattern,_builder);
        [self indexRun:run];
    }
}

- (LCRailSteelwork *)finish {
    _sections=_groups.allValues;
    LCRailSteelwork *result=_builder;
    _builder=nil;
    return result;
}

static BOOL RailNeighbors(LCRailSection *section,LCRailSection *other) {
    const float pad=2+HarborRailContactRadius;
    return !simd_any(other->low>section->high+pad) && !simd_any(other->high<section->low-pad);
}

// Expand the union once, in survey order. An unloaded neighbor can still
// cast contact shadows. Its members live only until the batch is shaded.
- (void)expandFor:(NSArray<LCRailSection *> *)pending {
    NSMutableIndexSet *needed=[NSMutableIndexSet indexSet];
    for(LCRailSection *section in pending) {
        for(LCRailSection *other in _sections) {
            if(other->members || !RailNeighbors(section,other))continue;
            other->members=[NSMutableData new];
            [needed addIndexes:other->runs];
        }
    }
    const RailRun *runs=_runs.bytes;
    LCRailSteelwork *scratch=[[LCRailSteelwork alloc] initForReplay];
    [needed enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop) {
        @autoreleasepool {
            EmitRun(runs[i],self->_patterns[runs[i].pattern],scratch);
            NSMutableData *data=scratch.members;
            const RailMember *members=data.bytes;
            for(NSUInteger j=0;j<data.length/sizeof(*members);++j) {
                LCRailSection *section=self->_groups[MemberSection(members[j])];
                NSAssert(section,@"Rail replay moved a member to a new section");
                if(section && section->members)[section->members appendBytes:members+j length:sizeof(*members)];
            }
            data.length=0;
        }
    }];
}

- (SCNNode *)buildSection:(LCRailSection *)section surface:(NSData *)surface
                  palette:(NSArray<SCNMaterial *> *)palette
                   device:(id<MTLDevice>)device pool:(NSHashTable *)indices {
    LCRailOcclusion *neighbors=[LCRailOcclusion new];
    // Clip only the bin writes. Keep the actual beam and all its rays
    // intact, with a bin of slack for rounding at a section boundary.
    neighbors->minimum=LCFloor2(section->low/2)-1;
    neighbors->maximum=LCFloor2(section->high/2)+1;
    for(LCRailSection *other in _sections){
        if(!RailNeighbors(section,other))continue;
        const RailMember *members=other->members.bytes;
        for(NSUInteger i=0;i<other->members.length/sizeof(*members);++i)RailIndexOccluder(members[i],neighbors);
    }
    if(surface) {
        SCNNode *node=FinishInstances(surface,section->members,neighbors,palette,device,indices);
        if(node)return node;
    }
    LCMeshBatch *batch=[LCMeshBatch new];
    const RailMember *members=section->members.bytes;
    for(NSUInteger i=0;i<section->members.length/sizeof(*members);++i)DrawMember(members[i],batch,neighbors);
    LCMesh *mesh=batch.mesh;
    if(!mesh)return nil;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    id<MTLBuffer> shading=[device newBufferWithLength:count*sizeof(MeshShadingVertex) options:MTLResourceStorageModeShared];
    shading.label=@"Rail section normals and visibility";
    return RailSectionNode(mesh,palette,shading,0,indices) ?: LCSceneMeshNodeWithIndexPool(mesh,palette,indices);
}

- (void)mountAround:(simd_float2)eye distance:(float)distance parent:(SCNNode *)root
            palette:(NSArray<SCNMaterial *> *)palette device:(id<MTLDevice>)device {
    NSAssert(_sections,@"Finish a streaming assembly before mounting");
    if(_lastDistance==distance && simd_distance_squared(eye,_lastEye)<8*8)return;
    _lastEye=eye;
    _lastDistance=distance;
    // Leave room for both the next update and casters just outside the fog.
    // The wider exit margin avoids rebuilding when crossing a boundary twice.
    float enter=distance+8+42;
    for(LCRailSection *section in _sections) {
        if(section->node && simd_distance(eye,simd_clamp(eye,section->low,section->high))>enter+40) {
            [section->node removeFromParentNode];
            section->node=nil;
        }
    }
    NSMutableArray *pending=[NSMutableArray array];
    for(LCRailSection *section in _sections)
        if(!section->node && simd_distance(eye,simd_clamp(eye,section->low,section->high))<=enter)
            [pending addObject:section];
    if(!pending.count)return;
    [self expandFor:pending];
    if(_instanceDevice!=device) {
        _instanceDevice=device;
        _instances=device ? [[LCRailInstances alloc] initWithDevice:device] : nil;
    }
    NSMutableArray *sections=[NSMutableArray arrayWithCapacity:pending.count];
    for(LCRailSection *section in pending)[sections addObject:section->members];
    NSArray<NSData *> *surfaces=[_instances surfaces:sections];
    NSHashTable *pool=MeshCreateIndexPool16();
    for(NSUInteger i=0;i<pending.count;++i) @autoreleasepool {
        LCRailSection *section=pending[i];
        section->node=[self buildSection:section surface:surfaces[i] palette:palette device:device pool:pool];
        if(section->node)[root addChildNode:section->node];
    }
    for(LCRailSection *section in _sections)section->members=nil;
}
@end
