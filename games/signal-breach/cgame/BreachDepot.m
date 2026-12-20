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

typedef NS_ENUM(int, DepotSurface) {
    DepotWall, DepotRail, DepotVoid, DepotCover, DepotOchre, DepotWhite,
    DepotCyan, DepotAmber, DepotRed, DepotGrate, DepotPaving, DepotCanal,
    DepotFoundry, DepotBrick, DepotHazard, DepotWater, DepotDeck, DepotCeramic,
    DepotCore, DepotLampCyan, DepotLampAmber, DepotPanelCyan, DepotPanelAmber,
    DepotStripCyan, DepotStripAmber, DepotSkirting, DepotSurfaceCount,
};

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

// MARK: - Landmarks

typedef void (^DepotBox)(DepotSurface, float, float, float, float, float, float);

// The cap and kick plate sit below the .18 m gameplay trace plane.
static void DepotWallShoe(DepotBox box, float x, float z, float width, float depth) {
    box(DepotSkirting, x, .063f, z, width + .32f, .126f, depth + .32f);
    box(DepotRail, x, .136f, z, width + .24f, .032f, depth + .24f);
}

static void DepotSpillwayTruss(DepotBatch *structure);

static void DepotSpillway(DepotBox box, DepotBatch *structure, BreachSector sector) {
    const BreachCrossing crossing = BreachSpillwayCrossing;
    const float width = crossing.halfWidth * 2, span = crossing.northZ - crossing.southZ;
    const float mid = (crossing.northZ + crossing.southZ) * .5f;
    const float bankWidth = BreachRouteHalfX * 2;
    const float slabDepth = .34f, retainingDepth = 1.72f;
    box(DepotPaving, 0, -slabDepth * .5f, (sector.entryZ + crossing.northZ) * .5f,
        bankWidth, slabDepth, sector.entryZ - crossing.northZ);
    box(DepotPaving, 0, -slabDepth * .5f, (crossing.southZ + sector.exitZ) * .5f,
        bankWidth, slabDepth, crossing.southZ - sector.exitZ);
    box(DepotWater, 0, -1.34f, mid, bankWidth, .14f, span);
    box(DepotDeck, 0, -.18f, mid, width, .36f, span);
    for (int side = -1; side <= 1; side += 2) {
        const float bankZ = side == 1 ? crossing.northZ : crossing.southZ;
        // The paving sits on the retaining wall. Their top faces must not overlap.
        box(DepotWall, 0, -(retainingDepth + slabDepth) * .5f, bankZ + side * .22f,
            bankWidth, retainingDepth - slabDepth, .44f);
        box(DepotGrate, 0, .018f, bankZ, width - .42f, .035f, .33f);
        box(DepotWhite, side * (crossing.halfWidth - .80f), .012f, mid, .115f, .022f, span - .32f);
        box(DepotCover, side * (crossing.halfWidth - .40f), -.62f, mid, .49f, .57f, span);
    }

    DepotSpillwayTruss(structure);
}

static void DepotSpillwayTruss(DepotBatch *structure) {
    const BreachCrossing crossing = BreachSpillwayCrossing;
    const float span = crossing.northZ - crossing.southZ, mid = (crossing.northZ + crossing.southZ) * .5f;
    const float x = -crossing.halfWidth, foot = 1.35f, bottom = 1.07f;
    const int bays = 3;
    const float baySpan = span / bays;
    const simd_float3 up = {0,1,0};
    const DepotQuadratic arch={{ {x,foot,crossing.southZ}, {x,4.92f,mid}, {x,foot,crossing.northZ} }};
    const simd_float3 left={-.19f,-.16f,0}, right={.19f,-.16f,0}, beam={0,.32f,0};
    const DepotQuadratic section[]={DepotCurveMoved(arch,left),DepotCurveMoved(arch,right),
                                    DepotCurveMoved(arch,right+beam),DepotCurveMoved(arch,left+beam)};
    [structure sweepSection:section segments:12];
    for (int i=0; i<=bays; i++) {
        const float z = crossing.southZ + baySpan*i;
        const float top=DepotCurvePoint(arch,(float)i/bays).y;
        [structure boxAt:simd_make_float3(x,(top+bottom)*.5f,z)
                     size:simd_make_float3(.24f,top-bottom,.24f)];
        if (i==bays) break;
        const float nextTop=DepotCurvePoint(arch,(float)(i+1)/bays).y;
        const simd_float3 a={x,i%2?top:bottom,z},b={x,i%2?bottom:nextTop,z+baySpan};
        [structure boxAt:(a+b)*.5f size:simd_make_float3(.19f,simd_distance(a,b),.19f)
                 rotation:simd_quaternion(up,simd_normalize(b-a))];
    }
}

static const float PumpBayZ=-17.5f, PumpBayRadius=4.25f;

static void DepotPumpBay(NSArray<DepotBatch *> *batches, float east) {
    const simd_float3 center={-east-3.8f,0,PumpBayZ};
    [batches[DepotCanal] drumAt:center+simd_make_float3(0,-.28f,0) radius:PumpBayRadius+.3f height:.32f];
    // Two tangent-matched quarter arcs make a cutaway circular room facing the route.
    const simd_float3 directions[]={ {0,0,1},{-1,0,0},{0,0,-1} };
    for (int i=0;i<2;i++) {
        simd_float3 a=directions[i],b=directions[i+1];
        const DepotQuadratic inner={{center+PumpBayRadius*a,center+PumpBayRadius*(a+b),center+PumpBayRadius*b}};
        const float outerRadius=PumpBayRadius+.28f;
        const DepotQuadratic outer={{center+outerRadius*a,center+outerRadius*(a+b),center+outerRadius*b}};
        const simd_float3 top={0,3.10f,0}, base={0,-.24f,0};
        const DepotQuadratic wall[]={DepotCurveMoved(inner,base),DepotCurveMoved(outer,base),
                                     DepotCurveMoved(outer,top),DepotCurveMoved(inner,top)};
        [batches[DepotWall] sweepSection:wall segments:8];
        const simd_float3 lip={0,.17f,0};
        const DepotQuadratic cap[]={wall[3],wall[2],DepotCurveMoved(wall[2],lip),DepotCurveMoved(wall[3],lip)};
        [batches[DepotRail] sweepSection:cap segments:8];
    }
}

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

static CGRect DepotFloorInlay(int sectorIndex) {
    const BreachSector sector=BreachSectors[sectorIndex];
    const float width=sectorIndex==1 ? 4.35f : 3.8f;
    const float center=sectorIndex==1 ? -2.7f : sectorIndex==2 ? -3.1f : 4.3f;
    return sectorIndex==0 ? CGRectZero : CGRectMake(center-width*.5f,sector.exitZ,width,sector.entryZ-sector.exitZ);
}

static void DepotReactor(DepotBox box, NSArray<DepotBatch *> *batches, BreachObstacle base) {
    const float x = base.x, z = base.z, y = base.height;
    box(DepotWall, x, y * .5f, z, base.w, y, base.d);
    box(DepotGrate, x, y + .05f, z, base.w - .14f, .10f, base.d - .14f);
    box(DepotHazard, x, y + .028f, z + base.d * .43f, base.w - .3f, .05f, .23f);
    [batches[DepotRail] drumAt:simd_make_float3(x, y + .27f, z) radius:2.01f height:.38f];
    [batches[DepotCeramic] drumAt:simd_make_float3(x, y + 1.00f, z) radius:1.62f height:1.20f];
    [batches[DepotCore] drumAt:simd_make_float3(x, y + 1.81f, z) radius:1.48f height:.43f];
    [batches[DepotRail] drumAt:simd_make_float3(x, y + 2.18f, z) radius:1.81f height:.33f];
    [batches[DepotCeramic] drumAt:simd_make_float3(x, y + 2.53f, z) radius:1.27f height:.40f];
    [batches[DepotVoid] drumAt:simd_make_float3(x, y + 2.78f, z) radius:.75f height:.14f];
    for (int side = -1; side <= 1; side += 2) {
        box(DepotCover, x + side * 1.75f, y + 1.02f, z, .37f, 1.90f, .86f);
        box(DepotRail, x + side * 1.93f, y + .38f, z, .86f, .53f, .98f);
        box(DepotCore, x + side * 1.75f, y + 1.43f, z + .44f, .17f, .24f, .06f);
    }
    box(DepotVoid, x, y + .69f, z + 1.55f, .87f, .65f, .39f);
    box(DepotAmber, x, y + .79f, z + 1.76f, .47f, .12f, .06f);

}

// A row of open arches on the far bank gives the crossing a silhouette through
// negative space. Each wedge is one piece with radial joints and a real soffit.
static void DepotArcade(DepotBox box, DepotBatch *stone, float x, BreachSector sector) {
    const float bay = 5, inner = 2, outer = 2.5f, spring = 1.25f, depth = 1.5f;
    const int segments = 10;
    for (int bayIndex=0; bayIndex<4; bayIndex++) {
        const float z = sector.entryZ - 3.5f - bayIndex*bay;
        for (int i=0; i<segments; i++) {
            const float a = M_PI*i/segments, b = M_PI*(i+1)/segments;
            const simd_float3 center = {x, spring, z};
            const simd_float3 rayA = {0,sinf(a),cosf(a)}, rayB = {0,sinf(b),cosf(b)};
            const simd_float3 front[] = {center+inner*rayA, center+inner*rayB,
                                         center+outer*rayB, center+outer*rayA};
            const simd_float3 back = {depth,0,0};
            const simd_float3 rear[] = {front[3]-back,front[2]-back,front[1]-back,front[0]-back};
            [stone face:front count:4 tangent:front[1]-front[0] uShift:0 upperEdge:2];
            [stone face:rear count:4 tangent:rear[1]-rear[0] uShift:0 upperEdge:0];
            for (int j=0; j<4; j++) {
                const int k=(j+1)%4;
                const simd_float3 surface[]={front[j], front[j]-back, front[k]-back, front[k]};
                [stone face:surface count:4 tangent:back uShift:0 upperEdge:-1];
            }
            [stone finishSolid];
        }
        box(DepotWall,x-depth*.5f,.5f,z+bay*.5f,depth,1.5f,1);
        if (bayIndex==3) box(DepotWall,x-depth*.5f,.5f,z-bay*.5f,depth,1.5f,1);
    }
}

static void DepotFoundryCrane(DepotBox box, float east, float z) {
    // Keep the trolley over the service bay so the rail lane stays visible beneath the camera.
    const float column = -east - .85f, reach = -6.3f, trolley = reach - 1.65f, beamY = 4.52f;
    for (int side = -1; side <= 1; side += 2) {
        const float railZ = z + side * 1.12f;
        box(DepotCover, column, 1.86f, railZ, .58f, 4.55f, .56f);
        box(DepotOchre, (column + reach) * .5f, beamY, railZ, reach - column + .62f, .42f, .31f);
    }
    box(DepotRail, reach, beamY, z, .31f, .36f, 2.48f);
    box(DepotCover, trolley, beamY - .33f, z, 1.45f, .58f, 2.54f);
    box(DepotRail, trolley, beamY - .89f, z, .105f, .65f, .105f);
    box(DepotHazard, trolley, beamY - 1.29f, z, .88f, .26f, .37f);
    box(DepotAmber, reach, beamY - .24f, z + 1.27f, .37f, .12f, .09f);
}

// Light separate work stations and leave the runs between them in moonlight.
static void DepotPumpLighting(SCNNode *root, DepotBox box) {
    DepotWorkSpot(root, box, (simd_float3){-9.75f,3.8f,-7.55f}, (simd_float3){-7.5f,0,-12.1f}, YES, 1.375f, 50);
    DepotWorkSpot(root, box, (simd_float3){9.45f,3.8f,-20.3f}, (simd_float3){6.35f,0,-22.2f}, NO, 1.42f, 46);
    DepotWorkSpot(root, box, (simd_float3){1.5f,3,-29.5f}, (simd_float3){4.65f,0,-30.45f}, YES, 0, 48);
    DepotWorkSpot(root, box, (simd_float3){-BreachRouteHalfX-4.1f,2.7f,PumpBayZ+.75f},
                  (simd_float3){-17.35f,-.1f,PumpBayZ-1.6f}, YES, 0, 52);
}

static void DepotFixtures(SCNNode *root, DepotBox box) {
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
static BOOL GridCell(id row,BreachTacticsCell *cell) {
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
        [units count]<1 || [units count]>BreachTacticsMaxUnits || !GridCell(grid[@"exit"],&map->exit)) return NO;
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
        if (!GridCell(destinations[i],&map->destinations[i]) || [destinations[i] count]!=3) return NO;
    map->unitCount=(int)[units count];
    for (int i=0;i<map->unitCount;i++) {
        id row=units[i];
        BreachTacticsCell cell;
        if (!GridCell(row,&cell) || [row count]!=4) return NO;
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
        if (![faceCharts isKindOfClass:NSArray.class] || [faceCharts count]!=(faces ? 6 : 1)) return NO;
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

@implementation BreachDepot {
    NSMutableArray<SCNNode *> *_beacons[BreachSectorCount];
    NSArray<SCNMaterial *> *_studyEffectMaterials;
    BOOL _effectActive;
    id<WorldRenderer> _world;
}
- (instancetype)initWithWorld:(id<WorldAssetV1>)world {
    if (!world) return nil;
    return [self initWithWorld:world recordingSolids:nil patches:nil studyPlan:nil];
}
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage {
    NSDictionary *plan=BreachDepotStudyPlan();
    NSDictionary *grid=plan[@"tactics"];
    if (!LoadGrid(grid,map,storage)) return nil;
    NSArray *armor=JSONArray(grid,@"escortArmor");
    for (id slot in armor)
        if (![@[@"Mantis",@"Bulwark",@"Relay",@"Riptide",@"Warden"] containsObject:slot]) return nil;
    self=[self initWithWorld:nil recordingSolids:nil patches:nil studyPlan:plan];
    if (self) {
        _escortArmor=[armor copy];
        _sentriesOnly=YES;
    }
    return self;
}
- (instancetype)initRecordingSolids:(void (^)(NSString *,NSArray *))record {
    return [self initRecordingSolids:record patches:nil];
}
- (instancetype)initRecordingSolids:(void (^)(NSString *,NSArray *))record
                             patches:(void (^)(NSString *,NSArray *))patch {
    return [self initWithWorld:nil recordingSolids:record patches:patch studyPlan:nil];
}
- (instancetype)initWithWorld:(id<WorldAssetV1>)world recordingSolids:(void (^)(NSString *,NSArray *))record
                       patches:(void (^)(NSString *,NSArray *))patch studyPlan:(NSDictionary *)plan {
    if (!(self = [super init])) return nil;
    _node = [SCNNode node];
    _node.name = @"Relay 07 / Industrial spillway";
    const uint32_t colors[] = {0x363c39,0x596667,0x201e1e,0x425963,0xb88b4c,
                               0xbec5aa,0x73c5ac,0xe29d4e,0xc96a55,0x384849,
                               0x676355,0x535f4d,0x5d493f,0x524234,0xb38a45,0x314b48,
                               0x505c66,0xb7ac82,0x86c793,0x405257,0x554536,0x354447,0x514638,
                               0x405257,0x554536,0x584337};
    const uint32_t emission[] = {0,0,0,0,0,0,0x64b5a2,0xa85a20,0x761f1a,0,
                                 0,0,0,0,0,0x0d251f,0,0,0x77c892,0,0,0,0,0,0,0};
    NSArray *tiles = @[@"masonry/basalt",@"industrial/zinc",@"",@"industrial/oxide",@"industrial/ochre",
                       @"",@"",@"",@"",@"industrial/grate",@"masonry/paving",@"masonry/canal",@"industrial/foundry",
                       @"masonry/brick",@"industrial/hazard",@"liquids/coolant",@"industrial/deck",@"industrial/ceramic",@"",
                       @"lights/lamp-cyan",@"lights/lamp-amber",@"lights/panel-cyan",@"lights/panel-amber",
                       @"lights/strip-cyan",@"lights/strip-amber",@"industrial/skirting"];
    NSDictionary *study=nil;
    if (plan) {
        study=DepotStudyURLs(tiles,JSONArray(plan,@"art"));
        if (!study) {
            NSLog(@"SignalBreach: Cold Return materials are missing or incomplete.");
            return nil;
        }
    }
    _Static_assert(sizeof(colors)/sizeof(colors[0]) == DepotSurfaceCount, "surface colors");
    _Static_assert(sizeof(emission)/sizeof(emission[0]) == DepotSurfaceCount, "surface emissions");
    NSMutableArray<DepotBatch *> *batches = [NSMutableArray arrayWithCapacity:DepotSurfaceCount];
    NSMutableArray<SCNMaterial *> *materials = [NSMutableArray arrayWithCapacity:DepotSurfaceCount];
    for (int i=0;i<DepotSurfaceCount;i++) {
        DepotBatch *batch = [DepotBatch new];
        batch.fitsTextureToBoxFaces = i >= DepotLampCyan && i <= DepotStripAmber;
        [batches addObject:batch];
        NSString *tile = tiles[i];
        SCNMaterial *material = DepotTextureMaterial(tile.length ? tile : nil,colors[i],emission[i],study);
        material.name = tile.length ? tile : [NSString stringWithFormat:@"depot-%d",i];
        if (i==DepotWall || i==DepotBrick || i==DepotCover || i==DepotRail || i==DepotOchre ||
            i==DepotCeramic || i==DepotHazard) {
            batch.wearsAtEdges = YES;
            BOOL rail = i == DepotRail;
            if (rail) batch.railWearRepeatMeters = 2048.0f / DepotTexelsPerMeter;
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
        if (record) batch.recordSolid=^(NSArray *faces){ record(material.name,faces); };
        if (patch) batch.recordPatch=^(NSArray *rows){ patch(material.name,rows); };
        [materials addObject:material];
    }
    DepotBox box = ^(DepotSurface s, float x, float y, float z, float w, float h, float d) {
        [batches[s] boxAt:simd_make_float3(x,y,z) size:simd_make_float3(w,h,d)];
    };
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
    if (world) _world=[world rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *size) {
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
    if (world) {
        NSLog(@"SignalBreach: failed to load depot scenery: %@", error.localizedDescription ?: @"unsupported world scenery");
        return nil;
    }
    void (^rail)(float,float,float,float) = ^(float x,float z,float d,float height) {
        box(DepotRail,x,height,z,.10,.10,d);
        box(DepotRail,x,height*.49,z,.07,.07,d);
        for(float k=-d*.48;k<d*.5;k+=2.50f)
            box(DepotRail,x,height*.5,z+k,.13,height,.13);
    };

    for (int i=0;i<BreachSectorCount;i++) {
        const BreachSector sector = BreachSectors[i];
        const float span = sector.entryZ-sector.exitZ, mid = (sector.entryZ+sector.exitZ)*.5f, east = BreachRouteHalfX;
        const BOOL foundry = i>=2;
        const CGRect inlay=DepotFloorInlay(i);
        if (i == 0) DepotSpillway(box, batches[DepotOchre], sector);
        else box(foundry?DepotFoundry:DepotPaving,0,-.17f,mid,east*2,.34f,span);
        box(DepotWall,-east-.22f,-.7f,mid,.52f,2.7f,span);
        box(DepotWall,east+.22f,-.85f,mid,.53f,2.33f,span);
        for (int side=-1;side<=1;side+=2) {
            const float edge = side*(east+.22f);
            if (i==0) {
                const BreachCrossing bridge = BreachSpillwayCrossing;
                DepotWallShoe(box, edge, (sector.entryZ+bridge.northZ)*.5f, .52f, sector.entryZ-bridge.northZ);
                DepotWallShoe(box, edge, (bridge.southZ+sector.exitZ)*.5f, .52f, bridge.southZ-sector.exitZ);
            } else {
                DepotWallShoe(box, edge, mid, .52f, span);
            }
        }
        box(DepotRail,-east-.21f,.70f,mid,.67f,.14f,span);
        box(DepotRail,east+.23f,.33f,mid,.67f,.14f,span);
        if (!foundry) {
            if (i == 1) {
                const float gutter = CGRectGetMidX(inlay);
                box(DepotCanal,gutter,.008f,mid,CGRectGetWidth(inlay),.016f,span);
                for (int side=-1;side<=1;side+=2)
                    box(DepotGrate,gutter+side*2.15f,.018,mid,.19f,.032f,span);
            }
            box(DepotWater,east+4.4f,-1.34f,mid,7.8f,.14f,span);
            box(DepotWall,east+8.45f,-.24f,mid,.61f,2.6f,span);
            box(DepotRail,east+8.48f,1.10f,mid,.75f,.15f,span);
            rail(east+.22f,mid,span-.2f,.86f);
        } else {
            const float line = CGRectGetMidX(inlay);
            box(DepotGrate,line,.010f,mid,CGRectGetWidth(inlay),.022f,span);
            for (float r=-.82f;r<=.85f;r+=1.64f) {
                box(DepotRail,line+r,.035f,mid,.103f,.04f,span);
                box(DepotOchre,line+r*.81f,.029f,mid,.043f,.025f,span);
            }
            for (float z=sector.exitZ+.7f;z<sector.entryZ;z+=.91f)
                box(DepotVoid,line,.025f,z,2.25f,.025f,.18f);
            box(DepotBrick,east+4.2,-1.11,mid,7.8f,.32f,span);
        }
        // Views over the near side remain clear while the far side carries the silhouette.
        if (i==0) DepotArcade(box,batches[DepotWall],-east-1.25f,sector);
        else if (i==1) DepotPumpBay(batches,east);
        else box(foundry?DepotBrick:DepotWall,-east-3,.625f,mid,4.5f,2.25f,span-.5f);
        for (int j=0;j<3;j++) {
            float z=sector.entryZ-3-j*6.25f;
            if (i==0) continue;
            if (i==1 && fabsf(z-PumpBayZ)<PumpBayRadius+2.25f) continue;
            float w=i==1 ? 2.5f : 1.5f;
            float h=i==2 ? 5.25f : i==1 ? 4.25f : 3.0f;
            if (i==3) h+=j*.75f;
            box(i==2?DepotBrick:DepotCover,-east-3.0f,h*.5f,z,w,h,4.5f);
            box(DepotRail,-east-3.0f,h+.125f,z,w+.5f,.25f,5.0f);
            box(DepotVoid,-east-3.0f+w*.5f+.026f,h*.57f,z,.077f,h*.39f,3.45f);
            for (int k=-2;k<=2;k++)
                box(k==0?(foundry?DepotAmber:DepotCyan):DepotRail,-east-3.0f+w*.5f+.077f,h*.58f+k*.25f,z,.085f,.096f,3.14f);
            box(foundry?DepotPanelAmber:DepotPanelCyan,-east-3.0f+w*.5f+.07f,h*.73f,z+1.76f,.12f,.60f,.72f);
            box(DepotOchre,-east+.58f,.019f,z,.078f,.025f,1.85f);
            box(DepotWhite,east-.58f,.020f,z,.066f,.026f,1.62f);
        }
        if (i==2) {
            DepotFoundryCrane(box, east, mid + 1.2f);
            // A side-loading rail wagon is visible but not a false walkable route.
            const float x=east+3.15f,z=mid-1.85f;
            box(DepotRail,x,-.89f,z,3.42f,.27f,8.0f);
            box(DepotHazard,x,.11f,z,3.2f,1.45f,7.45f);
            box(DepotVoid,x,.87f,z,3.12f,.09f,7.13f);
            for(int j=-2;j<=2;j++) {
                box(DepotRail,x,.96f,z+j*1.35f,3.21f,.19f,.26f);
                box(DepotCover,x-1.65f,.14f,z+j*1.35f,.18f,1.52f,.22f);
            }
        }
        if (i==3) {
            // Gantry and glass inspection room frame the extraction lift at the far end.
            for (int side=-1;side<=1;side+=2) {
                const float x=side*6.6f;
                box(DepotCover,x,2.08f,sector.exitZ-3.2f,1.05f,4.15f,1.38f);
                box(DepotPanelAmber,x,3.68f,sector.exitZ-2.49f,.65f,.65f,.08f);
                box(DepotHazard,x,1.4f,sector.exitZ-2.48f,.95f,.50f,.12f);
            }
            box(DepotRail,0,4.46f,sector.exitZ-3.2f,14.4f,.46f,1.19f);
            box(DepotCyan,0,4.26f,sector.exitZ-2.57f,9.3f,.09f,.062f);
            box(DepotGrate,0,-.10f,sector.exitZ-2.5f,14.2f,.2f,5.0f);
        }

        // A lit threshold marks the next stretch of the route.
        const float x=sector.gateX,z=sector.exitZ,w=sector.gateHalfWidth*2;
        for (int side=-1;side<=1;side+=2) {
            const float edge=x+side*(w*.5f+.08f);
            box(DepotCover,edge,.96f,z,.20f,1.92f,.73f);
            box(DepotHazard,edge,.023f,z+1.23f,.27f,.045f,1.75f);
        }
        addBeacon(i);

        box(DepotGrate,x,.020f,z,w,.037f,1.05f);
        NSString *signName=[NSString stringWithFormat:@"depot/sign-%d",i];
        float signX=i ? BreachSectors[i-1].gateX : 0;
        DepotBatch *sign=[DepotBatch new];
        if (record) sign.recordSolid=^(NSArray *faces){ record(signName,faces); };
        [sign signAt:simd_make_float3(signX,.048f,sector.entryZ-2.75f) width:4.25f depth:.875f];
        [_node addChildNode:[sign nodeWithMaterial:palette[signName]]];
        for (int side=-1;side<=1;side+=2) {
            const simd_float3 at={x+side*.27f,.04f,z+2.25f};
            [batches[DepotOchre] boxAt:at size:simd_make_float3(.125f,.016f,.875f)
                rotation:simd_quaternion(side*M_PI_4,simd_make_float3(0,1,0))];
        }
    }
    const float foundationMid = (BreachRouteFarZ+BreachRouteNearZ)*.5f;
    const float foundationSpan = BreachRouteNearZ-BreachRouteFarZ+30;
    box(DepotWall,0,-2.62f,foundationMid,73,.43f,foundationSpan);
    for (int side=-1;side<=1;side+=2) {
        const float x=side*25.4f;
        box(DepotBrick,x,-1.7f,foundationMid,3.8f,1.35f,foundationSpan-7);
        box(DepotRail,x,-.92f,foundationMid,3.2f,.17f,foundationSpan-7);
        for (float z=BreachRouteNearZ+3;z>BreachRouteFarZ;z-=9.5f) {
            box(DepotWall,x,.60f,z,2.4f,3.5f,1.3f);
            box(DepotGrate,x,2.37f,z,2.60f,.14f,1.58f);
        }
    }
    box(DepotPaving,0,-.17f,BreachRouteNearZ+2.9f,26,.34f,5.8f);
    box(DepotWall,0,.33f,BreachRouteNearZ+.34f,26.7f,.69f,.68f);
    box(DepotRail,0,.73f,BreachRouteNearZ+.34f,26.7f,.13f,.77f);
    DepotWallShoe(box, 0, BreachRouteNearZ+.34f, 26.7f, .68f);
    for (int j=0;j<BreachObstacleCount;j++) {
        const BreachObstacle o = BreachObstacles[j];
        if (o.kind == BreachReactorBase) {
            DepotReactor(box, batches, o);
            continue;
        }
        if (o.kind == BreachBankWall || o.kind == BreachBridgeRail) {
            const BOOL rail = o.kind == BreachBridgeRail;
            box(rail ? DepotCover : DepotWall, o.x, o.height * .5f, o.z, o.w, o.height, o.d);
            box(rail ? DepotOchre : DepotRail, o.x, o.height + .055f, o.z, o.w + .09f, .11f, o.d + .09f);
            continue;
        }
        const BOOL warm=o.z<BreachSectors[2].entryZ;
        const BOOL flank = o.kind == BreachGateFlank;
        const BOOL pump = o.z<BreachSectors[1].entryZ && !warm;
        const BOOL crate = !flank && !pump && (j%3!=1);
        if (flank) {
            box(DepotWall,o.x,o.height*.50f,o.z,o.w,o.height,o.d);
            box(DepotRail,o.x,o.height+.036f,o.z,o.w+.045f,.072f,o.d+.045f);
            DepotWallShoe(box, o.x, o.z, o.w, o.d);
        } else {
            // The low plinth follows the solid footprint. Clipped service housings
            // slope inward above it, keeping the route around their corners legible.
            const float plinth=.25f, inset=.125f, shoulder=.25f;
            box(DepotWall,o.x,plinth*.5f,o.z,o.w,plinth,o.d);
            [batches[crate && warm ? DepotBrick : DepotCover]
                housingAt:simd_make_float3(o.x,plinth,o.z)
                size:simd_make_float3(o.w-2*inset,o.height-plinth,o.d-2*inset)
                corner:.5f shoulder:shoulder];
            const float panelZ=o.z+o.d*.5f-inset;
            box(DepotVoid,o.x,o.height*.51f,panelZ,o.w*.44f,.14f,.04f);
            box(warm?DepotAmber:DepotCyan,o.x,o.height*.51f,panelZ+.025f,o.w*.37f,.044f,.028f);
            box(DepotHazard,o.x,o.height+.009f,o.z+o.d*.22f,o.w*.55f,.016f,.16f);
            if (crate || pump) {
                float height = pump ? .36f : .23f;
                for (int k=-1;k<=1;k++) {
                    box(pump?DepotRail:DepotCover,o.x+k*o.w*.24f,o.height+height*.5f,o.z,
                        o.w*(pump?.16f:.085f),height,o.d*.68f);
                    if (pump) box(DepotPanelCyan,o.x+k*o.w*.24f,o.height+height+.012f,o.z,
                        o.w*.10f,.024f,o.d*.23f);
                }
            }
        }
    }
    DepotFixtures(_node,box);
    for (int i=0;i<DepotSurfaceCount;i++) {
        if (batches[i].empty) continue;
        SCNNode *mesh=[batches[i] nodeWithMaterial:materials[i]];
        mesh.castsShadow = i == DepotWall || i == DepotCover || i == DepotBrick;
        [_node addChildNode:mesh];
    }
    return self;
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
