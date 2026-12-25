#import "LCBuilding.h"

static NSURL *textureDirectory;

void LCSetBuildingTextureDirectory(NSURL *directory) {
    NSCParameterAssert(!textureDirectory);
    textureDirectory = directory.URLByStandardizingPath;
}

NSURL *LCBuildingTextureDirectory(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *relative = @"plugins/buildings/textures";
        NSURL *cwd = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath isDirectory:YES];
        NSMutableArray *roots = [NSMutableArray array];
        if (textureDirectory) {
            [roots addObject:textureDirectory];
        } else {
            NSURL *bundle = NSBundle.mainBundle.resourceURL;
            if (bundle) [roots addObject:[bundle URLByAppendingPathComponent:relative]];
            [roots addObject:[cwd URLByAppendingPathComponent:relative]];
            [roots addObject:[cwd URLByAppendingPathComponent:@"textures"]];
        }
        for (NSURL *root in roots) {
            if ([NSFileManager.defaultManager fileExistsAtPath:[root URLByAppendingPathComponent:@"catalog.json"].path]) {
                textureDirectory = root;
                return;
            }
        }
        [NSException raise:NSInternalInconsistencyException format:@"Missing building texture catalogue in %@", roots];
    });
    return textureDirectory;
}

NSURL *LCBuildingTextureFile(NSString *name) {
    NSCParameterAssert(name.length && ![name containsString:@"/"] &&
                       ![name isEqualToString:@"."] && ![name isEqualToString:@".."]);
    return [LCBuildingTextureDirectory() URLByAppendingPathComponent:name];
}

NSDictionary *LCArchitectureCatalog(void) {
    static NSDictionary *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *error;
        NSData *bytes = [NSData dataWithContentsOfURL:LCBuildingTextureFile(@"catalog.json") options:0 error:&error];
        if (bytes) catalog = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:&error];
        if (![catalog isKindOfClass:NSDictionary.class] || ![catalog[@"facades"] isKindOfClass:NSArray.class] ||
            ![catalog[@"choices"] isKindOfClass:NSArray.class] || ![catalog[@"bays"] isKindOfClass:NSArray.class] ||
            ![catalog[@"panels"] isKindOfClass:NSArray.class] || ![catalog[@"textures"] isKindOfClass:NSArray.class]) {
            [NSException raise:NSInternalInconsistencyException format:@"Invalid architecture catalogue: %@", error];
        }
    });
    return catalog;
}

static NSDictionary *LCDistrictArtLibrary(void) {
    static NSDictionary *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSData *bytes=[NSData dataWithContentsOfURL:LCBuildingTextureFile(@"district-art.json")];
        // A non-city viewer may have no optional library. An explicit nonzero
        // plan ID will then be rejected by the packet reader, never randomized.
        if (!bytes) {library=@{};return;}
        NSError *error=nil;
        NSDictionary *data=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:&error];
        if (![data isKindOfClass:NSDictionary.class] || [data[@"version"] intValue]!=1 ||
            ![data[@"profiles"] isKindOfClass:NSArray.class] || ![data[@"familyBlind"] isKindOfClass:NSDictionary.class])
            [NSException raise:NSInternalInconsistencyException format:@"Invalid district facade library: %@",error];
        NSMutableDictionary *profiles=[NSMutableDictionary dictionary];
        for (NSDictionary *profile in data[@"profiles"]) {
            NSNumber *key=profile[@"id"];
            if(!key || key.integerValue<1 || key.integerValue>255 || profiles[key])
                [NSException raise:NSInternalInconsistencyException format:@"Invalid district facade identifier %@",key];
            profiles[key]=profile;
        }
        NSMutableDictionary *sections=[NSMutableDictionary dictionary];
        NSMutableArray *swatches=[NSMutableArray array];
        for (NSDictionary *row in data[@"groundSectionsMetres"]) {
            NSNumber *face=row[@"face"], *cap=row[@"cap"], *height=row[@"bandHeight"];
            if (![face isKindOfClass:NSNumber.class] || ![cap isKindOfClass:NSNumber.class] || ![height isKindOfClass:NSNumber.class] ||
                !(face.floatValue>0 && face.floatValue<=cap.floatValue && cap.floatValue<=.20f &&
                height.floatValue>=0 && height.floatValue<=.25f && ((height.floatValue>0)==(cap.floatValue>face.floatValue))))
                [NSException raise:NSInternalInconsistencyException format:@"Invalid ground section %@",row];
            NSDictionary *stone=row[@"masonryPx"];
            if (![stone isKindOfClass:NSDictionary.class] || !stone.count)
                [NSException raise:NSInternalInconsistencyException format:@"Missing ground masonry swatches %@",row];
            for (NSString *name in [stone.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                LCGroundSection section={face.floatValue,cap.floatValue,height.floatValue,(NSInteger)swatches.count};
                NSNumber *grid=@(LCFacadeNamed(name));
                if (sections[grid]) [NSException raise:NSInternalInconsistencyException format:@"Duplicate ground section for %@",name];
                NSArray *rect=stone[name],*size=LCFittedFacades()[grid.integerValue][@"size"];
                if(![rect isKindOfClass:NSArray.class] || rect.count!=4 || [rect[0] intValue]<0 || [rect[1] intValue]<0 ||
                   [rect[2] intValue]>[size[0] intValue] || [rect[3] intValue]>[size[1] intValue] ||
                   [rect[2] intValue]-[rect[0] intValue]<2 || [rect[3] intValue]-[rect[1] intValue]<2)
                    [NSException raise:NSInternalInconsistencyException format:@"Invalid masonry swatch %@ %@",name,rect];
                [swatches addObject:@{@"grid":grid,@"rect":rect}];
                sections[grid]=[NSValue valueWithBytes:&section objCType:@encode(LCGroundSection)];
            }
        }
        library=@{@"profiles":[profiles copy],@"familyBlind":data[@"familyBlind"],@"groundSections":sections,@"swatches":swatches};
    });
    return library;
}

NSDictionary *LCDistrictArtProfile(uint8_t identifier) {
    return identifier ? LCDistrictArtLibrary()[@"profiles"][@(identifier)] : nil;
}

static NSInteger LCGroundMaterialStart(void) {return LCMeshPhotoPierStart()+LCPhotoElevationCatalog().count;}

NSArray<SCNMaterial *> *LCGroundSectionMaterials(void) {
    static NSArray *materials;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSMutableArray *rows=[NSMutableArray array];
        for (NSDictionary *swatch in LCDistrictArtLibrary()[@"swatches"]) {
            NSDictionary *fit=LCFittedFacades()[[swatch[@"grid"] integerValue]];
            NSString *name=fit[@"name"];NSArray *r=swatch[@"rect"];
            CGRect box=CGRectMake([r[0] floatValue],[r[1] floatValue],
                [r[2] floatValue]-[r[0] floatValue],[r[3] floatValue]-[r[1] floatValue]);
            SCNMaterial *m=LCMasonrySwatch(LCBuildingTextureFile([name stringByAppendingPathExtension:@"jpg"]).path,name,box);
            // Metric UVs on band/returns. Retain the photographed ground
            // course grain at a nominal four-metre storey, not one tile/metre.
            float pixelsPerMetre=[fit[@"size"][1] floatValue]/(4.f*[fit[@"rows"] floatValue]);
            m.diffuse.contentsTransform=SCNMatrix4MakeScale(pixelsPerMetre/box.size.width,pixelsPerMetre/box.size.height,1);
            [rows addObject:m];
        }
        materials=[rows copy];
    });return materials;
}

LCGroundSection LCGroundSectionForGrid(NSInteger grid) {
    LCGroundSection result={0};
    [LCDistrictArtLibrary()[@"groundSections"][@(grid)] getValue:&result size:sizeof(result)];
    if(result.face) result.finish+=LCGroundMaterialStart();
    return result;
}

NSString *LCDistrictArtFamilyBlind(NSString *family) {
    return LCDistrictArtLibrary()[@"familyBlind"][family];
}

NSInteger LCArchitecturePanelNamed(NSString *name) {
    static NSDictionary *indices;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *map=[NSMutableDictionary dictionary];
        [LCArchitectureCatalog()[@"panels"] enumerateObjectsUsingBlock:^(NSDictionary *panel,NSUInteger i,BOOL *stop){
            (void)stop;map[panel[@"name"]]=@(LCMeshPanelStart()+i);
        }];
        indices=[map copy];
    });
    NSNumber *slot=indices[name];
    if(!slot) [NSException raise:NSInternalInconsistencyException format:@"Unknown panel %@",name];
    return slot.integerValue;
}

// Repeating grids occupy paired wall/glazing slots. Complete elevations
// use their own materials, while both come from the same facade list.
NSArray<NSDictionary *> *LCFittedFacades(void) {
    static NSArray *grids;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *entry in LCArchitectureCatalog()[@"facades"]) {
            if (entry[@"columns"]) [items addObject:entry];
        }
        grids = [items copy];
    });
    return grids;
}

static NSDictionary<NSString *, NSNumber *> *LCFacadeNames(void) {
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *index = [NSMutableDictionary dictionary];
        [LCFittedFacades() enumerateObjectsUsingBlock:^(NSDictionary *fit, NSUInteger i, BOOL *stop) {
            (void)stop;
            index[fit[@"name"]] = @(i);
        }];
        names = [index copy];
    });
    return names;
}

NSInteger LCFacadeNamed(NSString *name) {
    NSNumber *index = LCFacadeNames()[[name stringByAppendingString:@"-facade"]];
    NSCAssert(index, @"Unknown facade %@", name);
    return index.integerValue;
}

static NSString *LCFacadeChoiceName(NSInteger skyline, NSInteger floors) {
    if (skyline == LCMeshHotelSkyline) return floors >= 8 ? @"tower" : @"hotel";
    if (skyline == LCMeshApartmentSkyline) return @"apartments";
    if (skyline == LCMeshHistoricBrickSkyline) return @"brick";
    NSArray *styles = @[@"mid", @"stucco", @"office", @"industrial", @"poor", @"modern", @"rich", @"historic"];
    NSCParameterAssert(skyline >= 12 && skyline - 12 < (NSInteger)styles.count);
    return styles[skyline - 12];
}

NSArray<NSNumber *> *LCFacadeChoices(NSInteger skyline, NSInteger floors) {
    static NSDictionary *choices;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *groups = [NSMutableDictionary dictionary];
        for (NSDictionary *choice in LCArchitectureCatalog()[@"choices"]) {
            NSMutableArray *images = [NSMutableArray array];
            for (NSString *name in choice[@"names"]) [images addObject:LCFacadeNames()[name]];
            groups[choice[@"use"]] = [images copy];
        }
        choices = [groups copy];
    });
    return choices[LCFacadeChoiceName(skyline, floors)];
}

NSArray<NSNumber *> *LCFacadeRow(NSInteger skyline, NSInteger floors) {
    NSArray *primary = LCFacadeChoices(skyline, floors);
    NSString *use = LCFacadeChoiceName(skyline, floors);
    if ([@[@"office", @"modern", @"industrial", @"tower", @"hotel"] containsObject:use]) return primary;
    NSMutableOrderedSet *images = [NSMutableOrderedSet orderedSetWithArray:primary];
    for (NSString *name in @[@"course-facade", @"pier-facade", @"shaft-facade", @"claret-facade",
                             @"dock-facade", @"concrete-facade", @"oxide-facade", @"slate-facade"]) {
        NSNumber *index = LCFacadeNames()[name];
        if (index) [images addObject:index];
    }
    return images.array;
}

NSInteger LCMeshFittedWindowStart(void) { return LCMeshFittedFacadeStart + [LCFittedFacades() count]; }
NSInteger LCMeshBayStart(void) { return LCMeshFittedWindowStart() + [LCFittedFacades() count]; }
NSInteger LCMeshPanelStart(void) { return LCMeshBayStart() + [LCArchitectureCatalog()[@"bays"] count]; }
NSInteger LCMeshWeatheredPlaster(void) { return LCMeshPanelStart() + [LCArchitectureCatalog()[@"panels"] count]; }
NSInteger LCMeshCleanPlaster(void) { return LCMeshWeatheredPlaster() + 1; }
NSInteger LCMeshPlasterTrim(void) { return LCMeshCleanPlaster() + 1; }
NSInteger LCMeshElevationStart(void) { return LCMeshPlasterTrim() + 1; }
static NSInteger LCNightMarqueeStart(void) { return LCMeshElevationStart() + LCPhotoElevationCatalog().count; }
NSDictionary *LCNightMarqueeProfile(NSInteger sourceSlot) {
    if (!LCMeshIsStorefront(sourceSlot)) return nil;
    NSDictionary *entry=LCArchitectureCatalog()[@"bays"][sourceSlot-LCMeshBayStart()];
    for (NSDictionary *mark in entry[@"features"]) {
        if (![mark[@"kind"] isEqual:@"marquee"] || ![mark[@"nightEmission"] isKindOfClass:NSNumber.class]) continue;
        float strength=[mark[@"nightEmission"] floatValue];
        if (strength>0 && strength<=.65f) return mark;
    }
    return nil;
}
NSArray<NSNumber *> *LCNightMarqueeSources(void) {
    static NSArray<NSNumber *> *sources;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *items=[NSMutableArray array];
        for (NSInteger slot=LCMeshBayStart();slot<LCMeshPanelStart();slot++)
            if (LCNightMarqueeProfile(slot)) [items addObject:@(slot)];
        sources=[items copy];
    });
    return sources;
}
NSInteger LCNightMarqueeSlot(NSInteger sourceSlot) {
    NSUInteger index=[LCNightMarqueeSources() indexOfObject:@(sourceSlot)];
    return index==NSNotFound ? sourceSlot : LCNightMarqueeStart()+(NSInteger)index;
}
NSInteger LCMeshPhotoPierStart(void) {return LCNightMarqueeStart()+LCNightMarqueeSources().count;}
NSInteger LCMeshLandmarkAshlar(void) {return LCGroundMaterialStart()+[LCDistrictArtLibrary()[@"swatches"] count];}
NSInteger LCMeshLandmarkStainedGlass(void) {return LCMeshLandmarkAshlar()+1;}
NSInteger LCMeshLandmarkClock(void) {return LCMeshLandmarkStainedGlass()+1;}
NSInteger LCStreetArtPageForIndex(NSInteger index) {
    NSCAssert(index>=0 && index<28,@"Unknown authored graffiti cell");
    // Small 256² cells group 2×2 per page. Four wide 512×256
    // murals occupy the two complete bottom pages, with no resampling.
    return index<24 ? (index/8)*2+(index%4)/2 : 6+(index-24)%2;
}
NSInteger LCMeshStreetArtPageStart(void) {
    static NSInteger start;static dispatch_once_t once;
    dispatch_once(&once,^{start=LCMeshLandmarkClock()+1;});return start;
}
NSInteger LCMeshStreetArtPageSlot(NSInteger page, BOOL overpaint) {
    NSCAssert(page>=0 && page<LCStreetArtPageCount,@"Invalid graffiti page");
    if (!overpaint && !page) return LCMeshStreetArt;
    return LCMeshStreetArtPageStart()+(overpaint?LCStreetArtPageCount-1+page:page-1);
}
NSInteger LCStreetArtPageForSlot(NSInteger slot) {
    if (slot==LCMeshStreetArt)return 0;
    NSInteger i=slot-LCMeshStreetArtPageStart();
    if (i<0 || i>=2*LCStreetArtPageCount-1)return -1;
    return i<LCStreetArtPageCount-1 ? i+1 : i-(LCStreetArtPageCount-1);
}
BOOL LCMeshIsStreetArt(NSInteger slot) {return LCStreetArtPageForSlot(slot)>=0;}
BOOL LCMeshIsStreetArtOverpaint(NSInteger slot) {
    return slot>=LCMeshStreetArtPageStart()+LCStreetArtPageCount-1 && slot<LCMeshStreetArtPageStart()+2*LCStreetArtPageCount-1;
}
vector_float2 LCStreetArtAtlasUV(NSInteger slot, vector_float2 pageUV) {
    NSInteger page=LCStreetArtPageForSlot(slot);
    NSCAssert(page>=0,@"Not a graffiti page material");
    return (pageUV+LC2(page%2,page/2))/LC2(2,4);
}
NSInteger LCMeshMaterialCount(void) {return LCMeshStreetArtPageStart()+2*LCStreetArtPageCount-1;}
BOOL LCMeshIsPhotoPier(NSInteger slot) {return slot>=LCMeshPhotoPierStart() && slot<LCGroundMaterialStart();}
BOOL LCMeshIsFittedFacade(NSInteger slot) { return slot >= LCMeshFittedFacadeStart && slot < LCMeshFittedWindowStart(); }
BOOL LCMeshIsFittedWindow(NSInteger slot) { return slot >= LCMeshFittedWindowStart() && slot < LCMeshBayStart(); }
BOOL LCMeshIsStorefront(NSInteger slot) { return slot >= LCMeshBayStart() && slot < LCMeshPanelStart(); }
BOOL LCMeshIsElevation(NSInteger slot) { return slot >= LCMeshElevationStart() && slot < LCNightMarqueeStart(); }


static NSInteger LCPanelSlot(LCRegionalBuilding *plan) {
    NSArray *authored=LCDistrictArtProfile(plan.districtArt)[@"industrialPanels"];
    if(plan.style==LCBuildingStyleFactory && plan.facade.profile==LCBuildingFacadeStandard && authored.count)
        return LCArchitecturePanelNamed(authored[((uint64_t)LCFacadeMix(plan.seed ^ 0x1ccb72u)*authored.count)>>32]);
    NSString *finish = plan.facade.profile == LCBuildingFacadeMetal || plan.style == LCBuildingStyleFactory ? @"metal" : @"mineral";
    NSArray *panels = LCArchitectureCatalog()[@"panels"];
    NSMutableArray<NSNumber *> *options = [NSMutableArray array];
    for (NSUInteger i = 0; i < panels.count; i++) {
        if ([panels[i][@"finish"] isEqualToString:finish]) [options addObject:@(i)];
    }
    return LCMeshPanelStart() + options[(plan.seed >> 8) % options.count].integerValue;
}

NSInteger LCBlindWallSlot(LCRegionalBuilding *plan) {
    if (LCDetachedUse(plan.use)) return LCHouseWallSlot(plan);
    if (plan.style==LCBuildingStyleIndustrialStack || plan.style==LCBuildingStyleMarketHall || plan.style==LCBuildingStyleHeritage || plan.style==LCBuildingStyleIndustrialLandmark) return LCMeshBrick;
    if (plan.style==LCBuildingStyleIndustrialSilo) {
        NSArray *panels=LCArchitectureCatalog()[@"panels"];
        for (NSInteger i=0;i<panels.count;i++) if ([panels[i][@"name"] isEqual:@"photo_corrugated"]) return LCMeshPanelStart()+i;
        [NSException raise:NSInternalInconsistencyException format:@"Missing original corrugated silo material"];
    }
    if (plan.style==LCBuildingStyleModernGlass) return 8;
    if (plan.style >= LCBuildingStyleArtDeco) return LCMeshLandmarkAshlar();
    switch (plan.facade.profile) {
        case LCBuildingFacadeMetal: return LCPanelSlot(plan);
        case LCBuildingFacadeMasonry: return LCMeshBrick;
        case LCBuildingFacadePaint: return LCMeshWeatheredPlaster();
        case LCBuildingFacadeStandard: {
            if (plan.style==LCBuildingStyleFactory) return LCPanelSlot(plan);
            NSDictionary *art=LCDistrictArtProfile(plan.districtArt);
            if(art && !plan.open && plan.use!=LCBuildingUseGarage && plan.use!=LCBuildingUseSkybridge) {
                // The photograph and opaque walls use the same material family;
                // a glass curtain wall still needs solid concrete party walls.
                NSString *finish=art[@"blind"];
                if(plan.floors>1) finish=LCDistrictArtFamilyBlind(LCPhotoSeries(plan.photographicSource.record.name)) ?: finish;
                if([finish isEqual:@"brick"]) return LCMeshBrick;
                if([finish isEqual:@"plaster"]) return LCMeshWeatheredPlaster();
                if([finish isEqual:@"concrete"]) return 8;
            }
            if (plan.style == LCBuildingStyleModern) return LCPanelSlot(plan);
            if (plan.use == LCBuildingUseGarage) return 8;
            if (plan.usesHistoricBrick) return LCMeshBrick;
            if (plan.style == LCBuildingStyleStucco || plan.style == LCBuildingStyleVilla) return LCMeshWeatheredPlaster();
            return 8;
        }
    }
}

vector_float2 LCFacadeOrigin(LCRegionalBuilding *plan, NSInteger facade) {
    NSDictionary *fit = LCFittedFacades()[facade];
    NSInteger columns = [fit[@"columns"] integerValue], rows = [fit[@"rows"] integerValue];
    uint32_t code = LCFacadeMix(plan.seed ^ 0x51ed15ed);
    NSInteger courses = plan.floors - 1;
    NSInteger row = courses > rows ? (rows - courses % rows) % rows : (code >> 8) % rows;
    return LC2(code % columns, row);
}

NSInteger LCPlanBaseSkyline(LCRegionalBuilding *plan) {
    if (plan.use == LCBuildingUseHotel) return LCMeshHotelSkyline;
    if (plan.usesHistoricBrick) return LCMeshHistoricBrickSkyline;
    if (plan.use == LCBuildingUseApartments && plan.wear > 0 && plan.floors > 1) return LCMeshApartmentSkyline;
    if (plan.style == LCBuildingStyleArtDeco) return 12 + LCBuildingStyleOffice;
    if (plan.style == LCBuildingStyleGrandHotel) return LCMeshHotelSkyline;
    if (plan.style == LCBuildingStyleGothic || plan.style==LCBuildingStyleClassicalCivic || plan.style==LCBuildingStyleHeritage || plan.style==LCBuildingStyleCivicClock) return 12 + LCBuildingStyleHistoric;
    if (plan.style==LCBuildingStyleSeasideHotel) return LCMeshHotelSkyline;
    if (plan.style==LCBuildingStyleMarketHall || plan.style==LCBuildingStyleIndustrialLandmark || plan.style==LCBuildingStyleIndustrialStack || plan.style==LCBuildingStyleIndustrialSilo) return 12+LCBuildingStyleFactory;
    if (plan.style==LCBuildingStyleModernGlass || plan.style==LCBuildingStyleMaritime || plan.style==LCBuildingStyleMaritimeLantern) return 12+LCBuildingStyleModern;
    return 12 + plan.style;
}

NSInteger LCPlanFacadeImage(LCRegionalBuilding *plan) {
    NSDictionary *art=LCDistrictArtProfile(plan.districtArt);
    NSArray *local=art[plan.style==LCBuildingStyleFactory?@"industrialBase":@"base"];
    // Real shop photos and entrance/garage fitting are independent of these
    // sashes; industry draws from its own measured industrial vocabulary.
    if(local.count && !plan.open && plan.use!=LCBuildingUseGarage && plan.use!=LCBuildingUseSkybridge)
        return LCFacadeNamed(local[((uint64_t)LCFacadeMix(plan.seed ^ 0xe7154u)*local.count)>>32]);
    NSArray<NSNumber *> *options = LCFacadeRow(LCPlanBaseSkyline(plan), plan.floors);
    return options[LCFacadeMix(plan.seed) % options.count].integerValue;
}
