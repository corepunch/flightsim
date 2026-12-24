// Explicit native review only: report mounted SceneKit graph and uniquely
// referenced host-side buffers, not GPU residency or malloc object sizes.
#pragma once

@interface CityGraphCensus : NSObject
@property(nonatomic) NSUInteger nodes,hiddenNodes,placements,instanceTriangles,uniqueTriangles;
@property(nonatomic) NSUInteger sourceBytes,indexBytes,imageBytes,images,otherContents,noSourceData;
@property(nonatomic,strong) NSHashTable *geometries,*materials,*sources,*indices,*contents;
- (void)geometry:(SCNGeometry *)geometry;
- (void)addNode:(SCNNode *)node hidden:(BOOL)hidden;
- (NSDictionary *)values;
@end
@implementation CityGraphCensus
- (instancetype)init {
    if((self=[super init])) {
        _geometries=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        _materials=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        _sources=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        _indices=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        _contents=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    }
    return self;
}
- (void)imageContent:(id)value {
    if(!value||[_contents containsObject:value])return;
    [_contents addObject:value];
    if([value isKindOfClass:NSArray.class]) {
        for(id child in value)[self imageContent:child];
    } else if(CFGetTypeID((__bridge CFTypeRef)value)==CGImageGetTypeID()) {
        CGImageRef image=(__bridge CGImageRef)value;
        ++_images;_imageBytes+=CGImageGetBytesPerRow(image)*CGImageGetHeight(image);
    } else ++_otherContents; // counts colors, URLs, other resource objects; do not resolve or decode
}
- (void)geometrySource:(SCNGeometrySource *)source {
    NSData *data=source.data;
    if(!data) {++_noSourceData;return;}
    if(![_sources containsObject:data]){[_sources addObject:data];_sourceBytes+=data.length;}
}
- (void)geometry:(SCNGeometry *)geometry {
    if(!geometry||[_geometries containsObject:geometry])return;
    [_geometries addObject:geometry];
    for(SCNGeometrySource *source in geometry.geometrySources)[self geometrySource:source];
    for(SCNGeometryElement *element in geometry.geometryElements) {
        if(element.primitiveType==SCNGeometryPrimitiveTypeTriangles)_uniqueTriangles+=element.primitiveCount;
        NSData *data=element.data;
        if(data&&![_indices containsObject:data]){[_indices addObject:data];_indexBytes+=data.length;}
    }
    for(SCNMaterial *material in geometry.materials) {
        if([_materials containsObject:material])continue;
        [_materials addObject:material];
        for(SCNMaterialProperty *p in @[material.diffuse,material.normal,material.multiply,
            material.emission,material.ambient,material.ambientOcclusion,material.reflective,
            material.specular,material.transparent,material.roughness,material.metalness])
            [self imageContent:p.contents];
    }
    for(SCNLevelOfDetail *lod in geometry.levelsOfDetail)[self geometry:lod.geometry];
}
- (void)addNode:(SCNNode *)node hidden:(BOOL)hidden {
    ++_nodes;if(hidden)++_hiddenNodes;
    SCNGeometry *geometry=node.geometry;
    if(geometry){
        ++_placements;
        for(SCNGeometryElement *e in geometry.geometryElements)
            if(e.primitiveType==SCNGeometryPrimitiveTypeTriangles)_instanceTriangles+=e.primitiveCount;
        [self geometry:geometry];
    }
}
- (NSDictionary *)values {
    // Sources/indices are de-duplicated by returned NSData object identity,
    // not byte equality; SceneKit could return wrappers or lazy host copies.
    return @{@"nodes":@(_nodes),@"hiddenNodes":@(_hiddenNodes),@"placements":@(_placements),
        @"baseInstanceTriangles":@(_instanceTriangles),@"uniqueTrianglesWithLODs":@(_uniqueTriangles),
        @"uniqueGeometriesWithLODs":@(_geometries.count),@"uniqueMaterials":@(_materials.count),
        @"sourceDataIdentities":@(_sources.count),@"indexDataIdentities":@(_indices.count),
        @"sourceBytes":@(_sourceBytes),@"indexBytes":@(_indexBytes),@"sourceWithoutData":@(_noSourceData),
        @"imageEstimateBytes":@(_imageBytes),@"CGImages":@(_images),@"otherContents":@(_otherContents)};
}
@end

static void CityCensusNode(SCNNode *node,NSString *kind,BOOL hidden,CityGraphCensus *all,
                           NSDictionary<NSString *,CityGraphCensus *> *parts) {
    NSString *name=node.name;
    if([name isEqualToString:@"City"])kind=@"cityOther";
    else if([name isEqualToString:@"CityMap:terrain"])kind=@"terrain";
    else if([name isEqualToString:@"CityMap:buildings"])kind=@"buildings";
    else if([name isEqualToString:@"CityMap:fixtures"])kind=@"fixtures";
    else if([name hasPrefix:@"CityMap:"]&&([name hasSuffix:@"-horizon"]||
            [name isEqualToString:@"CityMap:industrial-landmark"]||[name isEqualToString:@"CityMap:bridges"]))kind=@"horizonLandmarks";
    hidden=hidden||node.hidden;
    [all addNode:node hidden:hidden];[parts[kind] addNode:node hidden:hidden];
    for(SCNNode *child in node.childNodes) CityCensusNode(child,kind,hidden,all,parts);
}
static double ReviewFootprintMiB(void) {
    task_vm_info_data_t info={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS
        ? info.phys_footprint/1048576.0 : -1;
}
static void PrintMemoryCensus(const char *route,int pass,HWorld *world,HRenderer *view,
                              LCCityScenery *scenery,id<MTLDevice> device) {
    double before=ResidentMiB(),footprint=ReviewFootprintMiB();
    NSUInteger metal=device.currentAllocatedSize;
    @autoreleasepool {
        CityGraphCensus *all=[CityGraphCensus new];
        NSMutableDictionary *parts=[NSMutableDictionary dictionary];
        for(NSString *kind in @[@"terrain",@"buildings",@"fixtures",@"horizonLandmarks",@"cityOther",@"sceneOther"])
            parts[kind]=[CityGraphCensus new];
        CityCensusNode(view.scene.rootNode,@"sceneOther",NO,all,parts);
        NSMutableDictionary *sections=[NSMutableDictionary dictionary];
        for(NSString *kind in parts) sections[kind]=[parts[kind] values];
        LCCityMap *city=(LCCityMap *)world.city;
        NSCAssert([city isKindOfClass:LCCityMap.class]&&scenery,@"Production city census unavailable");
        NSDictionary *line=@{@"route":@(route),@"pass":@(pass),@"residentBeforeMiB":@(before),
            @"footprintMiB":@(footprint),@"metalAllocatedBytes":@(metal),
            @"worldPeople":@(world.npcs.count),@"worldCars":@(world.cars.count),
            @"graph":all.values,@"sections":sections,@"city":city.reviewMemory,
            @"scenery":scenery.reviewMemory,@"actors":view.reviewMemory};
        NSError *error=nil;
        NSData *json=[NSJSONSerialization dataWithJSONObject:line options:NSJSONWritingSortedKeys error:&error];
        NSCAssert(json&&!error,@"City census serialization failed: %@",error);
        printf("MEMORY CENSUS %s\n",[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);
    }
    printf("MEMORY CENSUS AFTER route=%s pass=%d resident_MiB=%.1f\n",route,pass,ResidentMiB());
    fflush(stdout);
}
