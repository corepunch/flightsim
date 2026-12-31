#import "CityCook.h"
#import "../../../buildings/scene-kit/LCScene.h"

@interface LCCityScenery (RCCook)
- (NSArray *)rcStreetPalette;
- (NSArray *)rcBuildingPalette;
- (void)rcCookCell:(NSInteger)key base:(SCNNode *)base detail:(SCNNode *)detail;
@end

// The offline pass only records material dependencies and conservative bounds
// over every LOD. None of the generated triangles go into the model library.
typedef struct {
    simd_float3 low, high;
} RCBounds;

static void Measure(LCMesh *mesh,RCBounds *bounds,NSArray *palette,NSMutableData *slots,RCCookMaterials *materials) {
    if (!mesh) return;
    // Check the union of index ranges, including the shell's paint layers.
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    NSMutableIndexSet *used=[NSMutableIndexSet indexSet];
    uint32_t *ids=slots.mutableBytes;
    for (LCMeshGroup *group in mesh.groups) {
        ReviewRequire((NSUInteger)group.slot<palette.count,@"Invalid generated material slot");
        const uint32_t *indices=group.indices.bytes;
        NSUInteger n=group.indices.length/sizeof(uint32_t);
        for (NSUInteger i=0;i<n;i++) [used addIndex:indices[i]];
        if (ids[group.slot]!=UINT32_MAX) continue;
        NSUInteger limit=LCMeshIsStreetArt(group.slot) ? 256 : 0;
        uint32_t material=ids[group.slot]=[materials materialID:palette[group.slot] diffuseLimit:limit];
        NSString *label=nil;
        if (LCMeshIsElevation(group.slot)) {
            LCPhotoSource *source=LCPhotoElevationCatalog()[group.slot-LCMeshElevationStart()];
            label=source.record.path.lastPathComponent;
        } else if (![palette[group.slot] name].length)
            label=[NSString stringWithFormat:@"palette slot %ld",(long)group.slot];
        [materials labelMaterial:material source:label];
    }
    ReviewRequire(used.count==count && used.lastIndex<count,@"Generated mesh has unreferenced or invalid vertices");
    const float *row=mesh.vertices.bytes;
    for (NSUInteger i=0;i<count;i++,row+=8) {
        simd_float3 p=RCPVector(row);
        bounds->low=simd_min(bounds->low,p);
        bounds->high=simd_max(bounds->high,p);
    }
}

static NSMutableData *Slots(NSArray *palette) {
    NSMutableData *slots=[NSMutableData dataWithLength:palette.count*sizeof(uint32_t)];
    memset(slots.mutableBytes,0xff,slots.length);
    return slots;
}

static RCPItem Recipe(uint8_t layer,RCBounds bounds,LCRegionalBuilding *plan,NSUInteger index) {
    ReviewRequire(index<=UINT16_MAX && simd_all(bounds.low<=bounds.high),@"Invalid city plan bounds");
    RCPItem item={.mesh=UINT32_MAX,.farMesh=UINT32_MAX,.layer=layer,.building=(uint16_t)index,
                  .castsShadow=layer!=RCPGround};
    simd_float3 low=plan ? plan.low : bounds.low,high=plan ? plan.high : bounds.high;
    memcpy(item.low,&bounds.low,sizeof(item.low));
    memcpy(item.high,&bounds.high,sizeof(item.high));
    memcpy(item.planLow,&low,sizeof(item.planLow));
    memcpy(item.planHigh,&high,sizeof(item.planHigh));
    return item;
}

void RCCookWorld(LCCityScenery *scenery,LCCityMap *city,SCNNode *root,
                 RCCookMaterials *materials,NSString *directory,
                 void (^emit)(int32_t cell,RCPItem item,SCNNode *node)) {
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
        if (!node.geometry || [node.name isEqual:@"HorizonTileSky"]) return;
        for (SCNNode *p=node;p && p!=root;p=p.parentNode)
            if ([p.name isEqual:@"CityMap:terrain"] || [p.name isEqual:@"CityMap:fixtures"]) return;
        emit(-1,(RCPItem){.layer=RCPGlobal,.farMesh=UINT32_MAX},node);
    }];
    const char *variant=getenv("CITY_FACADE");
    ReviewRequire(!variant || !strcmp(variant,"photo") || !strcmp(variant,"modules"),@"Invalid CITY_FACADE");
    LCBuildingFacadeRenderStyle style=variant && !strcmp(variant,"modules")
        ? LCBuildingFacadeRenderStyleProceduralUpper : LCBuildingFacadeRenderStylePhoto;
    NSArray *street=scenery.rcStreetPalette,*houses=scenery.rcBuildingPalette,*balcony=LCSceneBalconyMaterials();
    NSMutableData *streets=Slots(street),*housing=Slots(houses),*balconies=Slots(balcony);
    // Shards appear only after live damage, but use the authored glass palette.
    ((uint32_t *)streets.mutableBytes)[LCWindowShardMaterialSlot]=
        [materials materialID:street[LCWindowShardMaterialSlot]];
    NSInteger count=LCSurveyGridCount(city.grid);
    RCBounds empty={(simd_float3)INFINITY,(simd_float3)-INFINITY};
    for (NSInteger key=0;key<count;key++) @autoreleasepool {
        SCNNode *base=SCNNode.node,*detail=SCNNode.node;
        [scenery rcCookCell:key base:base detail:detail];
        NSError *error=nil;
        for (int i=0;i<2;i++) {
            LCMesh *ground=[city terrainMesh:key detail:i error:&error];
            ReviewRequire(!error,error.localizedDescription);
            if (ground) {
                RCBounds bounds=empty;
                Measure(ground,&bounds,street,streets,materials);
                emit((int32_t)key,Recipe(i ? RCPRoad : RCPGround,bounds,nil,0),nil);
            }
            [(i ? detail : base) enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
                if (node.geometry) emit((int32_t)key,(RCPItem){.layer=i ? RCPDetail : RCPBase,.farMesh=UINT32_MAX},node);
            }];
        }
        NSArray *plans=[city.architecture residentPlansForKey:key error:&error];
        ReviewRequire(!error,error.localizedDescription);
        for (NSUInteger i=0;i<plans.count;i++) {
            LCRegionalBuilding *plan=plans[i];
            RCBounds bounds=empty;
            for (int level=0;level<3;level++) @autoreleasepool {
                LCBuildingOutput *g=LCBuildingGenerateWithFacadeStyle(@[plan],@[@(level)],nil,city.garages,style);
                Measure(g.shell,&bounds,houses,housing,materials);
                Measure(g.upper,&bounds,houses,housing,materials);
                Measure(g.street,&bounds,houses,housing,materials);
                Measure(g.balconies,&bounds,balcony,balconies,materials);
            }
            emit((int32_t)key,Recipe(RCPBuilding,bounds,plan,i),nil);
        }
    }
    NSMutableArray *garages=[NSMutableArray array];
    for (LCGarage *gate in city.garages)
        [garages addObject:@{@"center":@[@(gate.center.x),@(gate.center.y)],
                             @"inward":@[@(gate.inward.x),@(gate.inward.y)],@"width":@(gate.width),
                             @"depth":@(gate.depth),@"lintel":@(gate.lintel)}];
    NSDictionary *tables=@{@"facadeStyle":@(style),@"streets":streets,@"housing":housing,@"balconies":balconies,@"garages":garages};
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:tables format:NSPropertyListBinaryFormat_v1_0
                                                          options:0 error:NULL];
    ReviewRequire([data writeToFile:[directory stringByAppendingPathComponent:@"plans.plist"] atomically:YES],
                  @"Cannot write city plan bindings");
}
