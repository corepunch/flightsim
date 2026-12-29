// Native shared Mesh adapter regression: actual cooked City data and exact
// semantic triangles, not a draw-count approximation or a GPU screenshot.
#import "../src/City.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"
#import "../../mesh/MeshBuildingVertex.h"
#import <Metal/Metal.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static uint64_t Hash(uint64_t h,const void *bytes,NSUInteger n){const uint8_t *p=bytes;for(NSUInteger i=0;i<n;++i)h=(h^p[i])*UINT64_C(1099511628211);return h;}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof(n));}
static LCCityMap *Open(NSURL *map,NSURL *data){NSError *e=nil;NSData *layout=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"] options:0 error:&e];CHECK(layout&&!e);LCCityMap *city=[LCCityMap open:map roots:@[data] layout:layout error:&e];if(!city)fprintf(stderr,"%s\n",e.description.UTF8String);CHECK(city&&!e);return city;}

static uint64_t GroupDigest(LCMesh *mesh,LCMeshGroup *group){
    const uint32_t *ids=group.indices.bytes;const uint8_t *v=mesh.vertices.bytes,*c=mesh.colors.bytes;NSUInteger count=mesh.vertices.length/LCMeshStride;
    CHECK(mesh.vertices.length%LCMeshStride==0&&mesh.colors.length==count*4*sizeof(float)&&group.indices.length%12==0);
    uint64_t h=Value(Value(UINT64_C(14695981039346656037),group.slot),group.indices.length/4);
    for(NSUInteger i=0;i<group.indices.length/4;++i){CHECK(ids[i]<count);h=Hash(Hash(h,v+ids[i]*LCMeshStride,LCMeshStride),c+ids[i]*4*sizeof(float),4*sizeof(float));}
    return h;
}
typedef struct {uint64_t raw,scene,triangles,vertices,digest;NSUInteger meshes,groups,compact,wide;} Audit;
static void AuditMesh(LCMesh *mesh,NSArray<SCNMaterial *> *palette,BOOL compact,Audit *a){
    if(!mesh||!mesh.groups.count)return;NSUInteger vertexCount=mesh.vertices.length/LCMeshStride;CHECK(vertexCount&&mesh.colors.length==vertexCount*16);
    SCNNode *n=LCSceneMeshNode(mesh,palette);SCNGeometry *g=n.geometry;CHECK(g&&g.geometryElementCount==mesh.groups.count);
    NSArray *sem=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor];
    for(NSInteger i=0;i<4;i++){SCNGeometrySource *s=[g geometrySourcesForSemantic:sem[i]].firstObject;CHECK(s.vectorCount==vertexCount&&s.dataStride==(i==3?16:LCMeshStride)&&s.dataOffset==(i==3?0:12*i)&&s.componentsPerVector==(i==2?2:i==3?4:3)&&[s.data isEqual:i==3?mesh.colors:mesh.vertices]);}
    LCPreparedSceneMesh *prepared=[[LCPreparedSceneMesh alloc] initWithMesh:mesh];
    CHECK(prepared.attributeBytes==mesh.vertices.length+mesh.colors.length);
    CHECK(prepared.storedAttributeBytes<=prepared.attributeBytes && prepared.storedIndexBytes<=prepared.indexBytes);
    SCNGeometry *streamed=[prepared nodeWithPalette:palette].geometry;
    CHECK(streamed && streamed.geometryElementCount==g.geometryElementCount && [streamed.materials isEqual:g.materials]);
    for(NSString *semantic in sem) {
        SCNGeometrySource *actual=[streamed geometrySourcesForSemantic:semantic].firstObject;
        SCNGeometrySource *expected=[g geometrySourcesForSemantic:semantic].firstObject;
        CHECK([actual.data isEqual:expected.data] && actual.vectorCount==expected.vectorCount &&
              actual.dataOffset==expected.dataOffset && actual.dataStride==expected.dataStride);
    }
    NSUInteger preparedBytes=0, sourceBytes=0;
    a->meshes++;a->vertices+=vertexCount;
    for(NSUInteger j=0;j<mesh.groups.count;++j){LCMeshGroup *group=mesh.groups[j];SCNGeometryElement *e=g.geometryElements[j];NSUInteger count=group.indices.length/4;CHECK(g.materials[j]==palette[group.slot]&&e.primitiveCount*3==count);
        NSUInteger width=compact?2:4;
        const uint32_t *ids=group.indices.bytes;
        for(NSUInteger i=0;i<count;++i)if(ids[i]>UINT16_MAX)width=4;
        CHECK(e.bytesPerIndex==width);a->groups++;if(width==2)a->compact++;else a->wide++;
        SCNGeometryElement *preparedElement=streamed.geometryElements[j];
        CHECK(preparedElement.bytesPerIndex==e.bytesPerIndex && preparedElement.primitiveCount==e.primitiveCount &&
              [preparedElement.data isEqual:e.data]);
        preparedBytes+=preparedElement.data.length;
        sourceBytes+=group.indices.length;
        a->raw+=group.indices.length;a->scene+=e.data.length;a->triangles+=e.primitiveCount;
        for(NSUInteger i=0;i<count;++i){uint32_t value=UINT32_MAX;CHECK(MeshReadIndex(e,i,&value)&&value==ids[i]);}
        a->digest=Value(a->digest,GroupDigest(mesh,group));
    }
    CHECK(preparedBytes==prepared.indexBytes && sourceBytes-preparedBytes==prepared.indexBytesSaved);
}
static void AuditPrint(const char *scope,Audit a){printf("%s meshes=%lu groups=%lu compact=%lu wide=%lu vertices=%llu triangles=%llu raw-index=%llu SCN-index=%llu semantic-digest=%016llx\n",scope,(unsigned long)a.meshes,(unsigned long)a.groups,(unsigned long)a.compact,(unsigned long)a.wide,a.vertices,a.triangles,a.raw,a.scene,a.digest);}
// A raw Metal source may draw correctly and still be invisible to the CPU
// hit tester. Probe the centre of a large real building triangle, away from
// seams, in two prepared scenes. No framebuffer or screenshot is needed.
static void AuditBuildingHit(SCNNode *a, SCNNode *b, id<MTLDevice> device) {
    SCNGeometrySource *positions=[a.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    NSData *vertices=positions.data;
    simd_float3 center={0},normal={0};
    float best=0;
    for (SCNGeometryElement *e in a.geometry.geometryElements) {
        for (NSInteger i=0;i<e.primitiveCount;i++) {
            simd_float3 p[3];
            for (int j=0;j<3;j++) {
                uint32_t index;
                CHECK(MeshReadIndex(e,3*i+j,&index) && index<positions.vectorCount);
                const float *v=(const float *)((const uint8_t *)vertices.bytes+positions.dataOffset+index*positions.dataStride);
                p[j]=(simd_float3){v[0],v[1],v[2]};
            }
            simd_float3 n=simd_cross(p[1]-p[0],p[2]-p[0]);
            float size=simd_length_squared(n);
            if (size>best) {
                best=size;
                center=(p[0]+p[1]+p[2])/3.f;
                normal=simd_normalize(n);
            }
        }
    }
    CHECK(best>0);
    SCNVector3 from=SCNVector3FromFloat3(center+.02f*normal),to=SCNVector3FromFloat3(center-.02f*normal);
    NSDictionary *options=@{SCNHitTestBackFaceCullingKey:@NO,SCNHitTestBoundingBoxOnlyKey:@NO,
                             SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest)};
    SCNRenderer *renderers[2];
    SCNHitTestResult *hits[2];
    for (int i=0;i<2;i++) {
        renderers[i]=[SCNRenderer rendererWithDevice:device options:nil];
        SCNRenderer *renderer=renderers[i];
        renderer.scene=[SCNScene scene];
        // Isolate the part from neighboring meshes and coincident decals.
        [renderer.scene.rootNode addChildNode:[(i ? b : a) clone]];
        CHECK([renderer prepareObject:renderer.scene shouldAbortBlock:nil]);
        hits[i]=[renderer.scene.rootNode hitTestWithSegmentFromPoint:from toPoint:to options:options].firstObject;
        CHECK(hits[i]);
    }
    CHECK(hits[0].geometryIndex==hits[1].geometryIndex && hits[0].faceIndex==hits[1].faceIndex);
    CHECK(simd_distance(SCNVector3ToFloat3(hits[0].worldCoordinates),SCNVector3ToFloat3(hits[1].worldCoordinates))<.004f);
    CGPoint u=[hits[0] textureCoordinatesWithMappingChannel:0],v=[hits[1] textureCoordinatesWithMappingChannel:0];
    CHECK(fabs(u.x-v.x)<.005 && fabs(u.y-v.y)<.005);
}

// Exercise the real cell installer (including the split shell), separately
// from the float/CPU adapter used for picking and reference checks.
static NSUInteger AuditBuildingStreams(LCBuildingStreams *streams,LCBuildingOutput *output,NSArray *palette,
                                       id<MTLDevice> pickDevice) {
    SCNNode *reference=[SCNNode node],*candidate=[SCNNode node];
    LCSceneInstallBuilding(output,reference,palette);
    [streams install:output root:candidate palette:palette];
    CHECK(reference.childNodes.count==candidate.childNodes.count);
    id<MTLBuffer> cell=nil;
    NSUInteger used=0;
    BOOL picked=NO;
    for (NSUInteger i=0;i<reference.childNodes.count;i++) {
        SCNNode *a=reference.childNodes[i],*b=candidate.childNodes[i];
        CHECK([a.name isEqual:b.name] && a.castsShadow==b.castsShadow && a.renderingOrder==b.renderingOrder);
        SCNGeometry *g=b.geometry;
        CHECK(a.geometry.geometryElementCount==g.geometryElementCount);
        for (NSInteger j=0;j<g.geometryElementCount;j++) {
            SCNGeometryElement *e=[g geometryElementAtIndex:j],*f=[a.geometry geometryElementAtIndex:j];
            CHECK(e.bytesPerIndex==f.bytesPerIndex && [e.data isEqual:f.data]);
        }
        id<MTLBuffer> buffer=LCBuildingVertexBuffer(g);
        if (!buffer) {
            CHECK(SCNMatrix4EqualToMatrix4(a.transform,b.transform));
            CHECK(g.geometrySources.count==a.geometry.geometrySources.count);
            for (NSUInteger j=0;j<g.geometrySources.count;j++) {
                SCNGeometrySource *actual=g.geometrySources[j],*expected=a.geometry.geometrySources[j];
                CHECK([actual.semantic isEqual:expected.semantic] && [actual.data isEqual:expected.data]);
            }
            continue;
        }
        if (!cell) cell=buffer;
        CHECK(buffer==cell);
        if (pickDevice && !picked) {
            AuditBuildingHit(a,b,pickDevice);
            picked=YES;
        }
        SCNGeometrySource *pos=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        SCNGeometrySource *v=[a.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        SCNGeometrySource *c=[a.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        BOOL tiled=pos.dataStride==sizeof(MeshTiledBuildingVertex);
        CHECK(pos.vectorCount==v.vectorCount && (tiled || pos.dataStride==sizeof(MeshBuildingVertex)));
        CHECK([g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count==(tiled?2:1));
        CHECK(pos.dataOffset<=used);
        used=MAX(used,pos.dataOffset+pos.vectorCount*pos.dataStride);
        CHECK(used<=buffer.length);
        for (NSUInteger j=0;j<pos.vectorCount;j++) {
            const uint8_t *row=(const uint8_t *)buffer.contents+pos.dataOffset+j*pos.dataStride;
            const MeshBuildingVertex *packed=(const MeshBuildingVertex *)row;
            const float *src=(const float *)((const uint8_t *)v.data.bytes+v.dataOffset+j*v.dataStride);
            CHECK(!memcmp(packed->color,(const uint8_t *)c.data.bytes+c.dataOffset+j*c.dataStride,16));
            for (int k=0;k<3;k++) {
                float x=b.simdPosition[k]+b.simdScale[k]*(packed->xyz[k]/32767.f);
                CHECK(fabsf(x-src[k])<.0021f && fabsf(packed->normal[k]/127.f-src[k+3])<.004f);
            }
            for (int k=0;k<2;k++) {
                float base=tiled ? ((const MeshTiledBuildingVertex *)row)->tile[k] : 0;
                float uv=base+packed->uv[k]/65535.f;
                CHECK(floorf(uv)==floorf(src[6+k]) && fabsf(uv-src[6+k])<=.000016f);
            }
        }
    }
    CHECK(used==cell.length);
    if (cell && pickDevice) CHECK(picked);
    return cell.length;
}

static void AuditCity(LCCityMap *city,NSInteger key,BOOL compact){
    NSMutableArray *palette=[NSMutableArray array];for(NSInteger i=0;i<LCMeshMaterialCount();++i)[palette addObject:SCNMaterial.material];
    Audit terrain={.digest=UINT64_C(14695981039346656037)},building={.digest=UINT64_C(14695981039346656037)};
    for(NSInteger k=0;k<LCSurveyGridCount(city.grid);++k)@autoreleasepool{NSError *e=nil;LCMesh *base=[city terrainMesh:k detail:NO error:&e];CHECK(base&&!e);AuditMesh(base,palette,compact,&terrain);LCMesh *detail=[city terrainMesh:k detail:YES error:&e];CHECK(!e);AuditMesh(detail,palette,compact,&terrain);}
    NSArray *plans=[city.architecture residentPlansForKey:key error:NULL];CHECK(plans.count);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    BOOL qualify=[NSProcessInfo.processInfo.environment[@"CITY_PACKED_BUILDINGS"] boolValue];
    if (qualify) CHECK(device);
    LCBuildingStreams *streams=[[LCBuildingStreams alloc] initWithDevice:device];
    streams.didFallback=^(int part,const char *reason) {
        printf("Building part %d kept float attributes (%s)\n",part,reason);
    };
    NSUInteger packedBytes=0;
    for(NSInteger level=LCBuildingDetailSkyline;level<=LCBuildingDetailClose;++level) @autoreleasepool {
        NSMutableArray *levels=[NSMutableArray array];
        for(NSUInteger i=0;i<plans.count;++i)[levels addObject:@(level)];
        LCBuildingOutput *o=LCBuildingGenerate(plans,levels,nil,city.garages);
        AuditMesh(o.shell,palette,compact,&building);
        AuditMesh(o.upper,palette,compact,&building);
        AuditMesh(o.street,palette,compact,&building);
        AuditMesh(o.balconies,palette,compact,&building);
        if (streams) {
            NSUInteger bytes=AuditBuildingStreams(streams,o,palette,qualify ? device : nil);
            printf("Building LOD %ld: %lu packed bytes\n",(long)level,(unsigned long)bytes);
            packedBytes+=bytes;
        }
    }
    if (device) {
        CHECK(packedBytes>0);
        printf("Metal building streams: %lu packed bytes across eligible LODs\n",(unsigned long)packedBytes);
    }
    AuditPrint("all real terrain base/detail",terrain);AuditPrint("dense actual owner all 3 building LODs",building);CHECK(terrain.groups&&building.groups);printf("PASS exact float adapter attributes, palette and decoded indices.\n");
}

static void CheckBuildingCorners(void) {
    LCMeshBatch *batch=[LCMeshBatch new];
    for (int face=0;face<3;face++) {
        for (int i=0;i<3;i++) {
            simd_float3 p={i==1,i==2,0}, n={0,0,1};
            simd_float2 uv={p.x,p.y};
            if (face==2 && i==0) n.z=-1;
            if (face==2 && i==1) uv.x=5;
            [batch vertex:p normal:n uv:uv color:(simd_float4){.25f,4,.5f,1}];
        }
        [batch triangle:face%2];
    }
    [batch setColorW:0 atVertex:8];
    LCMesh *before=batch.mesh;
    [batch mergeMatchingVertices];
    LCMesh *after=batch.mesh;
    CHECK(before.vertices.length==9*LCMeshStride && after.vertices.length==6*LCMeshStride);
    CHECK(before.groups.count==2 && after.groups.count==2);
    for (NSUInteger i=0;i<2;++i)
        CHECK(GroupDigest(before,before.groups[i])==GroupDigest(after,after.groups[i]));
    [batch mergeMatchingVertices];
    CHECK(batch.vertexCount==6);
}

static void CheckReferencedVertexCompaction(void) {
    LCMeshBatch *batch=[LCMeshBatch new];
    vector_float3 positions[]={{90,0,0},{1,0,0},{2,0,0},{1,0,0},{3,0,0},{80,0,0}};
    for (NSUInteger i=0;i<6;++i)
        [batch vertex:positions[i] normal:(vector_float3){0,1,0} uv:(vector_float2){positions[i].x,0}
                color:(vector_float4){.25f,1,.5f,1}];
    [batch triangle:0 a:1 b:2 c:3];
    [batch triangle:1 a:2 b:4 c:1];
    LCMesh *before=batch.mesh;
    [batch mergeMatchingVertices];
    LCMesh *after=batch.mesh;
    CHECK(batch.vertexCount==3 && after.groups.count==2);
    CHECK(GroupDigest(before,before.groups[0])==GroupDigest(after,after.groups[0]));
    CHECK(GroupDigest(before,before.groups[1])==GroupDigest(after,after.groups[1]));
    const uint32_t *a=after.groups[0].indices.bytes,*b=after.groups[1].indices.bytes;
    CHECK(a[0]==0 && a[1]==1 && a[2]==0);
    CHECK(b[0]==1 && b[1]==2 && b[2]==0);
    [batch mergeMatchingVertices];
    LCMesh *again=batch.mesh;
    CHECK(batch.vertexCount==3 && [again.groups[0].indices isEqual:after.groups[0].indices] &&
          [again.groups[1].indices isEqual:after.groups[1].indices]);

    LCMeshBatch *single=[LCMeshBatch new];
    [single vertex:(vector_float3){4,0,0} normal:(vector_float3){0,1,0}
                uv:(vector_float2){0,0} color:(vector_float4){1,1,1,1}];
    [single mergeMatchingVertices];
    CHECK(single.vertexCount==0 && single.mesh==nil);
}

static void CheckColorSnapshot(void) {
    LCMeshBatch *batch=[LCMeshBatch new];
    for (int i=0;i<3;i++)
        [batch vertex:(simd_float3){i,0,0} normal:(simd_float3){0,1,0}
                   uv:(simd_float2){i,0} color:(simd_float4){.25f,4,.5f,1}];
    [batch triangle:0];
    LCMesh *before=batch.mesh;
    [batch setColorW:0 atVertex:1];
    [batch setColorW:0 atVertex:1];
    LCMesh *after=batch.mesh;
    CHECK([before.vertices isEqual:after.vertices] && [before.groups[0].indices isEqual:after.groups[0].indices]);
    const simd_float4 *a=before.colors.bytes,*b=after.colors.bytes;
    for (int i=0;i<3;i++) {
        CHECK(a[i].w==1 && b[i].w==(i==1?0:1));
        CHECK(simd_all(a[i].xyz==b[i].xyz) && b[i].y==4);
    }
}

static void CheckConsumingFinish(void) {
    LCMesh *finished=nil,*snapshot=nil;
    @autoreleasepool {
        LCMeshBatch *batch=[LCMeshBatch new];
        for(int i=0;i<6;i++)
            [batch vertex:(simd_float3){i,0,0} normal:(simd_float3){0,1,0}
                       uv:(simd_float2){i,0} color:(simd_float4){.2f,2,.4f,1}];
        [batch triangle:7 a:0 b:1 c:2];
        [batch triangle:2 a:3 b:4 c:5];
        snapshot=batch.mesh;
        finished=[batch finishMesh];
        CHECK(finished && batch.vertexCount==0 && batch.mesh==nil);
        CHECK(finished.groups.count==2 && finished.groups[0].slot==2 && finished.groups[1].slot==7);
        CHECK([finished.vertices isEqual:snapshot.vertices] && [finished.colors isEqual:snapshot.colors]);
        CHECK([finished.groups[0].indices isEqual:snapshot.groups[0].indices] &&
              [finished.groups[1].indices isEqual:snapshot.groups[1].indices]);

        // finishMesh resets the batch; subsequent writes must not alter either
        // the consumed immutable mesh or a prior explicit snapshot.
        [batch vertex:(simd_float3){99,0,0} normal:(simd_float3){0,1,0}
                   uv:(simd_float2){0,0} color:(simd_float4){9,9,9,0}];
        CHECK(batch.vertexCount==1 && finished.vertices.length==6*LCMeshStride);
        CHECK([finished.vertices isEqual:snapshot.vertices]);
        CHECK(((const simd_float4 *)finished.colors.bytes)[0].x==.2f);
    }
    CHECK(finished.vertices.length==6*LCMeshStride && finished.groups.count==2);
    CHECK(((const float *)finished.vertices.bytes)[0]==0 &&
          ((const simd_float4 *)finished.colors.bytes)[0].x==.2f &&
          ((const uint32_t *)finished.groups[0].indices.bytes)[0]==3);
    LCMeshBatch *empty=[LCMeshBatch new];
    CHECK(empty.finishMesh==nil && empty.vertexCount==0);
    printf("PASS consuming mesh finish ownership, ordering, snapshot and reuse.\n");
}

// Exercise wide and invalid indices without an artificially large city building.
static void WideBoundary(void){@autoreleasepool{
    const NSUInteger count=65537;NSMutableData *v=[NSMutableData dataWithLength:count*LCMeshStride],*c=[NSMutableData dataWithLength:count*16];
    uint32_t ids[]={0,65535,65536};NSData *indices=[NSData dataWithBytes:ids length:sizeof(ids)];NSArray *palette=@[SCNMaterial.material];
    LCMeshGroup *group=[[LCMeshGroup alloc]initWithSlot:0 indices:indices];LCMesh *mesh=[[LCMesh alloc]initWithVertices:v colors:c groups:@[group]];Audit a={.digest=UINT64_C(14695981039346656037)};AuditMesh(mesh,palette,YES,&a);CHECK(a.wide==1&&a.compact==0&&a.scene==12);
    // Force both index widths past the worker compression threshold.
    NSMutableData *large=[NSMutableData data];
    for(int i=0;i<1024;i++) [large appendBytes:ids length:sizeof(ids)];
    for(int wide=1;wide>=0;--wide) {
        LCMeshGroup *repeated=[[LCMeshGroup alloc]initWithSlot:0 indices:large.copy];
        LCMesh *source=[[LCMesh alloc]initWithVertices:v colors:c groups:@[repeated]];
        LCPreparedSceneMesh *prepared=[[LCPreparedSceneMesh alloc]initWithMesh:source];
        CHECK(prepared.storedIndexBytes<prepared.indexBytes);
        CHECK(prepared.indexBytes==(wide?large.length:large.length/2));
        AuditMesh(source,palette,YES,&a);
        for(NSUInteger i=2;i<large.length/sizeof(uint32_t);i+=3) ((uint32_t *)large.mutableBytes)[i]=1;
    }
    uint32_t invalid[]={0,1,65537};LCMeshGroup *bad=[[LCMeshGroup alloc]initWithSlot:0 indices:[NSData dataWithBytes:invalid length:sizeof(invalid)]];BOOL rejected=NO;
    @try{LCSceneMeshNode([[LCMesh alloc]initWithVertices:v colors:c groups:@[bad]],palette);}@catch(NSException *e){rejected=[e.name isEqual:NSInternalInconsistencyException];}
    CHECK(rejected);printf("PASS uint32 boundary and out-of-range index rejection.\n");
}}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==4||argc==5);setvbuf(stdout,NULL,_IONBF,0);NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*data=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];NSInteger key=atoi(argv[3]);LCCityMap *city=Open(map,data);CHECK(key>=0&&key<LCSurveyGridCount(city.grid));BOOL compact=argc==4||strcmp(argv[4],"legacy");AuditCity(city,key,compact);if(compact){CheckBuildingCorners();CheckReferencedVertexCompaction();CheckColorSnapshot();CheckConsumingFinish();WideBoundary();}return 0;
}}
