#import "LCScene.h"
#import "../../mesh/Mesh.h"

#import <string.h>
#import <stdlib.h>

// Compare complete rows. Neither position nor UV alone identifies a seam.
// This review-only switch runs identical executables in separate processes.
static LCMesh *LCJoinedRows(LCMesh *mesh) {
    static BOOL enabled;
    static dispatch_once_t once;
    dispatch_once(&once,^{ enabled=getenv("HARBOR_JOIN_IDENTICAL_ROWS") != NULL; });
    if(!enabled || !mesh || mesh.vertices.length%LCMeshStride) return mesh;
    const size_t count=mesh.vertices.length/LCMeshStride;
    if(count<64 || count>4000000 || mesh.colors.length!=count*16) return mesh;
    size_t capacity=128;
    while(capacity<2*count)capacity*=2;
    uint32_t *slots=calloc(capacity,sizeof(*slots)), *map=malloc(count*sizeof(*map));
    if(!slots||!map){free(slots);free(map);return mesh;}
    const unsigned char *v=mesh.vertices.bytes,*c=mesh.colors.bytes;
    uint32_t out=0;
    for(uint32_t i=0;i<count;i++){
        uint32_t h=2166136261u;
        for(size_t j=0;j<LCMeshStride;j+=4){
            uint32_t t; memcpy(&t,v+i*LCMeshStride+j,4);h=(h^t)*16777619u;
        }
        for(size_t j=0;j<16;j+=4){
            uint32_t t;memcpy(&t,c+i*16+j,4);h=(h^t)*16777619u;
        }
        h^=h>>16; h*=0x7feb352du; h^=h>>15;
        size_t k=h&(capacity-1);
        while(slots[k]){
            uint32_t other=slots[k]-1;
            if(!memcmp(v+i*LCMeshStride,v+other*LCMeshStride,LCMeshStride) &&
               !memcmp(c+i*16,c+other*16,16))break;
            k=(k+1)&(capacity-1);
        }
        if(!slots[k]){slots[k]=i+1;map[i]=out++;}
        else map[i]=map[slots[k]-1];
    }
    free(slots);
    if(out==count){free(map);return mesh;}
    unsigned char *vertices=malloc(out*LCMeshStride),*colors=malloc(out*16);
    if(!vertices||!colors){free(vertices);free(colors);free(map);return mesh;}
    uint32_t next=0;
    for(uint32_t i=0;i<count;i++)if(map[i]==next){
        memcpy(vertices+next*LCMeshStride,v+i*LCMeshStride,LCMeshStride);
        memcpy(colors+next*16,c+i*16,16);
        ++next;
    }
    NSMutableArray *groups=[NSMutableArray arrayWithCapacity:mesh.groups.count];
    for(LCMeshGroup *g in mesh.groups)@autoreleasepool {
        const uint32_t *old=g.indices.bytes;
        uint32_t *indices=malloc(g.indices.length);
        if(!indices||g.indices.length%12)abort();
        for(size_t i=0;i<g.indices.length/4;i++){
            if(old[i]>=count)abort();
            indices[i]=map[old[i]];
            if(memcmp(v+old[i]*LCMeshStride,vertices+indices[i]*LCMeshStride,LCMeshStride)||
               memcmp(c+old[i]*16,colors+indices[i]*16,16))abort();
        }
        [groups addObject:[[LCMeshGroup alloc]initWithSlot:g.slot indices:[NSData dataWithBytesNoCopy:indices length:g.indices.length freeWhenDone:YES]]];
    }
    free(map);
    return [[LCMesh alloc]initWithVertices:[NSData dataWithBytesNoCopy:vertices length:out*LCMeshStride freeWhenDone:YES]
                                   colors:[NSData dataWithBytesNoCopy:colors length:out*16 freeWhenDone:YES] groups:groups];
}

NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream) {
    // The native City packet is 8 interleaved authored floats. Use the same
    // neutral SceneKit geometry adapter as BSP without changing that layout.
    return @[MeshFloatSource(stream,SCNGeometrySourceSemanticVertex,3,0,LCMeshStride),
             MeshFloatSource(stream,SCNGeometrySourceSemanticNormal,3,3*sizeof(float),LCMeshStride),
             MeshFloatSource(stream,SCNGeometrySourceSemanticTexcoord,2,6*sizeof(float),LCMeshStride)];
}

static NSArray<SCNGeometrySource *> *LCSceneAttributes(NSData *vertices, NSData *colors) {
    SCNGeometrySource *color=MeshFloatSource(colors,SCNGeometrySourceSemanticColor,4,0,4*sizeof(float));
    return [LCSceneMeshSources(vertices) arrayByAddingObject:color];
}
static NSArray<SCNGeometrySource *> *LCSceneSources(LCMesh *mesh) {
    return LCSceneAttributes(mesh.vertices, mesh.colors);
}

static SCNNode *LCSceneNode(NSArray<SCNGeometrySource *> *sources, NSArray<SCNGeometryElement *> *elements,
                            NSArray<SCNMaterial *> *materials) {
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
    geometry.materials = materials;
    return [SCNNode nodeWithGeometry:geometry];
}

@interface LCPreparedIndexGroup : NSObject
@property(nonatomic) NSInteger slot;
@property(nonatomic) NSUInteger width;
@property(nonatomic,strong) NSData *indices;
@end
@implementation LCPreparedIndexGroup
@end

@implementation LCPreparedSceneMesh {
    NSData *_vertices, *_colors;
    NSArray<LCPreparedIndexGroup *> *_groups;
}
- (NSUInteger)attributeBytes {
    return _vertices.length + _colors.length;
}
- (instancetype)initWithMesh:(LCMesh *)mesh {
    if (!(self = [super init])) return nil;
    mesh=LCJoinedRows(mesh);
    _vertices = mesh.vertices;
    _colors = mesh.colors;
    NSUInteger vertexCount = _vertices.length / LCMeshStride;
    NSMutableArray *groups = [NSMutableArray arrayWithCapacity:mesh.groups.count];
    for (LCMeshGroup *source in mesh.groups) {
        NSUInteger width;
        NSData *data = MeshCompactTriangleIndices(source.indices, vertexCount, &width);
        if (!data) [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld", (long)source.slot];
        LCPreparedIndexGroup *group = [LCPreparedIndexGroup new];
        group.slot = source.slot;
        group.width = width;
        group.indices = data;
        _indexBytes += data.length;
        _indexBytesSaved += source.indices.length - data.length;
        [groups addObject:group];
    }
    _groups = groups.copy;
    return self;
}
- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette {
    if (!_groups.count) return nil;
    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:_groups.count];
    NSMutableArray *materials = [NSMutableArray arrayWithCapacity:_groups.count];
    for (LCPreparedIndexGroup *group in _groups) {
        if (group.slot < 0 || (NSUInteger)group.slot >= palette.count)
            [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld", (long)group.slot];
        [elements addObject:MeshTriangles(group.indices, group.width)];
        [materials addObject:palette[group.slot]];
    }
    return LCSceneNode(LCSceneAttributes(_vertices, _colors), elements, materials);
}
@end
static SCNNode *LCSceneGroups(NSArray<LCMeshGroup *> *groups,NSArray<SCNGeometrySource *> *sources,NSArray<SCNMaterial *> *palette) {
    if(!groups.count)return nil;
    NSUInteger vertexCount=sources.firstObject.vectorCount;
    NSMutableArray *elements=[NSMutableArray array],*materials=[NSMutableArray array];
    for(LCMeshGroup *group in groups) {
        SCNGeometryElement *element=MeshCompactTriangleElement(group.indices,vertexCount);
        if(!element || group.slot<0 || (NSUInteger)group.slot>=palette.count)
            [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld",(long)group.slot];
        [elements addObject:element];
        [materials addObject:palette[group.slot]];
    }
    return LCSceneNode(sources, elements, materials);
}
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette) {
    if(!mesh)return nil;
    mesh=LCJoinedRows(mesh);
    return LCSceneGroups(mesh.groups,LCSceneSources(mesh),palette);
}

SCNMaterial *LCSceneTexture(NSString *file, BOOL tiled) {
    SCNMaterial *m = [SCNMaterial material];
    m.name = file;
    m.lightingModelName = SCNLightingModelLambert;
    m.locksAmbientWithDiffuse = YES;
    m.diffuse.contents = LCBuildingTextureFile(file);
    m.diffuse.wrapS = m.diffuse.wrapT = tiled ? SCNWrapModeRepeat : SCNWrapModeClamp;
    m.diffuse.mipFilter = SCNFilterModeLinear;
    m.diffuse.maxAnisotropy = tiled ? 4 : 8;
    return m;
}

static NSArray *BalconyMaterials(void) {
    static NSArray *materials;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *slots = [NSMutableArray array];
        for (NSString *file in @[@"concrete_floor_02.jpg",@"metal_plate_02.jpg"]) {
            SCNMaterial *m = LCSceneTexture(file,YES);
            LCUseVertexVisibility(m,NO);
            if (!slots.count) m.diffuse.contentsTransform = SCNMatrix4MakeScale(.5,.5,1);
            [slots addObject:m];
        }
        materials = [slots copy];
    });
    return materials;
}

void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials) {
    LCMesh *meshes[] = {output.shell,output.upper,output.street,output.balconies};
    NSArray *names = @[@"shell",@"features",@"street",@"balconies"];
    for (int i=0; i<4; i++) if (meshes[i]) {
        if(i==0) {
            // The opaque shell and both decal layers share the identical
            // interleaved geometry/colour backing. Different chart pages are
            // batched by material; signature overpaint stays after primary
            // alpha without extra depth displacement, shadows or per-mark nodes.
            NSMutableArray *opaque=[NSMutableArray array],*art=[NSMutableArray array],*overpaint=[NSMutableArray array];
            for(LCMeshGroup *g in meshes[i].groups) {
                if(LCMeshIsStreetArtOverpaint(g.slot))[overpaint addObject:g];
                else if(LCMeshIsStreetArt(g.slot))[art addObject:g];
                else [opaque addObject:g];
            }
            if(art.count || overpaint.count) {
                NSArray *sources=LCSceneSources(meshes[i]);
                SCNNode *node=LCSceneGroups(opaque,sources,materials);
                if(node){node.name=names[i];[root addChildNode:node];}
                NSCAssert(art.count || !overpaint.count,@"Unowned graffiti overpaint");
                SCNNode *decal=LCSceneGroups(art,sources,materials);
                if(decal){decal.name=@"street-art";decal.renderingOrder=2;decal.castsShadow=NO;[root addChildNode:decal];}
                SCNNode *tag=LCSceneGroups(overpaint,sources,materials);
                if(tag){tag.name=@"street-art-overpaint";tag.renderingOrder=3;tag.castsShadow=NO;[root addChildNode:tag];}
                continue;
            }
        }
        SCNNode *node = LCSceneMeshNode(meshes[i],i==3 ? BalconyMaterials() : materials);
        node.name = names[i];
        [root addChildNode:node];
    }
}
