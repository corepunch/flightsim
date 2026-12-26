// Native shared Mesh adapter regression: actual cooked City data and exact
// semantic triangles, not a draw-count approximation or a GPU screenshot.
#import "../src/City.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"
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
        NSUInteger width=compact&&vertexCount<=65536?2:4;CHECK(e.bytesPerIndex==width);a->groups++;if(width==2)a->compact++;else a->wide++;
        SCNGeometryElement *preparedElement=streamed.geometryElements[j];
        CHECK(preparedElement.bytesPerIndex==e.bytesPerIndex && preparedElement.primitiveCount==e.primitiveCount &&
              [preparedElement.data isEqual:e.data]);
        preparedBytes+=preparedElement.data.length;
        sourceBytes+=group.indices.length;
        a->raw+=group.indices.length;a->scene+=e.data.length;a->triangles+=e.primitiveCount;const uint32_t *ids=group.indices.bytes;
        for(NSUInteger i=0;i<count;++i){uint32_t value=UINT32_MAX;CHECK(MeshReadIndex(e,i,&value)&&value==ids[i]);}
        a->digest=Value(a->digest,GroupDigest(mesh,group));
    }
    CHECK(preparedBytes==prepared.indexBytes && sourceBytes-preparedBytes==prepared.indexBytesSaved);
}
static void AuditPrint(const char *scope,Audit a){printf("%s meshes=%lu groups=%lu compact=%lu wide=%lu vertices=%llu triangles=%llu raw-index=%llu SCN-index=%llu semantic-digest=%016llx\n",scope,(unsigned long)a.meshes,(unsigned long)a.groups,(unsigned long)a.compact,(unsigned long)a.wide,a.vertices,a.triangles,a.raw,a.scene,a.digest);}

static void PhotoMaterialResidency(void){
    SCNMaterial *facade=LCSceneTexture(@"photo_concrete.jpg",NO);
    NSURL *source=[LCBuildingTextureDirectory() URLByAppendingPathComponent:@"photo_concrete.jpg"];
    CHECK([facade.diffuse.contents isKindOfClass:NSURL.class]);
    CHECK([facade.diffuse.contents isEqual:source]&&[NSFileManager.defaultManager fileExistsAtPath:source.path]);
    CHECK(facade.diffuse.mipFilter==SCNFilterModeLinear&&facade.diffuse.maxAnisotropy==8);
    printf("PASS facade photo material keeps a valid file URL and defers raster decoding to SceneKit.\n");
}

static void AuditCity(LCCityMap *city,NSInteger key,BOOL compact){
    NSMutableArray *palette=[NSMutableArray array];for(NSInteger i=0;i<LCMeshMaterialCount();++i)[palette addObject:SCNMaterial.material];
    Audit terrain={.digest=UINT64_C(14695981039346656037)},building={.digest=UINT64_C(14695981039346656037)};
    for(NSInteger k=0;k<LCSurveyGridCount(city.grid);++k)@autoreleasepool{NSError *e=nil;LCMesh *base=[city terrainMesh:k detail:NO error:&e];CHECK(base&&!e);AuditMesh(base,palette,compact,&terrain);LCMesh *detail=[city terrainMesh:k detail:YES error:&e];CHECK(!e);AuditMesh(detail,palette,compact,&terrain);}
    NSArray *plans=[city.architecture residentPlansForKey:key error:NULL];CHECK(plans.count);
    for(NSInteger level=LCBuildingDetailSkyline;level<=LCBuildingDetailClose;++level)@autoreleasepool{NSMutableArray *levels=[NSMutableArray array];for(NSUInteger i=0;i<plans.count;++i)[levels addObject:@(level)];LCBuildingOutput *o=LCBuildingGenerate(plans,levels,nil,city.garages);AuditMesh(o.shell,palette,compact,&building);AuditMesh(o.upper,palette,compact,&building);AuditMesh(o.street,palette,compact,&building);AuditMesh(o.balconies,palette,compact,&building);}
    AuditPrint("all real terrain base/detail",terrain);AuditPrint("dense actual owner all 3 building LODs",building);CHECK(terrain.groups&&building.groups);printf("PASS exact position, normal, UV, RGBA and decoded index semantics; palette references identical.\n");
}

// Exercise the exact shared adapter's boundary and fail-closed invalid index
// without needing an artificially large city building.
static void WideBoundary(void){@autoreleasepool{
    const NSUInteger count=65537;NSMutableData *v=[NSMutableData dataWithLength:count*LCMeshStride],*c=[NSMutableData dataWithLength:count*16];
    uint32_t ids[]={0,65535,65536};NSData *indices=[NSData dataWithBytes:ids length:sizeof(ids)];NSArray *palette=@[SCNMaterial.material];
    LCMeshGroup *group=[[LCMeshGroup alloc]initWithSlot:0 indices:indices];LCMesh *mesh=[[LCMesh alloc]initWithVertices:v colors:c groups:@[group]];Audit a={.digest=UINT64_C(14695981039346656037)};AuditMesh(mesh,palette,YES,&a);CHECK(a.wide==1&&a.compact==0&&a.scene==12);
    uint32_t invalid[]={0,1,65537};LCMeshGroup *bad=[[LCMeshGroup alloc]initWithSlot:0 indices:[NSData dataWithBytes:invalid length:sizeof(invalid)]];BOOL rejected=NO;
    @try{LCSceneMeshNode([[LCMesh alloc]initWithVertices:v colors:c groups:@[bad]],palette);}@catch(NSException *e){rejected=[e.name isEqual:NSInternalInconsistencyException];}
    CHECK(rejected);printf("PASS uint32 boundary and out-of-range index rejection.\n");
}}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==4||argc==5);setvbuf(stdout,NULL,_IONBF,0);NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*data=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];NSInteger key=atoi(argv[3]);LCCityMap *city=Open(map,data);CHECK(key>=0&&key<LCSurveyGridCount(city.grid));BOOL compact=argc==4||strcmp(argv[4],"legacy");PhotoMaterialResidency();AuditCity(city,key,compact);if(compact)WideBoundary();return 0;
}}
