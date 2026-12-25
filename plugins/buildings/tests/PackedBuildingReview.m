// Real cooked building geometry and native Metal sources, with the old exact
// mesh/index/palette review left intact. No image fixture substitutes for the
// actual neutral mesh data: decode each installed row and check the same
// indices, materials, node semantics, view-space bounds and shadow flags.
#import "../src/LCBuilding.h"
#import "../scene-kit/LCScenePackedMesh.h"
#import "../../city/src/City.h"
#import "../../mesh/Mesh.h"
#define CHECK(...) do{if(!(__VA_ARGS__)){fprintf(stderr,"FAIL %d %s\n",__LINE__,#__VA_ARGS__);exit(1);}}while(0)

static LCSceneStaticVertexFlags Policy(NSInteger slot,SCNMaterial *m,BOOL balcony) {
    BOOL coded=!balcony&&(slot==LCMeshFacadeWindow||slot==LCMeshReflectiveGlass||slot==LCMeshStreetWindow||LCMeshIsFittedWindow(slot));
    return LCSceneStaticNeedsNormals|(coded?0:LCSceneStaticUnitColor|LCSceneStaticUnitUV);
}
static LCMesh *Source(LCBuildingOutput *o,NSString *name) {
    if ([name isEqual:@"shell"]||[name isEqual:@"street-art"]) return o.shell;
    if ([name isEqual:@"features"]) return o.upper;
    if ([name isEqual:@"street"]) return o.street;
    if ([name isEqual:@"balconies"]) return o.balconies;
    return nil;
}
static void ExactMaterialGroups(SCNGeometry *a,SCNGeometry *b){
    CHECK(a.geometryElementCount==b.geometryElementCount&&a.materials.count==b.materials.count);
    for (NSInteger i=0;i<a.geometryElementCount;i++) {
        CHECK(a.materials[i]==b.materials[i]);SCNGeometryElement *x=a.geometryElements[i],*y=b.geometryElements[i];
        CHECK(x.primitiveCount==y.primitiveCount&&x.bytesPerIndex==y.bytesPerIndex&&[x.data isEqual:y.data]);
    }
}
static void Compare(LCBuildingOutput *o,SCNNode *a,SCNNode *b,uint64_t *raw,uint64_t *packed,NSUInteger *count,NSMutableSet *seen){
    CHECK(a.childNodes.count==b.childNodes.count);
    for(NSUInteger i=0;i<a.childNodes.count;i++)@autoreleasepool{
        SCNNode *x=a.childNodes[i],*y=b.childNodes[i];CHECK([x.name isEqual:y.name]&&x.renderingOrder==y.renderingOrder&&x.castsShadow==y.castsShadow&&x.childNodes.count==y.childNodes.count);
        ExactMaterialGroups(x.geometry,y.geometry);LCMesh *m=Source(o,x.name);CHECK(m);
        NSUInteger n=m.vertices.length/LCMeshStride;CHECK(n&&m.colors.length==n*16);
        const float *v=m.vertices.bytes,*rgba=m.colors.bytes;
        LCVertexLayout l;BOOL native=LCScenePackedVertexLayout(y.geometry,&l);NSData *shared=nil;
        if(native){
            CHECK(l.count==n&&l.stride<48);shared=[y.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.data;
            CHECK(shared.length==l.stride*n);
            for(SCNGeometrySource *s in y.geometry.geometrySources)CHECK(s.data.bytes==shared.bytes&&s.data.length==shared.length);
            // Shell and transparent art own the same source, not a second buffer.
            NSValue *key=[NSValue valueWithPointer:shared.bytes];if(![seen containsObject:key]){[seen addObject:key];*raw+=n*48;*packed+=shared.length;(*count)++;}
        }else{simd_float4x4 xp=x.simdTransform,yp=y.simdTransform;CHECK(!memcmp(&xp,&yp,sizeof(xp)));}
        for(NSUInteger row=0;row<n;row++)@autoreleasepool{
            float p[8],c[4],original[8],originalColor[4];CHECK(LCSceneReadMeshVertex(x.geometry,row,original,originalColor)&&LCSceneReadMeshVertex(y.geometry,row,p,c));
            CHECK(memcmp(original,v+8*row,32)==0&&memcmp(originalColor,rgba+4*row,16)==0);
            if(!native){CHECK(memcmp(p,original,32)==0&&memcmp(c,originalColor,16)==0);continue;}
            for(int j=0;j<3;j++)CHECK(fabsf(p[j]-original[j])<=l.positionError+1e-6f);
            simd_float3 na={original[3],original[4],original[5]},nb={p[3],p[4],p[5]};
            if(simd_length(na)>0&&simd_length(nb)>0){float angle=acosf(fminf(1,fmaxf(-1,simd_dot(na,nb)/(simd_length(na)*simd_length(nb)))));CHECK(angle<=l.normalError+.0007f);}
            for(int j=0;j<4;j++){CHECK(fabsf(c[j]-originalColor[j])<=l.colorError+1e-6f);CHECK((c[j]==0)==(originalColor[j]==0));CHECK(floorf(c[j])==floorf(originalColor[j]));}
            for(int j=0;j<2;j++){CHECK(fabsf(p[6+j]-original[6+j])<=l.uvError+1e-6f);CHECK(floorf(p[6+j])==floorf(original[6+j]));}
            if(l.position.encoding==LCVertexUNorm16){
                // Decode exactly what the GPU vertex fetch plus leaf uniform
                // transform presents, independent of the test-only helper.
                uint16_t q[3];memcpy(q,(const uint8_t *)shared.bytes+row*l.stride+l.position.offset,sizeof(q));
                simd_float3 local={(float)q[0]/65535.f,(float)q[1]/65535.f,(float)q[2]/65535.f};
                simd_float3 world=[y simdConvertPosition:local toNode:b];CHECK(simd_distance(world,(simd_float3){p[0],p[1],p[2]})<.00025f);
            }
        }
        SCNVector3 low,high;CHECK([y.geometry getBoundingBoxMin:&low max:&high]);
        if(native){simd_float3 minimum=[y simdConvertPosition:SCNVector3ToFloat3(low) toNode:b],maximum=[y simdConvertPosition:SCNVector3ToFloat3(high) toNode:b];CHECK(simd_all(minimum<=l.low+.00025f)&&simd_all(maximum>=l.high-.00025f));}
    }
}
// SceneKit's native triangle hit query (used by the facade inspection tool)
// must still interpret the explicit normalized buffer and leaf transform.
static void HitProbe(id<MTLDevice> device){@autoreleasepool{
    LCMeshBatch *batch=[LCMeshBatch new];simd_float3 p[]={ {-50.25f,2,-20.3f},{-49.25f,2,-20.3f},{-49.25f,3,-20.3f},{-50.25f,3,-20.3f} };
    for(int i=0;i<4;i++)[batch vertex:p[i] normal:(simd_float3){0,0,1} uv:(simd_float2){i==1||i==2,i>=2} light:1];[batch quad:0];LCMesh *mesh=batch.mesh;SCNMaterial *m=SCNMaterial.material;
    SCNNode *old=LCSceneMeshNode(mesh,@[m]);LCVertexLayout l;NSArray *sources=LCScenePackedSources(mesh,device,LCSceneStaticNeedsNormals|LCSceneStaticUnitColor|LCSceneStaticUnitUV,&l);CHECK(sources&&l.position.encoding==LCVertexUNorm16);
    SCNGeometry *g=[SCNGeometry geometryWithSources:sources elements:@[MeshCompactTriangleElement(mesh.groups.firstObject.indices,4)]];g.materials=@[m];SCNNode *packed=[SCNNode nodeWithGeometry:g];LCSceneBindPackedBounds(packed,&l);
    SCNScene *a=SCNScene.scene,*b=SCNScene.scene;[a.rootNode addChildNode:old];[b.rootNode addChildNode:packed];
    SCNVector3 from=SCNVector3Make(-49.75,2.5,-18.3),to=SCNVector3Make(-49.75,2.5,-22.3);
    // Native SceneKit ray queries use the prepared presentation geometry.
    // Render each actual scene once rather than testing an unprepared node.
    for(SCNScene *scene in @[a,b])@autoreleasepool{
        SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.zNear=.01;cam.camera.zFar=100;cam.position=from;[scene.rootNode addChildNode:cam];[cam lookAt:to];
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=cam;
        [SCNTransaction flush];CHECK([renderer snapshotAtTime:0 withSize:CGSizeMake(64,64) antialiasingMode:SCNAntialiasingModeNone]);[SCNTransaction flush];
    }
    NSDictionary *options=@{SCNHitTestBackFaceCullingKey:@NO,SCNHitTestBoundingBoxOnlyKey:@NO,SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest)};
    NSArray<SCNHitTestResult *> *x=[a.rootNode hitTestWithSegmentFromPoint:from toPoint:to options:options],*y=[b.rootNode hitTestWithSegmentFromPoint:from toPoint:to options:options];
    fprintf(stderr,"native hit old=%lu packed=%lu oldZ=%.4f packedZ=%.4f\n",(unsigned long)x.count,(unsigned long)y.count,x.firstObject.worldCoordinates.z,y.firstObject.worldCoordinates.z);CHECK(x.count&&y.count&&simd_distance(SCNVector3ToFloat3(x.firstObject.worldCoordinates),SCNVector3ToFloat3(y.firstObject.worldCoordinates))<.002f);
}}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==4);id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);HitProbe(device);
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*data=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];NSInteger key=atoi(argv[3]);NSError *e=nil;
    NSData *layout=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"] options:0 error:&e];CHECK(layout&&!e);
    LCCityMap *city=[LCCityMap open:map roots:@[data] layout:layout error:&e];CHECK(city&&!e);
    NSArray *plans=[city.architecture residentPlansForKey:key error:&e];CHECK(plans.count&&!e);
    NSMutableArray *material=[NSMutableArray array];for(NSInteger i=0;i<LCMeshMaterialCount();i++){SCNMaterial *m=SCNMaterial.material;m.name=[NSString stringWithFormat:@"slot-%ld",(long)i];[material addObject:m];}
    uint64_t raw=0,packed=0;NSUInteger count=0;
    for(NSInteger level=LCBuildingDetailSkyline;level<=LCBuildingDetailClose;level++)@autoreleasepool{
        LCBuildingOutput *o=LCBuildingGenerateAtDetail(plans,level);SCNNode *a=SCNNode.node,*b=SCNNode.node;
        LCSceneInstallBuilding(o,a,material);LCSceneInstallStaticBuilding(o,b,material,device,^LCSceneStaticVertexFlags(NSInteger slot,SCNMaterial *m,BOOL balcony){return Policy(slot,m,balcony);});
        Compare(o,a,b,&raw,&packed,&count,[NSMutableSet set]);
    }
    CHECK(count&&packed<raw);printf("PASS real owner %ld, all 3 detail levels: %lu distinct packed sources, raw=%llu packed=%llu bytes; identical groups/indices/materials/decal ownership and bounded decoded semantics\n",(long)key,(unsigned long)count,raw,packed);return 0;
}}
