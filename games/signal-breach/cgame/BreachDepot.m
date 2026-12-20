#import "BreachDepot.h"
#import "BreachDepotMesh.h"
#import "BreachDepotServices.h"
#import "../game/BreachRoute.h"
#include <limits.h>
#import "Shared.h"
#import <SpriteKit/SpriteKit.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <simd/simd.h>

NSURL *BreachDepotMapURL(void) {
    return FSURL(@"environment",@"depot",@"bsp");
}

enum { DepotBakedWorldCategory = 1 << 2 };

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

static void Fill(CGContextRef ctx, CGFloat r, CGFloat g, CGFloat b, CGFloat a,
                 CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGContextSetRGBFillColor(ctx, r, g, b, a);
    CGContextFillRect(ctx, CGRectMake(x, y, w, h));
}

static SCNMaterial *DepotSignMaterial(NSString *text, CGFloat width, CGFloat h) {
    const size_t pixelsWide = lround(width * DepotTexelsPerMeter), pixelsHigh = lround(h * DepotTexelsPerMeter);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL,pixelsWide,pixelsHigh,8,0,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return [SCNMaterial material];
    Fill(ctx,.11,.21,.23,1,0,0,pixelsWide,pixelsHigh);
    Fill(ctx,.24,.63,.66,1,3,2,pixelsWide-6,2);
    Fill(ctx,.24,.63,.66,1,3,pixelsHigh-4,pixelsWide-6,2);
    CTFontRef font = CTFontCreateWithName(CFSTR("Menlo-Bold"), pixelsHigh * .58, NULL);
    NSAttributedString *label = [[NSAttributedString alloc] initWithString:text
        attributes:@{(__bridge NSString *)kCTFontAttributeName: (__bridge id)font,
                     (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)DepotColor(0xa6eee7).CGColor}];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)label);
    CGFloat advance = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx, (pixelsWide-advance)/2, (pixelsHigh-CTFontGetCapHeight(font))/2);
    CTLineDraw(line, ctx);
    CFRelease(line);
    CFRelease(font);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    SCNMaterial *material=[SCNMaterial material];
    material.lightingModelName=SCNLightingModelLambert;
    material.diffuse.contents=(__bridge_transfer id)image;
    return material;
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
        n.light.categoryBitMask &= ~((NSUInteger)DepotBakedWorldCategory);
        n.light.attenuationStartDistance = range * .36f;
        n.light.attenuationEndDistance = range;
        n.light.attenuationFalloffExponent = 1.7;
    }
    [root addChildNode:n];
    return n;
}

static NSURL *DepotImage(NSString *name) {
    NSString *directory=[@"textures" stringByAppendingPathComponent:name.stringByDeletingLastPathComponent];
    return FSURLWithFallbackExtension(directory,name.lastPathComponent,@"jpg",@"png");
}

// Cold Return uses private materials staged outside the application bundle.
static NSURL *DepotStudyRoot(void) {
#if TARGET_OS_OSX
    NSArray<NSString *> *args=NSProcessInfo.processInfo.arguments;
    NSUInteger index=[args indexOfObject:@"--breach-study"];
    if (index==NSNotFound || index+1>=args.count) return nil;
    NSString *path=args[index+1];
    if (!path.length || [path hasPrefix:@"-"] || [path hasPrefix:@"+"]) return nil;
    return [NSURL fileURLWithPath:path isDirectory:YES];
#else
    NSSearchPathDirectory directory=TARGET_OS_SIMULATOR ? NSApplicationSupportDirectory : NSLibraryDirectory;
    NSURL *support=[NSFileManager.defaultManager URLsForDirectory:directory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"Andromeda-v1" isDirectory:YES];
#endif
}

BOOL BreachDepotStudyRequested(void) {
#if TARGET_OS_OSX
    return DepotStudyRoot()!=nil;
#elif TARGET_OS_IOS && TARGET_OS_SIMULATOR
    return [NSProcessInfo.processInfo.arguments containsObject:@"--breach-study"];
#else
    return [[NSBundle.mainBundle objectForInfoDictionaryKey:@"ColdReturnDevelopment"] isEqual:@YES];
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

static NSDictionary<NSString *,NSURL *> *DepotStudyURLs(NSArray<NSString *> *tiles, NSArray *art) {
    NSURL *root=DepotStudyRoot();
    NSData *manifest=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"materials.json"]];
    id spec=manifest?[NSJSONSerialization JSONObjectWithData:manifest options:0 error:NULL]:nil;
    if (![spec isKindOfClass:NSDictionary.class]) return nil;
    NSMutableSet *required=[NSMutableSet setWithObject:@"industrial/service-panels"];
    for (NSString *role in tiles) {
        if (!role.length || [role hasPrefix:@"liquids/"]) continue;
        [required addObject:role];
        if ([role hasPrefix:@"lights/"]) [required addObject:[role stringByAppendingString:@"-emit"]];
    }
    for (id row in art) {
        if (![row isKindOfClass:NSArray.class] || ![row count]) continue;
        id name=row[0];
        if ([name isKindOfClass:NSString.class] &&
            ([name hasPrefix:@"andromeda-floor/"] || [name hasPrefix:@"andromeda-lamp/"] ||
             [name hasPrefix:@"andromeda-trim/"])) {
            [required addObject:name];
            if ([name hasPrefix:@"andromeda-lamp/"]) [required addObject:[name stringByAppendingString:@"-emit"]];
        }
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

static SCNMaterial *DepotTextureMaterial(NSString *name, uint32_t base, uint32_t emission, NSDictionary *study) {
    SCNMaterial *material = DepotMaterial(base, emission);
    NSURL *url = name ? (study[name] ?: DepotImage(name)) : nil;
    if (url) {
        material.diffuse.contents = url;
        material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeRepeat;
        material.diffuse.mipFilter = SCNFilterModeLinear;
        material.diffuse.maxAnisotropy = 4;
        material.specular.contents = DepotColor(0x191b1a);
        NSString *emissive=[name stringByAppendingString:@"-emit"];
        NSURL *glow=study[emissive] ?: DepotImage(emissive);
        if (glow) {
            material.emission.contents=glow;
            material.emission.mipFilter=SCNFilterModeLinear;
            material.diffuse.wrapS=material.diffuse.wrapT=SCNWrapModeClamp;
            material.emission.wrapS=material.emission.wrapT=SCNWrapModeClamp;
        }
    } else if (name) NSLog(@"SignalBreach: missing environment surface %@", name);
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

// MARK: - Fixtures

static void DepotWorkLamp(DepotBox box, simd_float3 at, BOOL warm, float mountHeight) {
    if (!box) return;
    const float side = at.x<0 ? -1 : 1;
    const float post = at.x+side*.65f;
    box(DepotRail,post,(at.y+mountHeight)*.5f,at.z,.14f,at.y-mountHeight,.14f);
    box(DepotCover,(post+at.x)*.5f,at.y+.18f,at.z,.82f,.16f,.20f);
    box(DepotVoid,at.x,at.y+.095f,at.z,.64f,.18f,.76f);
    box(warm?DepotLampAmber:DepotLampCyan,at.x,at.y-.018f,at.z,.62f,.12f,.74f);
}

static void DepotWorkLight(SCNNode *root, DepotBox box, simd_float3 at, BOOL warm, float range) {
    DepotWorkLamp(box, at, warm, 0);
    DepotLight(root, SCNLightTypeOmni, warm ? 0xffb05f : 0x65d9ee, warm ? 1150 : 920,
               at-simd_make_float3(0,.12f,0), simd_make_float3(0), range);
}

static void DepotWorkSpot(SCNNode *root, DepotBox box, simd_float3 at, simd_float3 target,
                          BOOL warm, float mountHeight, float cone) {
    DepotWorkLamp(box, at, warm, mountHeight);
    SCNNode *light = DepotLight(root, SCNLightTypeSpot, warm ? 0xffb969 : 0x92e6ff, 1850,
                                at - (simd_float3){0,.12f,0}, 0, 9.5f);
    [light simdLookAt:target];
    light.light.spotOuterAngle = cone;
    light.light.spotInnerAngle = cone * .54f;
}

static void DepotWallLampPart(DepotBox box, DepotSurface surface, simd_float3 at, simd_float3 normal,
                              float width, float height, float depth) {
    const simd_float3 up = {0, 1, 0};
    const simd_float3 across = simd_abs(simd_cross(up, normal));
    const simd_float3 size = across * width + up * height + simd_abs(normal) * depth;
    box(surface, at.x, at.y, at.z, size.x, size.y, size.z);
}

static void DepotWallLamp(SCNNode *root, DepotBox box, simd_float3 at, simd_float3 normal, BOOL warm) {
    const simd_float3 up = {0, 1, 0};
    if (box) {
        DepotWallLampPart(box, DepotVoid, at + normal*.05f, normal, 1.66f, .35f, .12f);
        DepotWallLampPart(box, warm ? DepotStripAmber : DepotStripCyan, at + normal*.121f,
                          normal, 1.50f, .25f, .052f);
        DepotWallLampPart(box, DepotRail, at + up*.186f + normal*.10f, normal, 1.79f, .085f, .24f);
    }
    // Keep the source out of the housing so the floor catches a distinct pool.
    DepotLight(root, SCNLightTypeOmni, warm ? 0xffc184 : 0x9bdcff, warm ? 650 : 510,
               at + normal*.45f - up*.19f, simd_make_float3(0), 5.2f);
}

// Light separate work stations and leave the runs between them in moonlight.
static void DepotPumpLighting(SCNNode *root, DepotBox box) {
    DepotWorkSpot(root, box, (simd_float3){-9.75f,3.8f,-7.55f}, (simd_float3){-7.5f,0,-12.1f}, YES, 1.375f, 50);
    DepotWorkSpot(root, box, (simd_float3){9.45f,3.8f,-20.3f}, (simd_float3){6.35f,0,-22.2f}, NO, 1.42f, 46);
    DepotWorkSpot(root, box, (simd_float3){1.5f,3,-29.5f}, (simd_float3){4.65f,0,-30.45f}, YES, 0, 48);
    DepotWorkSpot(root, box, (simd_float3){-BreachRouteHalfX-4.1f,2.7f,DepotPumpBayZ+.75f},
                  (simd_float3){-17.35f,-.1f,DepotPumpBayZ-1.6f}, YES, 0, 52);
}

void DepotFixtures(SCNNode *root, DepotBox box) {
    for (int i=0;i<BreachObstacleCount;i++) {
        BreachObstacle base=BreachObstacles[i];
        if (base.kind==BreachReactorBase)
            DepotLight(root,SCNLightTypeOmni,0x69e5b3,930,simd_make_float3(base.x,base.height+1.81f,base.z+1.65f),simd_make_float3(0),6.5f);
        if (base.kind==BreachGateFlank) {
            const float edge = base.x - copysignf(base.w * .5f - 1.55f, base.x);
            DepotWallLamp(root, box, (simd_float3){edge, .94f, base.z + base.d*.5f},
                          (simd_float3){0, 0, 1}, base.x < 0);
        }
    }
    DepotWallLamp(root, box, (simd_float3){-3.1f, .49f, BreachRouteNearZ}, (simd_float3){0, 0, -1}, YES);
    DepotWallLamp(root, box, (simd_float3){4.25f, .49f, BreachRouteNearZ}, (simd_float3){0, 0, -1}, NO);
    const float westFace = -BreachRouteHalfX + .04f;
    DepotWallLamp(root, box, (simd_float3){westFace, .45f, -16.3f}, (simd_float3){1, 0, 0}, NO);
    DepotWallLamp(root, box, (simd_float3){westFace, .45f, -40.2f}, (simd_float3){1, 0, 0}, YES);
    DepotWallLamp(root, box, (simd_float3){westFace, .45f, -63.8f}, (simd_float3){1, 0, 0}, NO);
    const BreachCrossing bridge = BreachSpillwayCrossing;
    DepotWorkLight(root,box,simd_make_float3(-bridge.halfWidth-1.6f,3.8f,bridge.northZ),YES,12);
    DepotWorkLight(root,box,simd_make_float3(bridge.halfWidth+.8f,2.4f,bridge.southZ),NO,9);
    DepotPumpLighting(root,box);
    DepotWorkLight(root,box,simd_make_float3(-6.3f,4.2f,(BreachSectors[2].entryZ+BreachSectors[2].exitZ)*.5f+1.2f),YES,16);
    DepotWorkLight(root,box,simd_make_float3(5.5f,3.75f,-73.75f),NO,15);
    DepotLight(root,SCNLightTypeDirectional,0xb3d2e3,245,simd_make_float3(0,28,-20),
                             simd_make_float3(-M_PI_2,0,0),0);
}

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
    map->unitCount=(int)[units count];
    for (int i=0;i<map->unitCount;i++) {
        id row=units[i];
        BreachTacticsCell cell;
        if (!ParseDepotCell(row,&cell) || [row count]!=4) return NO;
        int enemy=GridNumber(row[3],-1);
        if (enemy<0 || enemy>1) return NO;
        map->starts[i]=(BreachTacticsUnit){.cell=cell,.hp=enemy?3:BreachTacticsMaxHP,
                                          .ap=enemy?0:BreachTacticsMaxAP,.enemy=enemy!=0};
    }
    map->corporal=GridNumber(grid[@"corporal"],-1);
    return map->corporal>=0 && map->corporal<map->unitCount && !map->starts[map->corporal].enemy;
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

static BOOL DepotBuildStudy(SCNNode *root, NSDictionary *plan, NSDictionary<NSString *,SCNMaterial *> *palette,
                            NSMutableArray<SCNMaterial *> *activeMaterials) {
    NSArray *art=JSONArray(plan,@"art"), *spots=JSONArray(plan,@"spots"), *signs=JSONArray(plan,@"signs");
    NSArray *charts=JSONArray(plan[@"radiosity"],@"charts");
    const float lightmapRange=JSONFloat(plan[@"radiosity"],@"range",1);
    if (!isfinite(lightmapRange) || lightmapRange<=0) return NO;
    if (art.count<1 || art.count>2304 || spots.count>48 || signs.count!=BreachSectorCount ||
        charts.count!=art.count || ![plan[@"radiosity"][@"version"] isEqual:@1]) return NO;
    NSURL *url=[DepotStudyRoot() URLByAppendingPathComponent:@"cold-return-lightmap.png"];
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
            // This preview uses the installed textures directly without BSP wear UVs.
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
        material.lightingModelName=SCNLightingModelConstant;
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
        material.shaderModifiers=@{SCNShaderModifierEntryPointSurface:BreachBakedSurfaceShader(grille,lightmapRange)};
        NSValue *off=[NSValue valueWithSCNVector4:SCNVector4Make(0,0,0,0)];
        [material setValue:off forKey:BreachEffectLightPositionKey];
        [material setValue:off forKey:BreachEffectLightColorKey];
        [activeMaterials addObject:material];
        [root addChildNode:[batches[key] nodeWithMaterial:material]];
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

// MARK: - Surface palette

static NSArray<NSString *> *DepotTiles(void) {
    return @[@"masonry/basalt",@"industrial/zinc",@"",@"industrial/oxide",@"industrial/ochre",
                       @"",@"",@"",@"",@"industrial/grate",@"masonry/paving",@"masonry/canal",@"industrial/foundry",
                       @"masonry/brick",@"industrial/hazard",@"liquids/coolant",@"industrial/deck",@"industrial/ceramic",@"",
                       @"lights/lamp-cyan",@"lights/lamp-amber",@"lights/panel-cyan",@"lights/panel-amber",
                       @"lights/strip-cyan",@"lights/strip-amber",@"industrial/skirting"];
}

BOOL DepotSurfaceWearsAtEdges(DepotSurface i) {
    return i==DepotWall || i==DepotBrick || i==DepotCover || i==DepotRail || i==DepotOchre ||
           i==DepotCeramic || i==DepotHazard;
}

NSArray<SCNMaterial *> *DepotSurfaceMaterials(NSDictionary *study) {
    NSArray *tiles = DepotTiles();
    const uint32_t colors[] = {0x363c39,0x596667,0x201e1e,0x425963,0xb88b4c,
                               0xbec5aa,0x73c5ac,0xe29d4e,0xc96a55,0x384849,
                               0x676355,0x535f4d,0x5d493f,0x524234,0xb38a45,0x314b48,
                               0x505c66,0xb7ac82,0x86c793,0x405257,0x554536,0x354447,0x514638,
                               0x405257,0x554536,0x584337};
    const uint32_t emission[] = {0,0,0,0,0,0,0x64b5a2,0xa85a20,0x761f1a,0,
                                 0,0,0,0,0,0x0d251f,0,0,0x77c892,0,0,0,0,0,0,0};
    _Static_assert(sizeof(colors)/sizeof(colors[0]) == DepotSurfaceCount, "surface colors");
    _Static_assert(sizeof(emission)/sizeof(emission[0]) == DepotSurfaceCount, "surface emissions");
    NSMutableArray<SCNMaterial *> *materials = [NSMutableArray arrayWithCapacity:DepotSurfaceCount];
    for (int i=0;i<DepotSurfaceCount;i++) {
        NSString *tile = tiles[i];
        SCNMaterial *material = DepotTextureMaterial(tile.length ? tile : nil,colors[i],emission[i],study);
        material.name = tile.length ? tile : [NSString stringWithFormat:@"depot-%d",i];
        if (DepotSurfaceWearsAtEdges(i)) {
            BOOL rail = i == DepotRail;
            material.multiply.contents = DepotImage(rail ? @"industrial/rail-wear" : @"industrial/edge-wear");
            material.multiply.mappingChannel = 1;
            material.multiply.wrapS = SCNWrapModeRepeat;
            material.multiply.wrapT = SCNWrapModeClamp;
            material.multiply.mipFilter = SCNFilterModeLinear;
            material.shaderModifiers = @{SCNShaderModifierEntryPointSurface:
                @"#pragma body\n"
                 "float2 wear = _surface.multiply.rg;\n"
                 "_surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.13,0.077,0.044), wear.g);\n"
                 "_surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.42,0.38,0.30), wear.r);\n"
                 "_surface.multiply = float4(1.0);"};
        }
        [materials addObject:material];
    }
    return materials;
}

// MARK: - Scenery

@implementation BreachDepot {
    NSMutableArray<SCNNode *> *_beacons[BreachSectorCount];
    NSArray<SCNMaterial *> *_studyEffectMaterials;
    BOOL _effectActive;
    id<WorldRenderer> _world;
}
- (instancetype)initWithWorld:(id<WorldAssetV1>)world {
    if (!world) return nil;
    return [self initWithWorld:world studyPlan:nil];
}
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage {
    NSDictionary *plan=BreachDepotStudyPlan();
    NSDictionary *grid=plan[@"tactics"];
    if (!LoadGrid(grid,map,storage)) return nil;
    NSArray *armor=JSONArray(grid,@"escortArmor");
    for (id slot in armor)
        if (![@[@"Mantis",@"Bulwark",@"Relay",@"Riptide",@"Warden"] containsObject:slot]) return nil;
    self=[self initWithWorld:nil studyPlan:plan];
    if (self) {
        _escortArmor=[armor copy];
        _sentriesOnly=YES;
    }
    return self;
}
- (instancetype)initWithWorld:(id<WorldAssetV1>)world studyPlan:(NSDictionary *)plan {
    if (!(self = [super init])) return nil;
    _node = [SCNNode node];
    _node.name = @"Relay 07 / Industrial spillway";
    NSDictionary *study=nil;
    if (plan) {
        study=DepotStudyURLs(DepotTiles(),JSONArray(plan,@"art"));
        if (!study) {
            NSLog(@"SignalBreach: Cold Return materials are missing or incomplete.");
            return nil;
        }
    }
    NSArray<SCNMaterial *> *materials = DepotSurfaceMaterials(study);
    NSArray *names = @[@"SPILLWAY",@"PUMP WORKS",@"FOUNDRY",@"LIFT HEAD"];
    NSMutableDictionary *palette=[NSMutableDictionary dictionary];
    NSMutableDictionary *oldPalette=[NSMutableDictionary dictionary];
    for (SCNMaterial *material in materials) {
        palette[material.name]=material;
        oldPalette[material.name.lastPathComponent]=material;
    }
    for (int i=0;i<BreachSectorCount;i++) {
        _beacons[i]=[NSMutableArray array];
        if (plan) continue;
        NSString *name=[NSString stringWithFormat:@"sign-%d",i];
        SCNMaterial *material=DepotSignMaterial(names[i],4.25f,.875f);
        palette[[@"depot" stringByAppendingPathComponent:name]]=material;
        oldPalette[name]=material;
    }
    void (^addBeacon)(int)=^(int i) {
        const BreachSector sector=BreachSectors[i];
        DepotBatch *markers=[DepotBatch new];
        for (int side=-1;side<=1;side+=2) {
            const float edge=sector.gateX+side*(sector.gateHalfWidth+.08f);
            [markers boxAt:simd_make_float3(edge,1.68f,sector.exitZ+.40f) size:simd_make_float3(.29f,.20f,.105f)];
        }
        SCNNode *beacon=[markers nodeWithMaterial:materials[DepotCyan]];
        [_beacons[i] addObject:beacon];
        [_node addChildNode:beacon];
    };
    if (plan) {
        palette[@"industrial/service-panels"]=DepotServiceSheet(study[@"industrial/service-panels"]);
        for (NSString *role in study)
            if (([role hasPrefix:@"andromeda-floor/"] || [role hasPrefix:@"andromeda-lamp/"] ||
                 [role hasPrefix:@"andromeda-trim/"]) &&
                ![role hasSuffix:@"-emit"]) palette[role]=DepotTextureMaterial(role,0x34434a,0,study);
        NSMutableArray<SCNMaterial *> *materialsWithEffects=[NSMutableArray array];
        if (!DepotBuildStudy(_node,plan,palette,materialsWithEffects)) return nil;
        _studyEffectMaterials=[materialsWithEffects copy];
        _node.name=@"Cold Return / Service deck";
        NSArray *gates=JSONArray(plan[@"route"],@"gates");
        if (gates.count!=BreachSectorCount) return nil;
        for (int i=0;i<BreachSectorCount;++i) {
            NSArray *gate=gates[i];
            float f[5];
            if (![gate isKindOfClass:NSArray.class] || gate.count<5 ||
                !StudyNumbers([gate subarrayWithRange:NSMakeRange(0,5)],0,5,f)) return nil;
            DepotBatch *markers=[DepotBatch new];
            for (int side=-1;side<=1;side+=2) {
                float offset=side*(f[4]+.08f);
                [markers boxAt:(simd_float3){f[0]+f[3]*offset-f[2]*.50f,1.68f,f[1]-f[2]*offset-f[3]*.50f}
                          size:(simd_float3){.29f,.20f,.105f}];
            }
            SCNNode *beacon=[markers nodeWithMaterial:materials[DepotCyan]];
            [_beacons[i] addObject:beacon];
            [_node addChildNode:beacon];
        }
        DepotLight(_node,SCNLightTypeDirectional,0xfff1dc,830,
                                (simd_float3){0,24,-17},(simd_float3){-M_PI_2,0,0},0);
        return self;
    }
    NSError *error=nil;
    _world=[world rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *size) {
        const BOOL quake3=[name hasPrefix:@"textures/"];
        NSString *key=quake3 ? [name substringFromIndex:@"textures/".length] : name;
        SCNMaterial *material=palette[key];
        if (!material && ([key hasPrefix:@"depot/"] || !quake3)) material=oldPalette[key.lastPathComponent];
        SCNMaterial *m=[material copy];
        *size=CGSizeMake(DepotTilePixels,DepotTilePixels);
        if (!m) return nil;
        m.lightingModelName=SCNLightingModelConstant;
        NSString *wearCode=@"";
        if (!quake3 && m.multiply.contents) {
            // The authored detail channel remains independent of the baked atlas.
            m.specular.contents=m.multiply.contents;
            m.specular.mappingChannel=2;
            m.specular.wrapS=SCNWrapModeRepeat;
            m.specular.wrapT=SCNWrapModeClamp;
            m.specular.mipFilter=SCNFilterModeLinear;
            wearCode=@"float2 wear=_surface.specular.rg;\n"
                      "_surface.diffuse.rgb=mix(_surface.diffuse.rgb,float3(.13,.077,.044),wear.g);\n"
                      "_surface.diffuse.rgb=mix(_surface.diffuse.rgb,float3(.42,.38,.30),wear.r);\n";
        }
        m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
            [NSString stringWithFormat:@"#pragma body\n%@"
                 // Grade incident light, not surface pigment or the emissive lenses.
                 // Weak bounce stays steel-blue; stronger practical pools retain their colour.
                 "float3 irradiance = %g * _surface.multiply.rgb;\n"
                 "float peak = max(irradiance.r, max(irradiance.g, irradiance.b));\n"
                 "float3 balance = mix(float3(.82,1.,1.09), float3(1.13,1.12,1.06), smoothstep(.04,.48,peak));\n"
                 "_surface.diffuse.rgb *= irradiance * balance;\n_surface.multiply = float4(1);",
                 wearCode,quake3?1.6:2.6]};
        return m;
    } error:&error];
    if (_world) {
        [_node addChildNode:_world.node];
        [_world.node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop) {
            if (!n.geometry) return;
            n.categoryBitMask=DepotBakedWorldCategory;
        }];
        for (int i=0;i<BreachSectorCount;i++) addBeacon(i);
        DepotFixtures(_node,nil);
        NSURL *placements=FSURL(@"environment",@"service-bays",@"json");
        if (placements) {
            SCNMaterial *trim=[materials[DepotRail] copy];
            trim.shaderModifiers=nil;
            trim.multiply.contents=nil;
            [_node addChildNode:BreachDepotServices(placements,DepotServiceSheet(DepotImage(@"industrial/service-panels")),trim,
                                                    materials[DepotVoid],materials[DepotCyan],materials[DepotAmber])];
        }
        return self;
    }
    NSLog(@"SignalBreach: failed to load depot scenery: %@", error.localizedDescription ?: @"unsupported world scenery");
    return nil;
}
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    [_world updateForCamera:camera viewport:viewport time:time];
}
- (BOOL)usesStudyLighting {
    return _studyEffectMaterials.count>0;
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

- (void)updateSector:(int)sector {
    for (int i=0;i<BreachSectorCount;i++)
        for (SCNNode *beacon in _beacons[i]) beacon.opacity=i==sector ? 1 : .25;
}
@end
