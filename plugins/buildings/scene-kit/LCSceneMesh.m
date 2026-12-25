#import "LCScene.h"
#import "LCScenePackedMesh.h"
#import "../../mesh/Mesh.h"

NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream) {
    // The native City packet is 8 interleaved authored floats. Use the same
    // neutral SceneKit geometry adapter as BSP without changing that layout.
    return @[MeshFloatSource(stream,SCNGeometrySourceSemanticVertex,3,0,LCMeshStride),
             MeshFloatSource(stream,SCNGeometrySourceSemanticNormal,3,3*sizeof(float),LCMeshStride),
             MeshFloatSource(stream,SCNGeometrySourceSemanticTexcoord,2,6*sizeof(float),LCMeshStride)];
}

static NSArray<SCNGeometrySource *> *LCSceneSources(LCMesh *mesh) {
    SCNGeometrySource *color=MeshFloatSource(mesh.colors,SCNGeometrySourceSemanticColor,4,0,4*sizeof(float));
    return [LCSceneMeshSources(mesh.vertices) arrayByAddingObject:color];
}
static SCNNode *LCSceneGroups(NSArray<LCMeshGroup *> *groups,NSArray<SCNGeometrySource *> *sources,NSArray<SCNMaterial *> *palette,const LCVertexLayout *packed) {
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
    SCNGeometry *geometry=[SCNGeometry geometryWithSources:sources elements:elements];
    geometry.materials=materials;
    SCNNode *node=[SCNNode nodeWithGeometry:geometry];
    if (packed) LCSceneBindPackedBounds(node,packed);
    return node;
}
SCNNode *LCSceneMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette) {
    if(!mesh)return nil;
    return LCSceneGroups(mesh.groups,LCSceneSources(mesh),palette,NULL);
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

static void InstallBuilding(LCBuildingOutput *output,SCNNode *root,NSArray<SCNMaterial *> *materials,
                            id<MTLDevice> device,LCSceneStaticVertexPolicy policy) {
    LCMesh *meshes[] = {output.shell,output.upper,output.street,output.balconies};
    NSArray *names = @[@"shell",@"features",@"street",@"balconies"];
    for (int i=0; i<4; i++) if (meshes[i]) {
        NSArray<SCNMaterial *> *palette=i==3 ? BalconyMaterials() : materials;
        NSArray<SCNGeometrySource *> *sources=nil;
        LCVertexLayout layout={0};
        if (device && policy) {
            LCSceneStaticVertexFlags flags=LCSceneStaticUnitColor|LCSceneStaticUnitUV;
            for (LCMeshGroup *group in meshes[i].groups) {
                if (group.slot<0 || (NSUInteger)group.slot>=palette.count)
                    [NSException raise:NSInternalInconsistencyException format:@"Invalid city mesh group for material %ld",(long)group.slot];
                LCSceneStaticVertexFlags role=policy(group.slot,palette[group.slot],i==3);
                flags|=role&LCSceneStaticNeedsNormals;
                flags&=~((LCSceneStaticUnitColor|LCSceneStaticUnitUV)&~role);
            }
            sources=LCScenePackedSources(meshes[i],device,flags,&layout);
        }
        const LCVertexLayout *packed=sources?&layout:NULL;
        if (!sources) sources=LCSceneSources(meshes[i]);
        if(i==0) {
            // SceneKit sorts transparency at the node level. A clear decal
            // mixed into the opaque shell can be drawn before its own wall
            // and then overwritten (observed on the actual Machine Works).
            // Keep the batched shell and one decal node per housing cell;
            // share the geometry sources, no per-mark entity or extra atlas.
            NSMutableArray *opaque=[NSMutableArray array],*art=[NSMutableArray array];
            for(LCMeshGroup *g in meshes[i].groups)[(g.slot==LCMeshStreetArt?art:opaque) addObject:g];
            if(art.count) {
                SCNNode *node=LCSceneGroups(opaque,sources,palette,packed);
                if(node){node.name=names[i];[root addChildNode:node];}
                SCNNode *decal=LCSceneGroups(art,sources,palette,packed);
                decal.name=@"street-art";decal.renderingOrder=2;decal.castsShadow=NO;
                [root addChildNode:decal];continue;
            }
        }
        SCNNode *node=LCSceneGroups(meshes[i].groups,sources,palette,packed);
        node.name = names[i];
        [root addChildNode:node];
    }
}

void LCSceneInstallBuilding(LCBuildingOutput *output,SCNNode *root,NSArray<SCNMaterial *> *materials) {
    InstallBuilding(output,root,materials,nil,nil);
}
void LCSceneInstallStaticBuilding(LCBuildingOutput *output,SCNNode *root,NSArray<SCNMaterial *> *materials,
                                  id<MTLDevice> device,LCSceneStaticVertexPolicy policy) {
    InstallBuilding(output,root,materials,device,policy);
}
