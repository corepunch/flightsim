#import "LCScene.h"

NSArray<SCNGeometrySource *> *LCSceneMeshSources(NSData *stream) {
    NSArray *keys = @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord];
    NSMutableArray *sources = [NSMutableArray arrayWithCapacity:3];
    for (NSInteger i=0; i<3; i++) {
        [sources addObject:[SCNGeometrySource geometrySourceWithData:stream semantic:keys[i]
            vectorCount:stream.length/32 floatComponents:YES componentsPerVector:i==2 ? 2 : 3
            bytesPerComponent:4 dataOffset:12*i dataStride:32]];
    }
    return sources;
}

SCNGeometryElement *LCSceneMeshElement(NSData *indices) {
    return [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
        primitiveCount:indices.length/12 bytesPerIndex:4];
}

static NSArray<SCNGeometrySource *> *LCSceneSources(LCMesh *mesh) {
    SCNGeometrySource *color = [SCNGeometrySource geometrySourceWithData:mesh.colors semantic:SCNGeometrySourceSemanticColor
        vectorCount:mesh.colors.length/16 floatComponents:YES componentsPerVector:4 bytesPerComponent:4 dataOffset:0 dataStride:16];
    return [LCSceneMeshSources(mesh.vertices) arrayByAddingObject:color];
}
static SCNNode *LCSceneGroups(NSArray<LCMeshGroup *> *groups,NSArray<SCNGeometrySource *> *sources,NSArray<SCNMaterial *> *palette) {
    if(!groups.count)return nil;
    NSMutableArray *elements=[NSMutableArray array],*materials=[NSMutableArray array];
    for(LCMeshGroup *group in groups) {
        [elements addObject:LCSceneMeshElement(group.indices)];
        [materials addObject:palette[group.slot]];
    }
    SCNGeometry *geometry=[SCNGeometry geometryWithSources:sources elements:elements];
    geometry.materials=materials;
    return [SCNNode nodeWithGeometry:geometry];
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

void LCSceneInstallBuilding(LCBuildingOutput *output, SCNNode *root, NSArray<SCNMaterial *> *materials) {
    LCMesh *meshes[] = {output.shell,output.upper,output.street,output.balconies};
    NSArray *names = @[@"shell",@"features",@"street",@"balconies"];
    for (int i=0; i<4; i++) if (meshes[i]) {
        if(i==0) {
            // SceneKit sorts transparency at the node level. A clear decal
            // mixed into the opaque shell can be drawn before its own wall
            // and then overwritten (observed on the actual Machine Works).
            // Keep the batched shell and one decal node per housing cell;
            // share the geometry sources, no per-mark entity or extra atlas.
            NSMutableArray *opaque=[NSMutableArray array],*art=[NSMutableArray array];
            for(LCMeshGroup *g in meshes[i].groups)[(g.slot==LCMeshStreetArt?art:opaque) addObject:g];
            if(art.count) {
                NSArray *sources=LCSceneSources(meshes[i]);
                SCNNode *node=LCSceneGroups(opaque,sources,materials);
                if(node){node.name=names[i];[root addChildNode:node];}
                SCNNode *decal=LCSceneGroups(art,sources,materials);
                decal.name=@"street-art";decal.renderingOrder=2;decal.castsShadow=NO;
                [root addChildNode:decal];continue;
            }
        }
        SCNNode *node = LCSceneMeshNode(meshes[i],i==3 ? BalconyMaterials() : materials);
        node.name = names[i];
        [root addChildNode:node];
    }
}
