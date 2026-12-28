#import "BreachDepot.h"
#import "BreachDepotMesh.h"
#include <limits.h>
#import "Shared.h"
#import <SpriteKit/SpriteKit.h>
#import <ImageIO/ImageIO.h>
#import <simd/simd.h>
#import <CommonCrypto/CommonDigest.h>



static SKColor *DepotColor(uint32_t rgb) {
    return [SKColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

static SCNMaterial *DepotMaterial(uint32_t base, uint32_t emission) {
    SCNMaterial *m = [SCNMaterial material];
    m.diffuse.contents = DepotColor(base);
    m.lightingModelName = SCNLightingModelBlinn;
    m.specular.contents = DepotColor(0x26374a);
    m.shininess = 25.0;
    if (emission) m.emission.contents = DepotColor(emission);
    return m;
}

static SCNNode *DepotLight(SCNNode *root, SCNLightType type, uint32_t rgb, float intensity,
                          simd_float3 position, simd_float3 angles, float range) {
    SCNNode *n = [SCNNode node];
    n.light = [SCNLight light];
    n.light.type = type;
    n.light.color = DepotColor(rgb);
    n.light.intensity = intensity;
    n.simdPosition = position;
    n.simdEulerAngles = angles;
    if ([type isEqualToString:SCNLightTypeDirectional]) {
        n.light.castsShadow = YES;
        n.light.shadowMapSize = CGSizeMake(512,512);
        n.light.shadowSampleCount = 4;
        n.light.shadowRadius = 1.5;
        n.light.orthographicScale = 53;
        n.light.zNear = .15;
        n.light.zFar = 70;
        n.light.shadowColor = [SKColor colorWithWhite:0 alpha:.72];
    }
    if (range > 0) {
        n.light.attenuationStartDistance = range * .36f;
        n.light.attenuationEndDistance = range;
        n.light.attenuationFalloffExponent = 1.7;
    }
    [root addChildNode:n];
    return n;
}

// The clean installation contains one authoritative battlefield. The grid
// and mission script stay separate from the shared, versioned BSP provider.
static NSDictionary *DepotJSON(NSString *directory, NSString *name) {
    NSURL *url=FSURL(directory,name,@"json");
    NSData *data=url ? [NSData dataWithContentsOfURL:url] : nil;
    id object=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}
// Only authored, catalogued level identifiers can select a paired BSP/sidecar.
// An unbaked descriptor is not offered in the chooser; an explicit invalid
// selection fails instead of silently substituting Cold Return.
static NSDictionary *DepotLevelCatalog(void) {
    NSDictionary *catalog=DepotJSON(@"environment",@"levels");
    NSArray *rows=JSONArray(catalog,@"levels");
    if (![catalog[@"schema"] isEqual:@1] || !rows.count || rows.count>64) return nil;
    NSMutableSet *seen=[NSMutableSet new];
    NSCharacterSet *invalid=[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"] invertedSet];
    for (id row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        NSString *identifier=row[@"id"],*title=row[@"title"];
        if (![identifier isKindOfClass:NSString.class] || !identifier.length || identifier.length>64 ||
            [identifier rangeOfCharacterFromSet:invalid].location!=NSNotFound || [seen containsObject:identifier] ||
            ![title isKindOfClass:NSString.class] || !title.length || title.length>64) return nil;
        id surfacePalette=row[@"surfacePalette"];
        if (surfacePalette && ![surfacePalette isEqual:@"original-overlay-v1"] &&
            ![surfacePalette isEqual:@"andromeda-wip"]) return nil;
        [seen addObject:identifier];
    }
    if (![seen containsObject:catalog[@"default"] ?: @""]) return nil;
    return catalog;
}
static NSString *DepotLevelDirectory(NSString *identifier) {
    return [@"environment" stringByAppendingPathComponent:identifier];
}
static NSDictionary *DepotLevelDescriptor(NSString *identifier) {
    for (NSDictionary *row in JSONArray(DepotLevelCatalog(),@"levels"))
        if ([row[@"id"] isEqual:identifier]) return row;
    return nil;
}
static BOOL DepotAssetMatchesSHA256(NSURL *url,NSString *sha) {
    if (![sha isKindOfClass:NSString.class] || sha.length!=64) return NO;
    NSCharacterSet *invalid=[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
    if ([sha rangeOfCharacterFromSet:invalid].location!=NSNotFound || !url) return NO;
    // Stream the compiled file instead of allocating another full BSP copy.
    NSInputStream *stream=[NSInputStream inputStreamWithURL:url];uint8_t bytes[65536],digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_CTX hash;CC_SHA256_Init(&hash);[stream open];NSInteger n;
    while ((n=[stream read:bytes maxLength:sizeof(bytes)])>0) CC_SHA256_Update(&hash,bytes,(CC_LONG)n);
    [stream close];if (n<0) return NO;CC_SHA256_Final(digest,&hash);
    NSMutableString *actual=[NSMutableString stringWithCapacity:64];
    for (NSUInteger i=0;i<sizeof(digest);++i) [actual appendFormat:@"%02x",digest[i]];
    return [sha isEqual:actual];
}
static BOOL DepotLevelReady(NSString *identifier) {
    NSDictionary *descriptor=DepotLevelDescriptor(identifier);
    if (!descriptor) return NO;
    NSString *directory=DepotLevelDirectory(identifier);
    NSDictionary *plan=DepotJSON(directory,@"battlefield");
    if (![plan[@"schema"] isEqual:@3] || ![plan[@"unitsPerMeter"] isEqual:@32]) return NO;
    if (![identifier isEqual:@"cold-return"] && (![plan[@"levelID"] isEqual:identifier] ||
         ![plan[@"bspSHA256"] isKindOfClass:NSString.class] || [plan[@"bspSHA256"] length]!=64)) return NO;
    id palette=descriptor[@"surfacePalette"];
    if ((palette || plan[@"surfacePalette"]) && ![plan[@"surfacePalette"] isEqual:palette]) return NO;
    if (palette && (![plan[@"surfacePalette"] isEqual:palette] ||
                    ![plan[@"surfacePins"] isKindOfClass:NSDictionary.class] || ![plan[@"surfacePins"] count] ||
                    ([palette isEqual:@"original-overlay-v1"] &&
                     !DepotJSON([directory stringByAppendingPathComponent:@"surfaces"],@"materials")))) return NO;
    return FSURL(directory,identifier,@"bsp")!=nil;
}
static NSURL *DepotImage(NSDictionary *registry, NSString *role, NSString *directory) {
    NSString *file=registry[role];
    if (![file isKindOfClass:NSString.class] || ![file isEqual:file.lastPathComponent] ||
        ![@[@"png",@"jpg",@"jpeg"] containsObject:file.pathExtension.lowercaseString]) return nil;
    return FSURL(directory,file.stringByDeletingPathExtension,file.pathExtension);
}

// MARK: - Tactical grid

static int GridNumber(id object,int fallback) {
    if (![object isKindOfClass:NSNumber.class]) return fallback;
    double v=[object doubleValue];
    return isfinite(v) && v>=INT_MIN && v<=INT_MAX && trunc(v)==v ? (int)v : fallback;
}
static BOOL ParseDepotCell(id row,BreachTacticsCell *cell) {
    if (![row isKindOfClass:NSArray.class] || [row count]<3) return NO;
    *cell=(BreachTacticsCell){GridNumber(row[0],-1),GridNumber(row[1],-1),GridNumber(row[2],-1)};
    return cell->x>=0 && cell->z>=0 && cell->level>=0;
}
static BOOL GridMask(id rows,int count,uint8_t *bytes) {
    if (![rows isKindOfClass:NSArray.class] || [rows count]!=(NSUInteger)count) return NO;
    for (int i=0;i<count;i++) {
        int n=GridNumber(rows[i],-1);
        if (n<0 || n>15) return NO;
        bytes[i]=(uint8_t)n;
    }
    return YES;
}
static BOOL LoadGrid(id object, BreachTacticsMap *map, BreachBoardStorage *storage) {
    *map=(BreachTacticsMap){0};
    if (![object isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *grid=object;
    map->width=GridNumber(grid[@"width"],0);
    map->height=GridNumber(grid[@"height"],0);
    map->levels=GridNumber(grid[@"levels"],0);
    if (map->width<1 || map->width>BreachTacticsMaxWidth || map->height<1 ||
        map->height>BreachTacticsMaxHeight || map->levels!=1) return NO;
    int count=map->width*map->height*map->levels;
    id origin=grid[@"origin"], tiles=grid[@"tiles"], units=grid[@"units"];
    if (![origin isKindOfClass:NSArray.class] || [origin count]!=2 ||
        ![origin[0] isKindOfClass:NSNumber.class] || ![origin[1] isKindOfClass:NSNumber.class] ||
        ![tiles isKindOfClass:NSString.class] || ![units isKindOfClass:NSArray.class]) return NO;
    NSData *ascii=[tiles dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:NO];
    if (ascii.length!=(NSUInteger)count || !GridMask(grid[@"edges"],count,storage->movement) ||
        [units count]<1 || [units count]>BreachTacticsMaxUnits || !ParseDepotCell(grid[@"exit"],&map->exit)) return NO;
    map->originX=[origin[0] floatValue]; map->originZ=[origin[1] floatValue];
    if (!isfinite(map->originX) || !isfinite(map->originZ)) return NO;
    memcpy(storage->tiles,ascii.bytes,ascii.length);
    map->tiles=storage->tiles; map->edgeMask=storage->movement; map->requireExtraction=true;
    id elevation=grid[@"elevation"];
    if(elevation) {
        if(![elevation isKindOfClass:NSArray.class]||[elevation count]!=(NSUInteger)count)return NO;
        for(int i=0;i<count;i++){
            int h=GridNumber(elevation[i],-1);if(h<0||h>BreachElevationMax)return NO;
            storage->elevation[i]=(uint8_t)h;
        }
        map->elevation=storage->elevation;
    }
    if (grid[@"sightEdges"]) {
        if (!GridMask(grid[@"sightEdges"],count,storage->sight)) return NO;
        map->sightMask=storage->sight;
    }
    id destinations=grid[@"destinations"];
    if (![destinations isKindOfClass:NSArray.class] || [destinations count]<1 ||
        [destinations count]>BreachTacticsMaxDestinations) return NO;
    map->destinationCount=(int)[destinations count];
    for (int i=0;i<map->destinationCount;i++)
        if (!ParseDepotCell(destinations[i],&map->destinations[i]) || [destinations[i] count]!=3) return NO;
    NSArray *roles=grid[@"roles"];
    if(roles && (![roles isKindOfClass:NSArray.class] || roles.count!=[units count]))return NO;
    map->unitCount=(int)[units count];
    for (int i=0;i<map->unitCount;i++) {
        id row=units[i];
        BreachTacticsCell cell;
        if (!ParseDepotCell(row,&cell) || [row count]!=4) return NO;
        int enemy=GridNumber(row[3],-1);
        if (enemy<0 || enemy>1) return NO;
        map->starts[i]=(BreachTacticsUnit){.cell=cell,.hp=enemy?BreachRoles[BreachSentryRole].hp:BreachMarineHP,
                                          .ap=enemy?0:BreachTacticsMaxAP,.enemy=enemy!=0};
    }
    for(int i=0;roles&&i<map->unitCount;i++) {
        id key=roles[i];
        if(!map->starts[i].enemy){if(key!=NSNull.null)return NO;continue;}
        if(![key isKindOfClass:NSString.class])return NO;
        int role=0;while(role<BreachRoleCount && ![key isEqual:@(BreachRoles[role].key)])role++;
        if(role==BreachRoleCount)return NO;
        map->starts[i].role=(uint8_t)role;map->starts[i].hp=BreachRoles[role].hp;
    }
    NSArray *goals=grid[@"objectives"];
    if(goals) {
        if(![goals isKindOfClass:NSArray.class] || goals.count!=(NSUInteger)map->destinationCount)return NO;
        map->telegraphArrivals=true;
        for(int i=0;i<map->destinationCount;i++) {
            NSDictionary *row=goals[i];if(![row isKindOfClass:NSDictionary.class])return NO;
            NSString *kind=row[@"kind"],*label=row[@"label"];
            if(![label isKindOfClass:NSString.class]||!label.length||label.length>80)return NO;
            if([kind isEqual:@"secure"]) {
                int target=GridNumber(row[@"target"],-1);
                if(target<0 || target>=map->unitCount || !map->starts[target].enemy)return NO;
                map->objectives[i]=(BreachObjective){BreachSecure,(uint8_t)target};
            } else if([kind isEqual:@"rally"])map->objectives[i].kind=BreachRally;
            else if([kind isEqual:@"use"])map->objectives[i].kind=BreachUse;
            else if(![kind isEqual:@"visit"]&&![kind isEqual:@"extract"])return NO;
            if([kind isEqual:@"extract"]!=(i+1==map->destinationCount))return NO;
        }
    }
    map->corporal=GridNumber(grid[@"corporal"],-1);
    return map->corporal>=0 && map->corporal<map->unitCount && !map->starts[map->corporal].enemy;
}

static BOOL DepotNumbers(NSArray *row, NSUInteger start, NSUInteger count, float *result) {
    if (![row isKindOfClass:NSArray.class] || row.count!=start+count) return NO;
    for (NSUInteger i=0;i<count;++i) {
        id n=row[i+start];
        if (![n isKindOfClass:NSNumber.class]) return NO;
        result[i]=[n floatValue];
        if (!isfinite(result[i])) return NO;
    }
    return YES;
}

static void DepotEnableEffects(SCNMaterial *material, BOOL grille, float range, NSArray *paint, NSMutableArray *activeMaterials) {
    material.lightingModelName=SCNLightingModelConstant;
    NSString *surface=BreachBakedSurfaceShader(grille,range);
    if (paint.count==2) {
        simd_float3 tint=BreachLightRGB([paint[0] unsignedIntValue]);
        surface=[surface stringByAppendingFormat:@"\n_surface.diffuse.rgb *= float3(%.6f,%.6f,%.6f);",tint.x,tint.y,tint.z];
        if ([paint[1] boolValue]) surface=[surface stringByAppendingFormat:@"\n_surface.emission.rgb += float3(%.6f,%.6f,%.6f);",tint.x*.8,tint.y*.8,tint.z*.8];
    }
    material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:surface};
    NSValue *off=[NSValue valueWithSCNVector4:SCNVector4Make(0,0,0,0)];
    [material setValue:off forKey:BreachEffectLightPositionKey];
    [material setValue:off forKey:BreachEffectLightColorKey];
    [activeMaterials addObject:material];
}

static BOOL DepotBuildLightsAndSigns(SCNNode *root, NSDictionary *plan,NSString *directory) {
    NSArray *spots=JSONArray(plan,@"spots"), *signs=JSONArray(plan,@"signs");
    if (spots.count>48 || signs.count>BreachTacticsMaxDestinations) return NO;
    NSArray *shadowSpots=JSONArray(plan,@"shadowSpots");
    if (shadowSpots.count>2) return NO;
    // Wall and overhead cones overlap at actor height. Keep a typical
    // fixture below the directional key without changing the static bake.
    const float actorSpotScale = .32f;
    for (NSUInteger i=0;i<spots.count;++i) {
        float f[9];
        if (!DepotNumbers(spots[i],0,9,f) || f[6]<0 || f[6]>0xffffff || f[7]<=0 || f[8]<=0) return NO;
        SCNNode *fixture=DepotLight(root,SCNLightTypeSpot,(uint32_t)f[6],f[7]*actorSpotScale,
                                    (simd_float3){f[0],f[1],f[2]},(simd_float3){0,0,0},f[8]);
        fixture.light.spotInnerAngle=33;
        fixture.light.spotOuterAngle=76;
        if ([shadowSpots containsObject:@(i)]) {
            fixture.light.castsShadow=YES;
            fixture.light.shadowMapSize=CGSizeMake(512,512);
            fixture.light.shadowSampleCount=4;
            fixture.light.shadowRadius=1.6;
            fixture.light.zNear=.17;
            fixture.light.zFar=f[8]+.5;
        }
        [fixture simdLookAt:(simd_float3){f[3],f[4],f[5]}];
    }
    for (id row in signs) {
        float f[6];
        if (!DepotNumbers(row,1,6,f) || f[3]<=0 || f[4]<=0) return NO;
        NSString *idName=row[0];
        if (![idName isKindOfClass:NSString.class] || ![idName isEqualToString:idName.lastPathComponent]) return NO;
        NSURL *image=FSURL([directory stringByAppendingPathComponent:@"signage"],idName,@"png");
        if (!image) return NO;
        SCNMaterial *m=[SCNMaterial material];
        m.lightingModelName=SCNLightingModelConstant;
        m.diffuse.contents=image;
        m.diffuse.mipFilter=SCNFilterModeLinear;
        SCNPlane *plane=[SCNPlane planeWithWidth:f[3] height:f[4]];
        plane.firstMaterial=m;
        SCNNode *sign=[SCNNode nodeWithGeometry:plane];
        sign.simdPosition=(simd_float3){f[0],f[1],f[2]};
        sign.simdEulerAngles=(simd_float3){0,f[5],0};
        sign.castsShadow=NO;
        [root addChildNode:sign];
    }
    // The deck is baked. Give moving units neutral fill even outside a fixture's cone.
    DepotLight(root,SCNLightTypeAmbient,0xe5efff,640,(simd_float3){0,0,0},(simd_float3){0,0,0},0);
    return YES;
}

// MARK: - Scenery

// A wide body needs more than a soldier-centre trace along each grid edge:
// include the direct diagonal and the present door position in the solid sweep.
static bool WideHullBlocked(const BreachTacticsMap *map,int side,GridCell from,GridCell to) {
    BreachDepot *depot=(__bridge BreachDepot *)map->hullContext;
    float half=side*.5f*BreachTacticsCellMeters;
    simd_float3 start=BreachActorCenter(map,from,side,0),end=BreachActorCenter(map,to,side,0);
    WorldTrace tr=[depot.collision traceFrom:start to:end mins:(simd_float3){-half,.02f,-half}
                                     maxs:(simd_float3){half,1.82f,half} purpose:WorldTraceSolid];
    return tr.hit || tr.startSolid;
}

@implementation BreachDepot {
    NSArray<SCNNode *> *_beacons;
    WorldPipeEffects *_pipeEffects;
    NSArray<SCNMaterial *> *_bspEffectMaterials;
    BOOL _effectActive;
    id<WorldRenderer> _levelRenderer;
    id<WorldAssetV1> _levelAsset;
    NSArray<SCNNode *> *_moverNodes;
}
+ (NSString *)defaultLevelIdentifier { return DepotLevelCatalog()[@"default"]; }
+ (NSArray<NSDictionary *> *)availableLevels {
    NSMutableArray *ready=[NSMutableArray new];
    for (NSDictionary *row in JSONArray(DepotLevelCatalog(),@"levels"))
        if (DepotLevelReady(row[@"id"])) [ready addObject:row];
    return ready.copy;
}
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage {
    return [self initWithLevelIdentifier:@"cold-return" map:map storage:storage];
}
- (instancetype)initWithLevelIdentifier:(NSString *)identifier map:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage {
    NSDictionary *descriptor=DepotLevelDescriptor(identifier);
    if (!descriptor || !DepotLevelReady(identifier) || !(self=[super init])) return nil;
    NSString *directory=DepotLevelDirectory(identifier);
    NSDictionary *plan=DepotJSON(directory,@"battlefield");
    if (![plan[@"schema"] isEqual:@3] || ![plan[@"unitsPerMeter"] isEqual:@32] ||
        (plan[@"levelID"] ? ![plan[@"levelID"] isEqual:identifier] : ![identifier isEqual:@"cold-return"])) return nil;
    _levelIdentifier=[identifier copy];_levelTitle=[descriptor[@"title"] copy];
    if (plan[@"orbitalBackdrop"]) {
        if (![plan[@"orbitalBackdrop"] isKindOfClass:NSDictionary.class]) return nil;
        _orbitalBackdrop=[plan[@"orbitalBackdrop"] copy];
    }
    NSDictionary *grid=plan[@"tactics"];
    if (!LoadGrid(grid,map,storage)) return nil;
    _objectiveLabels=[[grid[@"objectives"] valueForKey:@"label"] copy];
    NSURL *eventURL=FSURL(directory,@"world-events",@"json");
    if(eventURL) {
        _worldEvents=[[BreachWorldEvents alloc] initWithDocument:DepotJSON(directory,@"world-events")
                                                  battlefield:plan map:map];
        if(!_worldEvents){NSLog(@"Signal Breach: invalid world events in %@",identifier);return nil;}
    }
    NSArray *armor=JSONArray(grid,@"escortArmor");
    for (id slot in armor)
        if (![@[@"Mantis",@"Bulwark",@"Relay",@"Riptide",@"Warden"] containsObject:slot]) return nil;
    _escortArmor=[armor copy];
    _node=[SCNNode node];
    NSString *baseDirectory=@"industrial-surfaces",*overlayDirectory=nil;
    NSDictionary *registry=DepotJSON(baseDirectory,@"materials"),*overlay=nil,*pins=nil;
    BOOL privateArt=[descriptor[@"surfacePalette"] isEqual:@"andromeda-wip"];
    if (privateArt != [registry[@"profile"] isEqual:@"andromeda-wip"]) return nil;
    if (privateArt) {
        // Every private role, including former level overlays, uses one pinned pack.
        pins=plan[@"surfacePins"];
        if (![pins isKindOfClass:NSDictionary.class] || !pins.count) return nil;
    } else if (descriptor[@"surfacePalette"]) {
        overlayDirectory=[directory stringByAppendingPathComponent:@"surfaces"];
        overlay=DepotJSON(overlayDirectory,@"materials");pins=plan[@"surfacePins"];
        if (![overlay[@"schema"] isEqual:@1] || ![overlay[@"baseProfile"] isEqual:@"cc0"] ||
            ![pins isKindOfClass:NSDictionary.class] || !pins.count) return nil;
        for (NSString *key in overlay)
            if ([key containsString:@"/"] && registry[key]) return nil;
    }
    NSDictionary *roles=plan[@"shaders"];
    if (![roles isKindOfClass:NSDictionary.class] || !roles.count || !registry) return nil;
    NSMutableDictionary *palette=[NSMutableDictionary dictionary];
    NSMutableSet *verified=[NSMutableSet new];
    for (NSString *key in roles) {
        NSString *role=roles[key]; if (![role isKindOfClass:NSString.class]) return nil;
        NSDictionary *bindings=overlay[role] ? overlay : registry;
        NSString *materialDirectory=overlay[role] ? overlayDirectory : baseDirectory;
        NSURL *diffuse=DepotImage(bindings,role,materialDirectory);if (!diffuse) return nil;
        if (pins && ![verified containsObject:role]) {
            if (!DepotAssetMatchesSHA256(diffuse,pins[role])) return nil;
            [verified addObject:role];
        }
        SCNMaterial *m=[SCNMaterial material];
        m.diffuse.contents=diffuse;
        NSArray *sampler=bindings[@"samplers"][role];
        if (![sampler isKindOfClass:NSArray.class] || sampler.count!=2 ||
            ![@[@"repeat",@"clamp"] containsObject:sampler[0]] || ![@[@"repeat",@"clamp"] containsObject:sampler[1]]) return nil;
        m.diffuse.wrapS=[sampler[0] isEqual:@"repeat"] ? SCNWrapModeRepeat : SCNWrapModeClamp;
        m.diffuse.wrapT=[sampler[1] isEqual:@"repeat"] ? SCNWrapModeRepeat : SCNWrapModeClamp;
        m.diffuse.mipFilter=SCNFilterModeLinear;m.diffuse.maxAnisotropy=4;
        NSString *emission=[role stringByAppendingString:@"-emit"];
        if (bindings[emission]) {
            NSURL *image=DepotImage(bindings,emission,materialDirectory);if (!image) return nil;
            if (pins && ![verified containsObject:emission]) {
                if (!DepotAssetMatchesSHA256(image,pins[emission])) return nil;
                [verified addObject:emission];
            }
            m.emission.contents=image;m.emission.mipFilter=SCNFilterModeLinear;
            m.emission.intensity=[role hasPrefix:@"andromeda-lamp/guide-"] ? 3.5 : 2.1;
            m.diffuse.wrapS=m.diffuse.wrapT=m.emission.wrapS=m.emission.wrapT=SCNWrapModeClamp;
        }
        m.name=key;palette[[@"textures/" stringByAppendingString:key]]=m;
    }
    if (pins && ![verified isEqual:[NSSet setWithArray:pins.allKeys]]) return nil;
    NSError *error=nil;
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
        interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:&error];
    NSURL *url=FSURL(directory,identifier,@"bsp");
    if (plan[@"bspSHA256"] && !DepotAssetMatchesSHA256(url,plan[@"bspSHA256"])) {
        NSLog(@"Signal Breach: selected BSP does not match %@ sidecar",identifier);return nil;
    }
    if (!loader || !url) {NSLog(@"Signal Breach: missing selected BSP or loader: %@",error); return nil;}
    _levelAsset=[loader loadWorldAtURL:url unitsPerMeter:32.f error:&error];
    __block BOOL unknown=NO;
    _levelRenderer=[_levelAsset rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *size) {
        SCNMaterial *m=palette[name]; if (!m) unknown=YES;
        // Q3 load uses normalized authored UVs, not image pixel dimensions.
        if (size) *size=CGSizeMake(256,256); return m;
    } error:&error];
    if (!_levelAsset.collision || !_levelRenderer.node || unknown) {
        NSLog(@"Signal Breach: invalid selected world or material: %@",error);return nil;
    }
    if(map->elevation) {
        // Admit only an exact physical support surface at every stored
        // terrain centre. A corrupt height map cannot create floating units.
        for(int z=0;z<map->height;z++)for(int x=0;x<map->width;x++){
            GridCell c={x,z,0};BreachTacticsTile tile=BreachTacticsTileAt(map,c);
            if(tile!=BreachTacticsFloor&&tile!=BreachTacticsExit)continue;
            simd_float3 at=BreachBoardCenter(map,c,0),high=at+(simd_float3){0,.12f,0},low=at-(simd_float3){0,.16f,0};
            WorldTrace support=[_levelAsset.collision traceFrom:high to:low mins:0 maxs:0 purpose:WorldTraceSolid];
            if(!support.hit||support.startSolid||support.normal.y<.8f||
               fabsf(high.y+(low.y-high.y)*support.fraction-at.y)>.035f)return nil;
        }
    }
    map->hullBlocked=WideHullBlocked;map->hullContext=(__bridge const void *)self;
    [_node addChildNode:_levelRenderer.node];
    if(_worldEvents) {
        NSMutableArray *nodes=[NSMutableArray arrayWithCapacity:_worldEvents.doorCount];
        for(NSUInteger i=0;i<_worldEvents.doorCount;i++) {
            NSString *role=[_worldEvents surfaceForDoor:i];
            NSURL *diffuse=DepotImage(registry,role,baseDirectory);
            if(!diffuse)return nil;
            WTBox b=[_worldEvents boundsForDoor:i];
            SCNBox *slab=[SCNBox boxWithWidth:(b.max.x-b.min.x)*.001 height:(b.max.y-b.min.y)*.001
                                       length:(b.max.z-b.min.z)*.001 chamferRadius:.018];
            SCNMaterial *surface=[SCNMaterial material];surface.lightingModelName=SCNLightingModelLambert;
            surface.diffuse.contents=diffuse;surface.diffuse.wrapS=SCNWrapModeRepeat;
            surface.diffuse.wrapT=SCNWrapModeRepeat;surface.diffuse.mipFilter=SCNFilterModeLinear;
            slab.firstMaterial=surface; SCNNode *door=[SCNNode nodeWithGeometry:slab];
            door.name=[NSString stringWithFormat:@"World mover %lu",(unsigned long)i];
            [nodes addObject:door];[_node addChildNode:door];
        }
        _moverNodes=nodes.copy;[self syncMovers];
    }
    // Configure the actual static world bindings once; the provider owns
    // shader/lightmap sharing across spatial batches for every map.
    NSArray *equipment=JSONArray(plan,@"wallEquipment");
    if (equipment.count>WorldPipeMountLimit) return nil;
    WorldPipeMount mounts[WorldPipeMountLimit];
    for (NSUInteger i=0;i<equipment.count;i++) {
        NSDictionary *row=equipment[i];
        int turns=JSONInt(row,@"quarterTurns",-1);
        simd_float3 origin=JSONVec3(row,@"origin",(simd_float3){NAN,NAN,NAN});
        if (![JSONString(row,@"model") isEqual:@"lower_bank"] || turns<0 || turns>3 ||
            !isfinite(simd_length(origin))) return nil;
        mounts[i]=(WorldPipeMount){origin,turns*(float)M_PI_2};
    }
    if (equipment.count) {
        _pipeEffects=[[WorldPipeEffects alloc] initWithMounts:mounts count:equipment.count louvres:NO];
        [_node addChildNode:_pipeEffects.node];
    }
    WorldPipeEffects *pipes=_pipeEffects;
    NSDictionary *finishes=pipes?@{@"prop_iron":@(WorldPipeIron),@"prop_steel":@(WorldPipeSteel),
                                   @"prop_silver":@(WorldPipeChrome),@"prop_oxide":@(WorldPipePaint)}:nil;
    NSMutableArray *materialsWithEffects=[NSMutableArray array];
    WorldEnumerateStaticMaterials(_levelRenderer,^(NSString *sourceName, SCNMaterial *m) {
        if (!m.multiply.contents) return;
        NSArray *paint=plan[@"propPaint"][m.name];
        NSNumber *finish=paint.count==2?finishes[m.name.lastPathComponent]:nil;
        if (finish) {
            [pipes bindMaterial:m finish:finish.unsignedIntValue tint:BreachLightRGB([paint[0] unsignedIntValue])];
            [materialsWithEffects addObject:m];
            return;
        }
        DepotEnableEffects(m,[roles[m.name] isEqual:@"industrial/service-panels"],1,paint,materialsWithEffects);
    });
    if (!materialsWithEffects.count || !DepotBuildLightsAndSigns(_node,plan,directory)) return nil;
    _bspEffectMaterials=[materialsWithEffects copy];
    SCNMaterial *beaconMaterial=DepotMaterial(0x73c5ac,0x64b5a2);
    _node.name=[identifier isEqual:@"cold-return"] ? @"Cold Return / Service deck" : _levelTitle;
    NSArray *gates=JSONArray(plan[@"route"],@"gates");
    if (gates.count>BreachTacticsMaxDestinations) return nil;
    NSMutableArray *beacons=[NSMutableArray arrayWithCapacity:gates.count];
    for (NSUInteger i=0;i<gates.count;++i) {
        NSArray *gate=gates[i];
        float f[5];
        if (![gate isKindOfClass:NSArray.class] || gate.count<5 ||
            !DepotNumbers([gate subarrayWithRange:NSMakeRange(0,5)],0,5,f)) return nil;
        DepotBatch *markers=[DepotBatch new];
        for (int side=-1;side<=1;side+=2) {
            float offset=side*(f[4]+.08f);
            [markers boxAt:(simd_float3){f[0]+f[3]*offset-f[2]*.50f,1.68f,f[1]-f[2]*offset-f[3]*.50f}
                      size:(simd_float3){.29f,.20f,.105f}];
        }
        SCNNode *beacon=[markers nodeWithMaterial:beaconMaterial];
        [beacons addObject:beacon];
        [_node addChildNode:beacon];
    }
    _beacons=beacons.copy;
    DepotLight(_node,SCNLightTypeDirectional,0xfff1dc,830,
                            (simd_float3){0,24,-17},(simd_float3){-M_PI_2,0,0},0);
    return self;
}

- (void)syncMovers {
    for(NSUInteger i=0;i<_moverNodes.count;i++) {
        WTBox b=[_worldEvents boundsForDoor:i];
        _moverNodes[i].simdPosition=(simd_float3){((double)b.min.x+b.max.x)*.0005,
            ((double)b.min.y+b.max.y)*.0005,((double)b.min.z+b.max.z)*.0005};
    }
}
static BOOL Millimeters(simd_float3 p,WTPoint *out) {
    if(!isfinite(p.x)||!isfinite(p.y)||!isfinite(p.z)||fabsf(p.x)>1000000||fabsf(p.y)>1000000||fabsf(p.z)>1000000)return NO;
    *out=(WTPoint){(int32_t)llround(p.x*1000.),(int32_t)llround(p.y*1000.),(int32_t)llround(p.z*1000.)};return YES;
}
- (id<WorldCollisionV1>)staticCollision { return _levelAsset.collision; }
- (id<WorldCollisionV1>)collision { return _worldEvents?self:_levelAsset.collision; }
- (WorldTrace)traceFrom:(simd_float3)start to:(simd_float3)end mins:(simd_float3)mins
                   maxs:(simd_float3)maxs purpose:(WorldTracePurpose)purpose {
    WorldTrace trace=[_levelAsset.collision traceFrom:start to:end mins:mins maxs:maxs purpose:purpose];
    WTPoint a,z,lo,hi;if(!Millimeters(start,&a)||!Millimeters(end,&z)||!Millimeters(mins,&lo)||!Millimeters(maxs,&hi))return trace;
    for(NSUInteger i=0;i<_worldEvents.doorCount;i++) {
        WTHit hit;
        if(!WTMoverHit([_worldEvents boundsForDoor:i],a,z,lo,hi,&hit))continue;
        if(!trace.hit||hit.fraction<trace.fraction||(!trace.startSolid&&hit.startSolid))
            trace=(WorldTrace){.hit=YES,.startSolid=hit.startSolid,.fraction=(float)hit.fraction,
                .normal=(simd_float3){hit.normal.x,hit.normal.y,hit.normal.z}};
    }
    return trace;
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    [_pipeEffects updateAtTime:time];
    if ([_levelRenderer respondsToSelector:@selector(updateForCamera:viewport:time:)])
        [_levelRenderer updateForCamera:camera viewport:viewport time:time];
}

- (void)updateEffectLight:(BreachEffectLight)light
                    camera:(simd_float3)camera orientation:(simd_quatf)orientation {
    BOOL active=light.energy>0;
    if (!active && !_effectActive) return;
    _effectActive=active;
    SCNVector4 pos=SCNVector4Make(0,0,0,0), color=pos;
    if (active) {
        const simd_float3 eye=simd_act(simd_inverse(orientation),light.position-camera);
        const simd_float3 rgb=light.color*light.energy;
        pos=SCNVector4Make(eye.x,eye.y,eye.z,light.radius);
        color=SCNVector4Make(rgb.x,rgb.y,rgb.z,0);
    }
    NSValue *position=[NSValue valueWithSCNVector4:pos], *intensity=[NSValue valueWithSCNVector4:color];
    for (SCNMaterial *m in _bspEffectMaterials) {
        [m setValue:position forKey:BreachEffectLightPositionKey];
        [m setValue:intensity forKey:BreachEffectLightColorKey];
    }
}

- (void)updateSector:(int)sector {
    for (int i=0;i<(int)_beacons.count;i++)
        _beacons[i].opacity=i==sector ? 1 : .25;
}
@end
