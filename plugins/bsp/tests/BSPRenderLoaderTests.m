#import "../BSP.h"
#import "../../mesh/Mesh.h"
#import "../../../sources/world/World.h"
#import "Shared.h"
#import <assert.h>

// A real minimal Q3 world-model record with only one model triangle and
// no gameplay collision or light grid. The render-only registry interface
// is independent of those server data services.
typedef struct { int32_t offset,length; } SectionLump;
typedef struct { char magic[4]; int32_t version; SectionLump lumps[17]; } SectionHeader;
typedef struct { char name[64]; int32_t flags,contents; } SectionShader;
typedef struct { float position[3],uv[2],light[2],normal[3]; uint8_t rgba[4]; } SectionVertex;
typedef struct { float mins[3],maxs[3]; int32_t first,count,brush,brushCount; } SectionModel;
static void WriteLump(NSMutableData *file,SectionLump *lump,const void *bytes,NSUInteger n) {
    lump->offset=(int32_t)file.length;lump->length=(int32_t)n;
    if(n)[file appendBytes:bytes length:n];
    file.length=(file.length+3)&~(NSUInteger)3;
}
static NSData *Section(BOOL baked) {
    SectionHeader h={.magic={'I','B','S','P'},.version=46};
    NSMutableData *file=[NSMutableData dataWithLength:sizeof h];
    SectionShader shader={.name="textures/section/fixture-slot-1"};
    SectionVertex verts[]={{{0,0,0},{.5,.25},{.25,.25},{0,0,1},{51,128,191,255}},
        {{32,0,0},{.75,.25},{.5,.25},{0,0,1},{204,102,26,255}},
        {{0,32,0},{.5,.75},{.25,.5},{0,0,1},{77,230,153,255}}};
    SectionModel model={.maxs={32,32,0},.count=1};
    int32_t indices[]={0,1,2};
    int32_t face[26]={0};face[2]=3;face[4]=3;face[6]=3;face[7]=baked?0:-3;
    NSMutableData *light=baked?[NSMutableData dataWithLength:128*128*3]:nil;
    WriteLump(file,&h.lumps[1],&shader,sizeof shader);
    WriteLump(file,&h.lumps[7],&model,sizeof model);
    WriteLump(file,&h.lumps[10],verts,sizeof verts);
    WriteLump(file,&h.lumps[11],indices,sizeof indices);
    WriteLump(file,&h.lumps[13],face,sizeof face);
    if(light)WriteLump(file,&h.lumps[14],light.bytes,light.length);
    for(int i=0;i<17;i++)if(!h.lumps[i].offset)h.lumps[i].offset=(int32_t)file.length;
    [file replaceBytesInRange:NSMakeRange(0,sizeof h) withBytes:&h];
    return file;
}
int main(void){@autoreleasepool{
    EngineRegistry *registry=[EngineRegistry new];BSPRegister(registry);
    id<WorldRenderLoaderV1>loader=[registry providerWithIdentifier:@"corepunch.bsp" interface:@protocol(WorldRenderLoaderV1) version:PluginInterfaceV1 error:NULL];
    assert(loader && [registry.packages containsObject:@"bsp"]);
    assert([registry providerWithIdentifier:@"corepunch.bsp" interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:NULL]);
    NSString *root=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSURL *authored=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"authored.bsp"]];
    NSURL *baked=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"baked.bsp"]];
    assert([Section(NO) writeToURL:authored atomically:YES] && [Section(YES) writeToURL:baked atomically:YES]);
    SCNMaterial *source=[SCNMaterial material];source.multiply.contents=@.63;
    source.multiply.mappingChannel=0;source.lightingModelName=SCNLightingModelLambert;
    WorldMaterialResolver resolve=^SCNMaterial*(NSString *name,CGSize *size){
        assert([name isEqual:@"textures/section/fixture-slot-1"]);*size=CGSizeMake(256,256);return source;
    };
    NSError *error=nil;
    id<WorldRenderer>world=[loader loadRendererAtURL:authored unitsPerMeter:32 lighting:WorldRenderLightingAuthoredVertex materials:resolve error:&error];
    assert(world && world.node.childNodes.count==1 && !error);
    SCNGeometry *g=world.node.childNodes.firstObject.geometry;assert(g.firstMaterial==source && g.geometryElements.firstObject.primitiveCount==1);
    assert(g.geometrySources.count==4 && [g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count==1);
    uint32_t expected[]={0,2,1};
    for(int i=0;i<3;i++){uint32_t idx=0;assert(MeshReadIndex(g.geometryElements.firstObject,i,&idx)&&idx==expected[i]);}
    for(SCNGeometrySource*geometrySource in g.geometrySources)assert(geometrySource.dataStride==48&&geometrySource.vectorCount==3);
    assert([source.multiply.contents isEqual:@.63] && source.multiply.mappingChannel==0);
    source.multiply.contents=@.42;assert([g.firstMaterial.multiply.contents isEqual:@.42]);
    __block NSUInteger count=0;
    WorldEnumerateStaticMaterials(world,^(NSString *name,SCNMaterial*m){assert(m==source);count++;});assert(count==1);
    // Same rendered material must never acquire a fabricated white atlas
    // when the caller explicitly requests authored vertex lighting.
    error=nil;assert(![loader loadRendererAtURL:baked unitsPerMeter:32 lighting:WorldRenderLightingAuthoredVertex materials:resolve error:&error]&&error);
    error=nil;id<WorldRenderer>old=[loader loadRendererAtURL:baked unitsPerMeter:32 lighting:WorldRenderLightingBaked materials:resolve error:&error];
    assert(old && !error && old.node.childNodes.firstObject.geometry.firstMaterial!=source);
    assert(old.node.childNodes.firstObject.geometry.firstMaterial.multiply.mappingChannel==1);
    assert([source.multiply.contents isEqual:@.42]);
    [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
    puts("PASS render-only registry, authored vertex material/layer ownership, baked policy rejection and original atlas binding.");
    return 0;
}}
