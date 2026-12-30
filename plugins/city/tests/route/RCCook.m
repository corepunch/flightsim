#import "../Review.h"
#import "Route.h"
#import <CommonCrypto/CommonDigest.h>

// MARK: - Shared geometry
// Deduplicate repeated prop meshes by identity while mounted. A digest also
// covers identical meshes built independently by different cell generators.
@interface RCCatalog : NSObject {
@public
    RCCookMaterials *materials;
    NSMutableData *records;
    NSFileHandle *stream;
    NSMutableDictionary *digests;
    NSMapTable *known;
    uint64_t vertexBytes,indexBytes;
}
- (uint32_t)mesh:(SCNGeometry *)geometry label:(NSString *)label;
- (uint32_t)store:(NSData *)data;
@end
@implementation RCCatalog
- (uint32_t)mesh:(SCNGeometry *)geometry label:(NSString *)label {
    if (!geometry) return UINT32_MAX;
    NSNumber *existing=[known objectForKey:geometry];
    if (existing) return existing.unsignedIntValue;
    NSData *data=RCPackGeometry(geometry,^uint32_t(SCNMaterial *material) {
        uint32_t index=[self->materials materialID:material];
        if (!material.name.length) [self->materials labelMaterial:index source:geometry.name ?: label];
        return index;
    });
    uint32_t mesh=[self store:RCWeld(data)];
    [known setObject:@(mesh) forKey:geometry];
    return mesh;
}
- (uint32_t)store:(NSData *)data {
    ReviewRequire(data.length>=sizeof(RCPMeshHeader) && data.length<=UINT32_MAX,@"Invalid cooked mesh");
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    NSData *key=[NSData dataWithBytes:hash length:sizeof(hash)];
    NSNumber *index=digests[key];
    if (!index) {
        RCPMeshInfo info={.offset=stream.offsetInFile,.bytes=(uint32_t)data.length};
        memcpy(&info.header,data.bytes,sizeof(info.header));
        index=@(records.length/sizeof(info));
        digests[key]=index;
        [records appendBytes:&info length:sizeof(info)];
        [stream writeData:data];
        vertexBytes+=(uint64_t)info.header.vertices*info.header.stride;
        indexBytes+=info.header.indexBytes;
    }
    return index.unsignedIntValue;
}
@end

// MARK: - Daylight and spatial index
static simd_float4 Radiance(SCNNode *node) {
    simd_float4 color=RCColor(node.light.color,(simd_float4)1);
    color.xyz*=node.light.intensity*.001f;
    return color;
}

static RCPWorld Lighting(SCNScene *scene,SCNNode *root,LCCityMap *city,RCCookMaterials *materials) {
    SCNNode *ambient=[root childNodeWithName:@"CityMap:sky-ambient" recursively:YES];
    SCNNode *sun=[root childNodeWithName:@"CityMap:sun" recursively:YES];
    SCNNode *fill=[root childNodeWithName:@"CityMap:sky-fill" recursively:YES];
    SCNNode *sky=[root childNodeWithName:@"HorizonTileSky" recursively:YES];
    SCNMaterialProperty *horizon=[sky.geometry.firstMaterial valueForKey:@"horizonTile"];
    ReviewRequire(ambient && sun && fill && horizon.contents,@"Missing Harbor daylight rig");
    NSColor *clear=[scene.fogColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return (RCPWorld){.magic=RCPMagic,.columns=city.grid.columns,.rows=city.grid.rows,.origin=city.low,
        .sky=[materials textureID:horizon.contents],.sunWorld=sun.simdWorldTransform,
        .ambient=Radiance(ambient),.sun=Radiance(sun),.fill=Radiance(fill),
        .fillDirection=simd_make_float4(-fill.simdWorldFront,0),.fogColor=RCColor(scene.fogColor,(simd_float4)0),
        .fog={scene.fogStartDistance,scene.fogEndDistance,scene.fogDensityExponent,
              [(NSColor *)sun.light.shadowColor alphaComponent]},
        .horizon={clear.redComponent,clear.greenComponent,clear.blueComponent,0},
        .shadowDistance=sun.light.maximumShadowDistance};
}

int main(int argc,const char **argv) { @autoreleasepool {
    ReviewRequire(argc==3,@"usage: cook MAP DIRECTORY");
    NSString *directory=@(argv[2]);
    NSFileManager *files=NSFileManager.defaultManager;
    ReviewRequire([files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL],
                  @"Cannot create pack directory");
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"Metal required for texture export");
    id<MTLCommandQueue> queue=[device newCommandQueue];
    NSError *error=nil;
    HSurvey *survey=[[HSurvey alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] error:&error];
    LCCityMap *city=(LCCityMap *)survey.city;
    ReviewRequire(city!=nil,error.localizedDescription ?: @"Missing survey");
    SCNScene *scene=SCNScene.scene;
    SCNNode *root=SCNNode.node;
    WorldScene *worldScene=[[WorldScene alloc] initWithParent:root device:device];
    worldScene.commandQueue=queue;
    id<HCityPresentation> presentation=HCityPresentationCreate(city,scene,root,worldScene,survey.gates);
    LCCityScenery *scenery=(LCCityScenery *)worldScene.renderer;
    ReviewRequire(scenery && presentation,@"Cannot build Harbor city");
    // Install train and garage transforms for the fixed simulation time.
    // The global pass excludes streamed terrain. Every cell is cooked below.
    SCNNode *camera=SCNNode.node;
    camera.camera=SCNCamera.camera;
    camera.camera.fieldOfView=57; camera.camera.zNear=.1; camera.camera.zFar=900;
    camera.simdPosition=(simd_float3){0,2,0};
    NSString *street=NSProcessInfo.processInfo.environment[@"CITY_PARKED_CARS"];
    SCNNode *cars=street ? SCNNode.node : nil;
    if (cars) [root addChildNode:cars];
    NSArray *pans=cars ? RCParkedCars(cars,city,directory,street) : @[];
    [presentation updateCamera:camera viewport:(CGSize){SCWidth,SCHeight} time:0 vehicles:pans];
    RCCatalog *catalog=[RCCatalog new];
    catalog->materials=[[RCCookMaterials alloc] initWithDevice:device queue:queue directory:directory];
    catalog->records=[NSMutableData data];
    catalog->digests=[NSMutableDictionary dictionary];
    catalog->known=[NSMapTable weakToStrongObjectsMapTable];
    NSString *path=[directory stringByAppendingPathComponent:@"geometry.bin"];
    ReviewRequire([files createFileAtPath:path contents:nil attributes:nil],@"Cannot create geometry pack");
    catalog->stream=[NSFileHandle fileHandleForWritingAtPath:path];
    ReviewRequire(catalog->stream!=nil,@"Cannot open geometry pack");
    RCPWorld header=Lighting(scene,root,city,catalog->materials);
    NSUInteger count=(NSUInteger)header.rows*header.columns;
    NSMutableData *ranges=[NSMutableData dataWithLength:(count+1)*sizeof(RCPSlice)];
    RCPSlice *cells=ranges.mutableBytes;
    NSMutableData *instances=[NSMutableData data];
    RCCookWorld(scenery,city,root,catalog->materials,directory,^(int32_t cell,RCPItem item,SCNNode *node) {
        ReviewRequire(cell>=-1 && cell<(int32_t)count,@"Invalid authoring group");
        if (node) {
            for (SCNNode *p=node;p;p=p.parentNode) if (p.hidden) return;
            SCNNode *named=node;
            while (named && !named.name.length) named=named.parentNode;
            item.mesh=[catalog mesh:node.geometry label:named.name];
            item.castsShadow=node.castsShadow;
            if ([node.name isEqual:@"CityMap:lamp"]) item.shadowKind=RCLamp;
            if ([node.name isEqual:@"CityMap:street-prop"]) item.shadowKind=RCStreetProp;
            if (cars && item.layer==RCPGlobal) {
                SCNNode *part=node;
                while (part && part.parentNode!=cars) part=part.parentNode;
                if (part) item.shadowKind=RCFirstSedan+[cars.childNodes indexOfObjectIdenticalTo:part];
            }
            for (SCNLevelOfDetail *lod in node.geometry.levelsOfDetail) {
                if (lod.worldSpaceDistance<=0) continue;
                ReviewRequire(!item.distance,@"Unexpected nested model LOD");
                item.distance=lod.worldSpaceDistance;
                item.farMesh=[catalog mesh:lod.geometry label:named.name];
            }
            simd_float4x4 m=node.simdWorldTransform;
            for (int i=0;i<4;i++) memcpy(item.transform[i],&m.columns[i],3*sizeof(float));
        }
        RCPSlice *slice=&cells[cell+1];
        NSUInteger index=instances.length/sizeof(item);
        if (!slice->count) slice->first=(uint32_t)index;
        ReviewRequire(slice->first+slice->count==index,@"Noncontiguous city cell");
        slice->count++;
        [instances appendBytes:&item length:sizeof(item)];
    });
    if (getenv("CITY_WALKER")) @autoreleasepool {
        RCWalkCook(directory,city,^uint32_t(SCNGeometry *geometry){
            // Leave indices in skin order. Welding a bind pose can join
            // points which have different weights once the actor moves.
            NSData *data=RCPackGeometry(geometry,^uint32_t(SCNMaterial *m){
                return [catalog->materials materialID:m];
            });
            uint32_t slot=(uint32_t)(catalog->records.length/sizeof(RCPMeshInfo));
            ReviewRequire([catalog store:data]==slot,@"Walker needs a unique writable slot");
            return slot;
        });
    }
    uint64_t fileBytes=catalog->stream.offsetInFile;
    [catalog->stream closeFile];
    [catalog->materials finish];
    header.meshCount=(uint32_t)(catalog->records.length/sizeof(RCPMeshInfo));
    header.itemCount=(uint32_t)(instances.length/sizeof(RCPItem));
    NSMutableData *index=[NSMutableData dataWithBytes:&header length:sizeof(header)];
    [index appendData:ranges];
    [index appendData:catalog->records];
    [index appendData:instances];
    ReviewRequire([index writeToFile:[directory stringByAppendingPathComponent:@"world.bin"] atomically:YES],
                  @"Cannot write city index");
    printf("cells=%lu meshes=%u instances=%u vertices_bytes=%llu indices_bytes=%llu geometry_file=%llu index_file=%lu\n",
           count,header.meshCount,header.itemCount,catalog->vertexBytes,catalog->indexBytes,fileBytes,index.length);
    return 0;
} }
