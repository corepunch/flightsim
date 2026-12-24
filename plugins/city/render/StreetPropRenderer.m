#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"

static void RequireProp(BOOL valid,NSString *path) {
    if (!valid) [NSException raise:NSInternalInconsistencyException format:@"Missing or invalid prop: %@",path];
}

static uint32_t PropWord(NSData *data,NSUInteger *cursor,NSString *path) {
    RequireProp(*cursor<=data.length && data.length-*cursor>=4,path);
    uint32_t value;
    memcpy(&value,(const uint8_t *)data.bytes+*cursor,4);
    *cursor += 4;
    return value;
}

NSArray<SCNGeometry *> *LCPropModels(NSArray<NSURL *> *roots,NSString *path,NSDictionary<NSNumber *,SCNMaterial *> *finishes) {
    NSData *data;
    for (NSURL *root in roots) {
        data = [NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:[path stringByAppendingPathExtension:@"hprop"]]
                                    options:NSDataReadingMappedIfSafe error:NULL];
        if (data) break;
    }
    RequireProp(data.length>=4 && !memcmp(data.bytes,"HPR5",4),path);
    for (SCNMaterial *material in finishes.allValues) LCUseVertexVisibility(material,NO);
    NSMutableArray *models = [NSMutableArray arrayWithCapacity:2];
    NSUInteger cursor = 4;
    while (cursor<data.length) {
        NSUInteger vertices = PropWord(data,&cursor,path), groups = PropWord(data,&cursor,path), stride = 32;
        RequireProp(vertices && vertices<=65536 && groups && groups<=finishes.count,path);
        NSMutableArray<NSNumber *> *counts = [NSMutableArray arrayWithCapacity:groups];
        NSMutableArray *materials = [NSMutableArray arrayWithCapacity:groups];
        NSUInteger total = 0;
        for (NSUInteger i=0;i<groups;++i) {
            NSNumber *slot = @(PropWord(data,&cursor,path));
            NSUInteger indices = PropWord(data,&cursor,path);
            RequireProp(indices && indices%3==0 && finishes[slot],path);
            [counts addObject:@(indices)];
            [materials addObject:finishes[slot]];
            total += indices;
        }
        NSUInteger indexStart = cursor+stride*vertices;
        NSUInteger colorStart = indexStart+2*total;
        NSUInteger end = (colorStart+vertices+3)&~(NSUInteger)3;
        RequireProp(end<=data.length,path);
        NSArray *semantics = @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord];
        NSMutableArray *sources = [NSMutableArray arrayWithCapacity:4];
        for (NSUInteger i=0;i<semantics.count;++i) {
            [sources addObject:[SCNGeometrySource geometrySourceWithData:data semantic:semantics[i] vectorCount:vertices
                                                        floatComponents:YES componentsPerVector:i==2 ? 2 : 3
                                                      bytesPerComponent:4 dataOffset:cursor+12*i dataStride:stride]];
        }
        [sources addObject:LCVertexAO([data subdataWithRange:NSMakeRange(colorStart,vertices)])];
        NSMutableArray *elements = [NSMutableArray arrayWithCapacity:groups];
        for (NSNumber *count in counts) {
            NSUInteger indices = count.unsignedIntegerValue;
            const uint8_t *raw = (const uint8_t *)data.bytes+indexStart;
            for (NSUInteger i=0;i<indices;++i) {
                uint16_t index;
                memcpy(&index,raw+i*sizeof(index),sizeof(index));
                RequireProp(index<vertices,path);
            }
            NSData *indexData = [data subdataWithRange:NSMakeRange(indexStart,indices*2)];
            [elements addObject:[SCNGeometryElement geometryElementWithData:indexData primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                           primitiveCount:indices/3 bytesPerIndex:2]];
            indexStart += indices*2;
        }
        SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
        geometry.materials = materials;
        [models addObject:geometry];
        cursor = end;
    }
    RequireProp(models.count==1 || models.count==2,path);
    return models;
}

static SCNMaterial *PropFinish(NSArray<NSURL *> *roots,NSString *path,NSString *name,BOOL tiled) {
    SCNMaterial *material = [SCNMaterial material];
    material.name = name;
    material.lightingModelName = SCNLightingModelLambert;
    material.locksAmbientWithDiffuse = YES;
    material.diffuse.contents = LCCityImage(roots,path,0);
    material.diffuse.mipFilter = SCNFilterModeLinear;
    if (tiled) material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeRepeat;
    return material;
}

static SCNMaterial *InMetres(SCNMaterial *material,float repeats) {
    SCNMaterial *copy = [material copy];
    copy.diffuse.contentsTransform = SCNMatrix4MakeScale(repeats,repeats,1);
    return copy;
}

static SCNMaterial *PortPhoto(NSString *tile,NSString *name,uint32_t paint,float u,float v) {
    static NSDictionary<NSString *,SCNMaterial *> *photos;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        photos = @{@"photo_corrugated":LCArchitecturePhoto(@"photo_corrugated",YES),
                   @"metal_plate_02":LCArchitecturePhoto(@"metal_plate_02",YES)};
    });
    // All color choices share the same two image payloads. Only paint and
    // real-world texture scale differ, not a separately decoded image.
    SCNMaterial *material = [photos[tile] copy];
    material.name = name;
    material.multiply.contents = LCCityPaint(paint,1);
    material.diffuse.contentsTransform = SCNMatrix4MakeScale(u,v,1);
    return material;
}

static SCNGeometry *PortModel(NSArray<NSURL *> *roots,NSString *name) {
    BOOL gantry = [name isEqualToString:@"gantry"];
    NSInteger variant = gantry ? 0 : [[name substringFromIndex:9] integerValue];
    RequireProp(gantry || (variant>=0 && variant<8),name);
    NSUInteger color = gantry ? 4 : variant%4;
    static const uint32_t paints[] = {0xd56e55,0x6799ce,0x91a665,0xe4ddca,0xe9bc58};
    static NSMutableDictionary<NSNumber *,NSDictionary *> *palettes;
    static dispatch_once_t once;
    dispatch_once(&once,^{ palettes = [NSMutableDictionary dictionary]; });
    NSDictionary *palette;
    @synchronized (palettes) {
        palette=palettes[@(color)];
        if (!palette) {
            uint32_t paint=paints[color];
            NSString *key=[NSString stringWithFormat:@"port-%lu",(unsigned long)color];
            // Corrugation follows the same metre-space photo on the
            // modelled side ribs and the distant flat silhouette. Rails
            // and rods use the separate worn-steel photo finish.
            palette=@{
                @0:PortPhoto(@"photo_corrugated",[key stringByAppendingString:@"-panel"],paint,1/4.2f,1/3.2f),
                @1:PortPhoto(@"metal_plate_02",[key stringByAppendingString:@"-frame"],paint,.5f,.5f),
                @2:PortPhoto(@"photo_corrugated",[key stringByAppendingString:@"-fitting"],0xcfd4d9,.5f,.5f),
                @3:PortPhoto(@"metal_plate_02",[key stringByAppendingString:@"-rubber"],0x46484a,.65f,.65f),
                @4:PortPhoto(@"metal_plate_02",[key stringByAppendingString:@"-cab"],0x557c9c,.45f,.45f),
            };
            palettes[@(color)] = palette;
        }
    }
    NSString *path = gantry ? @"waterfront/gantry" : variant<4 ? @"waterfront/container20" : @"waterfront/container40";
    NSArray<SCNGeometry *> *models = LCPropModels(roots,path,palette);
    SCNGeometry *mesh=models.firstObject;
    if (models.count>1) mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:gantry ? 60 : 38]];
    return mesh;
}

static SCNGeometry *WasteModel(NSArray<NSURL *> *roots,NSString *name) {
    static NSDictionary<NSNumber *,SCNMaterial *> *palette,*householdPalette;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        // The HPR5 UVs encode 1.25 repeats/m for painted steel and
        // 2.5 repeats/m for the old 64-px hardware slots. Preserve physical
        // photo dimensions independently of the baked AO/UV charts.
        // A shared photographed steel finish, not a new painted image per bin.
        palette = @{
            @5:PortPhoto(@"metal_plate_02",@"waste-iron",0xd1d2cd,.4f,.4f),
            @6:PortPhoto(@"photo_corrugated",@"waste-steel",0xd3dadf,.5f,.5f),
            @7:PortPhoto(@"metal_plate_02",@"waste-lid-hardware",0x8c9196,.2f,.2f),
            @10:PortPhoto(@"photo_corrugated",@"waste-cream",0xffffff,.25f,.25f),
            @11:PortPhoto(@"photo_corrugated",@"waste-green",0x78bda9,.5f,.5f),
            @14:PortPhoto(@"photo_corrugated",@"waste-blue",0x72aef2,.5f,.5f),
        };
        // A domestic bin has a smooth moulded shell, not ribbed steel.
        // Reuse the flat weathered-metal photograph as subtle matte grain;
        // no new bitmap or UV atlas. The Lambert material remains matte.
        NSMutableDictionary *household=[palette mutableCopy];
        household[@11]=PortPhoto(@"metal_plate_02",@"waste-household-green",0x8cffbb,.4f,.4f);
        householdPalette=[household copy];
    });
    NSDictionary *finishes=[name isEqualToString:@"wheelieBin"] ? householdPalette : palette;
    NSArray<SCNGeometry *> *models=LCPropModels(roots,[@"street-props/" stringByAppendingString:name],finishes);
    SCNGeometry *mesh=models.firstObject;
    if (models.count>1) mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:22]];
    return mesh;
}

// Public-space kit uses existing CC0 photographic surfaces at world scale,
// keeping the HPR5 chart/AO contract. No separate bitmap for each paint color.
static SCNMaterial *PublicPhoto(NSString *source, NSString *name, uint32_t paint, float repeat) {
    static NSDictionary *maps;
    static dispatch_once_t once;
    dispatch_once(&once,^{maps=@{@"bungalow-siding":LCArchitecturePhoto(@"bungalow-siding",YES),
                                @"painted-weatherboard":LCArchitecturePhoto(@"painted-weatherboard",YES),
                                @"metal_plate_02":LCArchitecturePhoto(@"metal_plate_02",YES),
                                @"photo_concrete":LCArchitecturePhoto(@"photo_concrete",YES)};});
    SCNMaterial *material=[maps[source] copy];
    material.name=name;
    material.multiply.contents=LCCityPaint(paint,1);
    material.diffuse.contentsTransform=SCNMatrix4MakeScale(repeat,repeat,1);
    return material;
}

static SCNGeometry *PublicSpaceModel(NSArray<NSURL *> *roots,NSString *name) {
    static NSMutableDictionary<NSArray *,NSDictionary *> *sets,*paintedSets;
    static dispatch_once_t once;
    dispatch_once(&once,^{sets=[NSMutableDictionary dictionary];paintedSets=[NSMutableDictionary dictionary];});
    NSDictionary *palette;
    @synchronized (sets) {
        palette=sets[roots];
        if (!palette) {
            SCNMaterial *canvas=PropFinish(roots,@"coast/canvas.jpg",@"public-space-canopy",YES);
            // HPR5 uses 160px/m charts (0.625 repeats/m at 256px);
            // the canopy is visible material, not the untextured roof of a box.
            canvas.diffuse.contentsTransform=SCNMatrix4MakeScale(1.6f,1.6f,1);
            palette=@{
                @0:PublicPhoto(@"bungalow-siding",@"public-weathered-wood",0xfff8ef,.51f),
                @1:PublicPhoto(@"painted-weatherboard",@"public-painted-wood",0xffffff,.445f),
                @3:canvas,
                @5:PublicPhoto(@"metal_plate_02",@"public-iron",0x697b77,.4f),
                @6:PublicPhoto(@"metal_plate_02",@"public-steel",0xf1f1eb,.4f),
                @7:PublicPhoto(@"metal_plate_02",@"public-dark-matte",0x454947,.2f),
                @10:PublicPhoto(@"photo_concrete",@"public-mineral-foot",0xe7e2d7,.2f),
                @11:PublicPhoto(@"metal_plate_02",@"public-green",0x86b9aa,.4f),
                @12:PublicPhoto(@"metal_plate_02",@"public-ochre",0xffcf56,.4f),
                @13:PublicPhoto(@"metal_plate_02",@"public-red",0xff694c,.4f),
                @14:PublicPhoto(@"metal_plate_02",@"public-blue",0x77b5e3,.4f),
                @15:PublicPhoto(@"metal_plate_02",@"public-coating",0x798a89,.4f),
            };
            sets[roots]=palette;
            // Cabinet paint and net tape share a real pale metal photo.
            // Cache the override once per asset root, not once per prop.
            NSMutableDictionary *painted=[palette mutableCopy];
            painted[@10]=PublicPhoto(@"metal_plate_02",@"public-pale-painted-sheet",0xf7f0e2,.2f);
            paintedSets[roots]=[painted copy];
        }
        if ([name isEqualToString:@"vendorCart"] || [name isEqualToString:@"beachNet"]) palette=paintedSets[roots];
    }
    NSArray<SCNGeometry *> *models=LCPropModels(roots,[@"street-props/" stringByAppendingString:name],palette);
    SCNGeometry *mesh=models.firstObject;
    if(models.count>1)mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:30]];
    return mesh;
}

// Landmark tanks/silos share the same verified photographs as the rest of
// the city. Metric cylinder UVs wrap an integral number of photo repeats.
// Brightness is a material property (as for the existing poster surfaces),
// not a separately generated or baked colour texture per vessel.
static SCNGeometry *IndustrialModel(NSArray<NSURL *> *roots,NSString *name) {
    BOOL silo=[name isEqualToString:@"industrialSilo"], tall=[name isEqualToString:@"industrialTankTall"];
    RequireProp(silo || tall || [name isEqualToString:@"industrialTankLow"],name);
    static NSMutableDictionary<NSString *,NSDictionary *> *palettes;
    static NSDictionary *common;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        palettes=[NSMutableDictionary dictionary];
        SCNMaterial *roof=PublicPhoto(@"metal_plate_02",@"industrial-roof-steel",0xc7c5b9,.35f);
        roof.diffuse.intensity=1.68f;
        SCNMaterial *ladder=PublicPhoto(@"metal_plate_02",@"industrial-guard-painted-steel",0xf2cc81,.60f);
        ladder.diffuse.intensity=1.60f;
        common=@{
            @5:PublicPhoto(@"metal_plate_02",@"industrial-pipe-iron",0x9ca49f,.55f),
            @7:PublicPhoto(@"metal_plate_02",@"industrial-gasket",0x404547,.55f),
            @10:PublicPhoto(@"photo_concrete",@"industrial-foundation",0xd8d3c7,.25f),
            @12:ladder,
            @13:PublicPhoto(@"metal_plate_02",@"industrial-oxide-band",0xd58b6d,.42f),
            @15:roof,
        };
    });
    NSDictionary *palette;
    @synchronized (palettes) {
        palette=palettes[name];
        if (!palette) {
            NSString *key=silo ? @"industrial-shell-silo" : tall ? @"industrial-shell-tall" : @"industrial-shell-low";
            SCNMaterial *body=PublicPhoto(silo ? @"photo_concrete" : @"metal_plate_02",key,
                                           silo ? 0xf0f0e9 : tall ? 0xbfc4ae : 0xf1ede0,.30f);
            body.diffuse.intensity=silo ? 1.23f : tall ? 1.85f : 2.20f;
            NSMutableDictionary *set=[common mutableCopy];set[@6]=body;
            palette=[set copy];palettes[name]=palette;
        }
    }
    NSArray<SCNGeometry *> *models=LCPropModels(roots,[@"industrial/" stringByAppendingString:name],palette);
    SCNGeometry *mesh=models.firstObject;
    RequireProp(models.count==2,name);
    mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:115]];
    return mesh;
}

SCNGeometry *LCStreetProp(NSArray<NSURL *> *roots,NSString *name) {
    if ([name hasPrefix:@"industrial"]) return IndustrialModel(roots,name);
    if ([name hasPrefix:@"container"] || [name isEqualToString:@"gantry"]) return PortModel(roots,name);
    if ([@[@"dumpster",@"recycleDumpster",@"wheelieBin"] containsObject:name]) return WasteModel(roots,name);
    if ([@[@"parkSlide",@"parkRoundabout",@"parkPergola",@"beachChanging",@"beachNet",@"dockForklift",@"dockFence",@"vendorCart"] containsObject:name])
        return PublicSpaceModel(roots,name);
    static NSMutableDictionary<NSArray *,NSArray *> *sets;
    static dispatch_once_t once;
    dispatch_once(&once,^{ sets = [NSMutableDictionary dictionary]; });
    NSArray *set;
    @synchronized (sets) {
        set = sets[roots];
        if (!set) {
            NSDictionary *names = @{@0:@"wood1",@1:@"wood2",@3:@"fabric",@5:@"iron",@6:@"steel",@7:@"black",@8:@"brass",@9:@"post",
                                    @10:@"cream",@11:@"enamel",@12:@"gold",@13:@"red",@14:@"blue",@15:@"coating",@18:@"signs"};
            NSMutableDictionary *finishes = [NSMutableDictionary dictionary];
            [names enumerateKeysAndObjectsUsingBlock:^(NSNumber *slot,NSString *tile,BOOL *stop) {
                finishes[slot] = PropFinish(roots,[NSString stringWithFormat:@"street-props/%@.jpg",tile],
                                            tile,![tile isEqualToString:@"signs"]);
            }];
            NSMutableDictionary *lamps = [finishes mutableCopy];
            SCNMaterial *lens = [lamps[@10] copy];
            lens.name = @"lampLens";
            lens.emission.contents = lens.diffuse.contents;
            lens.emission.wrapS = lens.emission.wrapT = SCNWrapModeRepeat;
            lens.emission.mipFilter = SCNFilterModeLinear;
            lens.emission.intensity = .55;
            lamps[@10] = lens;
            SCNMaterial *canvas = PropFinish(roots,@"coast/canvas.jpg",@"beachCanvas",YES);
            canvas.doubleSided = YES;
            SCNMaterial *deck = PropFinish(roots,@"rail/deck.jpg",@"pierDeck",YES);
            // The pier and umbrella mast projections contain metres; the
            // original street kit UVs already encode their repeat density.
            set = @[finishes,lamps,@{@0:InMetres(finishes[@6],1.25f),@1:canvas},
                    @{@0:InMetres(deck,.5f),@1:InMetres(finishes[@0],1.25f),@2:InMetres(finishes[@10],2.5f)}];
            sets[roots] = set;
        }
    }
    BOOL parasol = [name isEqualToString:@"parasol"], pier = [name hasSuffix:@"Pier"];
    BOOL pierLamp = [name isEqualToString:@"pierLight"];
    NSString *folder = parasol ? @"coast/" : pier || pierLamp ? @"waterfront/" : @"street-props/";
    NSUInteger palette = parasol ? 2 : pier ? 3 : pierLamp || [name hasPrefix:@"lamp"] ? 1 : 0;
    NSArray<SCNGeometry *> *models = LCPropModels(roots,[folder stringByAppendingString:name],set[palette]);
    SCNGeometry *model = models.firstObject;
    if (models.count>1) model.levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:pier ? 38 : 22]];
    return model;
}
