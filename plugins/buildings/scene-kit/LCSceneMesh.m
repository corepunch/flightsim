#import "LCScene.h"
#import "../../mesh/Mesh.h"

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

@interface LCPreparedSceneMesh ()
@property(nonatomic, readonly) NSArray<LCPreparedIndexGroup *> *groups;
- (NSArray<SCNGeometrySource *> *)sources;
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
- (NSArray<LCPreparedIndexGroup *> *)groups { return _groups; }

- (NSArray<SCNGeometrySource *> *)sources { return LCSceneAttributes(_vertices, _colors); }

static SCNNode *LCPreparedNode(NSArray<LCPreparedIndexGroup *> *groups, NSArray<SCNGeometrySource *> *sources,
                              NSArray<SCNMaterial *> *palette) {
    if (!groups.count) return nil;
    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:groups.count];
    NSMutableArray *materials = [NSMutableArray arrayWithCapacity:groups.count];
    for (LCPreparedIndexGroup *group in groups) {
        if (group.slot < 0 || (NSUInteger)group.slot >= palette.count)
            [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld", (long)group.slot];
        [elements addObject:MeshTriangles(group.indices, group.width)];
        [materials addObject:palette[group.slot]];
    }
    return LCSceneNode(sources, elements, materials);
}

- (SCNNode *)nodeWithPalette:(NSArray<SCNMaterial *> *)palette {
    return _groups.count ? LCPreparedNode(_groups, self.sources, palette) : nil;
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

@implementation LCPreparedSceneBuilding {
    LCPreparedSceneMesh *_meshes[4];
    NSData *_bounds;
}

- (instancetype)initWithOutput:(LCBuildingOutput *)output {
    if (!(self = [super init])) return nil;
    _low = (simd_float3){INFINITY, INFINITY, INFINITY};
    _high = -_low;
    LCMesh *meshes[] = {output.shell, output.upper, output.street, output.balconies};
    for (int i=0; i<4; i++) _groupCount += meshes[i].groups.count;
    NSMutableData *storage=[NSMutableData dataWithLength:_groupCount*sizeof(LCGroupBounds)];
    LCGroupBounds *bounds=storage.mutableBytes;
    for (int i = 0; i < 4; i++) {
        LCMesh *mesh = meshes[i];
        if (!mesh.groups.count) continue;
        const uint8_t *bytes = mesh.vertices.bytes;
        // Preparation validates all indices before the bounds pass.
        _meshes[i] = [[LCPreparedSceneMesh alloc] initWithMesh:mesh];
        for (LCMeshGroup *group in mesh.groups) {
            simd_float3 low={INFINITY,INFINITY,INFINITY},high=-low;
            const uint32_t *indices=group.indices.bytes;
            NSUInteger count=group.indices.length/sizeof(*indices);
            for (NSUInteger j=0;j<count;++j) {
                float xyz[3];
                memcpy(xyz,bytes+(size_t)indices[j]*LCMeshStride,sizeof(xyz));
                simd_float3 point={xyz[0],xyz[1],xyz[2]};
                low=simd_min(low,point);
                high=simd_max(high,point);
            }
            _low=simd_min(_low,low);
            _high=simd_max(_high,high);
            // The paired street-art passes stay attached as long as their
            // cell does. Their own bounds must not trigger mesh rebuilds.
            BOOL paired=i==0 && (LCMeshIsStreetArt(group.slot) || LCMeshIsStreetArtOverpaint(group.slot));
            *bounds++=(LCGroupBounds){low,high,paired};
        }
    }
    _bounds=storage;
    return self;
}
- (const LCGroupBounds *)groupBounds { return _bounds.bytes; }

- (void)installOn:(SCNNode *)root palette:(NSArray<SCNMaterial *> *)materials {
    [self installOn:root palette:materials selected:NULL];
}

- (void)installOn:(SCNNode *)root palette:(NSArray<SCNMaterial *> *)materials selected:(const uint8_t *)selected {
    NSArray *names = @[@"shell",@"features",@"street",@"balconies"];
    for (int i=0; i<4; i++) if (_meshes[i]) {
        NSArray *groups=_meshes[i].groups;
        if (selected) {
            NSMutableArray *kept=[NSMutableArray arrayWithCapacity:groups.count];
            for (LCPreparedIndexGroup *g in groups) {
                if (*selected++) [kept addObject:g];
            }
            groups=kept;
            if (!groups.count) continue;
        }
        if(i==0) {
            // The opaque shell and both decal layers share the identical
            // interleaved geometry/colour backing. Different chart pages are
            // batched by material; signature overpaint stays after primary
            // alpha without extra depth displacement, shadows or per-mark nodes.
            NSMutableArray *opaque=[NSMutableArray array],*art=[NSMutableArray array],*overpaint=[NSMutableArray array];
            for(LCPreparedIndexGroup *g in groups) {
                if(LCMeshIsStreetArtOverpaint(g.slot))[overpaint addObject:g];
                else if(LCMeshIsStreetArt(g.slot))[art addObject:g];
                else [opaque addObject:g];
            }
            if(art.count || overpaint.count) {
                NSArray *sources=_meshes[i].sources;
                SCNNode *node=LCPreparedNode(opaque,sources,materials);
                if(node){node.name=names[i];[root addChildNode:node];}
                NSCAssert(art.count || !overpaint.count,@"Unowned graffiti overpaint");
                SCNNode *decal=LCPreparedNode(art,sources,materials);
                if(decal){decal.name=@"street-art";decal.renderingOrder=2;decal.castsShadow=NO;[root addChildNode:decal];}
                SCNNode *tag=LCPreparedNode(overpaint,sources,materials);
                if(tag){tag.name=@"street-art-overpaint";tag.renderingOrder=3;tag.castsShadow=NO;[root addChildNode:tag];}
                continue;
            }
        }
        SCNNode *node = LCPreparedNode(groups,_meshes[i].sources,i==3 ? BalconyMaterials() : materials);
        node.name = names[i];
        [root addChildNode:node];
    }
}
@end

void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials) {
    [[[LCPreparedSceneBuilding alloc] initWithOutput:output] installOn:root palette:materials];
}
