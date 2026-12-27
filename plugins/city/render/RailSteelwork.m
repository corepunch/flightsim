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
                                         const HarborRailOccluder * _Nullable members, int count) {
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
    for (int i=0; i<count; ++i) {
        const HarborRailOccluder box = members[i];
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
    simd_float3 center,size,startAcross,endAcross;
    simd_float3x3 axes;
    simd_int3 divisions;
    LCRailFinish slot;
    BOOL capped,mitred;
} RailMember;

typedef struct {
    simd_float3 normal,u,v;
    float depth,width,height;
    int columns,rows;
} RailFace;

static NSNumber *RailSection(int x,int z) {
    return @((int64_t)z*INT64_C(0x100000000)+(uint32_t)x);
}

static void DrawMember(RailMember m,LCMeshBatch *batch,NSDictionary<NSNumber *,NSData *> *neighbors) {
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
        simd_float3 origin = m.center+(f.normal*f.depth-f.u*f.width-f.v*f.height)/2;
        uint32_t first = batch.vertexCount, stride = f.columns+1;
        for (int row=0;row<=f.rows;++row) {
            float b = (float)row*f.height/f.rows;
            for (int col=0;col<=f.columns;++col) {
                float a = (float)col*f.width/f.columns;
                simd_float3 p = origin+f.u*a+f.v*b;
                if (m.mitred) {
                    simd_float3 local = p-m.center;
                    float t = simd_dot(local,z)/size.z+.5f;
                    simd_float3 across = m.startAcross+(m.endAcross-m.startAcross)*t;
                    p += (across-x)*simd_dot(local,x);
                }
                simd_float2 uv = {a,b};
                if (painted) {
                    float s = b/f.height, t = a/f.width;
                    uv = side>0 ? (simd_float2){1-s,(1-t)/2} : (simd_float2){s,(1+t)/2};
                } else if (slot==LCRailTile && fabsf(side)>.99f) {
                    uv = (simd_float2){b,a};
                }
                NSData *boxes = neighbors[RailSection(floorf(p.x/2),floorf(p.z/2))];
                float light = HarborRailVisibility(p,f.normal,boxes.bytes,(int)(boxes.length/sizeof(HarborRailOccluder)));
                [batch vertex:p normal:f.normal uv:uv light:light];
            }
        }
        for (int row=0;row<f.rows;++row) {
            for (int col=0;col<f.columns;++col) {
                uint32_t a = first+row*stride+col;
                [batch triangle:slot a:a b:a+1 c:a+stride+1];
                [batch triangle:slot a:a b:a+stride+1 c:a+stride];
            }
        }
    }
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

static simd_float3 RailExtent(RailMember m) {
    return (simd_abs(m.axes.columns[0])*m.size.x+simd_abs(m.axes.columns[1])*m.size.y+
            simd_abs(m.axes.columns[2])*m.size.z)/2;
}

static void RailIndexOccluder(RailMember m,NSMutableDictionary<NSNumber *,NSMutableData *> *neighbors) {
    simd_float3 extent=RailExtent(m)+HarborRailContactRadius;
    simd_float2 low = LCFloor2((m.center.xz-extent.xz)/2), high = LCFloor2((m.center.xz+extent.xz)/2);
    HarborRailOccluder box = {m.center,m.size/2,simd_transpose(m.axes)};
    for (int x=low.x;x<=high.x;++x) {
        for (int z=low.y;z<=high.y;++z) {
            NSNumber *key = RailSection(x,z);
            NSMutableData *bin = neighbors[key];
            if (!bin) neighbors[key] = bin = [NSMutableData data];
            [bin appendBytes:&box length:sizeof(box)];
        }
    }
}

// The small section index owns offsets into the original member array. It
// never retains generated positions or normals for an unmounted section.
@interface LCRailSection : NSObject {
@public
    simd_float2 low,high;
    NSMutableData *indices;
    SCNNode *node;
}
@end
@implementation LCRailSection
@end

@implementation LCRailSteelwork {
    NSMutableData *_members,*_covers;
    NSArray<LCRailSection *> *_sections;
    simd_float2 _lastEye;
    float _lastDistance;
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
    if (overhead) {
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
    if (overhead) {
        float side = fmaxf(fabsf(simd_dot(x,startAcross)),fabsf(simd_dot(x,endAcross)));
        float end = fmaxf(fabsf(simd_dot(z,startAcross)),fabsf(simd_dot(z,endAcross)));
        LCRailCover cover = {(a.xz+b.xz)/2,z.xz,{side*width/2,(length+end*width)/2},a.y-depth/2};
        [_covers appendBytes:&cover length:sizeof(cover)];
    }
}

- (void)indexSections {
    NSMutableDictionary *groups=[NSMutableDictionary dictionary];
    const RailMember *members=_members.bytes;
    for(NSUInteger i=0;i<_members.length/sizeof(RailMember);++i) {
        RailMember m=members[i];
        NSNumber *key=RailSection(floorf(m.center.x/40),floorf(m.center.z/40));
        LCRailSection *section=groups[key];
        if(!section) {
            groups[key]=section=[LCRailSection new];
            section->low=section->high=m.center.xz;
            section->indices=[NSMutableData data];
        }
        simd_float2 extent=RailExtent(m).xz;
        if(m.mitred)extent+=simd_max(simd_abs(m.startAcross.xz),simd_abs(m.endAcross.xz))*m.size.x*.5f;
        section->low=simd_min(section->low,m.center.xz-extent);
        section->high=simd_max(section->high,m.center.xz+extent);
        uint32_t index=(uint32_t)i;
        [section->indices appendBytes:&index length:sizeof(index)];
    }
    _sections=groups.allValues;
}

// Preserve ambient occlusion across section edges by indexing the original
// neighbors, including unloaded members in the surrounding two-metre bins.
- (SCNNode *)buildSection:(LCRailSection *)section palette:(NSArray<SCNMaterial *> *)palette
                   device:(id<MTLDevice>)device pool:(NSHashTable *)indices {
    const RailMember *members=_members.bytes;
    NSMutableDictionary *neighbors=[NSMutableDictionary dictionary];
    const float pad=2+HarborRailContactRadius;
    for(LCRailSection *other in _sections){
        if(simd_any(other->low>section->high+pad)||simd_any(other->high<section->low-pad))continue;
        const uint32_t *ids=other->indices.bytes;
        for(NSUInteger i=0;i<other->indices.length/sizeof(*ids);++i)RailIndexOccluder(members[ids[i]],neighbors);
    }
    LCMeshBatch *batch=[LCMeshBatch new];
    const uint32_t *ids=section->indices.bytes;
    for(NSUInteger i=0;i<section->indices.length/sizeof(*ids);++i)DrawMember(members[ids[i]],batch,neighbors);
    LCMesh *mesh=batch.mesh;
    if(!mesh)return nil;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    id<MTLBuffer> shading=[device newBufferWithLength:count*sizeof(MeshShadingVertex) options:MTLResourceStorageModeShared];
    shading.label=@"Rail section normals and visibility";
    return RailSectionNode(mesh,palette,shading,0,indices) ?: LCSceneMeshNodeWithIndexPool(mesh,palette,indices);
}

- (void)mountAround:(simd_float2)eye distance:(float)distance parent:(SCNNode *)root
            palette:(NSArray<SCNMaterial *> *)palette device:(id<MTLDevice>)device {
    if(!_sections)[self indexSections];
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
    NSHashTable *pool=MeshCreateIndexPool16();
    for(LCRailSection *section in _sections) @autoreleasepool {
        if(section->node || simd_distance(eye,simd_clamp(eye,section->low,section->high))>enter)continue;
        section->node=[self buildSection:section palette:palette device:device pool:pool];
        if(section->node)[root addChildNode:section->node];
    }
}

- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette {
    return [self nodeWithPalette:palette device:nil];
}

- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette device:(id<MTLDevice>)device {
    NSMutableDictionary<NSNumber *,NSMutableData *> *neighbors = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *,NSMutableData *> *sections = [NSMutableDictionary dictionary];
    const RailMember *members = _members.bytes;
    for (NSUInteger i=0;i<_members.length/sizeof(*members);++i) {
        RailMember m = members[i];
        RailIndexOccluder(m,neighbors);
        NSNumber *key = RailSection(floorf(m.center.x/40),floorf(m.center.z/40));
        NSMutableData *section = sections[key];
        if (!section) sections[key] = section = [NSMutableData data];
        [section appendBytes:&m length:sizeof(m)];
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
        const RailMember *group = section.bytes;
        for (NSUInteger i=0;i<section.length/sizeof(*group);++i) DrawMember(group[i],batch,neighbors);
        LCMesh *mesh = batch.mesh;
        if (!mesh) continue;
        SCNNode *node=RailSectionNode(mesh,palette,shading,first,indices);
        if (node) first+=mesh.vertices.length/LCMeshStride;
        [root addChildNode:node ?: LCSceneMeshNodeWithIndexPool(mesh,palette,indices)];
    }
    return root;
}
@end
