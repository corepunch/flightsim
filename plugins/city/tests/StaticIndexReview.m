#import "Review.h"
#import "../../mesh/MeshPickableAttributes.h"
#import "../../mesh/Mesh.h"
#import "../../buildings/scene-kit/LCScene.h"

// Put each triangle in a different material group. Separate regions make
// the picked face and UV independent of any coincident surface ordering.
static SCNNode *Panel(NSArray *palette) {
    LCMeshBatch *batch=[LCMeshBatch new];
    for (int i=0;i<4;i++) {
        const simd_float2 uv[]={{0,0},{1,0},{0,1}};
        for (int j=0;j<3;j++)
            [batch vertex:(simd_float3){i*2+uv[j].x,uv[j].y,0}
                   normal:(simd_float3){0,0,1} uv:uv[j] light:1];
        [batch triangle:i];
    }
    return LCSceneMeshNode(batch.mesh,palette);
}

static SCNRenderer *Prepare(id<MTLDevice> device,SCNNode *panel) {
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    r.scene=[SCNScene scene];
    [r.scene.rootNode addChildNode:panel];
    ReviewRequire([r prepareObject:r.scene shouldAbortBlock:nil],@"Cannot prepare index fixture");
    return r;
}

static void CheckCompactSources(id<MTLDevice> device,NSArray *palette) {
    MeshPickableVertex vertices[3]={{{0,0,0},{0,0}},{{1,0,0},{1,0}},{{0,1,0},{0,1}}};
    MeshShadingVertex normals[3]={{{0,0,127},125},{{0,0,127},150},{{0,0,127},255}};
    id<MTLBuffer> shading=[device newBufferWithBytes:normals length:sizeof(normals) options:MTLResourceStorageModeShared];
    uint16_t triangle[]={0,1,2};
    NSData *indices=[NSData dataWithBytes:triangle length:sizeof(triangle)];
    NSMutableArray *groups=[NSMutableArray array];
    for (NSUInteger i=0;i<palette.count;i++) [groups addObject:MeshTriangleElement16(indices)];
    SCNGeometry *g=MeshPickableGeometry([NSData dataWithBytes:vertices length:sizeof(vertices)],shading,0,3,groups);
    g.materials=palette;
    SCNNode *node=[SCNNode nodeWithGeometry:g];
    ReviewRequire(MeshPoolStaticIndices(@[node],device),@"Compact mesh rejected");
    for (SCNGeometry *view in @[node.geometry,node.geometry.levelsOfDetail.firstObject.geometry]) {
        SCNGeometrySource *n=[view geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        SCNGeometrySource *c=[view geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        ReviewRequire(MeshAttributeBuffer(view,n)==shading && MeshAttributeBuffer(view,c)==shading,
                      @"Index pooling lost the original compact shading buffer");
    }
}

static void CheckTerrain(id<MTLDevice> device,NSArray *palette) {
    SCNNode *panel=Panel(palette);
    SCNGeometry *g=panel.geometry;
    NSData *vertices=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.data;
    float values[12][4];
    for (int i=0;i<12;i++) {
        values[i][0]=.25f; values[i][1]=6; values[i][2]=-.125f; values[i][3]=i==0?0:512.5f;
    }
    NSData *colors=[NSData dataWithBytes:values length:sizeof(values)];
    ReviewRequire(!MeshTerrainGeometry(vertices,colors,g.geometryElements,nil) &&
                  !MeshTerrainGeometry(vertices,NSData.data,g.geometryElements,device),@"Invalid terrain accepted");
    values[0][3]=70000;
    ReviewRequire(!MeshTerrainGeometry(vertices,[NSData dataWithBytes:values length:sizeof(values)],g.geometryElements,device),
                  @"Out-of-range channel clipped");
    values[0][3]=-1024.25f;
    SCNGeometry *walk=MeshTerrainGeometry(vertices,[NSData dataWithBytes:values length:sizeof(values)],g.geometryElements,device);
    SCNGeometrySource *code=[walk geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    id<MTLBuffer> wide=MeshAttributeBuffer(walk,code);
    ReviewRequire(wide && wide.length==12*sizeof(MeshTerrainFloatShading),@"Rounded sidewalk course");
    const MeshTerrainFloatShading *full=wide.contents;
    for (int i=0;i<12;i++)
        ReviewRequire(!memcmp(full[i].channels,values[i],sizeof(values[i])),@"Walkway channels changed");
    values[0][3]=0;
    values[0][1]=2049;
    SCNGeometry *lanes=MeshTerrainGeometry(vertices,[NSData dataWithBytes:values length:sizeof(values)],g.geometryElements,device);
    code=[lanes geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    wide=MeshAttributeBuffer(lanes,code);
    ReviewRequire(wide && wide.length==12*sizeof(MeshTerrainFloatShading) &&
                  ((const MeshTerrainFloatShading *)wide.contents)->channels[1]==2049,@"Rounded integer code");
    values[0][1]=6;
    SCNGeometry *compact=MeshTerrainGeometry(vertices,colors,g.geometryElements,device);
    compact.materials=palette;
    panel.geometry=compact;
    ReviewRequire(compact && MeshPoolStaticIndices(@[panel],device),@"Terrain index pooling failed");
    for (SCNGeometry *view in @[panel.geometry,panel.geometry.levelsOfDetail.firstObject.geometry]) {
        SCNGeometrySource *p=[view geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        SCNGeometrySource *uv=[view geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
        SCNGeometrySource *c=[view geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        SCNGeometrySource *n=[view geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        id<MTLBuffer> buffer=MeshAttributeBuffer(view,c);
        ReviewRequire(p.data==uv.data && p.data.length==12*sizeof(MeshPickableVertex) &&
                      buffer && buffer==MeshAttributeBuffer(view,n) && buffer.length==12*sizeof(MeshTerrainShading),
                      @"Duplicated terrain data");
        const MeshTerrainShading *shade=buffer.contents;
        const MeshPickableVertex *positions=p.data.bytes;
        const float *raw=vertices.bytes;
        for (int i=0;i<12;i++) {
            ReviewRequire(!memcmp(positions[i].xyz,raw+8*i,12) && !memcmp(positions[i].uv,raw+8*i+6,8) &&
                          shade[i].normal[2]==127,@"Terrain vertex changed");
            for (int j=0;j<4;j++) ReviewRequire((float)shade[i].channels[j]==values[i][j],@"Terrain code changed");
        }
    }
}

static void CheckSurfaceTable(id<MTLDevice> device) {
    ReviewRequire(!MeshSurfaceLibrary(nil),@"Unexpected shader without a device");
    NSURL *bin=NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager fileExistsAtPath:[bin URLByAppendingPathComponent:@"shaders/MeshSurface.metallib"].path]) return;
    id<MTLLibrary> library=MeshSurfaceLibrary(device);
    ReviewRequire(library!=nil,@"Cannot open compiled surface functions");
    MeshSurfacePalette *page=[[MeshSurfacePalette alloc] initWithLibrary:library];
    ReviewRequire([page reserveRows:0]==NSNotFound && [page reserveRows:2]==0 &&
                  [page reserveRows:MeshSurfaceCapacity]==NSNotFound &&
                  [page reserveRows:MeshSurfaceCapacity-2]==2 && [page reserveRows:1]==NSNotFound,
                  @"Row allocation crossed a page boundary");
    MeshSurfaceRecord row={{1,1,1,1},{0,0,0,1}};
    [page setRows:&row range:NSMakeRange(MeshSurfaceCapacity-1,1)];
    ReviewRequire(page.material.program.opaque && page.material.writesToDepthBuffer &&
                  page.material.blendMode==SCNBlendModeReplace,@"Incorrect opaque surface state");
}

int main(void) { @autoreleasepool {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"Native Metal required");
    NSArray *palette=@[SCNMaterial.material,SCNMaterial.material,SCNMaterial.material,SCNMaterial.material];
    CheckTerrain(device,palette);
    CheckCompactSources(device,palette);
    CheckSurfaceTable(device);
    SCNNode *original=Panel(palette),*packed=Panel(palette);
    SCNGeometry *untouched=packed.geometry;
    ReviewRequire(!MeshPoolStaticIndices(@[packed],nil) && untouched==packed.geometry,@"Nil-device fallback changed geometry");
    @autoreleasepool {
        ReviewRequire(MeshPoolStaticIndices(@[packed],device),@"Eligible groups were not pooled");
    }
    SCNGeometry *g=packed.geometry;
    SCNLevelOfDetail *level=g.levelsOfDetail.firstObject;
    ReviewRequire(g.levelsOfDetail.count==1 && level.worldSpaceDistance==0,
                  @"Distance zero must select the pooled indices instead of uploading the CPU query elements");
    SCNGeometry *draw=level.geometry;
    ReviewRequire(draw && draw.geometryElements.count==4 && g.geometryElements.count==4,@"Lost material groups");
    SCNNode *other=Panel(palette);
    SCNGeometry *before=other.geometry;
    ReviewRequire(!MeshPoolStaticIndices(@[other,packed],device) && before==other.geometry &&
                  packed.geometry==g,@"Existing LOD must reject the entire batch");
    for (NSUInteger i=0;i<4;i++) {
        SCNGeometryElement *e=g.geometryElements[i];
        ReviewRequire(e.bytesPerIndex==2 && [e.data isEqual:original.geometry.geometryElements[i].data] &&
                      draw.geometryElements[i].bytesPerIndex==2 && draw.geometryElements[i].primitiveCount==1 &&
                      draw.materials[i]==palette[i] && g.materials[i]==palette[i],@"Index data or material changed");
    }
    SCNRenderer *ref=Prepare(device,original),*test=Prepare(device,packed);
    NSDictionary *options=@{SCNHitTestBackFaceCullingKey:@NO,SCNHitTestBoundingBoxOnlyKey:@NO,
                            SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest)};
    for (NSUInteger i=0;i<4;i++) {
        SCNVector3 a=SCNVector3Make(2*i+.25f,.25f,1),b=SCNVector3Make(a.x,a.y,-1);
        SCNHitTestResult *x=[ref.scene.rootNode hitTestWithSegmentFromPoint:a toPoint:b options:options].firstObject;
        SCNHitTestResult *y=[test.scene.rootNode hitTestWithSegmentFromPoint:a toPoint:b options:options].firstObject;
        ReviewRequire(x && y && x.geometryIndex==i && y.geometryIndex==i && x.faceIndex==y.faceIndex,@"Wrong material hit");
        CGPoint u=[x textureCoordinatesWithMappingChannel:0],v=[y textureCoordinatesWithMappingChannel:0];
        ReviewRequire(fabs(u.x-v.x)<.00001 && fabs(u.y-v.y)<.00001,@"Hit UV changed");
    }
    puts("PASS static shared indices, fallback, material and native UV queries");
    return 0;
}}
