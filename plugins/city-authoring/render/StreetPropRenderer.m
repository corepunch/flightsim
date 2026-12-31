#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"

static void RequireProp(BOOL valid,NSString *path) {
    if (!valid) [NSException raise:NSInternalInconsistencyException format:@"Missing or invalid prop: %@",path];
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

// The image registry already shares the immutable photo between finishes.
// Each tint owns only the surface state that differs.
static SCNMaterial *TintedPhoto(NSString *tile,NSString *name,uint32_t paint,float u,float v) {
    SCNMaterial *material=LCArchitecturePhoto(tile,YES);
    material.name=name;
    material.multiply.contents=LCCityPaint(paint,1);
    material.diffuse.contentsTransform=SCNMatrix4MakeScale(u,v,1);
    return material;
}
static SCNMaterial *SquarePhoto(NSString *tile,NSString *name,uint32_t paint,float repeat) {
    return TintedPhoto(tile,name,paint,repeat,repeat);
}

typedef SCNMaterial *(^LCPropMaterialRecipe)(NSNumber *slot);
@interface LCPropFinishMap : NSDictionary<NSNumber *,SCNMaterial *>
- (instancetype)initWithKeys:(NSArray<NSNumber *> *)keys resolve:(LCPropMaterialRecipe)resolve;
@end
@implementation LCPropFinishMap {
    NSArray<NSNumber *> *_keys;
    LCPropMaterialRecipe _resolve;
    NSMapTable<NSNumber *,SCNMaterial *> *_live;
}
- (instancetype)initWithKeys:(NSArray<NSNumber *> *)keys resolve:(LCPropMaterialRecipe)resolve {
    if ((self=[super init])) {
        _keys=[keys copy];_resolve=[resolve copy];
        _live=[NSMapTable strongToWeakObjectsMapTable];
    }
    return self;
}
- (NSUInteger)count { return _keys.count; }
- (NSEnumerator *)keyEnumerator { return _keys.objectEnumerator; }
- (SCNMaterial *)objectForKey:(NSNumber *)key {
    if (![_keys containsObject:key]) return nil;
    SCNMaterial *material=[_live objectForKey:key];
    if (!material) { material=_resolve(key);if(material)[_live setObject:material forKey:key]; }
    return material;
}
@end

static NSDictionary<NSNumber *,SCNMaterial *> *PropFinishMap(NSArray<NSNumber *> *keys,LCPropMaterialRecipe resolve) {
    return [[LCPropFinishMap alloc] initWithKeys:keys resolve:resolve];
}

@implementation LCStreetPropCatalog {
    NSArray<NSURL *> *_roots;
    id<MTLDevice> _device;
    NSMapTable<NSString *,SCNGeometry *> *_models;
    NSMutableDictionary<NSNumber *,NSDictionary *> *_port;
    NSDictionary *_waste,*_household,*_publicBase,*_publicPaint,*_industrialCommon;
    NSMutableDictionary<NSString *,NSDictionary *> *_industrial;
    NSArray *_street;
    __weak SCNMaterial *_lampLens;
    float _lensIntensity;
}
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots {return [self initWithRoots:roots device:nil];}
- (instancetype)initWithRoots:(NSArray<NSURL *> *)roots device:(id<MTLDevice>)device {
    if(!(self=[super init]))return nil;
    _device=device;_roots=[roots copy];_models=[NSMapTable strongToWeakObjectsMapTable];
    _port=[NSMutableDictionary dictionary];
    _industrial=[NSMutableDictionary dictionary];_lensIntensity=.55f;
    return self;
}
- (void)setLampIntensity:(float)value {
    _lensIntensity=value;_lampLens.emission.intensity=value;
}
- (SCNGeometry *)portModel:(NSString *)name {
    BOOL gantry = [name isEqualToString:@"gantry"];
    NSInteger variant = gantry ? 0 : [[name substringFromIndex:9] integerValue];
    RequireProp(gantry || (variant>=0 && variant<8),name);
    NSUInteger color = gantry ? 4 : variant%4;
    static const uint32_t paints[] = {0xd56e55,0x6799ce,0x91a665,0xe4ddca,0xe9bc58};
    uint32_t paint=paints[color];
    NSString *key=[NSString stringWithFormat:@"port-%lu",(unsigned long)color];
    NSDictionary *palette=_port[@(color)];
    if(!palette)palette=PropFinishMap(@[@0,@1,@2,@3,@4],^SCNMaterial *(NSNumber *slot) {
        // Corrugation follows the same metre-space photo on the
        // modelled side ribs and the distant flat silhouette. Rails
        // and rods use the separate worn-steel photo finish.
        switch(slot.integerValue){
            case 0:return TintedPhoto(@"photo_corrugated",[key stringByAppendingString:@"-panel"],paint,1/4.2f,1/3.2f);
            case 1:return TintedPhoto(@"metal_plate_02",[key stringByAppendingString:@"-frame"],paint,.5f,.5f);
            case 2:return TintedPhoto(@"photo_corrugated",[key stringByAppendingString:@"-fitting"],0xcfd4d9,.5f,.5f);
            case 3:return TintedPhoto(@"metal_plate_02",[key stringByAppendingString:@"-rubber"],0x46484a,.65f,.65f);
            default:return TintedPhoto(@"metal_plate_02",[key stringByAppendingString:@"-cab"],0x557c9c,.45f,.45f);
        }
    });
    _port[@(color)]=palette;
    NSString *path = gantry ? @"waterfront/gantry" : variant<4 ? @"waterfront/container20" : @"waterfront/container40";
    NSArray<SCNGeometry *> *models = LCPropModelsOnDevice(_roots,path,palette,_device);
    SCNGeometry *mesh=models.firstObject;
    if (models.count>1) mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:gantry ? 60 : 38]];
    return mesh;
}

- (SCNGeometry *)wasteModel:(NSString *)name {
    BOOL household=[name isEqualToString:@"wheelieBin"];
    if(!_waste)_waste=PropFinishMap(@[@5,@6,@7,@10,@11,@14],^SCNMaterial *(NSNumber *slot) {
        // The HPR5 UVs encode 1.25 repeats/m for painted steel and
        // 2.5 repeats/m for the old 64-px hardware slots. Preserve physical
        // photo dimensions independently of the baked AO/UV charts.
        // A shared photographed steel finish, not a new painted image per bin.
        switch(slot.integerValue){
            case 5:return TintedPhoto(@"metal_plate_02",@"waste-iron",0xd1d2cd,.4f,.4f);
            case 6:return TintedPhoto(@"photo_corrugated",@"waste-steel",0xd3dadf,.5f,.5f);
            case 7:return TintedPhoto(@"metal_plate_02",@"waste-lid-hardware",0x8c9196,.2f,.2f);
            case 10:return TintedPhoto(@"photo_corrugated",@"waste-cream",0xffffff,.25f,.25f);
            case 11:return TintedPhoto(@"photo_corrugated",@"waste-green",0x78bda9,.5f,.5f);
            default:return TintedPhoto(@"photo_corrugated",@"waste-blue",0x72aef2,.5f,.5f);
        }
    });
    if(household&&!_household){
        NSDictionary *base=_waste;
        _household=PropFinishMap(@[@5,@6,@7,@10,@11,@14],^SCNMaterial *(NSNumber *slot) {
            if(slot.integerValue==11)return TintedPhoto(@"metal_plate_02",@"waste-household-green",0x8cffbb,.4f,.4f);
            return base[slot];
        });
    }
    NSDictionary *finishes=household?_household:_waste;
    NSArray<SCNGeometry *> *models=LCPropModelsOnDevice(_roots,[@"street-props/" stringByAppendingString:name],finishes,_device);
    SCNGeometry *mesh=models.firstObject;
    if (models.count>1) mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:22]];
    return mesh;
}

- (SCNGeometry *)publicModel:(NSString *)name {
    BOOL painted=[name isEqualToString:@"vendorCart"]||[name isEqualToString:@"beachNet"];
    NSArray<NSURL *> *roots=_roots;
    if(!_publicBase)_publicBase=PropFinishMap(@[@0,@1,@3,@5,@6,@7,@10,@11,@12,@13,@14,@15],^SCNMaterial *(NSNumber *slot) {
        switch(slot.integerValue){
            case 0:return SquarePhoto(@"bungalow-siding",@"public-weathered-wood",0xfff8ef,.51f);
            case 1:return SquarePhoto(@"painted-weatherboard",@"public-painted-wood",0xffffff,.445f);
            case 3:{SCNMaterial *canvas=PropFinish(roots,@"coast/canvas.jpg",@"public-space-canopy",YES);canvas.diffuse.contentsTransform=SCNMatrix4MakeScale(1.6f,1.6f,1);return canvas;}
            case 5:return SquarePhoto(@"metal_plate_02",@"public-iron",0x697b77,.4f);
            case 6:return SquarePhoto(@"metal_plate_02",@"public-steel",0xf1f1eb,.4f);
            case 7:return SquarePhoto(@"metal_plate_02",@"public-dark-matte",0x454947,.2f);
            case 10:return SquarePhoto(@"photo_concrete",@"public-mineral-foot",0xe7e2d7,.2f);
            case 11:return SquarePhoto(@"metal_plate_02",@"public-green",0x86b9aa,.4f);
            case 12:return SquarePhoto(@"metal_plate_02",@"public-ochre",0xffcf56,.4f);
            case 13:return SquarePhoto(@"metal_plate_02",@"public-red",0xff694c,.4f);
            case 14:return SquarePhoto(@"metal_plate_02",@"public-blue",0x77b5e3,.4f);
            default:return SquarePhoto(@"metal_plate_02",@"public-coating",0x798a89,.4f);
        }
    });
    if(painted&&!_publicPaint){
        NSDictionary *base=_publicBase;
        _publicPaint=PropFinishMap(@[@0,@1,@3,@5,@6,@7,@10,@11,@12,@13,@14,@15],^SCNMaterial *(NSNumber *slot) {
            if(slot.integerValue==10)return SquarePhoto(@"metal_plate_02",@"public-pale-painted-sheet",0xf7f0e2,.2f);
            return base[slot];
        });
    }
    NSDictionary *palette=painted?_publicPaint:_publicBase;
    NSArray<SCNGeometry *> *models=LCPropModelsOnDevice(_roots,[@"street-props/" stringByAppendingString:name],palette,_device);
    SCNGeometry *mesh=models.firstObject;
    if(models.count>1)mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:30]];
    return mesh;
}

// Landmark tanks/silos share the same verified photographs as the rest of
// the city. Metric cylinder UVs wrap an integral number of photo repeats.
// Brightness is a material property (as for the existing poster surfaces),
// not a separately generated or baked colour texture per vessel.
- (SCNGeometry *)industrialModel:(NSString *)name {
    BOOL silo=[name isEqualToString:@"industrialSilo"], tall=[name isEqualToString:@"industrialTankTall"];
    RequireProp(silo || tall || [name isEqualToString:@"industrialTankLow"],name);
    NSDictionary *palette=_industrial[name];
    if(!_industrialCommon)_industrialCommon=PropFinishMap(@[@5,@7,@10,@12,@13,@15],^SCNMaterial *(NSNumber *slot) {
        switch(slot.integerValue){
            case 5:return SquarePhoto(@"metal_plate_02",@"industrial-pipe-iron",0x9ca49f,.55f);
            case 7:return SquarePhoto(@"metal_plate_02",@"industrial-gasket",0x404547,.55f);
            case 10:return SquarePhoto(@"photo_concrete",@"industrial-foundation",0xd8d3c7,.25f);
            case 12:{SCNMaterial *ladder=SquarePhoto(@"metal_plate_02",@"industrial-guard-painted-steel",0xf2cc81,.60f);ladder.diffuse.intensity=1.60f;return ladder;}
            case 13:return SquarePhoto(@"metal_plate_02",@"industrial-oxide-band",0xd58b6d,.42f);
            default:{SCNMaterial *roof=SquarePhoto(@"metal_plate_02",@"industrial-roof-steel",0xc7c5b9,.35f);roof.diffuse.intensity=1.68f;return roof;}
        }
    });
    NSDictionary *common=_industrialCommon;
    if(!palette)palette=PropFinishMap(@[@5,@6,@7,@10,@12,@13,@15],^SCNMaterial *(NSNumber *slot) {
        if(slot.integerValue!=6)return common[slot];
        NSString *key=silo ? @"industrial-shell-silo" : tall ? @"industrial-shell-tall" : @"industrial-shell-low";
        SCNMaterial *body=SquarePhoto(silo ? @"photo_concrete" : @"metal_plate_02",key,
                                       silo ? 0xf0f0e9 : tall ? 0xbfc4ae : 0xf1ede0,.30f);
        body.diffuse.intensity=silo ? 1.23f : tall ? 1.85f : 2.20f;return body;
    });
    _industrial[name]=palette;
    NSArray<SCNGeometry *> *models=LCPropModelsOnDevice(_roots,[@"industrial/" stringByAppendingString:name],palette,_device);
    SCNGeometry *mesh=models.firstObject;
    RequireProp(models.count==2,name);
    mesh.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:115]];
    return mesh;
}

- (SCNGeometry *)loadNamed:(NSString *)name {
    if ([name hasPrefix:@"industrial"]) return [self industrialModel:name];
    if ([name hasPrefix:@"container"] || [name isEqualToString:@"gantry"]) return [self portModel:name];
    if ([@[@"dumpster",@"recycleDumpster",@"wheelieBin"] containsObject:name]) return [self wasteModel:name];
    if ([@[@"parkSlide",@"parkRoundabout",@"parkPergola",@"beachChanging",@"beachNet",@"dockForklift",@"dockFence",@"vendorCart"] containsObject:name])
        return [self publicModel:name];
    if(!_street){
        NSDictionary *names = @{@0:@"wood1",@1:@"wood2",@3:@"fabric",@5:@"iron",@6:@"steel",@7:@"black",@8:@"brass",@9:@"post",
                                @10:@"cream",@11:@"enamel",@12:@"gold",@13:@"red",@14:@"blue",@15:@"coating",@18:@"signs",
                                @20:@"enamelSlats",@21:@"walnutSlats"};
        NSArray *slots=[names.allKeys sortedArrayUsingSelector:@selector(compare:)];
        NSArray<NSURL *> *roots=_roots;
        NSDictionary *finishes=PropFinishMap(slots,^SCNMaterial *(NSNumber *slot) {
            NSString *tile=names[slot];
            return PropFinish(roots,[NSString stringWithFormat:@"street-props/%@.jpg",tile],
                              tile,![tile isEqualToString:@"signs"]);
        });
        __weak typeof(self) weakSelf=self;
        NSDictionary *lamps=PropFinishMap(slots,^SCNMaterial *(NSNumber *slot) {
            SCNMaterial *base=finishes[slot];
            if(slot.integerValue!=10)return base;
            SCNMaterial *lens=[base copy];lens.name=@"lampLens";
            lens.emission.contents=lens.diffuse.contents;
            lens.emission.wrapS=lens.emission.wrapT=SCNWrapModeRepeat;
            lens.emission.mipFilter=SCNFilterModeLinear;
            typeof(self) owner=weakSelf;
            if(owner){owner->_lampLens=lens;lens.emission.intensity=owner->_lensIntensity;}
            return lens;
        });
        NSDictionary *coast=PropFinishMap(@[@0,@1],^SCNMaterial *(NSNumber *slot) {
            if(slot.integerValue==0)return InMetres(finishes[@6],1.25f);
            SCNMaterial *canvas=PropFinish(roots,@"coast/canvas.jpg",@"beachCanvas",YES);
            canvas.doubleSided=YES;return canvas;
        });
        NSDictionary *pier=PropFinishMap(@[@0,@1,@2],^SCNMaterial *(NSNumber *slot) {
            if(slot.integerValue==0){SCNMaterial *deck=PropFinish(roots,@"rail/deck.jpg",@"pierDeck",YES);return InMetres(deck,.5f);}
            if(slot.integerValue==1)return InMetres(finishes[@0],1.25f);
            return InMetres(finishes[@10],2.5f);
        });
        _street = @[finishes,lamps,coast,pier];
    }
    BOOL parasol = [name isEqualToString:@"parasol"], pier = [name hasSuffix:@"Pier"];
    BOOL pierLamp = [name isEqualToString:@"pierLight"];
    NSString *folder = parasol ? @"coast/" : pier || pierLamp ? @"waterfront/" : @"street-props/";
    NSUInteger palette = parasol ? 2 : pier ? 3 : pierLamp || [name hasPrefix:@"lamp"] ? 1 : 0;
    NSArray<SCNGeometry *> *models = LCPropModelsOnDevice(_roots,[folder stringByAppendingString:name],_street[palette],_device);
    SCNGeometry *model = models.firstObject;
    if (models.count>1) model.levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:models[1] worldSpaceDistance:pier ? 38 : 22]];
    return model;
}

- (SCNGeometry *)geometryNamed:(NSString *)name {
    // All callers use their presentation's scene thread. A lamp queried for its
    // real emitting geometry is the same model the street pass draws.
    SCNGeometry *g=[_models objectForKey:name];
    if(!g){g=[self loadNamed:name];if(g)[_models setObject:g forKey:name];}
    return g;
}
@end
