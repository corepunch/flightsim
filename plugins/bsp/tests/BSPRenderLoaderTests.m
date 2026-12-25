#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import "../BSP.h"
#import "../render/BSPAuthoredVertices.h"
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
static NSData *Section(BOOL baked,BOOL float4) {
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
    if(float4){const char text[]="{\n\"classname\" \"worldspawn\"\n\"_corepunch_authored_vertex_format\" \"float4-v1\"\n}\n";
        WriteLump(file,&h.lumps[0],text,sizeof text);}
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
static NSData *FloatCompanion(NSData *file,const float values[12]) {
    NSMutableData *data=[NSMutableData dataWithBytes:"AVF4" length:4];
    const uint32_t versionCount[]={1,3};[data appendBytes:versionCount length:sizeof versionCount];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(file.bytes,(CC_LONG)file.length,hash);
    [data appendBytes:hash length:sizeof hash];[data appendBytes:values length:12*sizeof(float)];return data;
}
static void CheckFloatCompanion(id<WorldRenderLoaderV1>loader,NSString *root,SCNMaterial *source,WorldMaterialResolver resolve) {
    NSData *file=Section(NO,YES);
    const float values[]={.25,2,.4,12.5,.9,.4,.7,-3.0,.2,.3,1.015,128.125};
    NSData *document=FloatCompanion(file,values);
    assert(BSPReadAuthoredVertices(file,document,3)&&!BSPReadAuthoredVertices(file,document,4));
    NSMutableData *wrong=[document mutableCopy];((uint8_t*)wrong.mutableBytes)[12]^=1;
    assert(!BSPReadAuthoredVertices(file,wrong,3));
    NSMutableData *nan=[document mutableCopy];float nonfinite=NAN;[nan replaceBytesInRange:NSMakeRange(44,4) withBytes:&nonfinite];
    assert(!BSPReadAuthoredVertices(file,nan,3));
    NSURL *url=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"float.bsp"]];
    NSURL *sidecar=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"float.vertex4f"]];
    assert([file writeToURL:url atomically:YES]);
    NSError *error=nil;
    assert(![loader loadRendererAtURL:url unitsPerMeter:32 lighting:WorldRenderLightingAuthoredFloatVertex materials:resolve error:&error]&&error);
    assert([document writeToURL:sidecar atomically:YES]);error=nil;
    assert(![loader loadRendererAtURL:url unitsPerMeter:32 lighting:WorldRenderLightingAuthoredVertex materials:resolve error:&error]&&error);
    error=nil;assert(![loader loadRendererAtURL:url unitsPerMeter:32 lighting:WorldRenderLightingBaked materials:resolve error:&error]&&error);
    error=nil;id<WorldRenderer>world=[loader loadRendererAtURL:url unitsPerMeter:32 lighting:WorldRenderLightingAuthoredFloatVertex materials:resolve error:&error];
    assert(world&&!error&&world.node.childNodes.count==1);
    SCNGeometry *g=world.node.childNodes.firstObject.geometry;assert(g.firstMaterial==source);
    SCNGeometrySource *color=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    assert(color.vectorCount==3&&color.dataStride==48);
    for(int i=0;i<3;i++)assert(!memcmp((const uint8_t*)color.data.bytes+color.dataOffset+i*color.dataStride,values+4*i,4*sizeof(float)));
    assert([wrong writeToURL:sidecar atomically:YES]);error=nil;
    assert(![loader loadRendererAtURL:url unitsPerMeter:32 lighting:WorldRenderLightingAuthoredFloatVertex materials:resolve error:&error]&&error);
}

// A helper with explicit owned return isolates the temporary source file
// lifetime from ARC's caller-scope parameter/return temporaries.
static BSPWorld *LoadOwnedSection(NSURL *url,BSPTextureMaterial resolve,NSData * __weak *weakMap) __attribute__((ns_returns_retained));
static BSPWorld *LoadOwnedSection(NSURL *url,BSPTextureMaterial resolve,NSData * __weak *weakMap) {
    @autoreleasepool {
        NSData *mapped=[[NSData alloc] initWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
        *weakMap=mapped;
        BSPWorld *world=[[BSPWorld alloc] initWithFile:mapped unitsPerMeter:32 materialFor:resolve lighting:WorldRenderLightingAuthoredVertex directDocument:nil error:NULL];
        mapped=nil;
        return world;
    }
}
static void CheckSectionOwnership(NSURL *url) {
    __weak NSData *bare=nil;
    @autoreleasepool { NSData *file=[[NSData alloc] initWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];bare=file;file=nil; }
    assert(!bare);
    BSPWorld *first=nil,*second=nil;
    SCNNode *parent=[SCNNode node];
    __weak NSData *firstMap=nil,*secondMap=nil;
    __weak SCNMaterial *material=nil;
    __weak NSImage *texture=nil;
    __weak SCNNode *firstRoot=nil,*secondRoot=nil;
    __weak BSPWorld *firstOwner=nil,*secondOwner=nil;
    @autoreleasepool {
        SCNMaterial *m=[SCNMaterial material];material=m;
        NSImage *img=[[NSImage alloc] initWithSize:NSMakeSize(4,4)];
        m.diffuse.contents=img;texture=m.diffuse.contents;
        BSPTextureMaterial resolve=^SCNMaterial*(NSString *name,CGSize *size){(void)name;*size=CGSizeMake(4,4);return m;};
        first=LoadOwnedSection(url,resolve,&firstMap);firstOwner=first;
        second=LoadOwnedSection(url,resolve,&secondMap);secondOwner=second;
        assert(first&&second&&first.node.childNodes.firstObject.geometry.firstMaterial==m&&second.node.childNodes.firstObject.geometry.firstMaterial==m);
        firstRoot=first.node;secondRoot=second.node;
        [parent addChildNode:first.node];[parent addChildNode:second.node];
    }
    if(firstMap||secondMap)fprintf(stderr,"Mapped file weak refs remain: %d / %d\n",firstMap!=nil,secondMap!=nil);
    assert(!firstMap&&!secondMap);
    assert(material&&texture&&parent.childNodes.count==2);
    @autoreleasepool { [first.node removeFromParentNode];first=nil;[SCNTransaction flush]; }
    assert(!firstOwner&&!firstRoot&&secondOwner&&secondRoot&&material&&texture&&parent.childNodes.count==1);
    @autoreleasepool { [second.node removeFromParentNode];second=nil;[SCNTransaction flush]; }
    if(secondOwner||secondRoot||material||texture)fprintf(stderr,"Final detached ownership: %d %d %d %d\n",secondOwner!=nil,secondRoot!=nil,material!=nil,texture!=nil);
    assert(!secondOwner&&!secondRoot&&!material&&!texture&&parent.childNodes.count==0);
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
    assert([Section(NO,NO) writeToURL:authored atomically:YES] && [Section(YES,NO) writeToURL:baked atomically:YES]);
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
    CheckFloatCompanion(loader,root,source,resolve);
    CheckSectionOwnership(authored);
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
    puts("PASS render-only registry, authored vertex material/layer ownership, explicit float4 companion, detached section/map and shared material lifetime, baked policy rejection and original atlas binding.");
    return 0;
}}
