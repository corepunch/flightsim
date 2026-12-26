#import "BreachDepot.h"
#import "BreachDepotMesh.h"
#include <limits.h>
#import "Shared.h"
#import <SpriteKit/SpriteKit.h>
#import <ImageIO/ImageIO.h>
#import <simd/simd.h>

enum { BreachSectorCount = 4 };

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

// Cold Return uses private materials staged outside the application bundle.
static NSURL *DepotStudyRoot(void) {
#if TARGET_OS_OSX
    NSArray<NSString *> *args=NSProcessInfo.processInfo.arguments;
    NSUInteger index=[args indexOfObject:@"--breach-study"];
    if (index==NSNotFound) {
        NSURL *build=NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
        return [build URLByAppendingPathComponent:@"SignalBreach/Private/Andromeda-v1" isDirectory:YES];
    }
    if (index+1>=args.count) return nil;
    NSString *path=args[index+1];
    if (!path.length || [path hasPrefix:@"-"] || [path hasPrefix:@"+"]) return nil;
    return [NSURL fileURLWithPath:path isDirectory:YES];
#else
    NSSearchPathDirectory directory=TARGET_OS_SIMULATOR ? NSApplicationSupportDirectory : NSLibraryDirectory;
    NSURL *support=[NSFileManager.defaultManager URLsForDirectory:directory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"Andromeda-v1" isDirectory:YES];
#endif
}

static NSDictionary *BreachDepotStudyPlan(void) {
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    NSBundle *bundle=NSBundle.mainBundle;
    NSString *receipt=bundle.appStoreReceiptURL.path;
    if (![[bundle objectForInfoDictionaryKey:@"ColdReturnDevelopment"] isEqual:@YES] ||
        ![bundle URLForResource:@"embedded" withExtension:@"mobileprovision"] ||
        (receipt && [NSFileManager.defaultManager fileExistsAtPath:receipt])) return nil;
#endif
    NSURL *root=DepotStudyRoot();
    if (!root) return nil;
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    if (![root setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL]) return nil;
#endif
    NSData *source=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"cold-return.json"]];
    id result=source?[NSJSONSerialization JSONObjectWithData:source options:0 error:NULL]:nil;
    if (![result isKindOfClass:NSDictionary.class] || ![result[@"schema"] isEqual:@2]) return nil;
    if (![result[@"location"] isKindOfClass:NSString.class] || ![result[@"briefing"] isKindOfClass:NSString.class]) return nil;
    NSArray *sectors=JSONArray(result,@"sectorNames");
    if (sectors.count!=BreachSectorCount) return nil;
    for (id label in sectors) if (![label isKindOfClass:NSString.class]) return nil;
    return result;
}

static NSDictionary<NSString *,NSURL *> *DepotMaterialURLs(NSDictionary *plan, NSURL *url) {
    if (!url) return nil;
    NSURL *root=url.URLByDeletingLastPathComponent;
    NSData *manifest=[NSData dataWithContentsOfURL:url];
    id spec=manifest?[NSJSONSerialization JSONObjectWithData:manifest options:0 error:NULL]:nil;
    if (![spec isKindOfClass:NSDictionary.class]) return nil;
    NSMutableSet *required=[NSMutableSet set];
    if (plan[@"propMeshes"]) [required addObject:@"industrial/prop-detail"];
    NSDictionary *walls=JSONObject(plan,@"wallMeshes");
    if (plan[@"wallMeshes"] && (!walls.count || walls.count>12)) return nil;
    for (NSString *role in walls) {
        [required addObject:role];
        if ([role hasPrefix:@"lights/"]) [required addObject:[role stringByAppendingString:@"-emit"]];
    }
    NSString *leaf=JSONString(JSONObject(plan,@"door"),@"material");
    if (leaf) {
        [required addObject:leaf];
        [required addObject:[leaf stringByAppendingString:@"-emit"]];
    }
    for (id row in JSONArray(plan,@"art")) {
        if (![row isKindOfClass:NSArray.class] || ![row count] || ![row[0] isKindOfClass:NSString.class]) return nil;
        NSString *role=row[0];
        [required addObject:role];
        if ([role hasPrefix:@"lights/"] || [role hasPrefix:@"andromeda-lamp/"] || [role hasPrefix:@"pressure/"])
            [required addObject:[role stringByAppendingString:@"-emit"]];
    }
    NSMutableDictionary *urls=[NSMutableDictionary dictionary];
    for (NSString *role in required) {
        NSString *file=spec[role];
        if (![file isKindOfClass:NSString.class] || ![file isEqualToString:file.lastPathComponent] ||
            !([file.pathExtension isEqualToString:@"jpg"] || [file.pathExtension isEqualToString:@"png"])) return nil;
        NSURL *url=[root URLByAppendingPathComponent:file];
        NSNumber *regular=nil, *bytes=nil;
        if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:NULL] || !regular.boolValue ||
            ![url getResourceValue:&bytes forKey:NSURLFileSizeKey error:NULL] || bytes.longLongValue<=0) return nil;
        urls[role]=url;
    }
    return urls;
}

static SCNMaterial *DepotTextureMaterial(NSString *name, NSDictionary *study) {
    SCNMaterial *material=DepotMaterial(0x34434a,0);
    material.diffuse.contents=study[name];
    material.diffuse.wrapS=material.diffuse.wrapT=SCNWrapModeRepeat;
    material.diffuse.mipFilter=SCNFilterModeLinear;
    material.diffuse.maxAnisotropy=4;
    NSURL *glow=study[[name stringByAppendingString:@"-emit"]];
    if (glow) {
        material.emission.contents=glow;
        material.emission.mipFilter=SCNFilterModeLinear;
        material.diffuse.wrapS=material.diffuse.wrapT=SCNWrapModeClamp;
        material.emission.wrapS=material.emission.wrapT=SCNWrapModeClamp;
    }
    return material;
}

static SCNMaterial *DepotServiceSheet(NSURL *image) {
    SCNMaterial *material=DepotMaterial(0x51585a,0);
    material.diffuse.contents=image;
    material.diffuse.wrapS=material.diffuse.wrapT=SCNWrapModeClamp;
    // The inserts sample atlas sub-rectangles, not repeating tiles.
    material.diffuse.mipFilter=SCNFilterModeNone;
    material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
        @"#pragma body\n"
         "if (_surface.diffuse.a < 0.5) discard_fragment();\n"
         // Soft bounce keeps the weathering legible outside the existing work-light cones.
         "_surface.emission.rgb += _surface.diffuse.rgb * float3(.13,.18,.19);"};
    return material;
}

static BOOL StudyNumbers(NSArray *row, NSUInteger start, NSUInteger count, float *result) {
    if (![row isKindOfClass:NSArray.class] || row.count!=start+count) return NO;
    for (NSUInteger i=0;i<count;++i) {
        id n=row[i+start];
        if (![n isKindOfClass:NSNumber.class]) return NO;
        result[i]=[n floatValue];
        if (!isfinite(result[i])) return NO;
    }
    return YES;
}

static void DepotEnableEffects(SCNMaterial *material, BOOL grille, float range, NSMutableArray *activeMaterials) {
    material.lightingModelName=SCNLightingModelConstant;
    material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:BreachBakedSurfaceShader(grille,range)};
    NSValue *off=[NSValue valueWithSCNVector4:SCNVector4Make(0,0,0,0)];
    [material setValue:off forKey:BreachEffectLightPositionKey];
    [material setValue:off forKey:BreachEffectLightColorKey];
    [activeMaterials addObject:material];
}

static BOOL DepotBuildDeck(SCNNode *root, NSDictionary *plan, NSURL *url, BOOL campaign, NSDictionary<NSString *,SCNMaterial *> *palette,
                            NSMutableArray<SCNMaterial *> *activeMaterials) {
    NSArray *art=JSONArray(plan,@"art"), *spots=JSONArray(plan,@"spots"), *signs=JSONArray(plan,@"signs");
    NSArray *charts=JSONArray(plan[@"radiosity"],@"charts");
    const float lightmapRange=JSONFloat(plan[@"radiosity"],@"range",1);
    if (!isfinite(lightmapRange) || lightmapRange<=0) return NO;
    if (art.count<1 || art.count>2304 || spots.count>48 || signs.count!=(campaign ? 0 : BreachSectorCount) ||
        charts.count!=art.count || ![plan[@"radiosity"][@"version"] isEqual:@1]) return NO;
    if (!url) return NO;
    CGImageSourceRef imageSource=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!imageSource) return NO;
    CGImageRef image=CGImageSourceCreateImageAtIndex(imageSource,0,NULL);
    CFRelease(imageSource);
    if (!image) return NO;
    CGColorSpaceRef linear=CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
    CGImageRef tagged=CGImageCreateCopyWithColorSpace(image,linear);
    CGImageRelease(image);
    CGColorSpaceRelease(linear);
    if (!tagged) return NO;
    id atlas=(__bridge_transfer id)tagged;
    NSMutableDictionary<NSString *,DepotBatch *> *batches=[NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<art.count;++i) {
        id row=art[i];
        if (![row isKindOfClass:NSArray.class] || [row count]<2) return NO;
        NSString *name=row[0], *shape=row[1];
        if (![name isKindOfClass:NSString.class] || ![shape isKindOfClass:NSString.class] || !palette[name]) return NO;
        BOOL fit=[shape isEqualToString:@"fit"] || [shape isEqualToString:@"yawFit"];
        NSString *key=fit ? [name stringByAppendingString:@"|fit"] : name;
        DepotBatch *batch=batches[key];
        if (!batch) {
            batch=batches[key]=[DepotBatch new];
            batch.fitsTextureToBoxFaces=fit;
        }
        const BOOL deckTrim=[shape isEqualToString:@"deckTrim"];
        BOOL faces=deckTrim || [@[@"box",@"fit",@"slope",@"yawFit"] containsObject:shape];
        id faceCharts=charts[i];
        if (![faceCharts isKindOfClass:NSArray.class]) return NO;
        // Previously staged drums share one constant sample across the mesh.
        NSUInteger chartCount=faces ? 6 : 1;
        if ([shape isEqualToString:@"drum"] && [faceCharts count]!=1) chartCount=DepotDrumSides+2;
        if ([faceCharts count]!=chartCount) return NO;
        for (id c in faceCharts) {
            float uv[4];
            if (!StudyNumbers(c,0,4,uv) || uv[0]<0 || uv[1]<0 || uv[2]>1 || uv[3]>1 ||
                uv[0]>uv[2] || uv[1]>uv[3]) return NO;
        }
        batch.bakedCharts=faceCharts;
        float f[10];
        if (deckTrim || [shape isEqualToString:@"box"] || [shape isEqualToString:@"fit"]) {
            if (!StudyNumbers(row,2,deckTrim ? 10 : 6,f)) return NO;
            if (deckTrim && (!(f[6]==0 || f[6]==1) || f[7]<=0 || f[9]<=0)) return NO;
            batch.deckTrimChart=deckTrim ? (simd_float4){f[6],f[7],f[8],f[9]} : (simd_float4){0};
            simd_float3 a={f[0],f[1],f[2]}, b={f[3],f[4],f[5]};
            if (!simd_all(a<b)) return NO;
            [batch boxAt:(a+b)*.5f size:b-a];
            batch.deckTrimChart=(simd_float4){0};
        } else if ([shape isEqualToString:@"slope"] || [shape isEqualToString:@"yawFit"]) {
            if (!StudyNumbers(row,2,7,f) || f[3]<=0 || f[4]<=0 || f[5]<=0) return NO;
            [batch boxAt:(simd_float3){f[0],f[1],f[2]} size:(simd_float3){f[3],f[4],f[5]}
                rotation:simd_quaternion(f[6],fit ? (simd_float3){0,1,0} : (simd_float3){0,0,1})];
        } else if ([shape isEqualToString:@"pipe"]) {
            if (!StudyNumbers(row,2,7,f) || f[6]<=0) return NO;
            simd_float3 points[]={{f[0],f[1],f[2]},{f[3],f[4],f[5]}};
            if (simd_length_squared(points[1]-points[0])<.0001f) return NO;
            simd_float3 t=simd_normalize(points[1]-points[0]), tangents[]={t,t};
            [batch pipeThrough:points tangents:tangents count:2 radius:f[6]];
        } else if ([shape isEqualToString:@"screen"]) {
            if (!StudyNumbers(row,2,7,f) || f[3]<=0 || f[4]<=0 || f[5]<0 || f[5]>3 || floorf(f[5])!=f[5] ||
                f[6]<0 || f[6]>3 || floorf(f[6])!=f[6]) return NO;
            const simd_float3 p={f[0],f[1],f[2]}, v={0,f[4]*.5f,0};
            simd_float3 u=((int)f[5]&1) ? (simd_float3){0,0,-f[3]*.5f} : (simd_float3){f[3]*.5f,0,0};
            if (f[5]>=2) u=-u;
            const simd_float3 points[]={p-u-v,p+u-v,p+u+v,p-u+v};
            const float pad=3.f/512, l=(int)f[6]%2*.5f+pad, t=(int)f[6]/2*.5f+pad;
            const float r=l+.5f-2*pad, b=t+.5f-2*pad;
            const simd_float2 uv[]={{l,b},{r,b},{r,t},{l,t}};
            [batch quad:points textureCoordinates:uv];
        } else if ([shape isEqualToString:@"drum"]) {
            if (!StudyNumbers(row,2,5,f) || f[4]<=0 || f[3]<=f[1]) return NO;
            [batch drumAt:(simd_float3){f[0],(f[1]+f[3])*.5f,f[2]} radius:f[4] height:f[3]-f[1]];
        } else return NO;
    }
    for (NSString *key in batches) {
        NSString *name=[key componentsSeparatedByString:@"|"].firstObject;
        SCNMaterial *material=[palette[name] copy];
        if ([name hasPrefix:@"andromeda-trim/"]) material.diffuse.wrapT=SCNWrapModeClamp;
        material.multiply.contents=atlas;
        material.multiply.mappingChannel=1;
        material.multiply.wrapS=material.multiply.wrapT=SCNWrapModeClamp;
        material.multiply.minificationFilter=material.multiply.magnificationFilter=SCNFilterModeLinear;
        material.multiply.mipFilter=SCNFilterModeNone;
        if ([name hasPrefix:@"andromeda-lamp/guide-"]) material.emission.intensity=3.5;
        else if ([name hasPrefix:@"andromeda-lamp/"] || [name hasPrefix:@"lights/"])
            material.emission.intensity=2.1;
        BOOL grille=[name isEqualToString:@"industrial/service-panels"];
        DepotEnableEffects(material,grille,lightmapRange,activeMaterials);
        [root addChildNode:[batches[key] nodeWithMaterial:material]];
    }
    NSDictionary *walls=JSONObject(plan,@"wallMeshes");
    for (NSString *role in walls) {
        SCNGeometry *surface=DepotCurveGeometry(JSONString(walls,role));
        SCNMaterial *finish=[palette[role] copy];
        if (!surface || !finish) return NO;
        finish.multiply.contents=SKColor.whiteColor;
        finish.emission.intensity=1.6;
        DepotEnableEffects(finish,NO,1,activeMaterials);
        surface.firstMaterial=finish;
        [root addChildNode:[SCNNode nodeWithGeometry:surface]];
    }
    if (plan[@"propMeshes"]) {
        NSArray *meshes=JSONArray(plan,@"propMeshes");
        SCNMaterial *finish=palette[@"industrial/prop-detail"];
        if (!finish || !meshes.count || meshes.count>32) return NO;
        // The diffuse atlas is modulated by vertex RGB. Only the shot flash
        // varies at runtime, so the shared shader's multiply input is unity.
        finish.multiply.contents=SKColor.whiteColor;
        DepotEnableEffects(finish,NO,1,activeMaterials);
        for (id mesh in meshes) {
            SCNGeometry *geometry=DepotPropGeometry(mesh);
            if (!geometry) return NO;
            geometry.firstMaterial=finish;
            SCNNode *equipment=[SCNNode nodeWithGeometry:geometry];
            equipment.name=@"Deck equipment";
            [root addChildNode:equipment];
        }
    }
    NSArray *shadowSpots=JSONArray(plan,@"shadowSpots");
    if (shadowSpots.count>2) return NO;
    // Wall and overhead cones overlap at actor height. Keep a typical
    // fixture below the directional key without changing the static bake.
    const float actorSpotScale = .32f;
    for (NSUInteger i=0;i<spots.count;++i) {
        float f[9];
        if (!StudyNumbers(spots[i],0,9,f) || f[6]<0 || f[6]>0xffffff || f[7]<=0 || f[8]<=0) return NO;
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
        if (!StudyNumbers(row,1,6,f) || f[3]<=0 || f[4]<=0) return NO;
        NSString *idName=row[0];
        if (![idName isKindOfClass:NSString.class] || ![idName isEqualToString:idName.lastPathComponent]) return NO;
        NSURL *image=FSURL(@"environment/cold-return/signage",idName,@"png");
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

// MARK: - Pressure lock

// A single box shares its painted centre seal on the front and back.
// Both leaves use the same geometry, rotated about the meeting edge.
static SCNNode *PressureLeaf(float width, SCNMaterial *finish) {
    DepotBatch *leaf=[DepotBatch new];
    leaf.fitsTextureToBoxFaces=YES;
    leaf.mirrorRearFace=YES;
    [leaf boxAt:(simd_float3){width*.5f,1.32,0} size:(simd_float3){width,2.63,.24}];
    finish.emission.intensity=1.35;
    return [leaf nodeWithMaterial:finish];
}

// MARK: - Scenery

@implementation BreachDepot {
    SCNNode *_beacons[BreachSectorCount];
    SCNNode *_leaves[2];
    SCNMaterial *_doorIndicator;
    float _leafWidth;
    NSArray<SCNMaterial *> *_studyEffectMaterials;
    BOOL _effectActive;
}
+ (NSArray<NSString *> *)missionNames {
    NSURL *url=FSURL(@"environment/campaign",@"missions",@"json");
    NSData *data=url ? [NSData dataWithContentsOfURL:url] : nil;
    id names=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![names isKindOfClass:NSArray.class] || [names count]!=10) return nil;
    for (id name in names) if (![name isKindOfClass:NSString.class] || ![name length]) return nil;
    return names;
}
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage {
    return [self initWithMission:0 map:map storage:storage];
}
- (instancetype)initWithMission:(NSInteger)number map:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage {
    if (!(self=[super init])) return nil;
    NSDictionary *plan;
    NSURL *manifest,*lightmap;
    if (number) {
        NSString *directory=@"environment/campaign";
        NSString *name=[NSString stringWithFormat:@"%02ld",(long)number];
        NSURL *url=FSURL(directory,name,@"json");
        NSData *bytes=url ? [NSData dataWithContentsOfURL:url] : nil;
        plan=bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL] : nil;
        if (![plan isKindOfClass:NSDictionary.class] || ![plan[@"schema"] isEqual:@2]) return nil;
        manifest=FSURL(directory,@"finishes",@"json");
        lightmap=FSURL(directory,[name stringByAppendingString:@"-light"],@"png");
    } else {
        plan=BreachDepotStudyPlan();
        if (!plan) return nil;
        manifest=[DepotStudyRoot() URLByAppendingPathComponent:@"materials.json"];
        lightmap=[DepotStudyRoot() URLByAppendingPathComponent:@"cold-return-lightmap.png"];
    }
    _briefing=[JSONString(plan,@"briefing") copy];
    NSDictionary *grid=plan[@"tactics"];
    if (!BreachLoadGrid(grid,map,storage)) return nil;
    NSArray *armor=JSONArray(grid,@"escortArmor");
    for (id slot in armor)
        if (![@[@"Mantis",@"Bulwark",@"Relay",@"Riptide",@"Warden"] containsObject:slot]) return nil;
    _escortArmor=[armor copy];
    _node=[SCNNode node];
    NSDictionary *study=DepotMaterialURLs(plan,manifest);
    if (!study) {
        NSLog(@"SignalBreach: Deck materials are missing or incomplete.");
        return nil;
    }
    NSMutableDictionary *palette=[NSMutableDictionary dictionary];
    for (NSString *role in study) {
        if ([role hasSuffix:@"-emit"]) continue;
        palette[role]=[role isEqualToString:@"industrial/service-panels"]
            ? DepotServiceSheet(study[role]) : DepotTextureMaterial(role,study);
    }
    SCNMaterial *beaconMaterial=DepotMaterial(0x73c5ac,0x64b5a2);
    NSMutableArray<SCNMaterial *> *materialsWithEffects=[NSMutableArray array];
    if (!DepotBuildDeck(_node,plan,lightmap,number!=0,palette,materialsWithEffects)) return nil;
    SCNNode *assembly=nil;
    if (plan[@"door"] || map->doorEdgeCount) {
        NSDictionary *door=JSONObject(plan,@"door");
        float left=JSONFloat(door,@"minX",NAN), right=JSONFloat(door,@"maxX",NAN);
        float z=JSONFloat(door,@"z",NAN);
        if (!map->doorEdgeCount || !JSONBool(door,@"closed",NO) || !isfinite(left) || !isfinite(right) ||
            !isfinite(z) || right-left<2 || fabsf(right-left-map->doorEdgeCount*BreachTacticsCellMeters)>.001f)
            return nil;
        for (int i=0;i<map->doorEdgeCount;i++) {
            BreachTacticsDoorEdge e=map->doorEdges[i];
            simd_float3 a=BreachBoardCenter(map,e.from,0), b=BreachBoardCenter(map,e.to,0);
            if (a.x!=b.x || fabsf(a.x-(left+(i+.5f)*BreachTacticsCellMeters))>.001f ||
                !(a.z<z && z<=b.z)) return nil;
        }
        _leafWidth=(right-left)*.5f;
        assembly=[SCNNode node];
        assembly.name=@"Pressure lock";
        assembly.simdPosition=(simd_float3){left+_leafWidth,0,z};
        NSString *leaf=JSONString(door,@"material") ?: @"industrial/ceramic";
        if (!palette[leaf]) return nil;
        _leaves[0]=PressureLeaf(_leafWidth,[palette[leaf] copy]);
        _leaves[1]=[_leaves[0] clone];
        _leaves[0].simdEulerAngles=(simd_float3){0,M_PI,0};
        [assembly addChildNode:_leaves[0]];
        [assembly addChildNode:_leaves[1]];
        // A single metal bezel and ribbed lens on each face of both jambs.
        DepotBatch *indicators=[DepotBatch new];
        indicators.fitsTextureToBoxFaces=YES;
        for (int side=-1;side<=1;side+=2)
            for (int face=-1;face<=1;face+=2)
                [indicators boxAt:(simd_float3){side*(_leafWidth+.115f),1.31,face*.42}
                             size:(simd_float3){.213,1.04,.042}];
        _doorIndicator=[palette[number ? @"lights/jamb" : @"andromeda-lamp/gate"] copy];
        if (!_doorIndicator) return nil;
        // The blue channel separates the lens from the neutral steel surround.
        _doorIndicator.emission.contents=DepotColor(0xff881a);
        _doorIndicator.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
            @"#pragma body\n"
             "float lens = saturate(3.0 * (_surface.diffuse.b - _surface.diffuse.r));"
             "_surface.emission.rgb *= lens;"
             "_surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(_surface.diffuse.r),lens);"};
        [assembly addChildNode:[indicators nodeWithMaterial:_doorIndicator]];
        [_node addChildNode:assembly];
    }
    _studyEffectMaterials=[materialsWithEffects copy];
    _node.name=JSONString(plan,@"location");
    NSArray *gates=JSONArray(plan[@"route"],@"gates");
    if (gates.count!=(number ? 0 : BreachSectorCount)) return nil;
    for (NSUInteger i=0;i<gates.count;++i) {
        NSArray *gate=gates[i];
        float f[5];
        if (![gate isKindOfClass:NSArray.class] || gate.count<5 ||
            !StudyNumbers([gate subarrayWithRange:NSMakeRange(0,5)],0,5,f)) return nil;
        // The sliding door already has integral status lamps.
        BOOL atDoor=assembly && fabsf(f[1]-assembly.simdPosition.z)<.001f && fabsf(f[0]-assembly.simdPosition.x)<.001f;
        if (atDoor) continue;
        DepotBatch *markers=[DepotBatch new];
        for (int side=-1;side<=1;side+=2) {
            float offset=side*(f[4]+.08f);
            [markers boxAt:(simd_float3){f[0]+f[3]*offset-f[2]*.50f,1.68f,f[1]-f[2]*offset-f[3]*.50f}
                      size:(simd_float3){.29f,.20f,.105f}];
        }
        SCNNode *beacon=[markers nodeWithMaterial:beaconMaterial];
        _beacons[i]=beacon;
        [_node addChildNode:beacon];
    }
    DepotLight(_node,SCNLightTypeDirectional,0xfff1dc,830,
                            (simd_float3){0,24,-17},(simd_float3){-M_PI_2,0,0},0);
    return self;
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
    for (SCNMaterial *m in _studyEffectMaterials) {
        [m setValue:position forKey:BreachEffectLightPositionKey];
        [m setValue:intensity forKey:BreachEffectLightColorKey];
    }
}

- (void)setDoorTravel:(float)fraction {
    if (!_doorIndicator) return;
    float slide=_leafWidth*fraction;
    _leaves[0].simdPosition=(simd_float3){-slide,0,0};
    _leaves[1].simdPosition=(simd_float3){slide,0,0};
    if (fraction<=0 || fraction>=1)
        _doorIndicator.emission.contents=DepotColor(fraction>=1 ? 0x41ffd1 : 0xff881a);
}

- (void)updateSector:(int)sector {
    for (int i=0;i<BreachSectorCount;i++)
        _beacons[i].opacity=i==sector ? 1 : .25;
}
@end
