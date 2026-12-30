// Headless checks of the engine's shared core: the flight model, the wire
// format, the console and the campaign data. No window, no GPU, no game
// module: it links the Shared, Common and Net sources and runs anywhere a
// Mac can compile. tools/run-unit-checks.sh builds and runs it.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include "Shared.h"
#import "Shared.h"
#import "Common.h"
#import "Net.h"
#import "Mission.h"
#import "Story.h"
#import "Shop.h"
#import "shop-core/ShopCore.h"
#import "Collision.h"
#import "BSP.h"
#import "../sources/render/SkyPanorama.h"
#import "App.h"

static int failures;
extern BOOL FlightShadowVolumesPass(void);

// data/<directory>/<name>.json on the search path (the game's folder) as a dictionary.
static NSDictionary *DefinitionJSON(NSString *directory, NSString *name) {
    return FSJSON(FSURL([@"data" stringByAppendingPathComponent:directory], name, @"json"));
}
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); failures++; } } while (0)
#define NEAR(a, b, eps) (fabsf((float)(a) - (float)(b)) <= (eps))

static void CheckHUDInterpreter(void) {
    HUDProgram dm = {0}, campaign = {0}, custom = {0};
    int16_t stats[MAX_STATS] = {0};
    stats[STAT_KILLS] = 4; stats[STAT_DEATHS] = 2;
    CHECK(FlightHUDCompile(@(FlightStatusBar(true)), &dm));
    CHECK(FlightHUDCompile(@(FlightStatusBar(false)), &campaign));
    HUDCommand score = dm.commands[HUDScore], objectives = campaign.commands[HUDObjectives];
    CHECK(score.present && HUDVisible(score, stats));
    CHECK(HUDValue(score, 0, stats) == 4 && HUDValue(score, 1, stats) == 2);
    CHECK(score.anchor == HUDAnchorReadout && score.x == 0 && score.y == -20);
    CHECK(objectives.present && !campaign.commands[HUDScore].present && !dm.commands[HUDObjectives].present);
    HUDCommand ammo = campaign.commands[HUDAmmo];
    CHECK(ammo.present && ammo.stats[0] == STAT_SECONDARY && ammo.stats[1] == STAT_SECONDARY_CAPACITY);
    CHECK(CGPointEqualToPoint(HUDPosition(score, CGRectZero, CGPointZero, CGPointMake(30, 80)), CGPointMake(30, 60)));
    stats[STAT_KILLS] = 9;
    CHECK(HUDValue(score, 0, stats) == 9 && HUDValue(score, 1, stats) == 2);
    CHECK(FlightHUDCompile(@"if 0 score 1 0 endif", &custom));
    score = custom.commands[HUDScore];
    CHECK(score.present && score.condition == 0 && score.stats[0] == 1 && score.stats[1] == 0);
    CHECK(HUDVisible(score, stats) && HUDValue(score, 0, stats) == 2 && HUDValue(score, 1, stats) == 9);
    stats[0] = 0;
    CHECK(!HUDVisible(score, stats));
    CHECK(FlightHUDCompile(@"at top_right -10 -12 string \"Pilot score\" at native 0 0 num 1 stat_string 1", &custom));
    CHECK(custom.textCount == 3 && [HUDTextValue(&custom.text[0], stats, nil) isEqual:@"Pilot score"]);
    CHECK([HUDTextValue(&custom.text[1], stats, nil) isEqual:@"2"]);
    NSArray *names = @[@"", @"A", @"B"];
    CHECK([HUDTextValue(&custom.text[2], stats, names) isEqual:@"B"]);
    stats[1] = -1;
    CHECK(!HUDTextValue(&custom.text[2], stats, names).length);
    CHECK(!FlightHUDCompile(@"string \"unterminated", &custom));
    CHECK(!FlightHUDCompile(@"score 16 0", &custom));
    CHECK(!FlightHUDCompile(@"if 0 score 0 1", &custom));
    CHECK(!FlightHUDCompile(@"unknown", &custom));
    CHECK(!FlightHUDCompile(@"score 0 1 score 1 0", &custom));
    CHECK(!FlightHUDCompile([@"score 0 1" stringByPaddingToLength:1025 withString:@" " startingAtIndex:0], &custom));
}

// A provider can be substituted without a BSP dependency at the call site.
@interface TestWorldProvider : NSObject <WorldLoaderV1, WorldAssetV1, WorldCollisionV1, WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic) float scale;
@end

@implementation TestWorldProvider
- (id<WorldAssetV1>)loadWorldAtURL:(NSURL *)url unitsPerMeter:(float)scale error:(NSError **)error {
    _scale = scale;
    return self;
}
- (id<WorldCollisionV1>)collision { return self; }
- (id<WorldRenderer>)rendererWithMaterials:(WorldMaterialResolver)materials error:(NSError **)error { return self; }
- (SCNNode *)node { return [SCNNode node]; }
- (WorldTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                  mins:(simd_float3)mins maxs:(simd_float3)maxs purpose:(WorldTracePurpose)purpose {
    return purpose == WorldTraceMovement ? (WorldTrace){.hit=YES, .fraction=.25f} : (WorldTrace){.fraction=1};
}
@end

static void CheckWorldLoader(void) {
    EngineRegistry *registry = [EngineRegistry new];
    TestWorldProvider *provider = [TestWorldProvider new];
    NSString *name = @"test.world";
    Protocol *loaderInterface = @protocol(WorldLoaderV1);
    Protocol *collisionInterface = @protocol(WorldCollisionV1);
    NSError *error = nil;
    CHECK(![registry providerWithIdentifier:nil interface:loaderInterface version:PluginInterfaceV1 error:&error] && error);
    error = nil;
    CHECK(![registry providerWithIdentifier:name interface:loaderInterface version:PluginInterfaceV1 error:&error] && error);
    CHECK(![registry registerProvider:[NSObject new] identifier:name interface:loaderInterface version:PluginInterfaceV1]);
    CHECK([registry registerProvider:provider identifier:name interface:loaderInterface version:PluginInterfaceV1]);
    CHECK(![registry registerProvider:[TestWorldProvider new] identifier:name interface:loaderInterface version:PluginInterfaceV1]);
    CHECK([registry registerProvider:provider identifier:name interface:collisionInterface version:PluginInterfaceV1]);
    CHECK([registry providerWithIdentifier:name interface:collisionInterface version:PluginInterfaceV1 error:NULL] == provider);
    error = nil;
    CHECK(![registry providerWithIdentifier:name interface:loaderInterface version:PluginInterfaceV1+1 error:&error] && error);
    error = nil;
    id<WorldLoaderV1> loader = [registry providerWithIdentifier:name interface:loaderInterface version:PluginInterfaceV1 error:&error];
    CHECK(loader == provider && !error);
    id<WorldAssetV1> asset = [loader loadWorldAtURL:[NSURL fileURLWithPath:@"test.world"] unitsPerMeter:24 error:&error];
    CHECK(provider.scale == 24);
    CHECK([asset rendererWithMaterials:nil error:&error].node);
    WorldTrace trace = [asset.collision traceFrom:0 to:0 mins:0 maxs:0 purpose:WorldTraceMovement];
    CHECK(trace.hit && trace.fraction == .25f);

    // Check the real plugin via the same interface, including its purpose mapping.
    BSPRegister(registry);
    loader = [registry providerWithIdentifier:@"corepunch.bsp" interface:loaderInterface version:PluginInterfaceV1 error:&error];
    NSURL *url = [NSBundle.mainBundle URLForResource:@"fixture" withExtension:@"bsp"];
    asset = [loader loadWorldAtURL:url unitsPerMeter:32 error:&error];
    CHECK(asset && !error);
    id<WorldRenderer> renderer = [asset rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *size) {
        *size = CGSizeMake(256, 256);
        return [name.lastPathComponent isEqual:@"paving"] ? [SCNMaterial material] : nil;
    } error:&error];
    CHECK(renderer.node.childNodes.count > 0 && !error);
    const simd_float3 clip = {2,0,0}, extent = {.48f,0,.48f};
    CHECK([asset.collision traceFrom:clip to:clip mins:-extent maxs:extent purpose:WorldTraceMovement].startSolid);
    CHECK(![asset.collision traceFrom:clip to:clip mins:0 maxs:0 purpose:WorldTraceSolid].hit);
    const simd_float3 start = {0,0,2}, end = {0,0,-2};
    CHECK(![asset.collision traceFrom:start to:end mins:-extent maxs:extent purpose:WorldTraceMovement].hit);
    WorldTrace wall = [asset.collision traceFrom:0 to:(simd_float3){-4,0,0} mins:0 maxs:0 purpose:WorldTraceSolid];
    CHECK(wall.hit && !wall.startSolid && wall.normal.x>.99f && NEAR(wall.fraction,.25f,.001f));
}

static void CheckPluginSelection(void) {
    NSString *game = FSGame();
    CHECK([FSGameIdentifier(@"crosswind-1944") isEqualToString:@"Crosswind1944"]);
    CHECK([FSGameIdentifier(@"KestrelFrontier") isEqualToString:@"KestrelFrontier"]);
    CHECK(!FSGameIdentifier(@"unknown-folder"));
    FSSetGame(FSGameIdentifier(@"crosswind-1944"));
    CHECK([FSGameChain() isEqualToArray:(@[@"Crosswind1944", @"KestrelFrontier"])]);
    CHECK([FSGameProviderIdentifier(@"space") isEqualToString:@"corepunch.space"]);
    CHECK([FSGameProviderIdentifier(@"terrain") isEqualToString:@"corepunch.terrain"]);
    CHECK(!FSGameProviderIdentifier(@"world"));
    FSSetGame(@"KestrelFrontier");
    CHECK([FSGameProviderIdentifier(@"space") isEqualToString:@"corepunch.space"]);
    CHECK(!FSGameProviderIdentifier(@"terrain"));
    CHECK(!FSGameProviderIdentifier(@"world"));
    FSSetGame(@"Arcline");
    CHECK([FSGameManifest(FSGame())[@"mode"] isEqualToString:@"local"]);
    CHECK(FSURL(@"ui/screens", @"home", @"json") && FSURL(@"story", @"career", @"json"));
    CHECK(!FSURL(@"data/ships", @"wasp", @"json"));
    FSSetGame(@"SignalBreach");
    CHECK([FSGameProviderIdentifier(@"world") isEqualToString:@"corepunch.bsp"]);
    CHECK(!FSGameProviderIdentifier(@"space"));
    FSSetGame(game);
}

static void CheckPipeEffects(void) {
    WorldPipeMount mounts[]={{{-3,0,1},M_PI_2},{{3,0,1},-M_PI_2}};
    CHECK(![[WorldPipeEffects alloc] initWithMounts:NULL count:0 louvres:NO]);
    CHECK(![[WorldPipeEffects alloc] initWithMounts:mounts count:WorldPipeMountLimit+1 louvres:YES]);
    for (int tall=0;tall<2;tall++) {
        WorldPipeEffects *fx=[[WorldPipeEffects alloc] initWithMounts:mounts count:2 louvres:tall];
        CHECK(fx.node.childNodes.count==2);
        SCNNode *left=fx.node.childNodes.firstObject,*right=fx.node.childNodes.lastObject;
        CHECK(simd_distance(left.simdPosition,mounts[0].origin)<1.e-5f);
        CHECK(left.childNodes.count==(tall?5:6));
        for (SCNNode *part in left.childNodes) {
            SCNMaterial *material=part.geometry.firstMaterial;
            CHECK([material.lightingModelName isEqual:SCNLightingModelConstant]);
            CHECK(!material.shaderModifiers.count && !part.geometry.shaderModifiers.count);
            CHECK(material.readsFromDepthBuffer && !material.writesToDepthBuffer);
            CHECK(!part.castsShadow);
            if (part.constraints.count) {
                CHECK([part.constraints.firstObject isKindOfClass:SCNBillboardConstraint.class]);
                CHECK(material.blendMode==SCNBlendModeAlpha);
            } else {
                CHECK(!tall && material.blendMode==SCNBlendModeAdd);
                CHECK(NEAR(part.simdPosition.y,.902f,.0001));
                CHECK(simd_act(part.simdOrientation,(simd_float3){0,0,1}).y>.999f);
            }
        }
        SCNNode *puff=left.childNodes.lastObject;
        CHECK(puff.geometry==right.childNodes.lastObject.geometry);
        simd_float3 initial=puff.simdPosition;
        CGFloat opacity=puff.opacity;
        float size=puff.simdScale.x;
        [fx updateAtTime:.09];
        simd_float3 step=puff.simdPosition-initial;
        CHECK(step.y>0 && step.z>0 && puff.simdScale.x>size);
        CHECK(puff.opacity>0 && puff.opacity<opacity);
        [fx updateAtTime:.18];
        CHECK(simd_distance(initial+2*step,puff.simdPosition)<1.e-5f);
        [fx updateAtTime:1.8];
        CHECK(simd_distance(initial,puff.simdPosition)<1.e-5f);
    }
}

// A compiled world loads headlessly and swapping scenery preserves the scene's other nodes.
static void CheckWorldRenderer(void) {
    NSURL *url=[NSBundle.mainBundle URLForResource:@"fixture" withExtension:@"bsp"];
    BSPTextureMaterial material=^SCNMaterial *(NSString *name, CGSize *size) {
        *size=CGSizeMake(256,256);
        NSString *surface=name.lastPathComponent;
        return [surface isEqual:@"paving"] || [surface isEqual:@"curve"] ? [SCNMaterial material] : nil;
    };
    NSError *error=nil;
    NSData *file=[NSData dataWithContentsOfURL:url];
    BSPWorld *world=[[BSPWorld alloc] initWithFile:file unitsPerMeter:32 materialFor:material error:&error];
    BOOL quake3=world.bspVersion==46;
    CHECK(world && !error && (quake3 || world.hasAuthoredMaterialCoordinates) && world.node.childNodes.count>0);
    NSHashTable *bound=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    WorldEnumerateStaticMaterials(world,^(NSString *name,SCNMaterial *material) {
        CHECK(name.length && material.multiply.contents && ![bound containsObject:material]);
        [bound addObject:material];
    });
    CHECK(bound.count>0 && bound.count<=world.node.childNodes.count);
    for(SCNNode *child in world.node.childNodes) CHECK([bound containsObject:child.geometry.firstMaterial]);
    SCNGeometry *floorMesh=nil;
    for (SCNNode *child in world.node.childNodes)
        if ([child.name.lastPathComponent isEqual:@"paving"]) { floorMesh=child.geometry; break; }
    BOOL foundPeak=NO;
    for (SCNNode *child in world.node.childNodes) {
        if (![child.name.lastPathComponent isEqual:@"curve"]) continue;
        SCNGeometrySource *positions=[child.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        SCNGeometrySource *normals=[child.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
        for (NSInteger i=0;i<positions.vectorCount;i++) {
            const float *position=(const void *)((const uint8_t *)positions.data.bytes+positions.dataOffset+i*positions.dataStride);
            if (!NEAR(position[0],0,.001f) || !NEAR(position[1],1,.001f)) continue;
            const float *normal=(const void *)((const uint8_t *)normals.data.bytes+normals.dataOffset+i*normals.dataStride);
            foundPeak=YES;
            CHECK(normal[1]>.99f);
        }
    }
    CHECK(foundPeak);
    CHECK([floorMesh geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count==(quake3?2:3));
    CHECK(floorMesh.firstMaterial.multiply.mappingChannel==1 && floorMesh.firstMaterial.multiply.contents);
    // Moving the texture origin by whole luxels changes diffuse UVs but leaves
    // the face-local light charts and their packed pixel data identical.
    NSMutableData *shifted=quake3 ? nil : [file mutableCopy];
    if (shifted && floorMesh) {
        const int32_t *lumps=(const int32_t *)shifted.bytes+2;
        const int32_t texOffset=lumps[5*2], texLength=lumps[5*2+1];
        uint8_t *textures=(uint8_t *)shifted.mutableBytes+texOffset;
        for (int i=0;i<texLength;i+=76) {
            float *axes=(float *)(textures+i);
            axes[7]+=2048;
        }
        NSURL *temp=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        CHECK([shifted writeToURL:temp atomically:YES]);
        BSPWorld *translated=[[BSPWorld alloc] initWithURL:temp unitsPerMeter:32 materialFor:material error:NULL];
        CGImageRef a=(__bridge CGImageRef)floorMesh.firstMaterial.multiply.contents;
        SCNGeometry *translatedFloor=nil;
        for (SCNNode *child in translated.node.childNodes)
            if ([child.name isEqual:@"paving"]) { translatedFloor=child.geometry; break; }
        CGImageRef b=(__bridge CGImageRef)translatedFloor.firstMaterial.multiply.contents;
        CHECK(a && b);
        if (a && b) {
            NSData *pixelsA=CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(a)));
            NSData *pixelsB=CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(b)));
            CHECK([pixelsA isEqualToData:pixelsB]);
        }
        [NSFileManager.defaultManager removeItemAtURL:temp error:NULL];
    }
    SCNNode *root=[SCNNode node], *actor=[SCNNode node];
    [root addChildNode:actor];
    WorldScene *slot=[[WorldScene alloc] initWithParent:root];
    slot.renderer=world;
    CHECK(world.node.parentNode==root);
    slot.renderer=nil;
    CHECK(!world.node.parentNode && actor.parentNode==root);
    NSURL *invalid=[NSURL fileURLWithPath:@"games/signal-breach/game.json"];
    CHECK(![[BSPWorld alloc] initWithURL:invalid unitsPerMeter:32 materialFor:material error:&error] && error);
}

#pragma mark - Capital collision

static void CheckHullTrace(void) {
    SCNNode *box = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0]];
    box.simdScale = simd_make_float3(2, 2, 2);
    box.simdPosition = simd_make_float3(4, 0, 0);
    HullPartTrace *trace = [[HullPartTrace alloc] initWithNode:box part:3];
    CHECK(trace && trace.part == 3);
    double fraction = 1;
    simd_float3 a = simd_make_float3(4.5f, 0.25f, 4), b = simd_make_float3(4.5f, 0.25f, -2);
    CHECK([trace traceFrom:a to:b fraction:&fraction] && NEAR(fraction, 0.5, 1e-6));
    fraction = 1;
    CHECK([trace traceFrom:b to:a fraction:&fraction] && NEAR(fraction, 1.0 / 6, 1e-6));
    fraction = 0.49;
    CHECK(![trace traceFrom:a to:b fraction:&fraction]);
    fraction = 1;
    simd_float3 offset = simd_make_float3(2, 0, 0);
    CHECK(![trace traceFrom:a + offset to:b + offset fraction:&fraction]);
}

#pragma mark - Comparisons

// simd_float3 carries a fourth lane the wire never sends, so states are
// compared lane by lane, not with memcmp.
static bool Vec3Equal(simd_float3 a, simd_float3 b) { return a.x == b.x && a.y == b.y && a.z == b.z; }
static bool QuatEqual(simd_quatf a, simd_quatf b) { return simd_equal(a.vector, b.vector); }

static bool EntityEqual(const EntityState *a, const EntityState *b) {
    return a->number == b->number && a->kind == b->kind && a->team == b->team && a->model == b->model &&
           a->name == b->name && a->className == b->className && a->target == b->target && a->flags == b->flags &&
           Vec3Equal(a->origin, b->origin) && Vec3Equal(a->velocity, b->velocity) && QuatEqual(a->orientation, b->orientation) &&
           a->scale == b->scale && a->throttle == b->throttle && a->hull == b->hull && a->shield == b->shield &&
           a->stealthRange == b->stealthRange && a->deadParts == b->deadParts;
}

static bool MoveEqual(const ShipMoveState *a, const ShipMoveState *b) {
    return Vec3Equal(a->origin, b->origin) && Vec3Equal(a->velocity, b->velocity) &&
           Vec3Equal(a->angularVelocity, b->angularVelocity) && QuatEqual(a->orientation, b->orientation) &&
           a->throttle == b->throttle && a->boostEnergy == b->boostEnergy &&
           a->boosting == b->boosting && a->boostDepleted == b->boostDepleted;
}

#pragma mark - Store receipts

static NSData *ASNNode(uint8_t tag, NSData *content) {
    NSMutableData *node = [NSMutableData data];
    [node appendBytes:&tag length:1];
    NSUInteger length = content.length;
    if (length < 128) {
        uint8_t byte = (uint8_t)length; [node appendBytes:&byte length:1];
    } else {
        uint8_t bytes[sizeof(NSUInteger)], count = 0;
        for (NSUInteger value = length; value; value >>= 8) bytes[count++] = value & 0xff;
        uint8_t first = 0x80 | count; [node appendBytes:&first length:1];
        while (count) [node appendBytes:&bytes[--count] length:1];
    }
    [node appendData:content]; return node;
}

static NSData *ASNNumber(uint32_t value) {
    uint8_t bytes[5]; size_t index = sizeof(bytes);
    do { bytes[--index] = value & 0xff; value >>= 8; } while (value);
    if (bytes[index] & 0x80) bytes[--index] = 0;
    return ASNNode(0x02, [NSData dataWithBytes:bytes + index length:sizeof(bytes) - index]);
}

static NSData *ASNAttributeData(uint32_t type, NSData *content) {
    NSMutableData *fields = [NSMutableData dataWithData:ASNNumber(type)];
    [fields appendData:ASNNumber(1)]; [fields appendData:ASNNode(0x04, content)];
    return ASNNode(0x30, fields);
}

static NSData *ASNString(uint8_t tag, NSString *text) {
    return ASNNode(tag, [text dataUsingEncoding:NSUTF8StringEncoding]);
}

static NSData *ASNPurchase(NSString *product, BOOL cancelled) {
    NSMutableData *fields = [NSMutableData dataWithData:ASNAttributeData(1702, ASNString(0x0c, product))];
    if (cancelled) [fields appendData:ASNAttributeData(1712, ASNString(0x16, @"2026-01-01T00:00:00Z"))];
    return ASNAttributeData(17, ASNNode(0x31, fields));
}

static void CheckStoreReceipt(void) {
    NSString *campaign = @"com.corepunch.spacefight.free.campaign", *hosting = @"com.corepunch.spacefight.free.lan-host";
    NSMutableData *fields = [NSMutableData dataWithData:ASNPurchase(campaign, NO)];
    [fields appendData:ASNPurchase(hosting, YES)];
    NSData *payload = ASNNode(0x31, fields);
    CHECK([StoreReceiptPayloadProducts(payload) isEqualToSet:[NSSet setWithObject:campaign]]);
    [fields appendData:ASNPurchase(hosting, NO)];
    payload = ASNNode(0x31, fields);
    NSSet *expected = [NSSet setWithObjects:campaign, hosting, nil];
    CHECK([StoreReceiptPayloadProducts(payload) isEqualToSet:expected]);
    for (NSUInteger length = 0; length < payload.length; length++)
        CHECK(StoreReceiptPayloadProducts([payload subdataWithRange:NSMakeRange(0, length)]) == nil);
    uint8_t indefinite[] = {0x31, 0x80, 0, 0};
    CHECK(StoreReceiptPayloadProducts([NSData dataWithBytes:indefinite length:sizeof(indefinite)]) == nil);
    NSData *missingProduct = ASNNode(0x31, ASNAttributeData(17, ASNNode(0x31, [NSData data])));
    CHECK(StoreReceiptPayloadProducts(missingProduct) == nil);
    NSMutableData *badPurchase = [NSMutableData dataWithData:ASNAttributeData(1702, ASNString(0x0c, hosting))];
    [badPurchase appendData:ASNAttributeData(1712, ASNString(0x0c, @"invalid"))];
    NSMutableData *badFields = [NSMutableData dataWithData:ASNPurchase(campaign, NO)];
    [badFields appendData:ASNAttributeData(17, ASNNode(0x31, badPurchase))];
    CHECK(StoreReceiptPayloadProducts(ASNNode(0x31, badFields)) == nil);

    const uint8_t signedOID[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02};
    const uint8_t dataOID[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01};
    NSMutableData *encapsulated = [NSMutableData dataWithData:ASNNode(0x06, [NSData dataWithBytes:dataOID length:sizeof(dataOID)])];
    [encapsulated appendData:ASNNode(0xa0, ASNNode(0x04, payload))];
    NSMutableData *signedData = [NSMutableData dataWithData:ASNNumber(1)];
    [signedData appendData:ASNNode(0x31, [NSData data])];
    [signedData appendData:ASNNode(0x30, encapsulated)];
    [signedData appendData:ASNNode(0xa0, ASNNode(0x30, [NSData data]))];
    [signedData appendData:ASNNode(0x31, ASNNode(0x30, [NSData data]))];
    NSMutableData *outer = [NSMutableData dataWithData:ASNNode(0x06, [NSData dataWithBytes:signedOID length:sizeof(signedOID)])];
    [outer appendData:ASNNode(0xa0, ASNNode(0x30, signedData))];
    NSData *receipt = ASNNode(0x30, outer);
    CHECK([StoreReceiptProducts(receipt) isEqualToSet:expected]);
    NSMutableData *badOID = [receipt mutableCopy];
    uint8_t *receiptBytes = badOID.mutableBytes; receiptBytes[6] ^= 1;
    CHECK(StoreReceiptProducts(badOID) == nil);
    for (NSUInteger length = 0; length < receipt.length; length++)
        CHECK(StoreReceiptProducts([receipt subdataWithRange:NSMakeRange(0, length)]) == nil);
}

#pragma mark - Flight model

static ShipInput InputAt(int step) {
    return (ShipInput){ sinf(step * 0.07f) * 0.8f, cosf(step * 0.05f) * 0.5f, sinf(step * 0.11f) * 0.6f,
                        0.6f + 0.4f * sinf(step * 0.02f), (step / 90) % 3 == 1 };
}

// Every ship definition in the bundle loads and is complete enough to fly
// and shoot; the first one's flight parameters drive the flight model checks.
static void CheckHangarShelfModel(void) {
    HangarCardFacts (^facts)(const ShopItem *) = ^HangarCardFacts(const ShopItem *item) {
        NSInteger balance = item->identifier == 6 ? item->price : 25;
        return (HangarCardFacts){ .balance = balance, .owned = item->identifier == 4 || item->identifier == 5,
                                 .equipped = item->identifier == 5, .unlocked = YES };
    };
    HangarShelfModel *empty = HangarShelfModelMake(NULL, NULL, 42, nil, facts);
    CHECK(empty.sections.count == 0 && empty.selectedSection == NSNotFound && empty.selectedIdentifier == -1);

    // Interleave categories and reverse IDs to catch coupling to display indexes.
    ShopCatalog catalog = { .count = ShopMaxItems };
    NSArray<NSString *> *categories = @[@"First", @"Second", @"Third"];
    for (int i = 0; i < catalog.count; i++) {
        catalog.items[i] = (ShopItem){ .identifier = ShopMaxItems - i - 1, .artCell = i % (ShopArtRows * ShopArtColumns),
            .price = 100 + i, .title = [NSString stringWithFormat:@"Item %d", i], .detail = @"Details",
            .category = categories[i % categories.count], .parameters = @{@"gunDamage": @1.35} };
    }

    const ShipDef *ship = ShipDefNamed(@"frontier");
    HangarShelfModel *model = HangarShelfModelMake(&catalog, ship, 4, @"Selected note", facts);
    CHECK(model.sections.count == 3 && model.selectedSection == 0 && model.selectedIdentifier == 4);
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < model.sections.count; i++) {
        HangarShelfSection *section = model.sections[i];
        CHECK([section.identifier isEqualToString:categories[i]]);
        for (NSUInteger j = 0; j < section.items.count; j++) {
            HangarCardItem *card = section.items[j];
            const ShopItem *source = &catalog.items[j * categories.count + i];
            CHECK(card.identifier == source->identifier && card.artCell == source->artCell);
            CHECK(card.readouts.count == 4 && [card.readouts.firstObject.value containsString:@"35"]);
            CHECK(card.warning == (card.identifier == 4));
            CHECK(card.insufficientFunds == (card.identifier != 4 && card.identifier != 5 && card.identifier != 6));
            if (card.warning) CHECK([card.note isEqualToString:@"Selected note"] &&
                                    [card.badgeText isEqualToString:L10n(@"hangar.owned")]);
            else if (card.identifier == 5) CHECK(card.equipped && !card.badgeText.length);
            else CHECK(!card.equipped && [card.badgeText isEqualToString:HangarCredits(source->price)]);
            count++;
        }
    }
    CHECK(count == ShopMaxItems);

    ShopItem first = catalog.items[0];
    catalog.items[0] = catalog.items[1];
    catalog.items[1] = first;
    HangarShelfModel *reordered = HangarShelfModelMake(&catalog, ship, 4, nil, facts);
    CHECK(reordered.selectedSection == 1 && reordered.selectedIdentifier == 4);
    CHECK(model.selectedSection == 0 && [model.sections.firstObject.identifier isEqualToString:@"First"]);
    HangarShelfModel *missing = HangarShelfModelMake(&catalog, ship, 42, nil, facts);
    CHECK(missing.selectedSection == 0 && missing.selectedIdentifier == ShopMaxItems - 2);
}

static void CheckShop(void) {
    int64_t remaining = 0;
    CHECK(!ShopCheckout(100, 101, 0, 5, &remaining));
    CHECK(!ShopCheckout(100, 50, 5, 5, &remaining));
    CHECK(ShopCheckout(100, 100, 4, 5, &remaining) && remaining == 0);

    CHECK(HorizontalScrollRubberBand(40, 100, 300) == 40);
    CGFloat over = HorizontalScrollRubberBand(160, 100, 300);
    CHECK(over > 100 && over < 160);
    CHECK(HorizontalScrollRubberBand(-60, 100, 300) < 0);
    HorizontalScrollMotion glide = HorizontalScrollStep((HorizontalScrollMotion){ 40, 400 }, 100, 1.0 / 60);
    CHECK(glide.offset > 40 && glide.velocity > 0 && glide.velocity < 400);
    HorizontalScrollMotion left = { -over + 100, -500 }, right = { over, 500 };
    for (int i = 0; i < 120; i++) {
        left = HorizontalScrollStep(left, 100, 1.0 / 60);
        right = HorizontalScrollStep(right, 100, 1.0 / 60);
    }
    CHECK(left.offset == 0 && left.velocity == 0);
    CHECK(right.offset == 100 && right.velocity == 0);

    const ShopCatalog *catalog = ShopCatalogCurrent();
    CHECK(catalog && catalog->count == 18);
    if (!catalog || catalog->count != 18) return;
    const ShopItem *byID[ShopMaxItems] = {};
    CHECK(FSURL(@"ui/hangar", @"catalog-atlas", @"png"));
    for (int i = 0; i < catalog->count; i++) {
        const ShopItem *item = &catalog->items[i];
        byID[item->identifier] = item;
        if (item->choice) CHECK(ShipDefNamed(item->choice));
        if (item->art.length) CHECK(FSURL(@"ui/hangar", item->art, @"png"));
        else CHECK(item->artCell >= 0 && item->artCell < ShopArtColumns * ShopArtRows);
    }
    const ShopItem *kite = byID[1], *executioner = byID[18], *osprey = byID[2], *wasp = byID[19], *armor = byID[8];
    CHECK(catalog->startingShip == kite->identifier);
    CHECK(catalog->items[0].identifier == kite->identifier && catalog->items[1].identifier == executioner->identifier &&
          catalog->items[2].identifier == osprey->identifier && catalog->items[3].identifier == wasp->identifier);
    const ShipDef *frontierDef = ShipDefNamed(@"frontier");
    const ShipDef *kiteDef = ShipDefNamed(kite->choice);
    NSArray<NSString *> *comparison = HangarShipStats(kiteDef, frontierDef);
    CHECK(comparison.count == 4 && [comparison[0] containsString:@"Frontier"] && [comparison[1] containsString:@"(+15)"]);
    CHECK(HangarShipStats(kiteDef, kiteDef).count == 3 && HangarShipStats(NULL, kiteDef).count == 0);
    CHECK([HangarItemText(armor, NO, NO, YES).action isEqualToString:L10n(@"hangar.buy_equip")]);
    CHECK([HangarItemText(kite, YES, YES, YES).action isEqualToString:L10n(@"hangar.fitted")]);
    CHECK([HangarItemText(executioner, NO, NO, NO).action isEqualToString:L10n(@"hangar.equip")]);
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    NSURL *url = [directory URLByAppendingPathComponent:@"wallet.json"];
    ShopWallet *wallet = [[ShopWallet alloc] initWithURL:url];
    CHECK([wallet balanceForCatalog:catalog] == 600);
    CHECK(ShopOfferForItem(wallet, catalog, kite).equipped && [CampaignHangarShip(wallet.loadout.ship) isEqualToString:@"kite"]);
    CHECK(!ShopOfferForItem(wallet, catalog, executioner).unlocked && !ShopActivateItem(wallet, catalog, executioner));
    CHECK(!ShopOfferForItem(wallet, catalog, osprey).unlocked && !ShopOfferForItem(wallet, catalog, wasp).unlocked);
    CHECK(!ShopActivateItem(wallet, catalog, armor));
    CHECK([wallet recordMission:@"first" stars:1 catalog:catalog] == 600);
    CHECK([wallet recordMission:@"first" stars:1 catalog:catalog] == 0);
    CHECK([wallet recordMission:@"first" stars:3 catalog:catalog] == 300);
    CHECK(ShopActivateItem(wallet, catalog, armor));
    CHECK([wallet balanceForCatalog:catalog] == 500);
    CampaignHangarEffects effects = CampaignHangarStats(wallet.loadout.upgrades);
    CHECK(fabsf(effects.hull - 0.25f) < 0.001f);
    CHECK(ShopActivateItem(wallet, catalog, armor) && ShopActivateItem(wallet, catalog, armor));
    CHECK([wallet balanceForCatalog:catalog] == 500);
    CHECK([wallet recordMission:@"second" stars:1 catalog:catalog] == 600);
    CHECK(!ShopOfferForItem(wallet, catalog, executioner).unlocked);
    CHECK([wallet deliverCredits:5000 transaction:42] && [wallet deliverCredits:5000 transaction:42]);
    wallet = [[ShopWallet alloc] initWithURL:url];
    CHECK([wallet balanceForCatalog:catalog] == 6100 && ShopOfferForItem(wallet, catalog, armor).equipped);
    CHECK([CampaignHangarShip(wallet.loadout.ship) isEqualToString:@"kite"]);

    const ShopItem *pulse = byID[3], *pulseII = byID[9], *pulseIV = byID[11];
    const ShopItem *torpedo = byID[6], *torpedoII = byID[12];
    CHECK(!ShopOfferForItem(wallet, catalog, pulseIV).unlocked);
    CHECK(ShopActivateItem(wallet, catalog, pulse));
    CHECK(ShopActivateItem(wallet, catalog, pulseII));
    CHECK(!ShopOfferForItem(wallet, catalog, pulse).equipped && ShopOfferForItem(wallet, catalog, pulse).owned);
    effects = CampaignHangarStats(wallet.loadout.upgrades);
    CHECK(fabsf(effects.gunDamage - 1.30f) < 0.001f && fabsf(effects.hull - 0.25f) < 0.001f);
    CHECK([HangarEquipmentDetail(pulseII) containsString:@"30"]);
    HangarGunReadout laser = HangarGunStats(pulseII, frontierDef), rail = HangarGunStats(byID[7], frontierDef);
    CHECK(fabsf(laser.damageBonus - 30) < 0.01f);
    CHECK(fabsf(laser.fireRate - 1.0f / frontierDef->gun.interval) < 0.001f);
    CHECK(fabsf(laser.energyPerSecond - frontierDef->gun.energy * laser.fireRate * 100) < 0.001f);
    CHECK(fabsf(laser.range - frontierDef->gun.speed * frontierDef->gun.life) < 0.01f);
    CHECK(rail.damageBonus > laser.damageBonus && rail.fireRate < laser.fireRate && rail.range > laser.range);
    CHECK(HangarGunStats(torpedo, frontierDef).fireRate == 0);
    CHECK([wallet deliverCredits:3000 transaction:43]);
    CHECK(ShopActivateItem(wallet, catalog, torpedo));
    CHECK(ShopActivateItem(wallet, catalog, torpedoII));
    CHECK(!ShopOfferForItem(wallet, catalog, torpedo).equipped);
    wallet = [[ShopWallet alloc] initWithURL:url];
    effects = CampaignHangarStats(wallet.loadout.upgrades);
    CHECK(effects.secondaryRounds == 2 && fabsf(effects.secondaryDamage - 1.32f) < 0.001f);
    CHECK(fabsf(effects.gunDamage - 1.30f) < 0.001f);
    NSInteger balance = [wallet balanceForCatalog:catalog];
    CHECK(ShopActivateItem(wallet, catalog, pulse) && [wallet balanceForCatalog:catalog] == balance);
    CHECK(!ShopOfferForItem(wallet, catalog, pulseII).equipped);
    for (int mission = 3; mission <= 8; mission++) {
        NSString *name = [NSString stringWithFormat:@"mission-%d", mission];
        CHECK([wallet recordMission:name stars:1 catalog:catalog] == 600);
        CHECK(ShopOfferForItem(wallet, catalog, executioner).unlocked == (mission >= 5));
    }
    CHECK(ShopActivateItem(wallet, catalog, pulseIV));
    effects = CampaignHangarStats(wallet.loadout.upgrades);
    CHECK(fabsf(effects.gunDamage - 1.60f) < 0.001f);
    CHECK(fabsf(effects.secondaryDamage - 1.32f) < 0.001f);
    CHECK(!ShopOfferForItem(wallet, catalog, pulse).equipped);

    balance = [wallet balanceForCatalog:catalog];
    CHECK(ShopActivateItem(wallet, catalog, executioner) && [wallet balanceForCatalog:catalog] == balance);
    CHECK([CampaignHangarShip(wallet.loadout.ship) isEqualToString:@"executioner"]);
    for (int mission = 9; mission <= 15; mission++) {
        NSString *name = [NSString stringWithFormat:@"mission-%d", mission];
        CHECK([wallet recordMission:name stars:1 catalog:catalog] == 600);
        CHECK(ShopOfferForItem(wallet, catalog, osprey).unlocked == (mission >= 10));
        CHECK(ShopOfferForItem(wallet, catalog, wasp).unlocked == (mission >= 15));
    }
    balance = [wallet balanceForCatalog:catalog];
    CHECK(ShopActivateItem(wallet, catalog, wasp) && [wallet balanceForCatalog:catalog] == balance);
    wallet = [[ShopWallet alloc] initWithURL:url];
    CHECK([CampaignHangarShip(wallet.loadout.ship) isEqualToString:@"wasp"]);

    NSData *legacy = [NSJSONSerialization dataWithJSONObject:@{
        @"credits": @12, @"purchased": @[@2, @6], @"transactions": @[@42, @(UINT64_MAX)],
        @"rewardedMissions": @[@"legacy"], @"ship": @0, @"upgrades": @8,
    } options:0 error:nil];
    CHECK([legacy writeToURL:url options:NSDataWritingAtomic error:nil]);
    wallet = [[ShopWallet alloc] initWithURL:url];
    CHECK([CampaignHangarShip(wallet.loadout.ship) isEqualToString:@"kite"]);
    CHECK(ShopOfferForItem(wallet, catalog, osprey).owned && ShopOfferForItem(wallet, catalog, osprey).unlocked);
    effects = CampaignHangarStats(wallet.loadout.upgrades);
    CHECK([wallet recordMission:@"legacy" stars:3 catalog:catalog] == 0);
    CHECK([wallet deliverCredits:5000 transactionIdentifier:@"42"] && [wallet balanceForCatalog:catalog] == 12);
    CHECK([wallet deliverCredits:5000 transactionIdentifier:@"18446744073709551615"] && [wallet balanceForCatalog:catalog] == 12);
    CHECK(![wallet deliverCredits:5000 transactionIdentifier:@""]);
    CHECK([wallet deliverCredits:5000 transactionIdentifier:@"store-id-unique"]);
    wallet = [[ShopWallet alloc] initWithURL:url];
    CHECK([wallet deliverCredits:5000 transactionIdentifier:@"store-id-unique"] && [wallet balanceForCatalog:catalog] == 5012);
    CHECK(effects.secondaryRounds == 2 && fabsf(effects.secondaryDamage - 1.15f) < 0.001f);
    CHECK([[@"invalid" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:url options:NSDataWritingAtomic error:nil]);
    wallet = [[ShopWallet alloc] initWithURL:url];
    CHECK(![wallet deliverCredits:5000 transactionIdentifier:@"retry-me"]);
    CHECK([wallet balanceForCatalog:catalog] == 600);
    [NSFileManager.defaultManager removeItemAtURL:directory error:nil];

    NSString *game = FSGame();
    FSSetGame(@"Crosswind1944");
    CHECK(ShopCatalogCurrent() == NULL);
    FSSetGame(game);
}

static ShipParams CheckShipDefinitions(void) {
    NSArray<NSString *> *names = ShipDefNames();
    CHECK(names.count >= 1);
    for (NSString *name in names) {
        const ShipDef *def = ShipDefNamed(name);
        CHECK(def != NULL);
        if (!def) continue;
        if (def->style[0]) {
            CHECK(DefinitionJSON(@"styles", @(def->style)) != nil);
            CHECK(!def->texture[0]);
        } else CHECK(def->texture[0]);
        CHECK(def->gunCount > 0 && def->nozzleCount > 0 && def->radius > 0);
        CHECK(def->gun.speed > 0 && def->gun.life > 0 && def->gun.interval > 0 && def->gun.energy > 0 && def->gun.recharge > 0);
        CHECK(def->params.maxSpeed > 0 && def->params.turnRate > 0 && def->params.agility > 0 && def->params.grip > 0);
        CHECK(def->params.boostDrain > 0 && def->params.boostRecharge > 0 && def->params.boostSpeed > 0);
        CHECK(def->aiParams.maxSpeed > 0 && def->aiGun.speed > 0);
        CHECK(def->hull > 0 && def->shield >= 0 && def->shieldRegen >= 0);
        const ShipSecondary *w = &def->secondary;
        CHECK(w->rounds >= 0 && w->range > 0 && w->maxSpeed > 0 && w->life > 0 && w->damage > 0 && w->capitalDamage > 0 && w->fuse > 0);
        CHECK([ShipModelName(name) isEqualToString:[@"ship:" stringByAppendingString:name]] && ShipDefForModel(ShipModelName(name)) == def);
    }
    CHECK(ShipDefNamed(@"no-such-ship") == NULL && ShipDefForModel(@"cap:Carrier:concord") == NULL);
    // The game's own tuning: the light fighter flies unshielded.
    const ShipDef *wasp = ShipDefNamed(@"wasp");
    CHECK(wasp && wasp->shield == 0 && wasp->hull > 1);
    const ShipDef *frontier = ShipDefNamed(@"frontier");
    const ShipDef *kite = ShipDefNamed(@"kite");
    const ShipDef *osprey = ShipDefNamed(@"osprey");
    CHECK(frontier && kite && osprey);
    if (frontier && kite && osprey) {
        CHECK(kite->params.maxSpeed > frontier->params.maxSpeed && osprey->shield > frontier->shield);
        ShipGun stock = frontier->gun;
        ShipGun rail = CampaignHangarGun(stock, CampaignHangarStats(1u << 7));
        ShipGun amplified = CampaignHangarGun(stock, CampaignHangarStats(1u << 3));
        CHECK(rail.speed > stock.speed && rail.interval > stock.interval && rail.damage > stock.damage);
        CHECK(amplified.speed == stock.speed && amplified.capitalDamage > stock.capitalDamage);
        CHECK(CampaignHangarGun(stock, CampaignHangarStats((1u << 4) | (1u << 5))).damage == stock.damage);
    }
    const ShipDef *first = ShipDefNamed(names.firstObject);
    return first ? first->params : (ShipParams){ .maxSpeed = 150, .turnRate = 1 };
}

static void CheckShipMove(void) {
    ShipParams params = CheckShipDefinitions();
    ShipMoveState a, b;
    ShipMoveReset(&a, simd_make_float3(1, 2, 3), simd_quaternion(0.3f, simd_make_float3(0, 1, 0)));
    b = a;
    // The same commands through the same model give the same bits: that is
    // what lets the client predict what the server will compute.
    for (int i = 0; i < 1200; i++) {
        ShipMove(&a, &params, InputAt(i), TICK_DT);
        ShipMove(&b, &params, InputAt(i), TICK_DT);
    }
    CHECK(MoveEqual(&a, &b));
    CHECK(isfinite(a.origin.x) && isfinite(a.velocity.y) && NEAR(simd_length(a.orientation.vector), 1, 1e-3f));

    // Full throttle in a straight line settles at maxSpeed.
    ShipMoveState s;
    ShipMoveReset(&s, 0, simd_quaternion(0.0f, simd_make_float3(0, 1, 0)));
    for (int i = 0; i < 30 * 20; i++) ShipMove(&s, &params, (ShipInput){ 0, 0, 0, 1, false }, TICK_DT);
    CHECK(NEAR(simd_length(s.velocity), params.maxSpeed, 1.0f));
    CHECK(simd_dot(simd_normalize(s.velocity), QuatForward(s.orientation)) > 0.999f);

    // Boost drains, and once drained stays locked out until it has recharged.
    ShipMoveReset(&s, 0, simd_quaternion(0.0f, simd_make_float3(0, 1, 0)));
    for (int i = 0; i < 30 * 6; i++) ShipMove(&s, &params, (ShipInput){ 0, 0, 0, 1, true }, TICK_DT);
    CHECK(s.boostDepleted && !s.boosting);
    for (int i = 0; i < 3; i++) ShipMove(&s, &params, (ShipInput){ 0, 0, 0, 1, true }, TICK_DT);
    CHECK(!s.boosting);

    // A ship with no power coasts: heading and spin kept, speed bleeding off slowly.
    ShipMoveReset(&s, 0, simd_quaternion(0.0f, simd_make_float3(0, 1, 0)));
    s.angularVelocity = simd_make_float3(0.2f, 0, 0);
    s.throttle = 1;
    for (int i = 0; i < 30 * 10; i++) ShipDrift(&s, TICK_DT);
    CHECK(s.throttle == 0 && !s.boosting && NEAR(simd_length(s.angularVelocity), 0.2f, 1e-6f));
    CHECK(simd_length(s.velocity) > 30 && simd_length(s.velocity) < 60);     // 60 m/s at reset
    CHECK(simd_dot(QuatForward(s.orientation), simd_make_float3(0, 0, -1)) < 0.9f);
}

static void CheckAtmosphericFlight(void) {
    ShipParams p = { .maxSpeed = 55, .turnRate = 1, .pitchRate = 0.8f, .yawRate = 0.6f,
        .rollRate = 1.8f, .agility = 4, .grip = 0.7f, .gravity = 9.81f, .stallSpeed = 20,
        .boostSpeed = 1, .boostDrain = 0.2f, .boostRecharge = 0.1f };
    simd_quatf facing = simd_quaternion(0.0f, simd_make_float3(0, 1, 0));
    ShipMoveState cruise, stalled, repeat;
    ShipMoveReset(&cruise, simd_make_float3(0, 400, 0), facing);
    stalled = cruise;
    stalled.velocity = simd_make_float3(0, 0, -10);
    repeat = cruise;
    for (int i = 0; i < 300; i++) {
        ShipInput input = { .throttle = 1, .boost = true };
        ShipMove(&cruise, &p, input, TICK_DT);
        ShipMove(&repeat, &p, input, TICK_DT);
        ShipMove(&stalled, &p, (ShipInput){0}, TICK_DT);
    }
    CHECK(MoveEqual(&cruise, &repeat));
    CHECK(!cruise.boosting && NEAR(simd_length(cruise.velocity), p.maxSpeed, 0.1f));
    CHECK(NEAR(cruise.origin.y, 400, 0.01f) && stalled.origin.y < 300);
    ShipMoveState banked;
    ShipMoveReset(&banked, simd_make_float3(0, 400, 0), simd_quaternion((float)M_PI_2, simd_make_float3(0, 0, 1)));
    ShipMove(&banked, &p, (ShipInput){ .throttle = 1 }, TICK_DT);
    CHECK(banked.velocity.y < 0 && banked.origin.y < 400);
    // With the stick centred a banked aircraft rolls back to wings level within a few
    // seconds; holding the roll keeps it banked, and a ship in space keeps any attitude.
    ShipMoveState space;
    ShipMoveReset(&banked, simd_make_float3(0, 400, 0), simd_quaternion(1.0f, simd_make_float3(0, 0, 1)));
    ShipMoveReset(&space, simd_make_float3(0, 400, 0), simd_quaternion(1.0f, simd_make_float3(0, 0, 1)));
    ShipParams spaceParams = p;
    spaceParams.gravity = 0;
    ShipMoveState held = banked;
    for (int i = 0; i < 90; i++) {
        ShipMove(&banked, &p, (ShipInput){ .throttle = 1 }, TICK_DT);
        ShipMove(&held, &p, (ShipInput){ .roll = 1, .throttle = 1 }, TICK_DT);
        ShipMove(&space, &spaceParams, (ShipInput){ .throttle = 1 }, TICK_DT);
    }
    CHECK(fabsf(QuatRight(banked.orientation).y) < 0.05f && QuatUp(banked.orientation).y > 0.99f);
    CHECK(fabsf(QuatRight(held.orientation).y) > 0.3f);
    CHECK(NEAR(QuatRight(space.orientation).y, sinf(1.0f), 1e-3f));
    LevelDef *bad = LevelCreate(@{ @"environment": @"invalid" });
    CHECK(bad->problems.count > 0);
    LevelRelease(bad);
}

static void CheckShipWeapons(void) {
    const ShipGun gun = { .interval = 0.125f, .energy = 0.0356f };
    CHECK(!ShipGunCanFire(0, true, false, 1, gun.interval, 1, gun.energy));
    CHECK(!ShipGunCanFire(BUTTON_FIRE, false, false, 1, gun.interval, 1, gun.energy));
    CHECK(!ShipGunCanFire(BUTTON_FIRE, true, true, 1, gun.interval, 1, gun.energy));
    CHECK(!ShipGunCanFire(BUTTON_FIRE, true, false, gun.interval, gun.interval, 1, gun.energy));
    double ready = nextafter(gun.interval, INFINITY);
    CHECK(ShipGunCanFire(BUTTON_FIRE, true, false, ready, gun.interval, gun.energy, gun.energy));
    CHECK(!ShipGunCanFire(BUTTON_FIRE, true, false, ready, gun.interval, 0.03559f, gun.energy));

    int16_t cost = ShipGunEnergyStat(gun.energy);
    CHECK(cost == 36);
    CHECK(!ShipGunCanFire(BUTTON_FIRE, true, false, ready, gun.interval, 35, cost));
    CHECK(ShipGunCanFire(BUTTON_FIRE, true, false, ready, gun.interval, 36, cost));
    CHECK(ShipGunEnergyStat(0.03559f) == cost);
    CHECK(ShipCommandSeconds(&(UserCmd){ .msec = 0 }) == 0);
    CHECK(ShipCommandSeconds(&(UserCmd){ .msec = 125 }) == 0.1f);
}

static void CheckAimAssist(void) {
    simd_float3 fwd = simd_make_float3(0, 0, -1), muzzle = 0, still = 0;
    float speed = 900, range = 900 * 1.6f, cone = 3 * (float)M_PI / 180;
    // A target 1 km dead ahead crossing at 30 m/s: its lead point is about 2
    // degrees off the nose, so the shot goes to where the bolt meets it.
    simd_float3 target = simd_make_float3(0, 0, -1000), tv = simd_make_float3(30, 0, 0);
    simd_float3 dir = AimAssist(fwd, muzzle, still, target, tv, speed, range, cone);
    CHECK(!Vec3Equal(dir, fwd));
    ShipGun gun = { .speed = speed, .life = 1.6f, .assist = 3 };
    CHECK(Vec3Equal(ShipGunAimDirection(gun, 1, fwd, muzzle, still, target, tv), dir));
    CHECK(Vec3Equal(ShipGunAimDirection(gun, 0.5f, fwd, muzzle, still, target, tv), fwd));
    CHECK(Vec3Equal(ShipGunAimDirection(gun, -1, fwd, muzzle, still, target, tv), fwd));
    float t = simd_length(target) / speed;
    for (int i = 0; i < 4; i++) t = simd_length(target + tv * t) / speed;
    CHECK(NEAR(simd_length(dir), 1, 1e-4f));
    CHECK(simd_distance(dir * speed * t, target + tv * t) < 0.5f);
    // Outside the cone, beyond range, behind, or with the assist off: straight along the nose.
    CHECK(Vec3Equal(AimAssist(fwd, muzzle, still, simd_make_float3(200, 0, -1000), 0, speed, range, cone), fwd));
    CHECK(Vec3Equal(AimAssist(fwd, muzzle, still, simd_make_float3(0, 0, -3000), 0, speed, range, cone), fwd));
    CHECK(Vec3Equal(AimAssist(fwd, muzzle, still, simd_make_float3(0, 0, 500), 0, speed, range, cone), fwd));
    CHECK(Vec3Equal(AimAssist(fwd, muzzle, still, target, tv, speed, range, 0), fwd));
    // The shooter's velocity is part of the bolt's: chasing a target at the
    // same velocity, aim straight at it.
    simd_float3 v = simd_make_float3(30, 0, -140);
    dir = AimAssist(fwd, muzzle, v, simd_make_float3(10, 0, -800), v, speed, range, cone);
    CHECK(simd_dot(dir, simd_normalize(simd_make_float3(10, 0, -800))) > 0.99999f);
}

#pragma mark - Wire format

@interface DatagramCapture : NSObject <NetTransport>
@property (nonatomic, readonly) NSArray<NSData *> *packets;
@end
@implementation DatagramCapture {
    NSMutableArray<NSData *> *_captured;
}
- (instancetype)init {
    if ((self = [super init])) _captured = [NSMutableArray array];
    return self;
}
- (NSArray<NSData *> *)packets { return _captured; }
- (NSUInteger)fragmentSize { return 988; }
- (void)send:(NSData *)packet to:(NetAddress *)to { [_captured addObject:packet]; }
- (NSData *)receiveFrom:(NetAddress *__autoreleasing *)from { return nil; }
@end

static void CheckTransportFragments(void) {
    DatagramCapture *transport = [DatagramCapture new];
    NetAddress *peer = [NetAddress peer:@"opponent"];
    CHECK([peer isEqual:[NetAddress peer:@"opponent"]] && ![peer isEqual:[NetAddress peer:@"other"]]);
    CHECK(!peer.isLoopback && !peer.sockaddr && ![peer isEqual:[NetAddress loopback:0]]);
    NetChannel *sender = [[NetChannel alloc] initWithTransport:transport address:peer];
    NetChannel *receiver = [[NetChannel alloc] initWithTransport:transport address:peer];
    NSData *payload = [NSMutableData dataWithLength:2 * transport.fragmentSize];
    [sender queueReliable:payload];
    [sender transmit:nil];
    CHECK(transport.packets.count == 3);
    NSData *decoded = nil;
    for (NSData *packet in transport.packets) {
        CHECK(packet.length <= 1000 && !decoded);
        decoded = [receiver process:packet];
    }
    CHECK([decoded isEqualToData:payload]);
}

static void CheckTransportReliability(void) {
    DatagramCapture *wire = [DatagramCapture new];
    NetChannel *host[2], *client[2];
    for (NSUInteger i = 0; i < 2; i++) {
        host[i] = [[NetChannel alloc] initWithTransport:wire address:[NetAddress peer:@"test"]];
        client[i] = [[NetChannel alloc] initWithTransport:wire address:[NetAddress peer:@"test"]];
    }
    NSData *reliable = [NSMutableData dataWithLength:2 * wire.fragmentSize];
    NSData *update = [@"pose" dataUsingEncoding:NSUTF8StringEncoding];
    [host[0] queueReliable:reliable];
    NSUInteger first = wire.packets.count;
    [host[0] transmit:nil];
    CHECK(wire.packets.count - first == 3);
    CHECK([client[0] process:wire.packets[first]] == nil);
    CHECK([client[0] process:wire.packets[first + 2]] == nil);

    // The other client receives and acknowledges its own reliable block while the first link is losing packets.
    [host[1] queueReliable:update];
    [host[1] transmit:nil];
    CHECK([[client[1] process:wire.packets.lastObject] isEqualToData:update]);
    CHECK([client[1] process:wire.packets.lastObject] == nil);
    [client[1] transmit:nil];
    [host[1] process:wire.packets.lastObject];
    CHECK(!host[1].hasPendingReliable && host[0].hasPendingReliable);

    for (NSUInteger i = 0; i < 2; i++) {
        [host[0] transmit:update];
        CHECK([[client[0] process:wire.packets.lastObject] isEqualToData:update]);
        [client[0] transmit:nil];
        [host[0] process:wire.packets.lastObject];
    }
    NSUInteger retryStart = wire.packets.count;
    [host[0] transmit:nil];
    NSArray<NSData *> *retry = [wire.packets subarrayWithRange:NSMakeRange(retryStart, wire.packets.count - retryStart)];
    NSData *decoded = nil;
    for (NSData *packet in retry) {
        CHECK(decoded == nil);
        decoded = [client[0] process:packet];
    }
    CHECK([decoded isEqualToData:reliable]);
    for (NSData *packet in retry) {
        CHECK([client[0] process:packet] == nil);
    }
    [client[0] transmit:nil];
    [host[0] process:wire.packets.lastObject];
    CHECK(!host[0].hasPendingReliable);

    host[0] = [[NetChannel alloc] initWithTransport:wire address:[NetAddress peer:@"test"]];
    client[0] = [[NetChannel alloc] initWithTransport:wire address:[NetAddress peer:@"test"]];
    [host[0] queueReliable:update];
    [host[0] transmit:nil];
    CHECK([[client[0] process:wire.packets.lastObject] isEqualToData:update]);
    CHECK(client[0].incomingSequence == 1 && client[1].incomingSequence == 1);
    [client[0] transmit:nil];
    [host[0] process:wire.packets.lastObject];
    CHECK(!host[0].hasPendingReliable);
    [host[1] transmit:update];
    CHECK([[client[1] process:wire.packets.lastObject] isEqualToData:update] && client[1].incomingSequence == 2);
}

static EntityState Entity(uint16_t number, float x) {
    EntityState e = {0};
    e.number = number;
    e.kind = EntityFighter;
    e.team = 1;
    e.model = 3;
    e.name = 7;
    e.flags = EF_BOOST;
    e.origin = simd_make_float3(x, x * 2, -x);
    e.velocity = simd_make_float3(12.5f, -3.25f, 100);
    e.orientation = simd_normalize(simd_quaternion(0.7f, simd_normalize(simd_make_float3(1, 2, 3))));
    e.scale = 1;
    e.throttle = 0.75f;
    e.hull = 0.5f;
    e.shield = 0.25f;
    e.deadParts = 0x5;
    return e;
}

static void CheckEntityDeltas(void) {
    // Baseline: 1, 2, 3. New frame: 1 unchanged, 2 moved, 3 gone, 4 new.
    EntityState from[3] = { Entity(1, 10), Entity(2, 20), Entity(3, 30) };
    EntityState to[3] = { Entity(1, 10), Entity(2, 25), Entity(4, 40) };
    for (int i = 0; i < 3; i++) { QuantizeEntity(&from[i]); QuantizeEntity(&to[i]); }
    MsgWriter *w = [MsgWriter new];
    WritePacketEntities(w, from, 3, to, 3);
    MsgReader *r = [[MsgReader alloc] initWithData:w.data];
    NSMutableData *out = [NSMutableData data];
    CHECK(ReadPacketEntities(r, from, 3, out));
    CHECK(!r.overflow && r.remaining == 0);
    CHECK(out.length == 3 * sizeof(EntityState));
    const EntityState *got = out.bytes;
    // The decoded states must equal the quantized ones bit for bit: the
    // server keeps the quantized frame as the client's baseline for the
    // next delta, so any mismatch would be re-sent every frame.
    for (int i = 0; i < 3; i++) CHECK(EntityEqual(&got[i], &to[i]));
    // No baseline: every entity is written in full.
    w = [MsgWriter new];
    WritePacketEntities(w, NULL, 0, to, 3);
    r = [[MsgReader alloc] initWithData:w.data];
    out = [NSMutableData data];
    CHECK(ReadPacketEntities(r, NULL, 0, out) && out.length == 3 * sizeof(EntityState));
    got = out.bytes;
    for (int i = 0; i < 3; i++) CHECK(EntityEqual(&got[i], &to[i]));
    // A truncated packet is refused, not misread.
    r = [[MsgReader alloc] initWithData:[w.data subdataWithRange:NSMakeRange(0, w.data.length / 2)]];
    out = [NSMutableData data];
    CHECK(!ReadPacketEntities(r, NULL, 0, out));
}

static void CheckPlayerState(void) {
    PlayerState ps = {0};
    ShipParams params = { .maxSpeed = 160, .turnRate = 0.8f };
    ShipMoveReset(&ps.move, simd_make_float3(5, -6, 7), simd_normalize(simd_quaternion(0.2f, simd_make_float3(0, 0, 1))));
    ps.move.throttle = 0.35f;
    ps.move.boostEnergy = 0.5f;
    ps.move.boosting = 1;
    ps.params = params;
    ps.entity = 42;
    ps.alive = 1;
    ps.disabled = 1;
    ps.hull = 0.8f;
    ps.shield = 0.3f;
    ps.missionTime = 123.5f;
    for (int i = 0; i < MAX_STATS; i++) ps.stats[i] = (int16_t)(i * 37 - 100);
    ps.commandTime = 99999;
    ps.lastCommand = 777;
    MsgWriter *w = [MsgWriter new];
    WritePlayerState(w, &ps);
    PlayerState back = {0};
    MsgReader *r = [[MsgReader alloc] initWithData:w.data];
    ReadPlayerState(r, &back);
    CHECK(!r.overflow && r.remaining == 0);
    // Prediction replays commands from this state: it has to survive the
    // wire exactly, not approximately.
    CHECK(MoveEqual(&back.move, &ps.move));
    CHECK(memcmp(&back.params, &ps.params, sizeof ps.params) == 0);
    CHECK(back.entity == ps.entity && back.alive == ps.alive && back.disabled == 1 && back.hull == ps.hull && back.shield == ps.shield);
    CHECK(back.missionTime == ps.missionTime && back.commandTime == ps.commandTime && back.lastCommand == ps.lastCommand);
    CHECK(memcmp(back.stats, ps.stats, sizeof ps.stats) == 0);
}

static void CheckEventsAndCommands(void) {
    GameEvent events[4] = {
        { .type = EV_BOLT, .team = 1, .entity = 5, .id = 9, .pos = { 1, 2, 3 }, .vel = { 4, 5, 6 } },
        { .type = EV_EXPLOSION, .model = 2, .pos = { -1, -2, -3 }, .vel = { 0, 1, 0 }, .scale = 1.5f, .radius = 300 },
        { .type = EV_IMPACT, .flags = EVF_SHIELDED, .id = 9, .pos = { 7, 8, 9 } },
        { .type = EV_DAMAGE, .entity = 5, .flags = EVF_SHIELDED, .pos = { -0.6f, 0, 0.8f }, .scale = 0.35f },
    };
    MsgWriter *w = [MsgWriter new];
    WriteEvents(w, events, 4);
    MsgReader *r = [[MsgReader alloc] initWithData:w.data];
    NSData *back = ReadEvents(r);
    CHECK(!r.overflow && back.length == 4 * sizeof(GameEvent));
    const GameEvent *e = back.bytes;
    CHECK(e[0].type == EV_BOLT && e[0].entity == 5 && simd_equal(e[0].vel, events[0].vel));
    CHECK(e[1].type == EV_EXPLOSION && e[1].scale == 1.5f && e[1].radius == 300 && e[1].model == 2);
    CHECK(e[2].type == EV_IMPACT && e[2].flags == EVF_SHIELDED && simd_equal(e[2].pos, events[2].pos));
    CHECK(e[3].type == EV_DAMAGE && e[3].entity == 5 && e[3].flags == EVF_SHIELDED
          && simd_equal(e[3].pos, events[3].pos) && e[3].scale == events[3].scale);

    // A user command is quantized before use, so the client predicts on
    // exactly what the server runs.
    UserCmd c = { .sequence = 12345, .msec = 17, .buttons = BUTTON_FIRE | BUTTON_BOOST, .impulse = IMPULSE_TARGET,
                  .pitch = 0.123456f, .yaw = -0.98765f, .roll = 1.5f, .throttle = 0.333333f };
    QuantizeUserCmd(&c);
    CHECK(c.roll == 1.0f);
    w = [MsgWriter new];
    WriteUserCmd(w, &c);
    UserCmd d = {0};
    r = [[MsgReader alloc] initWithData:w.data];
    ReadUserCmd(r, &d);
    CHECK(!r.overflow && memcmp(&c, &d, sizeof c) == 0);
}

#pragma mark - Console

static void CheckConsole(void) {
    NSArray *tokens = [Cmd tokenize:@"set  name \"two words\" tail // a comment"];
    CHECK(tokens.count == 4 && [tokens[2] isEqualToString:@"two words"] && [tokens[3] isEqualToString:@"tail"]);

    Cvar *plain = [Cvar get:@"unit_plain" defaultValue:@"3" flags:0 help:@"test"];
    CHECK(plain.integer == 3 && NEAR(plain.value, 3, 0) && plain.boolValue);
    [Cmd execute:@"set unit_plain 4.5; unit_plain"];
    CHECK(NEAR(plain.value, 4.5f, 0) && plain.integer == 4);
    [Cmd execute:@"unit_plain 0"];
    CHECK(!plain.boolValue);
    [Cmd execute:@"reset unit_plain"];
    CHECK(plain.integer == 3);

    // Cheats are refused until sv_cheats is on, including a value set
    // before the owning module registered the cvar.
    [Cvar set:@"sv_cheats" value:@"0"];
    Cvar *cheat = [Cvar get:@"unit_cheat" defaultValue:@"0" flags:CVAR_CHEAT help:nil];
    CHECK(![cheat setString:@"1"] && cheat.integer == 0);
    [Cvar set:@"unit_early" value:@"1"];
    Cvar *early = [Cvar get:@"unit_early" defaultValue:@"0" flags:CVAR_CHEAT help:nil];
    CHECK(early.integer == 0);
    [Cvar set:@"sv_cheats" value:@"1"];
    CHECK([cheat setString:@"1"] && cheat.integer == 1);
    [Cvar set:@"sv_cheats" value:@"0"];

    // Change handlers fire on accepted changes only.
    __block int changes = 0;
    plain.onChange = ^(Cvar *c) { changes++; };
    [plain setInteger:8];
    [plain setInteger:8];
    CHECK(changes == 1 && plain.integer == 8);

    // Command line: +set runs early, the rest is queued for the buffer,
    // and wait defers what follows to the next frame.
    __block NSArray *mapArgs = nil;
    __block int echoes = 0;
    [Cmd add:@"unit_map" help:nil handler:^(NSArray<NSString *> *a) { mapArgs = a; }];
    [Cmd add:@"unit_echo" help:nil handler:^(NSArray<NSString *> *a) { echoes++; }];
    [Cmd setArguments:@[@"app", @"-NSSomething", @"YES", @"+set", @"unit_plain", @"11", @"+unit_map", @"3", @"+unit_echo"]];
    [Cmd executeEarlyCommands];
    CHECK(plain.integer == 11 && mapArgs == nil);
    [Cmd executeLateCommands];
    CHECK(mapArgs == nil);
    [Cmd executeBuffer];
    CHECK(mapArgs.count == 2 && [mapArgs[1] isEqualToString:@"3"] && echoes == 1);
    [Cmd addText:@"unit_echo\nwait\nunit_echo"];
    [Cmd executeBuffer];
    CHECK(echoes == 2);
    [Cmd executeBuffer];
    CHECK(echoes == 3);
    CHECK([Cmd exists:@"cvarlist"] && [Cmd exists:@"exec"]);
}

#pragma mark - Data

static void CheckCampaign(void) {
    NSArray *missions = CampaignMissions();
    CHECK(missions.count == 20);
    NSMutableSet *assets = [NSMutableSet set];
    for (CampaignMission *m in missions) {
        const LevelDef *level = m.level;
        CHECK(m.title.length && level->objectiveCount > 0 && level->problems.count == 0);
        for (int i = 0; i < level->entityCount; i++) {
            [assets addObject:level->entities[i].asset];
            CHECK(CapitalDefNamed(level->entities[i].asset) != NULL);   // every capital the campaign places has a definition
        }
    }
    CHECK(assets.count > 10);
    CHECK([CapitalModelName(@"Carrier", nil) isEqualToString:@"cap:Carrier:concord"]);
    CHECK([CapitalModelName(@"Carrier", @"skarn") isEqualToString:@"cap:Carrier:skarn"]);
}

static void CheckKestrelFreeFlights(void) {
    NSArray<NSString *> *names = FreeFlightLevels();
    CHECK([names isEqualToArray:(@[ @"free-ash-patrol", @"free-ore-convoy" ])]);
    for (NSString *name in names) {
        const LevelDef *level = LevelNamed(name);
        CHECK(level && level->entityCount > 0 && level->navCount > 0);
        if (!level) continue;
        CHECK(!level->objectiveCount && !level->rules.succeedWhenObjectivesDone);
        CHECK(ShipDefNamed(level->playerShip) && [MissionRunner problemsWithLevel:level].count == 0);
        for (int i = 0; i < level->entityCount; i++) CHECK(CapitalDefNamed(level->entities[i].asset));
        CHECK(CampaignIndexOfLevel(name) == NSNotFound);
    }
}

// Every capital definition is complete and names a hull style that exists;
// the default style covers every material slot the models use; the
// projectile the game fires is defined.
// Pickup definitions name a real mesh and style, the deathmatch arena places
// them, and collecting tops a pilot up without passing what the ship holds.
static void CheckPickups(void) {
    NSArray<NSString *> *names = PickupDefNames();
    CHECK([names containsObject:@"torpedoes"] && [names containsObject:@"repair"]);
    for (NSString *name in names) {
        const PickupDef *def = PickupDefNamed(name);
        CHECK(def && def->radius > 0 && def->respawn > 0 && def->size > 0);
        if (!def) continue;
        CHECK(def->torpedoes > 0 || def->repair > 0);
        NSDictionary *style = DefinitionJSON(@"styles", @(def->style));
        CHECK(style != nil);
        for (NSString *slot in style) {
            NSString *baked = [style[slot] isKindOfClass:NSDictionary.class] ? style[slot][@"baked"] : nil;
            if (baked) CHECK(FSURLWithFallbackExtension(@"textures", baked, @"jpg", @"png") != nil);
        }
        CHECK(FSURL(@"models/capital", @(def->asset), @"obj") != nil);
        CHECK(PickupDefForModel(PickupModelName(name)) == def);
    }
    CHECK(PickupDefNamed(@"no-such-pickup") == NULL && PickupDefForModel(@"proj:torpedo") == NULL);

    const LevelDef *arena = LevelNamed(@"lan-dogfight");
    CHECK(arena && arena->pickupCount >= 2 && arena->problems.count == 0);
    LevelDef *bad = LevelCreate(@{ @"name": @"x", @"pickups": @[ @{ @"type": @"no-such-pickup" }, @{ @"pos": @[@0, @0, @0] } ] });
    CHECK(bad->pickupCount == 2 && bad->problems.count == 2);
    LevelRelease(bad);

    const PickupDef *torpedoes = PickupDefNamed(@"torpedoes"), *repair = PickupDefNamed(@"repair");
    if (!torpedoes || !repair) return;
    PilotStores full = { .torpedoes = 4, .torpedoCapacity = 4, .hull = 1, .maxHull = 1 };
    PilotStores s = full;
    CHECK(!PickupApply(torpedoes, &s) && !PickupApply(repair, &s) && s.torpedoes == 4 && s.hull == 1);
    s = (PilotStores){ .torpedoes = 3, .torpedoCapacity = 4, .hull = 0.2f, .maxHull = 1.5f };
    CHECK(PickupApply(torpedoes, &s) && s.torpedoes == 4 && s.hull == 0.2f);
    CHECK(!PickupApply(torpedoes, &s));
    CHECK(PickupApply(repair, &s) && fabsf(s.hull - (0.2f + repair->repair * 1.5f)) < 1e-4f && s.torpedoes == 4);
    s.hull = 1.4f;
    CHECK(PickupApply(repair, &s) && s.hull == 1.5f);
    s = (PilotStores){ .torpedoes = 0, .torpedoCapacity = 0, .hull = 1, .maxHull = 1 };
    CHECK(!PickupApply(torpedoes, &s));     // a ship that carries none takes none
}

static void CheckDefinitions(void) {
    NSArray<NSString *> *capitals = CapitalDefNames();
    CHECK(capitals.count >= 20);
    NSMutableSet *styles = [NSMutableSet set];
    for (NSString *name in capitals) {
        const CapitalDef *def = CapitalDefNamed(name);
        CHECK(def != NULL);
        if (!def) continue;
        CHECK(strlen(def->className) > 0 && def->hp > 0 && strlen(def->style) > 0);
        CHECK(!(def->mine && !def->prop));   // a mine is a prop that goes off
        [styles addObject:@(def->style)];
    }
    CHECK(CapitalDefNamed(@"no-such-capital") == NULL);
    for (NSString *asset in @[@"AsteroidA", @"AsteroidB", @"AsteroidC"])
        CHECK(CapitalDefNamed(asset)->asteroid);
    CHECK(!CapitalDefNamed(@"Carrier")->asteroid);
    NSDictionary *defaults = DefinitionJSON(@"styles", @"default");
    for (NSString *slot in @[@"Hull", @"HullDark", @"Glow", @"Lights", @"ShieldGen", @"Windows", @"Trim", @"Rock"])
        CHECK([defaults[slot] isKindOfClass:NSDictionary.class]);
    for (NSString *style in styles) {
        NSDictionary *d = DefinitionJSON(@"styles", style);
        CHECK(d != nil);
        for (NSString *slot in d) {
            NSDictionary *spec = d[slot];
            CHECK([spec isKindOfClass:NSDictionary.class] && (spec[@"textures"] || spec[@"emissive"] || spec[@"color"] || spec[@"baked"]));
        }
    }
    const ProjectileDef *torpedo = ProjectileDefNamed(@"torpedo");
    CHECK(torpedo && torpedo->size > 0 && strlen(torpedo->glow) > 0);
    CHECK(ProjectileDefForModel(ProjectileModelName(@"torpedo")) == torpedo && ProjectileDefForModel(@"ship:wasp") == NULL);
    CheckPickups();
}

#pragma mark - Mission runtime

// A stand-in world for the mission runtime: units at positions, players that
// can be moved, and a record of what the runtime asked for.
@interface FakeUnit : NSObject <MissionUnit>
@property (nonatomic, strong) NSString *missionKey, *missionName, *group;
@property (nonatomic) simd_float3 missionPosition;
@property (nonatomic) float missionRadius, missionHullFraction;
@property (nonatomic) BOOL missionAlive, missionGone, missionAttacked, missionScanned, missionDisabled, missionCaptured;
@property (nonatomic) NSUInteger turrets, turretsAlive;
@end
@implementation FakeUnit
- (NSUInteger)missionPartsOfKind:(NSString *)kind alive:(BOOL)aliveOnly {
    return [kind isEqualToString:@"Turret"] ? (aliveOnly ? _turretsAlive : _turrets) : 0;
}
@end

static FakeUnit *Unit(NSString *key, NSString *group, simd_float3 p) {
    FakeUnit *u = [FakeUnit new];
    u.missionKey = key; u.missionName = key; u.group = group; u.missionPosition = p;
    u.missionRadius = 10; u.missionHullFraction = 1; u.missionAlive = YES;
    return u;
}

@interface FakeWorld : NSObject <MissionWorld>
@property (nonatomic) NSMutableArray<FakeUnit *> *units, *players;
@property (nonatomic) NSMutableDictionary<NSString *, FakeUnit *> *held;
@property (nonatomic) NSMutableArray<NSString *> *radio, *banners;
@property (nonatomic) NSDictionary<NSString *, NSValue *> *navs;
@property (nonatomic) NSString *nav, *lastObjectives;
@property (nonatomic) MissionRunner *runner;
@property (nonatomic) int ended;      // 0 running, 1 success, 2 failure
@property (nonatomic) int reinforced;
@property (nonatomic) NSArray<NSString *> *results;
@end
@implementation FakeWorld
- (instancetype)init {
    if ((self = [super init])) {
        _units = [NSMutableArray array]; _players = [NSMutableArray array]; _held = [NSMutableDictionary dictionary];
        _radio = [NSMutableArray array]; _banners = [NSMutableArray array];
    }
    return self;
}
- (NSArray *)missionUnitsNamed:(NSString *)name {
    NSMutableArray *a = [NSMutableArray array];
    for (FakeUnit *u in [_units arrayByAddingObjectsFromArray:_players])
        if ([u.missionKey isEqualToString:name] || [u.group isEqualToString:name]) [a addObject:u];
    return a;
}
- (NSArray *)missionPlayers { return _players; }
- (NSArray *)missionNavs { return _navs.allKeys; }
- (BOOL)missionNav:(NSString *)nav position:(simd_float3 *)p {
    NSValue *v = _navs[nav];
    if (!v) return NO;
    [v getValue:p size:sizeof *p];
    return YES;
}
- (void)missionSpawn:(NSString *)name {
    FakeUnit *u = _held[name];
    if (!u) return;
    [_held removeObjectForKey:name];
    [_units addObject:u];
    [_runner noteSpawned:u.missionKey];
    [_runner noteSpawned:u.group];
}
- (void)missionReinforce:(NSString *)wave {
    for (FakeUnit *u in [_units copy])
        if ([u.group isEqualToString:wave]) {
            FakeUnit *again = Unit([u.missionKey stringByAppendingString:@"+"], wave, u.missionPosition);
            [_units addObject:again];
        }
    _reinforced++;
}
- (void)missionSetTeam:(NSString *)team ofUnits:(NSArray *)units {}
- (void)missionDepart:(id<MissionUnit>)unit { ((FakeUnit *)unit).missionGone = YES; ((FakeUnit *)unit).missionAlive = NO; }
- (void)missionCollect:(id<MissionUnit>)unit { ((FakeUnit *)unit).missionGone = YES; ((FakeUnit *)unit).missionAlive = NO; }
- (void)missionMarkScanned:(id<MissionUnit>)unit { ((FakeUnit *)unit).missionScanned = YES; }
- (void)missionDestroy:(id<MissionUnit>)unit { ((FakeUnit *)unit).missionAlive = NO; }
- (void)missionRadio:(NSString *)text from:(NSString *)from { [_radio addObject:text]; }
- (void)missionBanner:(NSString *)text alert:(BOOL)alert { [_banners addObject:text]; }
- (void)missionStatus:(NSString *)status forPlayer:(id<MissionUnit>)player {}
- (void)missionObjectives:(NSArray *)lines states:(NSString *)states summary:(NSString *)summary { _lastObjectives = states; }
- (void)missionCurrentNav:(NSString *)nav { _nav = nav; }
- (void)missionEnded:(BOOL)success results:(NSArray *)results { _ended = success ? 1 : 2; _results = results; }
- (void)missionLog:(NSString *)line {}
@end

static NSValue *V3(float x, float y, float z) { simd_float3 v = {x, y, z}; return [NSValue valueWithBytes:&v objCType:"[4f]"]; }

static void Run(FakeWorld *w, float seconds) {
    for (float t = 0; t < seconds && !w.ended; t += 0.05f) [w.runner update:0.05f];
}

static void CheckFlightSky(NSString *name) {
    NSURL *url = FSURL(@"textures/skies", name, @"jpg");
    CGImageRef sky = url ? SkyPanoramaCreateFromURL((__bridge CFURLRef)url) : NULL;
    CHECK(sky != NULL);
    if (!sky) return;
    size_t width = CGImageGetWidth(sky), height = CGImageGetHeight(sky);
    CHECK(width == 512 && height == 256);
    size_t stride = CGImageGetBytesPerRow(sky);
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(sky));
    const UInt8 *pixels = CFDataGetBytePtr(data);
    // The flight skies have a bluer zenith than horizon. Check orientation
    // as well as symmetry so an upside-down pair cannot pass.
    const UInt8 *horizon = pixels + (height / 2 - 1) * stride;
    CHECK(pixels[2] - pixels[0] > horizon[2] - horizon[0]);
    for (size_t y = 0; y < height / 2; y++) {
        CHECK(memcmp(pixels + y * stride, pixels + (height - 1 - y) * stride, width * 4) == 0);
    }
    CFRelease(data);
    CGImageRelease(sky);
}

static void CheckCrosswindTerrain(NSString *name) {
    NSURL *map = FSURL(name.stringByDeletingLastPathComponent, name.lastPathComponent, @"json");
    NSDictionary *data = FSJSON(map);
    NSURL *directory = map.URLByDeletingLastPathComponent;
    CHECK(JSONFloat(data, @"surroundWidthMetres", 0) > JSONFloat(data, @"sideMetres", 0));
    CHECK(JSONArray(data, @"elevationSources").count > 0);
    for (NSString *source in JSONArray(data, @"landCoverSources"))
        CHECK([source hasPrefix:@"https://"] && [source hasSuffix:@".tif"]);
    NSString *treeSprite = JSONString(data, @"treeSprite");
    CHECK(treeSprite.length &&
          [[directory URLByAppendingPathComponent:treeSprite] checkResourceIsReachableAndReturnError:NULL]);
    for (NSString *key in @[ @"heightmap", @"surroundHeightmap" ]) {
        NSString *file = JSONString(data, key);
        NSURL *url = file.length ? [directory URLByAppendingPathComponent:file] : nil;
        CHECK(url && [file.pathExtension isEqualToString:@"png"]);
        // A clean checkout has recipes only. Packaging fills the missing grids.
        if (![url checkResourceIsReachableAndReturnError:NULL]) continue;
        NSData *png = [NSData dataWithContentsOfURL:url];
        const uint8_t *header = png.bytes;
        CHECK(png.length >= 26 && !memcmp(header, "\x89PNG\r\n\x1a\n", 8) && header[24] == 16 && header[25] == 0);
    }
    for (NSString *file in @[ @"ground.jpg", @"ground-surround.jpg" ]) {
        NSURL *url = [directory URLByAppendingPathComponent:file];
        if (![url checkResourceIsReachableAndReturnError:NULL]) continue;
        CGImageSourceRef image = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
        NSDictionary *properties = image ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(image, 0, NULL)) : nil;
        CHECK(JSONInt(properties, (__bridge NSString *)kCGImagePropertyPixelWidth, 0) == 2048 &&
              JSONInt(properties, (__bridge NSString *)kCGImagePropertyPixelHeight, 0) == 2048);
        if (image) CFRelease(image);
    }
}

static void CheckCrosswindRoute(const LevelDef *level) {
    CHECK(level && level->navCount == 3);
    if (!level || level->navCount != 3) return;
    NSMutableDictionary *navs = [NSMutableDictionary dictionary];
    for (int i = 0; i < level->navCount; i++) {
        simd_float3 v = level->navs[i].pos;
        navs[level->navs[i].identifier] = V3(v.x, v.y, v.z);
    }
    for (int outcome = 0; outcome < 2; outcome++) {
        FakeWorld *w = [FakeWorld new];
        w.navs = navs;
        FakeUnit *player = Unit(@"player", nil, level->playerPos);
        [w.players addObject:player];
        w.runner = [[MissionRunner alloc] initWithLevel:level world:w];
        Run(w, 0.1f);
        CHECK(!w.ended && [w.runner objectiveNamed:@"survey"].state == MissionObjectiveActive);
        if (outcome) {
            player.missionAlive = NO;
            Run(w, 5);
            CHECK(w.ended == 2);
            continue;
        }
        for (int i = 0; i < level->navCount; i++) {
            player.missionPosition = level->navs[i].pos;
            Run(w, 0.2f);
        }
        Run(w, 5);
        CHECK(w.ended == 1 && [w.runner objectiveNamed:@"return"].state == MissionObjectiveComplete);
    }
}

static void CheckCrosswind1944(void) {
    NSString *saved = FSGame();
    FSSetGame(@"Crosswind1944");
    CHECK([FSGameChain() isEqualToArray:(@[ @"Crosswind1944", @"KestrelFrontier" ])]);
    CHECK([FSGameDirectory(FSGame()) isEqualToString:@"games/crosswind-1944"]);
    CheckFlightSky(@"Falaise");
    CheckFlightSky(@"Dordogne");
    NSDictionary *campaign = FSJSON(FSURL(@"campaign", @"campaign", @"json"));
    NSArray<NSString *> *practice = JSONStrings(campaign, @"freeFlights");
    NSArray *missions = JSONArray(campaign, @"missions");
    // Six campaign chapters, eleven practice aircraft and eight extra sectors.
    CHECK(missions.count == 18 && practice.count == 19);
    const ShipDef *lightning = ShipDefNamed(@"p38j"), *messerschmitt = ShipDefNamed(@"bf109g6");
    CHECK(lightning && lightning->propellerCount == 2 && lightning->propellerBlades == 3);
    CHECK(lightning && lightning->params.gravity > 0 && lightning->shield == 0 && lightning->secondary.rounds == 0);
    CHECK(messerschmitt && messerschmitt->propellerCount == 1 && messerschmitt->propellerBlades == 3);

    NSMutableSet<NSString *> *maps = [NSMutableSet set], *clouds = [NSMutableSet set];
    NSArray<NSString *> *names = [practice arrayByAddingObjectsFromArray:[missions valueForKey:@"level"]];
    for (NSString *name in names) {
        const LevelDef *level = LevelNamed(name);
        CHECK(level && !level->environment.terrain && level->environment.terrainMap.length);
        if (!level) continue;
        if (level->environment.terrainMap.length) [maps addObject:level->environment.terrainMap];
        if ([practice containsObject:name]) {
            CHECK(!level->waveCount && !level->objectiveCount && !level->rules.succeedWhenObjectivesDone);
            CHECK(level->playerSpeed > 20 && ShipDefNamed(level->playerShip));
        }
        for (LevelCloud *cloud in level->environment.clouds) {
            CHECK(cloud.size.z > 0);
            [clouds addObject:cloud.image.lastPathComponent];
        }
    }
    CHECK(maps.count == 10 && clouds.count == 4);
    for (NSString *map in maps) CheckCrosswindTerrain(map);
    for (NSString *name in clouds) {
        NSURL *asset = FSURL(@"textures/clouds", name, @"rg8");
        CHECK(asset && [NSData dataWithContentsOfURL:asset].length == 64 * 32 * 48 * 2);
    }
    LevelDef *both = LevelCreate(@{ @"environment": @{ @"terrain": @YES, @"model": @"Dordogne" } });
    CHECK(both->problems.count > 0);
    LevelRelease(both);
    CheckCrosswindRoute(LevelNamed(@"01-weather-window"));
    FSSetGame(saved);
}

// A game-registered objective type (the escape hatch): complete once a flag is set.
@interface FlagObjective : MissionObjective @end
@implementation FlagObjective
- (void)updateIn:(id<MissionContext>)ctx dt:(float)dt {
    if ([(id<MissionEventContext>)ctx flag:self.definition[@"flag"]]) [ctx objective:self becomes:MissionObjectiveComplete];
}
@end

static NSDictionary *TestLevelJSON(void) {
    return @{
        @"navs": @[@{ @"id": @"n1", @"pos": @[@0, @0, @(-1000)] }],
        @"objectives": @[
            @{ @"id": @"go", @"type": @"reach", @"navs": @[@"n1"], @"text": @"Reach N1" },
            @{ @"id": @"guard", @"type": @"protect", @"targets": @[@"relay"], @"text": @"Keep the relay" },
            @{ @"id": @"kill", @"type": @"destroy", @"targets": @[@"raiders"], @"after": @[@"go"], @"text": @"Destroy raiders" },
            @{ @"id": @"guns", @"type": @"disable", @"targets": @[@"relay"], @"kind": @"Turret", @"optional": @YES, @"text": @"Silence turrets" },
            @{ @"id": @"signal", @"type": @"test_flag", @"flag": @"signal", @"text": @"Wait for the signal" },
        ],
        @"events": @[
            @{ @"when": @{ @"nav": @"n1" }, @"do": @[@{ @"spawn": @"raiders" }] },
            @{ @"when": @{ @"spawned": @"raiders" }, @"do": @[@{ @"radio": @{ @"from": @"Control", @"text": @"Raiders!" } }] },
            @{ @"when": @{ @"all": @[@{ @"objective": @"kill" }, @{ @"time": @1 }] }, @"do": @[@{ @"set_flag": @"signal" }] },
            @{ @"when": @{ @"destroyed": @"relay" }, @"do": @[@{ @"radio": @{ @"from": @"Control", @"text": @"Relay lost" } }] },
        ],
    };
}

// Parsed once; lives for the process like a cached level.
static const LevelDef *TestLevel(void) {
    static LevelDef *level;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ level = LevelCreate(TestLevelJSON()); });
    return level;
}

static FakeWorld *StartTestLevel(void) {
    FakeWorld *w = [FakeWorld new];
    w.navs = @{ @"n1": V3(0, 0, -1000) };
    [w.players addObject:Unit(@"player", nil, simd_make_float3(0, 0, 0))];
    FakeUnit *relay = Unit(@"relay", nil, simd_make_float3(500, 0, 0));
    relay.turrets = relay.turretsAlive = 2;
    [w.units addObject:relay];
    w.held[@"raiders"] = Unit(@"raider1", @"raiders", simd_make_float3(0, 0, -1500));
    w.runner = [[MissionRunner alloc] initWithLevel:TestLevel() world:w];
    [w.runner noteSpawned:@"relay"];
    return w;
}

// Units that come and go by themselves: a raid launched from a carrier 2 s
// after the guard dies, which comes back once when wiped out; pickets that
// leave at 5 s; and the same raid kept aboard when its carrier is lost first.
static NSDictionary *ArrivalsLevelJSON(void) {
    return @{
        @"entities": @[@{ @"id": @"carrier", @"asset": @"Corvette" }, @{ @"id": @"guard", @"asset": @"Corvette" }],
        @"waves": @[
            @{ @"id": @"raid", @"ship": @"wasp", @"count": @2, @"mothership": @"carrier",
               @"arrival": @{ @"when": @{ @"destroyed": @"guard" }, @"delay": @2 },
               @"reinforcements": @{ @"count": @1, @"delay": @1 }, @"skill": @"ace", @"formation": @"vic" },
            @{ @"id": @"pickets", @"ship": @"wasp", @"departure": @{ @"when": @{ @"time": @5 } } },
        ],
        @"objectives": @[
            @{ @"id": @"kill", @"type": @"destroy", @"targets": @[@"raid"], @"text": @"Stop the raid" },
            @{ @"id": @"pick", @"type": @"destroy", @"targets": @[@"pickets"], @"optional": @YES, @"text": @"Catch the pickets" },
        ],
    };
}

static FakeWorld *StartArrivals(const LevelDef *level) {
    FakeWorld *w = [FakeWorld new];
    [w.players addObject:Unit(@"player", nil, 0)];
    [w.units addObject:Unit(@"carrier", nil, 0)];
    [w.units addObject:Unit(@"guard", nil, 0)];
    [w.units addObject:Unit(@"picket", @"pickets", 0)];
    w.held[@"raid"] = Unit(@"raider", @"raid", 0);
    w.runner = [[MissionRunner alloc] initWithLevel:level world:w];
    for (NSString *n in @[@"carrier", @"guard", @"pickets"]) [w.runner noteSpawned:n];
    return w;
}

static FakeUnit *UnitKeyed(FakeWorld *w, NSString *key) {
    for (FakeUnit *u in w.units) if ([u.missionKey isEqualToString:key]) return u;
    return nil;
}

static void CheckArrivals(void) {
    LevelDef *level = LevelCreate(ArrivalsLevelJSON());
    const LevelWave *raid = LevelWaveNamed(level, @"raid"), *pickets = LevelWaveNamed(level, @"pickets");
    CHECK(raid->hold && raid->arrival.delay == 2 && raid->arrival.when[@"destroyed"] && [raid->mothership isEqualToString:@"carrier"]);
    CHECK(raid->reinforcements == 1 && raid->reinforcementDelay == 1);
    CHECK(raid->skill == LevelSkillAce && raid->formation == LevelFormationVic);
    CHECK(!pickets->hold && pickets->departure.when && pickets->skill == LevelSkillDefault && pickets->formation == LevelFormationScatter);
    CHECK([MissionRunner problemsWithLevel:level].count == 0);

    // Shapes, names and triggers are checked.
    LevelDef *bad = LevelCreate(@{
        @"entities": @[@{ @"id": @"e", @"asset": @"Corvette", @"departure": @{ @"delay": @3 } }],
        @"waves": @[@{ @"id": @"w", @"ship": @"wasp", @"skill": @"legend", @"formation": @"blob", @"mothership": @"nobody",
                       @"reinforcements": @3, @"arrival": @{ @"when": @{ @"eclipse": @YES } } }],
    });
    CHECK(bad->problems.count == 5 && [MissionRunner problemsWithLevel:bad].count == 6);
    LevelRelease(bad);

    // The raid arrives 2 s after the guard dies.
    FakeWorld *w = StartArrivals(level);
    Run(w, 1);
    CHECK(!UnitKeyed(w, @"raider"));
    UnitKeyed(w, @"guard").missionAlive = NO;
    Run(w, 1);
    CHECK(!UnitKeyed(w, @"raider"));
    Run(w, 1.2f);
    CHECK(UnitKeyed(w, @"raider") && [w.runner objectiveNamed:@"kill"].state == MissionObjectiveActive);
    // Wiped out, it is not yet destroyed: one more flight comes a second later.
    UnitKeyed(w, @"raider").missionAlive = NO;
    Run(w, 0.5f);
    CHECK(w.reinforced == 0 && [w.runner objectiveNamed:@"kill"].state == MissionObjectiveActive && [w.runner expecting:@"raid"]);
    Run(w, 0.75f);
    CHECK(w.reinforced == 1 && UnitKeyed(w, @"raider+") && ![w.runner expecting:@"raid"]);
    // The pickets leave at 5 s: the optional objective to catch them fails.
    Run(w, 1.5f);
    CHECK(UnitKeyed(w, @"picket").missionGone && [w.runner objectiveNamed:@"pick"].state == MissionObjectiveFailed);
    UnitKeyed(w, @"raider+").missionAlive = NO;
    Run(w, 10);
    CHECK(w.ended == 1 && w.reinforced == 1);

    // With its carrier lost first, the raid never launches.
    w = StartArrivals(level);
    UnitKeyed(w, @"carrier").missionAlive = NO;
    UnitKeyed(w, @"guard").missionAlive = NO;
    Run(w, 5);
    CHECK(!UnitKeyed(w, @"raider") && w.held[@"raid"] && ![w.runner expecting:@"raid"]);
    LevelRelease(level);
}

// attacked, scanned and disabled read what the world reports about the units
// by a name; scanned and disabled need all of them.
static void CheckUnitStateTriggers(void) {
    NSArray *alternatives = @[@"Taking fire!", @"Cover me!"];
    NSDictionary *radioEvent = @{ @"when": @{ @"time": @0 },
        @"do": @[@{ @"radio": @{ @"from": @"Lancer 2", @"text": alternatives } }] };
    CHECK([MissionEvents problemsWithEvents:@[radioEvent]].count == 0);
    CHECK(([MissionEvents problemsWithEvents:@[@{ @"when": @{ @"time": @0 },
        @"do": @[@{ @"radio": @{ @"from": @"Lancer 2", @"text": @[@"Cover me!", @7] } }] }]].count > 0));
    CHECK(([MissionEvents problemsWithEvents:@[@{ @"when": @{ @"time": @0 },
        @"do": @[@{ @"radio": @{ @"from": @"Lancer 2", @"text": @[] } }] }]].count > 0));
    LevelDef *radioLevel = LevelCreate(@{ @"events": @[radioEvent] });
    FakeWorld *radioWorld = [FakeWorld new];
    radioWorld.runner = [[MissionRunner alloc] initWithLevel:radioLevel world:radioWorld];
    Run(radioWorld, 0.1f);
    CHECK(radioWorld.radio.count == 1 && [alternatives containsObject:radioWorld.radio.firstObject]);
    Run(radioWorld, 0.1f);
    CHECK(radioWorld.radio.count == 1);
    LevelRelease(radioLevel);
    LevelDef *level = LevelCreate(@{
        @"events": @[
            @{ @"when": @{ @"attacked": @"convoy" }, @"do": @[@{ @"set_flag": @"hit" }] },
            @{ @"when": @{ @"scanned": @[@"convoy"] }, @"do": @[@{ @"set_flag": @"scanned" }] },
            @{ @"when": @{ @"disabled": @"convoy" }, @"do": @[@{ @"set_flag": @"disabled" }] },
        ],
    });
    CHECK([MissionRunner problemsWithLevel:level].count == 0);
    FakeWorld *w = [FakeWorld new];
    FakeUnit *a = Unit(@"a", @"convoy", 0), *b = Unit(@"b", @"convoy", 0);
    w.runner = [[MissionRunner alloc] initWithLevel:level world:w];
    Run(w, 0.5f);
    CHECK(![w.runner flag:@"hit"] && ![w.runner flag:@"scanned"] && ![w.runner flag:@"disabled"]);   // nobody has arrived
    [w.units addObjectsFromArray:@[a, b]];
    Run(w, 0.5f);
    CHECK(![w.runner flag:@"hit"]);
    a.missionAttacked = YES;
    Run(w, 0.1f);
    CHECK([w.runner flag:@"hit"]);       // one is enough
    [w missionMarkScanned:a]; a.missionDisabled = YES;
    Run(w, 0.1f);
    CHECK(![w.runner flag:@"scanned"] && ![w.runner flag:@"disabled"]);   // both are needed
    [w missionMarkScanned:b]; b.missionDisabled = YES;
    Run(w, 0.1f);
    CHECK([w.runner flag:@"scanned"] && [w.runner flag:@"disabled"]);
    LevelRelease(level);
}

// The captured trigger needs every unit of the name captured; the capture
// objective completes then, and fails when a target dies first.
static void CheckCapture(void) {
    LevelDef *level = LevelCreate(@{
        @"events": @[@{ @"when": @{ @"captured": @"prize" }, @"do": @[@{ @"set_flag": @"taken" }] }],
        @"objectives": @[
            @{ @"id": @"take", @"type": @"capture", @"targets": @[@"prize"], @"text": @"Capture the prize" },
            @{ @"id": @"lost", @"type": @"capture", @"targets": @[@"other"], @"text": @"Capture the other" },
        ],
    });
    CHECK([MissionRunner problemsWithLevel:level].count == 0);
    CHECK([MissionRunner problemsWithLevel:LevelCreate(@{ @"objectives": @[@{ @"id": @"x", @"type": @"capture", @"text": @"?" }] })].count == 1);
    FakeWorld *w = [FakeWorld new];
    FakeUnit *a = Unit(@"a", @"prize", 0), *b = Unit(@"b", @"prize", 0), *other = Unit(@"o", @"other", 0);
    [w.units addObjectsFromArray:@[a, b, other]];
    w.runner = [[MissionRunner alloc] initWithLevel:level world:w];
    [w.runner noteSpawned:@"prize"]; [w.runner noteSpawned:@"other"];
    Run(w, 0.5f);
    CHECK([w.runner objectiveNamed:@"take"].state == MissionObjectiveActive && ![w.runner flag:@"taken"]);
    a.missionCaptured = YES;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"take"].state == MissionObjectiveActive && ![w.runner flag:@"taken"]);   // both are needed
    b.missionCaptured = YES;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"take"].state == MissionObjectiveComplete && [w.runner flag:@"taken"]);
    other.missionAlive = NO;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"lost"].state == MissionObjectiveFailed);
    LevelRelease(level);
}

// "percent" on destroy and protect, a single craft named by callsign, and the
// level's time limit.
static void CheckQuantifiersAndTimeLimit(void) {
    LevelDef *level = LevelCreate(@{
        @"waves": @[@{ @"id": @"flight", @"ship": @"wasp", @"count": @2, @"reinforcements": @{ @"count": @1, @"delay": @1 } }],
        @"objectives": @[
            @{ @"id": @"half", @"type": @"destroy", @"targets": @[@"flight"], @"percent": @50, @"text": @"Break the flight" },
            @{ @"id": @"ace", @"type": @"destroy", @"targets": @[@"Viper"], @"text": @"Kill Viper" },
            @{ @"id": @"convoy", @"type": @"protect", @"targets": @[@"haulers"], @"percent": @50, @"text": @"Save half the convoy" },
        ],
    });
    CHECK([MissionRunner problemsWithLevel:level].count == 0);
    FakeWorld *w = [FakeWorld new];
    [w.players addObject:Unit(@"player", nil, 0)];
    FakeUnit *a = Unit(@"Viper", @"flight", 0), *b = Unit(@"Cobra", @"flight", 0);
    NSMutableArray<FakeUnit *> *haulers = [NSMutableArray array];
    for (int i = 0; i < 4; i++) [haulers addObject:Unit([NSString stringWithFormat:@"h%d", i], @"haulers", 0)];
    [w.units addObjectsFromArray:@[a, b]];
    [w.units addObjectsFromArray:haulers];
    w.runner = [[MissionRunner alloc] initWithLevel:level world:w];
    for (NSString *n in @[@"flight", @"Viper", @"haulers"]) [w.runner noteSpawned:n];
    Run(w, 0.5f);
    CHECK([w.runner objectiveNamed:@"half"].state == MissionObjectiveActive);
    // Protect: losing two of four is within half, the third is not (before the
    // mission ends in success and settles every ongoing objective).
    haulers[0].missionAlive = NO; haulers[1].missionAlive = NO;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"convoy"].state == MissionObjectiveActive);
    haulers[2].missionAlive = NO;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"convoy"].state == MissionObjectiveFailed);
    // Four ships in all, one flight still to come: two dead is half. (The failed
    // protect ends the mission, but objectives keep updating until the debrief.)
    a.missionAlive = NO;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"half"].state == MissionObjectiveActive && [w.runner objectiveNamed:@"half"].progress.length);
    CHECK([w.runner objectiveNamed:@"ace"].state == MissionObjectiveComplete);   // a callsign alone names the target
    b.missionAlive = NO;
    Run(w, 0.1f);
    CHECK([w.runner objectiveNamed:@"half"].state == MissionObjectiveComplete);
    LevelRelease(level);

    // Bad values are definition problems.
    for (id v in @[@0, @101, @"most"]) {
        LevelDef *bad = LevelCreate(@{ @"objectives": @[@{ @"id": @"x", @"type": @"destroy", @"targets": @[@"t"], @"percent": v, @"text": @"?" }],
                                       @"timeLimit": v, @"onTimeLimit": @"draw" });
        CHECK([MissionRunner problemsWithLevel:bad].count >= 2);
        LevelRelease(bad);
    }

    // The time limit: warnings at a minute and ten seconds, then the outcome.
    for (int succeeds = 0; succeeds < 2; succeeds++) {
        level = LevelCreate(@{ @"timeLimit": @90, @"onTimeLimit": succeeds ? @"success" : @"failure",
                               @"objectives": @[@{ @"id": @"hold", @"type": @"survive", @"seconds": @500, @"text": @"Hold" }] });
        CHECK(level->timeLimit == 90 && level->timeLimitSucceeds == (succeeds == 1) && [MissionRunner problemsWithLevel:level].count == 0);
        w = [FakeWorld new];
        [w.players addObject:Unit(@"player", nil, 0)];
        w.runner = [[MissionRunner alloc] initWithLevel:level world:w];
        Run(w, 25);
        CHECK(w.radio.count == 0 && !w.runner.ending);
        Run(w, 10);
        CHECK([w.radio containsObject:@"{#mission.time_minute}"] && ![w.radio containsObject:@"{#mission.time_ten}"]);
        Run(w, 50);
        CHECK([w.radio containsObject:@"{#mission.time_ten}"] && !w.runner.ending);
        Run(w, 10);
        CHECK(w.runner.ending && w.runner.success == (succeeds == 1) && w.banners.lastObject != nil);
        Run(w, 10);
        CHECK(w.ended == (succeeds ? 1 : 2));
        LevelRelease(level);
    }
}

static void CheckMissionRuntime(void) {
    [MissionObjective registerType:@"test_flag" class:FlagObjective.class];

    // Every campaign level is valid for the runtime.
    for (CampaignMission *m in CampaignMissions()) {
        NSArray *problems = [MissionRunner problemsWithLevel:m.level];
        if (problems.count) fprintf(stderr, "mission %s: %s\n", m.levelName.UTF8String, problems.description.UTF8String);
        CHECK(problems.count == 0);
    }
    // Unknown types, triggers and actions are reported.
    LevelDef *bad = LevelCreate(@{ @"objectives": @[@{ @"id": @"x", @"type": @"teleport", @"text": @"?" }],
                                   @"events": @[@{ @"when": @{ @"moon": @1 }, @"do": @[@{ @"dance": @YES }] }] });
    CHECK([MissionRunner problemsWithLevel:bad].count == 3);
    LevelRelease(bad);
    // Fields of the wrong shape are reported by the level contract itself.
    LevelDef *odd = LevelCreate(@{ @"entities": @[@{ @"id": @"e" }, @"junk"], @"waves": @[@{ @"id": @"w" }],
                                   @"fields": @[@{ @"type": @"nebula" }], @"navs": @{} });
    CHECK(odd->entityCount == 1 && odd->waveCount == 1 && odd->problems.count == 5);
    CHECK(odd->waves[0].count == 1 && odd->waves[0].spread == 80 && [odd->waves[0].order isEqualToString:@"attack"]);
    CHECK(odd->entities[0].invulnerable == -1 && odd->entities[0].hullFraction == 1 && odd->entities[0].facing.z == -1);
    CHECK(odd->torpedoes == -1 && odd->rules.failWhenPlayersDown && odd->fields[0].kind == LevelFieldUnknown);
    LevelRelease(odd);
    LevelDef *escort = LevelCreate(@{ @"waves": @[@{ @"id": @"w", @"ship": @"wasp", @"order": @"escort:layer" }],
                                      @"objectives": @[@{ @"id": @"o", @"type": @"destroy", @"targets": @"layer" }] });
    CHECK([escort->waves[0].order isEqualToString:@"escort"] && [escort->waves[0].orderTarget isEqualToString:@"layer"]);
    CHECK([escort->objectives[0].targets isEqualToArray:@[@"layer"]] && LevelWaveNamed(escort, @"w") == &escort->waves[0]);
    CHECK(escort->problems.count == 1);     // "layer" is no unit here
    LevelRelease(escort);
    // Orders: every verb, its target and the problems with a wrong one.
    NSArray *navs = @[@{ @"id": @"n1" }, @{ @"id": @"n2" }];
    NSArray *units = @[@{ @"id": @"base", @"asset": @"Corvette" }];
    LevelDef *orders = LevelCreate(@{ @"navs": navs, @"entities": units, @"waves": @[
        @{ @"id": @"a", @"ship": @"wasp", @"order": @"attack-fighters" }, @{ @"id": @"b", @"ship": @"wasp", @"order": @"attack-capitals" },
        @{ @"id": @"c", @"ship": @"wasp", @"order": @"disable:base" }, @{ @"id": @"d", @"ship": @"wasp", @"order": @"evade" },
        @{ @"id": @"e", @"ship": @"wasp", @"order": @"ignore" }, @{ @"id": @"f", @"ship": @"wasp", @"order": @"patrol:n1,n2" },
        @{ @"id": @"g", @"ship": @"wasp", @"order": @"strike:a" }, @{ @"id": @"h", @"ship": @"wasp", @"name": @"Red", @"count": @2, @"order": @"escort:Red 2" },
        @{ @"id": @"i", @"ship": @"wasp", @"order": @"board:base", @"dockSeconds": @4 },
        @{ @"id": @"j", @"ship": @"wasp", @"order": @"transit:n1,n2" } ] });
    CHECK(orders->problems.count == 0);
    CHECK(orders->waves[8].dockSeconds == 4 && orders->waves[0].dockSeconds == 10);
    CHECK([orders->waves[5].order isEqualToString:@"patrol"] && [orders->waves[5].orderTarget isEqualToString:@"n1,n2"]);
    CHECK([orders->waves[9].order isEqualToString:@"transit"] && [orders->waves[9].orderTarget isEqualToString:@"n1,n2"]);
    LevelRelease(orders);
    LevelDef *wrong = LevelCreate(@{ @"navs": navs, @"entities": units, @"waves": @[
        @{ @"id": @"a", @"ship": @"wasp", @"order": @"charge" }, @{ @"id": @"b", @"ship": @"wasp", @"order": @"disable" },
        @{ @"id": @"c", @"ship": @"wasp", @"order": @"disable:nobody" }, @{ @"id": @"d", @"ship": @"wasp", @"order": @"evade:base" },
        @{ @"id": @"e", @"ship": @"wasp", @"order": @"patrol:n1,n9" } ] });
    CHECK(wrong->problems.count == 5);
    LevelRelease(wrong);
    CHECK([MissionRunner problemsWithLevel:TestLevel()].count == 0);

    // Success: reach the nav, the held raiders arrive, destroy them, the
    // event sets the flag the game-registered objective waits for.
    FakeWorld *w = StartTestLevel();
    Run(w, 1);
    CHECK([w.nav isEqualToString:@"n1"] && w.units.count == 1);
    w.players[0].missionPosition = simd_make_float3(0, 0, -950);
    Run(w, 1);
    CHECK(w.units.count == 2 && [w.radio containsObject:@"Raiders!"]);
    CHECK([w.runner objectiveNamed:@"kill"].state == MissionObjectiveActive);
    w.units[1].missionAlive = NO;
    Run(w, 10);
    CHECK(w.ended == 1);
    CHECK([w.results[0] hasPrefix:@"+ Reach"] && [w.results[1] hasPrefix:@"+ Keep"]);   // ongoing protect completes with the mission
    CHECK([w.results[3] hasPrefix:@"- Silence"] && [w.results[3] containsString:@"{#mission.optional_suffix}"]);
    CHECK([w.banners containsObject:@"{#mission.complete}"]);

    // Failure: the protected relay is destroyed.
    w = StartTestLevel();
    Run(w, 1);
    w.units[0].missionAlive = NO;
    Run(w, 10);
    CHECK(w.ended == 2 && [w.radio containsObject:@"Relay lost"] && [w.banners containsObject:@"{#mission.failed}"]);

    // Failure: every player is down.
    w = StartTestLevel();
    w.players[0].missionAlive = NO;
    Run(w, 10);
    CHECK(w.ended == 2);

    // Failure: the only player's ship is disabled, alive but out of the fight.
    w = StartTestLevel();
    w.players[0].missionDisabled = YES;
    Run(w, 10);
    CHECK(w.ended == 2);

    CheckArrivals();
    CheckUnitStateTriggers();
    CheckCapture();
    CheckQuantifiersAndTimeLimit();

    // Tokens expand on the client.
    NSString *scanned = [L10nCatalogs()[@"en"][@"strings"][@"mission.scanned"] stringByReplacingOccurrencesOfString:@"%@" withString:@"Relay"];
    BOOL expanded = [L10nExpand(@"x {#mission.scanned\x1fRelay} y") isEqualToString:[@"x " stringByAppendingString:[scanned stringByAppendingString:@" y"]]];
    CHECK(expanded || ![L10nLocale() isEqualToString:@"en"]);
    CHECK([L10nExpand(@"plain") isEqualToString:@"plain"]);
    CHECK([L10nExpand(@"{#mission.scanned\x1f{#part.engine}}")
        isEqualToString:L10nFormat(@"mission.scanned", L10n(@"part.engine"))]);
    CHECK([L10nExpand(@"{#mission.arrived\x1f{#mission.scanned\x1fRelay}}")
        isEqualToString:L10nFormat(@"mission.arrived", L10nFormat(@"mission.scanned", @"Relay"))]);
    CHECK([L10nExpand(@"unfinished {#mission.scanned") isEqualToString:@"unfinished {#mission.scanned"]);
}

// The catalog lookups the UI relies on: English text, lists, formats, and the
// key itself when nothing has it. (tools/validate_strings.py checks the files.)
// The story front end's data: every briefing builds pages from the cast and
// rooms in story/, in the order storyDefaults lists, and a game can add a page kind.
static void CheckStory(void) {
    StoryRoom *plainBoard = [StoryRoom roomWithJSON:@{ @"board": @{ @"style": @"blackboard" } } identifier:@"plain"];
    StoryRoom *legacyBoard = [StoryRoom roomWithJSON:@{ @"board": @{} } identifier:@"legacy"];
    StoryRoom *unknownBoard = [StoryRoom roomWithJSON:@{ @"board": @{ @"style": @"future" } } identifier:@"unknown"];
    CHECK(plainBoard.hasBoard && plainBoard.boardStyle == StoryBoardStyleBlackboard);
    CHECK(legacyBoard.boardStyle == StoryBoardStyleHolographic && unknownBoard.boardStyle == StoryBoardStyleHolographic);
    // The search path: the game's folder over the engine's resources.
    CHECK(FSGames().count >= 1 && [FSGames() containsObject:FSGame()]);
    CHECK(FSURL(@"data/ships", @"wasp", @"json") && [FSURL(@"data/ships", @"wasp", @"json").path containsString:@"/games/"]);
    CHECK(FSURL(@"strings", @"en", @"json") && !FSURL(@"data/ships", @"no-such-ship", @"json"));
    NSDictionary *gameStrings = FSJSON(FSURL(@"strings", @"en", @"json"))[@"strings"];
    if (gameStrings[@"game.title"]) CHECK([L10n(@"game.title") isEqualToString:gameStrings[@"game.title"]]);   // the game's catalog wins
    CHECK([L10n(@"menu.quit") length] > 0 && ![L10n(@"menu.quit") isEqualToString:@"menu.quit"]);               // the engine's still there
    // Levels by name, and the campaign's order over them.
    CHECK(LevelNames().count >= CampaignMissions().count && CampaignMissions().count > 0);
    for (NSUInteger i = 0; i < CampaignMissions().count; i++) {
        NSString *level = CampaignLevelName(i);
        CHECK([LevelNamed(level)->name isEqualToString:level] && CampaignIndexOfLevel(level) == i);
        CHECK([CampaignMissionAt(i).title isEqualToString:L10nExpand(LevelNamed(level)->title)] &&
              CampaignMissionAt(i).level == LevelNamed(level));
    }
    CHECK(CampaignIndexOfLevel(@"no-such-level") == NSNotFound && !LevelNamed(@"no-such-level"));

    NSString *player = StoryPlayer();
    CHECK(player.length && StoryCharacterNamed(player));
    StoryDefaults *defaults = CampaignStoryDefaults();
    CHECK(StoryCharacterNamed(defaults.officer) && StoryRoomNamed(defaults.room));
    for (NSString *kind in defaults.briefingPages) CHECK([StoryBriefingPageKinds() containsObject:kind]);
    for (CampaignMission *mission in CampaignMissions()) {
        NSArray<BriefingPage *> *pages = StoryBriefingPages(mission);
        StoryRoom *room = StoryRoomNamed(mission.briefingRoom);
        CHECK(room && room.bezelCount >= 3 && room.size.x > 0 && room.size.y > 0);
        CHECK(StoryRoomNamed(mission.debriefRoom));
        BriefingPage *orders = StoryLaunchBriefing(mission, 0);
        CHECK(orders.text.length && orders.readout.count && !orders.dialogue);
        CHECK((mission == CampaignMissionAt(0)) == (mission.briefing.launchDialogue == nil));
        CHECK(pages.count > mission.briefing.dialogue.lines.count);
        CHECK(pages.firstObject.dialogue);
        NSString *officer = mission.briefing.officer ?: defaults.officer;
        CHECK([pages.lastObject.portrait isEqualToString:StoryCharacterNamed(officer).portrait]);
        for (BriefingPage *page in pages) CHECK(page.text.length && page.channel.length && page.portrait);
    }
    // The campaign's first briefing and debrief are rendered in the active locale.
    CampaignMission *first = CampaignMissionAt(0);
    CHECK([StoryLaunchBriefing(first, 0).text isEqualToString:L10n(@"campaign.01_first_watch.tactical.3.caption")]);
    BriefingPage *firstPage = StoryBriefingPages(first).firstObject;
    CHECK([firstPage.text isEqualToString:L10n(@"campaign.01_first_watch.briefing.dialogue.1")]);
    CHECK([first.briefing.steps.firstObject.caption isEqualToString:L10n(@"campaign.01_first_watch.tactical.1.caption")]);
    CHECK([first.debrief.lose isEqualToString:L10n(@"campaign.01_first_watch.debrief.lose")]);
    // A step's camera and labels: ids or [x, z] points; malformed labels are dropped.
    BriefingStep *step = [BriefingStep stepWithJSON:@{
        @"caption": @"c", @"camera": @{ @"center": @"corvette", @"span": @2500 },
        @"labels": @[ @{ @"text": @"Kill zone", @"at": @[@1200, @-3400] }, @{ @"text": @"Lost", @"at": @[@1] }, @{ @"at": @"x" } ] }];
    CHECK([step.camera.center.identifier isEqualToString:@"corvette"] && step.camera.span == 2500);
    CHECK(step.labels.count == 1 && !step.labels[0].at.identifier && step.labels[0].at.position.y == -3400);
    CHECK(![BriefingStep stepWithJSON:@{ @"caption": @"c" }].camera);
    CHECK(![BriefingStep stepWithJSON:@{ @"caption": @"c" }].timed);
    BriefingStep *timed = [BriefingStep stepWithJSON:@{ @"caption": @"c", @"seconds": @3.5 }];
    CHECK(timed.timed && timed.seconds == 3.5f);
    // Keyword marks: removed from the text, ranges count visible characters.
    NSArray<NSValue *> *marks;
    CHECK([StoryPlainText(@"Kill *Corvette Vesk* now, *fast*.", &marks) isEqualToString:@"Kill Corvette Vesk now, fast."]);
    CHECK(marks.count == 2 && NSEqualRanges(marks[0].rangeValue, NSMakeRange(5, 13)) && NSEqualRanges(marks[1].rangeValue, NSMakeRange(24, 4)));
    CHECK([StoryPlainText(@"a ** b *unclosed", &marks) isEqualToString:@"a * b *unclosed"] && marks.count == 0);
    CHECK([StoryPlainText(@"plain", NULL) isEqualToString:@"plain"]);
    // A game-registered page kind, named by a mission's own page order.
    StoryRegisterBriefingPages(@"check_weather", ^NSArray *(CampaignMission *mission, StoryLine *officer, int bonus) {
        return @[ [BriefingPage pageBy:officer text:@"Fog" channel:@"WX" step:nil readout:nil] ];
    });
    NSArray<BriefingPage *> *pages = StoryBriefingPagesOfKinds(CampaignMissionAt(0), @[ @"check_weather", @"intel" ]);
    CHECK(pages.count == 2 && [pages[0].text isEqualToString:@"Fog"] && pages[1].readout.count > 0);
    NSString *bonusLine = L10nFormat(@"invite.loadout", 4, 2);
    BOOL hasBonus = NO, zeroHasBonus = NO;
    for (BriefingPage *page in StoryBriefingPagesWithBonus(CampaignMissionAt(0), 2))
        hasBonus |= [page.readout containsObject:bonusLine];
    for (BriefingPage *page in StoryBriefingPagesWithBonus(CampaignMissionAt(2), 2))
        zeroHasBonus |= [page.readout containsObject:bonusLine];
    CHECK(hasBonus && !zeroHasBonus);
}

// A game with a base searches its own folder, then the base's, then the
// engine's; the default game is unaffected.
static void CheckGameChain(void) {
    NSString *saved = FSGame();
    CHECK([FSGames() containsObject:@"ZCheckMod"] && ![saved isEqualToString:@"ZCheckMod"]);
    CHECK([FSGameManifest(@"ZCheckMod")[@"base"] isEqualToString:saved]);
    FSSetGame(@"ZCheckMod");
    CHECK([FSGameChain() isEqualToArray:(@[ @"ZCheckMod", saved ])]);
    CHECK([FSURL(@"levels", @"check", @"json").path containsString:@"/z-check-mod/"]);           // its own
    CHECK([FSURL(@"data/ships", @"wasp", @"json").path containsString:FSGameDirectory(saved)]);               // the base's
    // A ship that names none of the durability or secondary fields flies as
    // every fighter did before ships carried their own.
    const ShipDef *plain = ShipDefNamed(@"zcheck-plain");
    CHECK(plain && plain->hull == 1 && plain->shield == 1 && NEAR(plain->shieldRegen, 0.06f, 1e-6f));
    if (plain) {
        const ShipSecondary *w = &plain->secondary;
        CHECK(w->name[0] == 0 && w->projectile[0] == 0 && w->rounds == 0 && w->range == 2500 && w->launchSpeed == 120);
        CHECK(w->acceleration == 260 && w->maxSpeed == 420 && w->turn == 3 && w->life == 9 && NEAR(w->damage, 1.2f, 1e-6f));
        CHECK(w->capitalDamage == 4 && w->fuse == 10);
    }
    // Ion fire is off, and systems 1, unless a ship says so; aiGun inherits "ion" from gun.
    CHECK(plain && !plain->gun.ion && !plain->aiGun.ion && plain->systems == 1);
    const ShipDef *ionBoat = ShipDefNamed(@"zcheck-ionboat");
    CHECK(ionBoat && ionBoat->gun.ion && ionBoat->aiGun.ion && NEAR(ionBoat->systems, 0.4f, 1e-6f));
    CHECK(ionBoat && NEAR(ionBoat->gun.damage, 0.2f, 1e-6f) && NEAR(ionBoat->aiGun.damage, 0.3f, 1e-6f));
    // Its own ship (run-unit-checks.sh writes it) states durability and a secondary.
    const ShipDef *gunship = ShipDefNamed(@"zcheck-gunship");
    CHECK(gunship && NEAR(gunship->hull, 2.5f, 1e-6f) && gunship->shield == 0 && NEAR(gunship->shieldRegen, 0.2f, 1e-6f));
    if (gunship) {
        const ShipSecondary *w = &gunship->secondary;
        CHECK(!strcmp(w->name, "MISSILE") && !strcmp(w->shortName, "MSL") && !strcmp(w->projectile, "torpedo"));
        CHECK(w->rounds == 6 && w->range == 1800 && w->maxSpeed == 600 && NEAR(w->damage, 0.8f, 1e-6f) && w->capitalDamage == 2);
        CHECK(w->life == 9 && w->fuse == 10);   // unnamed fields keep their defaults
    }
    CHECK(FSURL(@"strings", @"en", @"json") && FSURLsLayered(@"strings", @"json").count >= 2); // and the engine's
    NSArray<NSURL *> *levels = FSURLs(@"levels", @"json");
    CHECK([[levels valueForKey:@"lastPathComponent"] containsObject:@"check.json"] && levels.count > 1);
    FSSetGame(saved);
    CHECK([FSGameChain() isEqualToArray:(@[ saved ])]);
}

// Every other game in the bundle: its levels resolve on its own search path
// (its folder, then its base), every ship and capital they place is defined,
// and its campaign names only its levels.
static void CheckOtherGames(void) {
    NSString *saved = FSGame();
    for (NSString *game in FSGames()) {
        if ([game isEqualToString:saved] || [game hasPrefix:@"ZCheck"]) continue;
        // A local mode has its own rules and authored scene, not flight missions.
        if ([FSGameManifest(game)[@"mode"] isEqualToString:@"local"]) continue;
        FSSetGame(game);
        NSArray<NSURL *> *own = [NSBundle.mainBundle URLsForResourcesWithExtension:@"json"
                                                                     subdirectory:[FSGameDirectory(game) stringByAppendingPathComponent:@"levels"]];
        CHECK(own.count > 0);
        for (NSURL *url in own) {
            LevelDef *level = LevelCreate(FSJSON(url));
            CHECK(level != NULL);
            if (!level) continue;
            CHECK(!level->playerShip || ShipDefNamed(level->playerShip) != NULL);
            for (int i = 0; i < level->entityCount; i++) CHECK(CapitalDefNamed(level->entities[i].asset) != NULL);
            for (int i = 0; i < level->waveCount; i++) CHECK(ShipDefNamed(level->waves[i].ship) != NULL);
            NSArray *problems = [MissionRunner problemsWithLevel:level];
            LevelRelease(level);
            if (problems.count) fprintf(stderr, "%s/%s: %s\n", game.UTF8String, url.lastPathComponent.UTF8String,
                                        [problems componentsJoinedByString:@"; "].UTF8String);
            CHECK(problems.count == 0);
        }
        NSDictionary *campaign = FSJSON(FSURL(@"campaign", @"campaign", @"json"));
        for (NSDictionary *entry in campaign[@"missions"])
            CHECK([[own valueForKey:@"lastPathComponent"] containsObject:[entry[@"level"] stringByAppendingPathExtension:@"json"]]);
    }
    FSSetGame(saved);
}

static void CheckLocalization(void) {
    CHECK(L10nCatalogs()[@"en"] != nil && L10nCatalogs().count >= 2);
    CHECK(L10nLocale().length > 0);
    CHECK([L10n(@"no.such.key") isEqualToString:@"no.such.key"]);
    CHECK(L10nList(@"no.such.key").count == 0);
    CHECK(L10n(@"menu.quit").length > 0 && ![L10n(@"menu.quit") isEqualToString:@"menu.quit"]);
    CHECK(L10nList(@"hud.help").count > 1 && L10nList(@"menu.quit").count == 1);
    NSDictionary *en = L10nCatalogs()[@"en"][@"strings"];
    NSString *expected = [NSString stringWithFormat:en[@"hud.score"], 3, 1];
    if ([L10nLocale() isEqualToString:@"en"]) CHECK([L10nFormat(@"hud.score", 3, 1) isEqualToString:expected]);
    CHECK([expected containsString:@"3"] && [expected containsString:@"1"]);
}

static void CheckLANSettings(void) {
    LANMatchSettings settings = LANMatchSettingsDefault();
    settings.arena=@"arena"; settings.ship=@"executioner"; settings.fragLimit=25; settings.maxPilots=4;
    settings.matchSeconds=600; settings.respawnSeconds=5;
    LANLobbyInfo decoded;
    CHECK(LANLobbyDecode(LANLobbyEncode((LANLobbyInfo){.pilots=@[@"Игорь", @"Mira"], .settings=settings}), &decoded));
    CHECK(([decoded.pilots isEqual:@[@"Игорь", @"Mira"]]));
    CHECK(decoded.settings.fragLimit==25 && decoded.settings.maxPilots==4 && decoded.settings.matchSeconds==600 && decoded.settings.respawnSeconds==5);
    CHECK([decoded.settings.arena isEqual:@"arena"] && [decoded.settings.ship isEqual:@"executioner"]);
    CHECK(!LANLobbyDecode(@"[]", &decoded) && !LANLobbyDecode(@"{\"players\":[3]}", &decoded));
    CHECK(!LANMatchSettingsDecode(@"{\"kills\":\"ten\"}", &settings));
    settings=LANMatchSettingsNormalize((LANMatchSettings){.fragLimit=1000, .maxPilots=1, .matchSeconds=INFINITY, .respawnSeconds=NAN});
    CHECK(settings.fragLimit==100 && settings.maxPilots==2 && isfinite(settings.matchSeconds) && isfinite(settings.respawnSeconds));
}

static void CheckLANMatchResults(void) {
    LANMatchResult result = {
        .pilots = @[@"Юки", @"Юки", @"Mira"],
        .scores = {{8, 2}, {8, 4}, {3, 1}},
        .localIndex = 1,
    };
    LANMatchResult decoded = {0};
    CHECK(LANMatchResultDecode(LANMatchResultEncode(result), &decoded));
    CHECK([decoded.pilots isEqual:result.pilots] && decoded.localIndex == 1);
    CHECK(decoded.scores[1].kills == 8 && decoded.scores[1].deaths == 4);
    CHECK(LANMatchRank(decoded, 1) == 2 && LANMatchHasWinner(decoded));
    CHECK(LANMatchPilotPoints(decoded) == 250);
    decoded.localIndex = 0;
    CHECK(LANMatchPilotPoints(decoded) == LANMatchMaxPilotPoints);
    decoded.scores[1] = decoded.scores[0];
    CHECK(LANMatchRank(decoded, 1) == 1 && LANMatchRank(decoded, 2) == 3);
    CHECK(!LANMatchHasWinner(decoded) && LANMatchPilotPoints(decoded) == 250);
    decoded.pilots = @[@"Solo"];
    CHECK(LANMatchPilotPoints(decoded) == 0);
    result.localIndex = result.pilots.count;
    CHECK(!LANMatchResultDecode(LANMatchResultEncode(result), &decoded));
    result.localIndex = 0;
    result.scores[2].kills = 9;
    CHECK(!LANMatchResultDecode(LANMatchResultEncode(result), &decoded));
}

static NSData *ProgressFixture(NSUInteger version, BOOL started, NSUInteger unlocked, NSUInteger completed,
                               NSDictionary *missions, NSDictionary *arenas) {
    return [NSPropertyListSerialization dataWithPropertyList:@{
        @"version": @(version), @"started": @(started), @"unlocked": @(unlocked), @"completed": @(completed),
        @"missionStars": missions, @"arenaScores": arenas
    } format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}

// A tree of the screen layout language from its JSON text; nil when it breaks the language.
static ScreenTree *TreeFromText(NSString *text, NSMutableArray<NSString *> *problems) {
    id json = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    return [ScreenTree treeWithJSON:json problems:problems ?: [NSMutableArray array]];
}

static BOOL RectIs(ScreenRect r, double x, double y, double width, double height) {
    return NEAR(r.x, x, 1e-9) && NEAR(r.y, y, 1e-9) && NEAR(r.width, width, 1e-9) && NEAR(r.height, height, 1e-9);
}

static void CheckScreenTrees(void) {
    // Every screen of every game is a tree of the one language: the flight
    // games' and Arcline's files all load without a fault.
    NSUInteger trees = 0;
    for (NSString *folder in @[@"ui/screens", @"arcline-screens"]) {
        NSURL *directory = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:folder].URLByResolvingSymlinksInPath;
        for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil
                                                                         options:0 error:NULL]) {
            if (![url.pathExtension isEqualToString:@"json"]) continue;
            NSMutableArray<NSString *> *problems = [NSMutableArray array];
            ScreenTree *tree = [ScreenTree treeWithJSON:FSJSON(url) problems:problems];
            for (NSString *problem in problems) fprintf(stderr, "%s: %s\n", url.lastPathComponent.UTF8String, problem.UTF8String);
            CHECK(tree && !problems.count);
            trees++;
        }
    }
    CHECK(trees >= 22);

    // The language is closed: no private options, no misplaced or anonymous nodes.
    NSString *toolbar = @"{ \"type\": \"Toolbar\", \"title\": \"menu.options\" }";
    NSString *(^screen)(NSString *) = ^(NSString *body) {
        return [NSString stringWithFormat:@"{ \"type\": \"Screen\", \"children\": [%@, %@] }", toolbar, body];
    };
    CHECK(TreeFromText(screen(@"{ \"type\": \"View\", \"id\": \"a\" }"), nil));
    for (NSString *body in @[
        @"{ \"type\": \"View\", \"id\": \"a\", \"offset\": [4, 0] }",           // a position of its own
        @"{ \"type\": \"View\", \"id\": \"a\", \"color\": \"amber\" }",         // a colour of its own
        @"{ \"type\": \"View\", \"id\": \"a\", \"width\": 300 }",               // a width of its own
        @"{ \"type\": \"View\" }",                                              // nothing to bind
        @"{ \"type\": \"Panel\", \"id\": \"a\" }",                              // not in the language
        @"{ \"type\": \"Button\", \"action\": \"go\", \"icon\": \"next\" }",    // a button outside the toolbar
        @"{ \"type\": \"List\", \"id\": \"a\" }",                               // no data source
        @"{ \"type\": \"Grid\", \"columns\": [1], \"children\": [{ \"type\": \"View\", \"id\": \"a\" }, { \"type\": \"View\", \"id\": \"b\" }] }",
        @"{ \"type\": \"UniformGrid\", \"columns\": 2, \"children\": [{ \"type\": \"View\", \"id\": \"a\" }, { \"type\": \"View\", \"id\": \"a\" }] }",
    ]) {
        NSMutableArray<NSString *> *problems = [NSMutableArray array];
        CHECK(!TreeFromText(screen(body), problems) && problems.count);
    }
    CHECK(!TreeFromText(@"{ \"type\": \"Screen\", \"children\": [{ \"type\": \"View\", \"id\": \"a\" }] }", nil));
    CHECK(!TreeFromText(@"{ \"type\": \"Screen\", \"children\": [{ \"type\": \"Toolbar\", \"children\": ["
                         "{ \"type\": \"Button\", \"action\": \"go\", \"icon\": \"teleport\" }] }, { \"type\": \"View\", \"id\": \"a\" }] }", nil));

    // The solver: a toolbar of 56 points, the back button leading, the others at the
    // trailing end in the order written, and a body of equal cells under it.
    ScreenTree *tree = TreeFromText(@"{ \"type\": \"Screen\", \"children\": ["
        "{ \"type\": \"Toolbar\", \"title\": \"$title\", \"children\": ["
        "  { \"type\": \"Button\", \"action\": \"back\", \"title\": \"$back\", \"icon\": \"back\", \"role\": \"back\" },"
        "  { \"type\": \"Button\", \"action\": \"extra\", \"title\": \"$extra\", \"icon\": \"$extraIcon\", \"visible\": \"$hasExtra\","
        "    \"selected\": \"$extraSelected\" },"
        "  { \"type\": \"Button\", \"action\": \"go\", \"title\": \"$go\", \"icon\": \"launch\", \"role\": \"primary\", \"enabled\": \"$canGo\" } ] },"
        "{ \"type\": \"UniformGrid\", \"id\": \"grid\", \"columns\": 2, \"children\": ["
        "  { \"type\": \"View\", \"id\": \"left\" }, { \"type\": \"View\", \"id\": \"right\" } ] } ] }", nil);
    CHECK(tree.nodes.count == 8);
    CGFloat (^measure)(ScreenTreeNode *, NSString *) = ^CGFloat(ScreenTreeNode *node, NSString *text) { return text.length * 10; };
    NSDictionary *values = @{ @"title": @"TITLE", @"back": @"BACK", @"extra": @"EXTRA", @"go": @"GO", @"hasExtra": @YES,
                              @"extraIcon": @"save", @"extraSelected": @YES, @"canGo": @NO };
    ScreenTreeLayout *layout = [[ScreenTreeLayout alloc] initWithTree:tree values:values size:CGSizeMake(960, 540)
                                                                 safe:(ScreenEdges){ 0 } measure:measure];
    NSUInteger back = [layout indexOf:@"back"], extra = [layout indexOf:@"extra"], go = [layout indexOf:@"go"];
    CHECK(RectIs(layout.chrome.bar, 0, 0, 960, 56) && RectIs(layout.chrome.row, 24, 0, 912, 56));
    CHECK(RectIs(layout.chrome.body, 48, 68, 864, 456) && !layout.chrome.compact);
    CHECK(RectIs([layout frameAt:back], 24, 0, 100, 56));                       // icon 28 + gap 8 + label 40 + padding 24
    CHECK(RectIs([layout frameAt:go], 856, 0, 80, 56) && RectIs([layout frameAt:extra], 738, 0, 110, 56));
    CHECK(RectIs(layout.chrome.lane, 140, 0, 582, 56));                         // what the buttons leave the title
    CHECK(RectIs([layout frameAt:[layout indexOf:@"left"]], 48, 68, 422, 456));
    CHECK(RectIs([layout frameAt:[layout indexOf:@"right"]], 490, 68, 422, 456));
    // Bound values reach the nodes that name them.
    CHECK([[layout titleAt:go] isEqualToString:@"GO"] && ![layout enabledAt:go] && [layout enabledAt:back]);
    CHECK([layout selectedAt:extra] && ![layout selectedAt:go] && [layout iconAt:extra] == ScreenIconSave);
    CHECK([layout iconAt:go] == ScreenIconLaunch && [layout indexOf:@"absent"] == NSNotFound);

    // A hidden button takes no room, and the others close up.
    NSMutableDictionary *fewer = [values mutableCopy];
    fewer[@"hasExtra"] = @NO;
    layout = [[ScreenTreeLayout alloc] initWithTree:tree values:fewer size:CGSizeMake(960, 540) safe:(ScreenEdges){ 0 } measure:measure];
    CHECK([layout hiddenAt:extra] && RectIs([layout frameAt:extra], 0, 0, 0, 0) && RectIs(layout.chrome.lane, 140, 0, 700, 56));

    // A bar too narrow for its title gives up labels in order: plain actions,
    // then back, and the primary action last. The title is never the first to go.
    NSMutableDictionary *wide = [values mutableCopy];
    wide[@"title"] = [@"" stringByPaddingToLength:30 withString:@"M" startingAtIndex:0];
    ScreenTreeLayout *(^narrowed)(CGFloat) = ^(CGFloat width) {
        return [[ScreenTreeLayout alloc] initWithTree:tree values:wide size:CGSizeMake(width, 540) safe:(ScreenEdges){ 0 } measure:measure];
    };
    layout = narrowed(600);
    CHECK([layout collapsedAt:extra] && ![layout collapsedAt:back] && ![layout collapsedAt:go]);
    layout = narrowed(544);
    CHECK([layout collapsedAt:extra] && [layout collapsedAt:back] && ![layout collapsedAt:go]);
    CHECK([layout frameAt:back].width == ScreenToolbarIconWidth && ScreenToolbarIconWidth >= 44);
    layout = narrowed(480);
    CHECK([layout collapsedAt:go] && [layout frameAt:go].width == ScreenToolbarIconWidth);

    // The safe area moves the controls in, not the bar: its plate still reaches the edges.
    layout = [[ScreenTreeLayout alloc] initWithTree:tree values:values size:CGSizeMake(874, 402)
                                               safe:(ScreenEdges){ .top = 0, .left = 62, .bottom = 21, .right = 62 } measure:measure];
    CHECK(RectIs(layout.chrome.bar, 0, 0, 874, 56) && RectIs(layout.chrome.row, 62, 0, 750, 56) && layout.chrome.compact);
    CHECK(RectIs(layout.chrome.body, 74, 68, 726, 305));

    ScreenTree *menu = [ScreenTree named:@"menu"];
    for (NSUInteger page = 0; page < 3; page++) {
        layout = [[ScreenTreeLayout alloc] initWithTree:menu values:@{
            @"freeFlightMenu": @YES, @"previousPage": @(page > 0), @"nextPage": @(page < 2)
        } size:CGSizeMake(874, 402) safe:(ScreenEdges){ .left = 62, .bottom = 21, .right = 62 } measure:measure];
        NSUInteger previous = [layout indexOf:@"previous-page"], next = [layout indexOf:@"next-page"];
        CHECK(previous != NSNotFound && next != NSNotFound);
        CHECK([layout hiddenAt:previous] == (page == 0) && [layout hiddenAt:next] == (page == 2));
    }

    // A Grid shares its row by its columns' weights; a readable node is a centred
    // column; scrolling content on a short screen runs to the bottom edge.
    ScreenTree *weighted = TreeFromText(screen(@"{ \"type\": \"Grid\", \"columns\": [1, 2], \"children\": ["
        "{ \"type\": \"View\", \"id\": \"a\" }, { \"type\": \"View\", \"id\": \"b\", \"visible\": \"$b\" } ] }"), nil);
    layout = [[ScreenTreeLayout alloc] initWithTree:weighted values:@{ @"b": @YES } size:CGSizeMake(960, 540) safe:(ScreenEdges){ 0 } measure:nil];
    CHECK(RectIs([layout frameAt:[layout indexOf:@"a"]], 48, 68, 844.0 / 3, 456));
    CHECK(RectIs([layout frameAt:[layout indexOf:@"b"]], 48 + 844.0 / 3 + 20, 68, 844.0 * 2 / 3, 456));
    layout = [[ScreenTreeLayout alloc] initWithTree:weighted values:@{} size:CGSizeMake(960, 540) safe:(ScreenEdges){ 0 } measure:nil];
    CHECK(RectIs([layout frameAt:[layout indexOf:@"a"]], 48, 68, 864, 456));    // alone, a column has the row
    ScreenTree *column = TreeFromText(screen(@"{ \"type\": \"View\", \"id\": \"a\", \"width\": \"readable\", \"scrolls\": true }"), nil);
    layout = [[ScreenTreeLayout alloc] initWithTree:column values:nil size:CGSizeMake(1200, 700) safe:(ScreenEdges){ 0 } measure:nil];
    CHECK(RectIs([layout frameAt:[layout indexOf:@"a"]], 220, 68, 760, 616));
    layout = [[ScreenTreeLayout alloc] initWithTree:column values:nil size:CGSizeMake(874, 402)
                                               safe:(ScreenEdges){ .bottom = 21 } measure:nil];
    CHECK(RectIs([layout frameAt:[layout indexOf:@"a"]], 57, 68, 760, 334));

    ScreenTree *fullWidth = [ScreenTree named:@"hangar"];
    layout = [[ScreenTreeLayout alloc] initWithTree:fullWidth values:nil size:CGSizeMake(960, 540)
                                               safe:(ScreenEdges){ 0 } measure:nil];
    CHECK(RectIs([layout frameAt:[layout indexOf:@"showroom"]], 10, 68, 940, 456));
    layout = [[ScreenTreeLayout alloc] initWithTree:fullWidth values:nil size:CGSizeMake(874, 402)
                                               safe:(ScreenEdges){ .left = 44, .right = 20, .bottom = 21 } measure:nil];
    CHECK(RectIs([layout frameAt:[layout indexOf:@"showroom"]], 54, 68, 766, 305));

    // The measurements the references ask for: targets a finger can hit, text that reads at a distance.
    CHECK(ScreenToolbarHeight >= 44 && ScreenToolbarButtonSize >= 15 && ScreenToolbarKickerSize >= 12);
    ScreenRect focus = ScreenToolbarFocusFrame((ScreenRect){ 20, 10, 160, ScreenToolbarHeight });
    CHECK(RectIs(focus, 17, 16, 166, 44));
    CHECK(ScreenToolbarFocusRadius(focus, 10) == 13);
    CHECK(ScreenToolbarFocusRadius(ScreenToolbarFocusFrame((ScreenRect){ 0, 0, 12, 56 }), 10) == 9);
}

static void CheckScreenModels(void) {
    // The pause menu is its datasource: the same template shows either flight.
    MenuModel *local = PauseMenuModel(NO, NO, @"SOUND: FULL"), *remote = PauseMenuModel(YES, NO, @"SOUND: FULL");
    CHECK(local.choices.count == 5 && remote.choices.count == 5);
    CHECK([local.title isEqualToString:L10n(@"pause.title")] && [remote.title isEqualToString:L10n(@"pause.title_online")]);
    CHECK([local indexOfChoice:@"camera"] == NSNotFound && [remote indexOfChoice:@"camera"] == NSNotFound);
    NSUInteger sound = [local indexOfChoice:@"sound"], restart = [remote indexOfChoice:@"restart"];
    CHECK(sound == 2 && [local.choices[sound].title isEqualToString:@"SOUND: FULL"]);
    CHECK([local indexOfChoice:@"absent"] == NSNotFound);
    CHECK([local choiceToActivateAt:restart] && ![remote choiceToActivateAt:restart] && ![local choiceToActivateAt:5]);
    CHECK([[remote choiceToActivateAt:4].title isEqualToString:L10n(@"pause.leave")]);
    CHECK([local indexByMoving:-1 from:0] == 4 && [local indexByMoving:1 from:4] == 0 && [local indexByMoving:1 from:2] == 3);
    CHECK([[[MenuModel alloc] initWithTitle:nil hint:nil choices:nil] indexByMoving:1 from:0] == 0);

    // A Menu's buttons take one column while they fit, then two, and only then shrink,
    // never below a finger's reach.
    ScreenRowGrid tall = ScreenMenuFit(6, 900, 500);
    CHECK(tall.columns == 1 && tall.rows == 6 && tall.rowHeight == 56 && tall.width == 356 && tall.height == 366);
    ScreenRowGrid low = ScreenMenuFit(6, 900, 250);
    CHECK(low.columns == 2 && low.rows == 3 && low.rowHeight == 56 && low.width == 552 && low.height == 180);
    ScreenRowGrid narrow = ScreenMenuFit(6, 300, 250);
    CHECK(narrow.columns == 2 && narrow.columnWidth == 147 && narrow.width == 300);
    ScreenRowGrid cramped = ScreenMenuFit(6, 900, 160);
    CHECK(cramped.columns == 2 && cramped.rowHeight == 49 + 1.0 / 3 && NEAR(cramped.height, 160, 1e-9));
    CHECK(ScreenMenuFit(6, 900, 10).rowHeight == ScreenMenuMinimumRowHeight && ScreenMenuMinimumRowHeight >= 44);
    CHECK(ScreenMenuFit(0, 900, 500).height == 0);
    CHECK(ScreenMenuFit(1, 900, 10).columns == 1);
    // The grid is centred in its frame; cells fill a column from the top.
    ScreenRect frame = { 100, 200, 652, 240 };
    ScreenRect top = ScreenRowCell(low, frame, 0), third = ScreenRowCell(low, frame, 2), fourth = ScreenRowCell(low, frame, 3);
    CHECK(top.x == 150 && top.y == 230 && top.width == 273 && top.height == 56);
    CHECK(third.x == 150 && third.y == 354 && fourth.x == 429 && fourth.y == 230);

    // The main menu's campaign row follows progress; only a desktop offers Quit.
    MenuModel *fresh = MainMenuModel((MainMenuFacts){ .canQuit = YES });
    CHECK(fresh.choices.count == 6 && [fresh.choices.lastObject.identifier isEqualToString:@"quit"]);
    CHECK([fresh.choices[0].title isEqualToString:L10n(@"menu.campaign_start")] && !fresh.choices[0].detail);
    CHECK([fresh.title isEqualToString:L10n(@"menu.unit")]);
    CHECK([fresh indexOfChoice:@"gamecenter"] == NSNotFound);
    MenuModel *practiceMenu = FreeFlightMenuModel(@[ @"free-se5a", @"free-fokker-d7" ], @[ @"S.E.5a", @"Fokker D.VII" ]);
    CHECK(practiceMenu.choices.count == 3 && [practiceMenu.choices[1].identifier isEqualToString:@"free-fokker-d7"]);
    CHECK([MainMenuModel((MainMenuFacts){ .freeFlight = YES }).choices.lastObject.identifier isEqualToString:@"free-flight"]);
    MenuModel *multiplayer = MainMenuModel((MainMenuFacts){ .gameCenterMultiplayer = YES });
    CHECK([multiplayer choiceToActivateAt:[multiplayer indexOfChoice:@"gamecenter"]]);
    CHECK([multiplayer.choices[[multiplayer indexOfChoice:@"lan"]].title isEqualToString:L10n(@"menu.local_network")]);
    MenuModel *withHangar = MainMenuModel((MainMenuFacts){ .gameCenterMultiplayer = YES, .hangar = YES });
    CHECK(withHangar.choices.count == 7 && [withHangar choiceToActivateAt:[withHangar indexOfChoice:@"hangar"]]);
    MenuModel *resumed = MainMenuModel((MainMenuFacts){ .mission = 2, .missionTitle = @"Convoy", .started = YES, .score = 450 });
    CHECK(resumed.choices.count == 5 && [resumed indexOfChoice:@"quit"] == NSNotFound);
    CHECK([resumed.choices[0].title isEqualToString:L10n(@"menu.campaign_continue")]);
    CHECK([resumed.choices[0].detail isEqualToString:L10nFormat(@"menu.mission_line", 3ul, @"CONVOY")]);
    CHECK([resumed.choices[[resumed indexOfChoice:@"leaderboards"]].detail isEqualToString:L10nFormat(@"score.total", 450ul)]);
    CHECK([MainMenuModel((MainMenuFacts){ .started = YES, .completed = YES }).choices[0].title
           isEqualToString:L10n(@"menu.campaign_replay")]);

    // The browser's highlight passes through "create" between the ends of the list.
    BrowserSelection create = { .create = YES }, first = { .index = 0 }, last = { .index = 2 };
    CHECK(BrowserSelectionMove(create, 3, 1).index == 0 && !BrowserSelectionMove(create, 3, 1).create);
    CHECK(BrowserSelectionMove(create, 3, -1).index == 2 && !BrowserSelectionMove(create, 3, -1).create);
    CHECK(BrowserSelectionMove(first, 3, -1).create && BrowserSelectionMove(last, 3, 1).create);
    CHECK(BrowserSelectionMove(first, 3, 1).index == 1 && BrowserSelectionMove(first, 0, 1).create);
    CHECK(ListFirstVisible(0, 4) == 0 && ListFirstVisible(3, 4) == 0 && ListFirstVisible(6, 4) == 3);
    CHECK(ListFirstVisible(NSNotFound, 4) == 0 && ListFirstVisible(5, 0) == 0);

    ListModel *searching = ServerListModel(@[], create, nil), *denied = ServerListModel(nil, create, @"No network");
    CHECK(!searching.entries.count && [searching.message isEqualToString:L10n(@"browser.searching")] && !searching.heading);
    CHECK([denied.message isEqualToString:@"No network"] && denied.selected == NSNotFound);
    ListEntry *idle = ServerEntry(@"Wren", 1, 8, nil, nil), *lobby = ServerEntry(@"Tobin", 2, 4, @"Outpost", @"RULES");
    CHECK([idle.title isEqualToString:L10nFormat(@"browser.row", @"", @"Wren", 1, 8)]);
    CHECK([idle.detail isEqualToString:L10n(@"browser.in_menus")]);
    CHECK([lobby.detail isEqualToString:L10nFormat(@"browser.row_detail", @"Outpost", @"RULES")]);
    ListModel *found = ServerListModel(@[idle, lobby], (BrowserSelection){ .index = 1 }, @"Joining");
    CHECK(found.entries.count == 2 && found.selected == 1 && [found.heading isEqualToString:@"Joining"] && !found.message);
    CHECK(ServerListModel(@[idle, lobby], create, nil).selected == NSNotFound);

    // A lobby waits until its host has someone to fly against.
    LANMatchSettings match = LANMatchSettingsDefault();
    ListModel *alone = LobbyModel(@[@"Wren"], YES, match), *ready = LobbyModel(@[@"Wren", @"Tobin"], YES, match);
    ListModel *guest = LobbyModel(@[@"Wren", @"Tobin"], NO, match);
    CHECK([alone.message isEqualToString:L10n(@"browser.waiting")] && !ready.message);
    CHECK([guest.message isEqualToString:L10n(@"browser.guest_waiting")]);
    CHECK(ready.entries.count == 2 && ready.selected == 0 && [ready.entries[1].title isEqualToString:@"Tobin"]);
    CHECK([ready.heading hasSuffix:LANMatchSummary(match)]);
    CHECK(LobbyModel(@[], NO, match).selected == NSNotFound);

    // Setup rows step through fixed choices and wrap; an arena's odd default joins the ladder.
    match.maxPilots = 4; match.fragLimit = 50; match.matchSeconds = 180; match.respawnSeconds = 4;
    NSArray<SettingRow *> *setup = LANSetupRows(match);
    CHECK(setup.count == 6 && [setup[2].value isEqualToString:@"4"] && [setup[3].value isEqualToString:@"50"]);
    CHECK([setup[4].value isEqualToString:L10nFormat(@"browser.minutes", 3)] && setup[1].enabled);
    CHECK(LANMatchSettingsStep(match, 2, 1).maxPilots == 6 && LANMatchSettingsStep(match, 2, -1).maxPilots == 2);
    CHECK(LANMatchSettingsStep(match, 3, 1).fragLimit == 5 && LANMatchSettingsStep(match, 3, -1).fragLimit == 30);
    CHECK(LANMatchSettingsStep(match, 4, -1).matchSeconds == 1200 && LANMatchSettingsStep(match, 4, 1).matchSeconds == 300);
    CHECK(LANMatchSettingsStep(match, 5, 1).respawnSeconds == 5 && LANMatchSettingsStep(match, 5, -1).respawnSeconds == 3);
    match.ship = @"";
    NSString *firstShip = LANMatchSettingsStep(match, 1, 1).ship, *lastShip = LANMatchSettingsStep(match, 1, -1).ship;
    CHECK(firstShip.length && [firstShip isEqualToString:ShipDefNames().firstObject]);
    CHECK([lastShip isEqualToString:ShipDefNames().lastObject]);
    match.ship = lastShip;
    CHECK(LANMatchSettingsStep(match, 1, 1).ship.length == 0);
    LANMatchSettings arena = LANMatchSettingsStep(match, 0, 1);
    CHECK(!arena.arena.length || LevelNamed(arena.arena)->rules.deathmatch);

    // Mission select: locked missions keep their titles to themselves and cannot be briefed.
    NSArray<NSArray<NSString *> *> *friends = @[@[@"Wren"], @[@"Tobin", @"Ash", @"Pike", @"Halcyon", @"Juno"]];
    MissionListModel *missions = MissionListModelMake(@[@"First Watch", @"Convoy", @"Quiet Engine"], @[@3, @0], 2, 1, friends);
    CHECK(missions.rows.count == 3 && missions.selected == 1 && [missions.action isEqualToString:L10n(@"missions.briefing")]);
    CHECK([missions.rows[0].number isEqualToString:@"01"] && [missions.rows[0].title isEqualToString:@"FIRST WATCH"]);
    CHECK(missions.rows[0].stars == 3 && [missions.rows[0].status isEqualToString:L10n(@"missions.completed")]);
    CHECK(missions.rows[1].open && [missions.rows[1].status isEqualToString:L10n(@"missions.ready")]);
    CHECK(!missions.rows[2].open && [missions.rows[2].title isEqualToString:L10n(@"missions.classified")]);
    CHECK([missions.rows[2].status isEqualToString:L10n(@"missions.locked")] && missions.rows[2].stars == 0);
    // Friends: the first few names, a count of the rest, and nothing where nobody is.
    CHECK([missions.rows[0].friends isEqualToString:@"Wren"] && !missions.rows[2].friends);
    CHECK([missions.rows[1].friends isEqualToString:@"Tobin, Ash, Pike +2"]);
    CHECK(!MissionListModelMake(@[@"A"], @[], 1, 0, @[@[]]).rows[0].friends && !MissionListModelMake(@[@"A"], @[], 1, 0, nil).rows[0].friends);
    CHECK(!MissionListModelMake(@[@"A", @"B"], @[], 1, 1, nil).action && MissionListModelMake(@[@"A", @"B"], @[], 1, 9, nil).selected == 1);
    CHECK(!MissionListModelMake(@[], @[], 3, 0, nil).action);
    CHECK(ListStep(8, 0, -1) == 0 && ListStep(8, 0, 1) == 1 && ListStep(8, 7, 1) == 7 && ListStep(8, 20, -1) == 6 && ListStep(0, 3, 1) == 0);

    // A pilot's place in the campaign survives the trip through a leaderboard entry's context.
    for (NSUInteger i = 0; i < CampaignMissions().count; i++)
        CHECK(CampaignIndexOfTag(CampaignLevelTag(CampaignLevelName(i))) == i);
    CHECK(CampaignIndexOfTag(0) == NSNotFound && CampaignIndexOfTag(CampaignLevelTag(@"no such level")) == NSNotFound);
    CHECK(CampaignLevelTag(@"") == 0 && CampaignLevelTag(@"a") == 0xaf63dc4c8601ec8cull);

    CGRect port = CGRectMake(0, 100, 300, 400);
    CHECK(ScrollDeltaRevealing(CGRectMake(0, 200, 100, 100), port, 0) == 0);
    CHECK(ScrollDeltaRevealing(CGRectMake(0, 20, 100, 100), port, 0) == 80);
    CHECK(ScrollDeltaRevealing(CGRectMake(0, 20, 100, 100), port, 80) == 0);
    CHECK(ScrollDeltaRevealing(CGRectMake(0, 450, 100, 100), port, 60) == -110);

    // The briefing monitor: a schematic outranks a readout, and neither means the map.
    MonitorFacts page = { .mission = 2, .page = 0, .pageCount = 7, .titled = YES, .missionTitle = @"Convoy",
                          .location = @"Halden Gate", .stardate = @"41.2", .channel = @"OBJECTIVES" };
    MonitorModel *mapPage = BriefingMonitorModel(page);
    CHECK([mapPage.title isEqualToString:L10nFormat(@"briefing.title", 3ul, @"CONVOY")]);
    CHECK([mapPage.location isEqualToString:L10nFormat(@"briefing.location", @"Halden Gate", @"41.2")]);
    CHECK([mapPage.counter isEqualToString:@"01 / 07"] && [mapPage.channel isEqualToString:@"OBJECTIVES"]);
    CHECK(!mapPage.schematic && !mapPage.readout && !mapPage.legend);
    page.titled = NO; page.readout = @[@"Escort", @"Return"]; page.page = 6;
    MonitorModel *listPage = BriefingMonitorModel(page);
    CHECK(!listPage.title && [listPage.readout isEqualToString:@"›  Escort\n›  Return"] && [listPage.counter isEqualToString:@"07 / 07"]);
    page.schematicAsset = @"corvette"; page.subsystem = @"Unlisted";
    MonitorModel *partPage = BriefingMonitorModel(page);
    CHECK([partPage.schematic isEqualToString:@"schematics/corvette-Unlisted"]);
    CHECK([partPage.legend isEqualToString:L10nFormat(@"briefing.target", @"UNLISTED")]);
    page.subsystem = nil;
    CHECK(!BriefingMonitorModel(page).schematic);

    // A debrief shows what the result earned; a failure shows no rating or score.
    NSArray<ObjectiveReadout *> *results = MissionResultReadouts(@[@"+ Escort", @"x Optional"]);
    ReportModel *won = DebriefReport((DebriefFacts){ .success = YES, .stars = 2, .total = 340, .earned = 40,
                                                     .summary = @"Home safe.", .results = results });
    CHECK(won.blocks.count == 5 && won.blocks[0].kind == ReportHeadline && won.blocks[0].tone == ReportTonePlain);
    CHECK([won.blocks[0].text isEqualToString:L10n(@"debrief.complete")]);
    CHECK(won.blocks[1].kind == ReportRating && won.blocks[1].stars == 2);
    CHECK(won.blocks[2].kind == ReportScore && won.blocks[2].total == 340 && won.blocks[2].earned == 40);
    CHECK(won.blocks[3].kind == ReportText && [won.blocks[3].text isEqualToString:@"Home safe."]);
    CHECK(won.blocks[4].kind == ReportChecklist && won.blocks[4].items.count == 2);
    CHECK([won.blocks[4].text isEqualToString:L10n(@"debrief.objectives")]);
    ReportModel *lost = DebriefReport((DebriefFacts){ .success = NO, .stars = 3, .total = 340, .summary = @"Lost." });
    CHECK(lost.blocks.count == 2 && lost.blocks[0].tone == ReportToneDanger);
    ReportModel *invite = DebriefReport((DebriefFacts){ .inviteRetry = YES });
    CHECK(invite.blocks.count == 2 &&
          [invite.blocks[1].text isEqualToString:L10nFormat(@"invite.retry_note", InviteRetryTorpedoes)]);
    CHECK(![lost firstBlockOfKind:ReportRating] && ![lost firstBlockOfKind:ReportScore] && ![lost firstBlockOfKind:ReportChecklist]);
    CHECK([ReportBlock rating:7].stars == 3);

    ReportModel *end = CampaignEndReport(7, 12, 900);
    CHECK(end.blocks.count == 4 && end.blocks[0].tone == ReportToneEmphasis);
    CHECK([end firstBlockOfKind:ReportScore].total == 900 && [end firstBlockOfKind:ReportScore].earned == 0);

    // The scoreboard keeps the server's order and marks the local pilot's row.
    LANMatchResult standings = { .pilots = @[@"Bo", @"Ada", @"Cy"], .scores = { {9, 2}, {5, 1}, {5, 1} }, .localIndex = 0 };
    ReportModel *won1 = MatchReport(standings, 500, 120);
    CHECK([won1.blocks[0].text isEqualToString:L10n(@"match.win")]);
    ReportBlock *table = [won1 firstBlockOfKind:ReportTable];
    CHECK(table.header.count == 4 && table.rows.count == 3 && table.highlightedRow == 0);
    CHECK([table.rows[0] isEqualToArray:(@[@"1", @"Bo", @"9", @"2"])]);
    CHECK([table.rows[1][0] isEqualToString:@"2"] && [table.rows[2][0] isEqualToString:@"2"]);
    CHECK([won1 firstBlockOfKind:ReportScore].earned == 120);
    standings.localIndex = 2;
    CHECK([MatchReport(standings, 0, 0).blocks[0].text isEqualToString:L10nFormat(@"match.place", 2ul)]);
    LANMatchResult solo = { .pilots = @[@"Ada"], .scores = { {3, 0} } };
    CHECK([MatchReport(solo, 0, 0).blocks[0].text isEqualToString:L10n(@"browser.results")]);
    CHECK([ReportBlock table:@[] rows:@[] highlighted:0].highlightedRow == NSNotFound);
}

static void CheckRating(void) {
    RatingRecord fresh = {0};
    CHECK(!RatingDue(fresh, RatingFirstMission - 1, 0) && RatingDue(fresh, RatingFirstMission, 0));
    RatingRecord asked = {.asks = 1, .mission = RatingFirstMission, .day = 100};
    CHECK(!RatingDue(asked, RatingFirstMission + RatingMissionGap, 100 + RatingDayGap - 1));
    CHECK(!RatingDue(asked, RatingFirstMission + RatingMissionGap - 1, 100 + RatingDayGap));
    CHECK(RatingDue(asked, RatingFirstMission + RatingMissionGap, 100 + RatingDayGap));
    asked.asks = RatingAsks;
    CHECK(!RatingDue(asked, 1000, 100000));
}

static void CheckProgressSaves(void) {
    NSArray<ObjectiveReadout *> *flight = FlightObjectiveReadouts(@"{#debrief.objectives}\nEscort\nOptional\nMissing state", @"123");
    CHECK(flight.count == 4);
    CHECK(flight[0].status == ObjectiveComplete && [flight[0].text isEqualToString:L10n(@"debrief.objectives")]);
    CHECK(flight[1].status == ObjectiveFailed && flight[2].status == ObjectiveOpen && flight[3].status == ObjectiveOpen);
    NSArray<ObjectiveReadout *> *debrief = MissionResultReadouts(@[@"+ {#debrief.objectives}", @"x Escort", @"- Optional"]);
    CHECK(debrief.count == 3);
    for (NSUInteger i = 0; i < debrief.count; i++)
        CHECK(debrief[i].status == flight[i].status && [debrief[i].text isEqualToString:flight[i].text]);
    CHECK(ProgressResultStars(debrief) == 1);
    CHECK(ProgressResultStars(MissionResultReadouts(@[@"+ One", @"+ Two", @"+ Three", @"- Four"])) == 2);
    CHECK(ProgressResultStars(MissionResultReadouts(@[@"+ One"])) == 3);

    ProgressSave *phone = [ProgressSave fromData:ProgressFixture(1, YES, 4, 0,
        @{@"first-watch": @3, @"convoy": @1}, @{@"outpost": @150})];
    ProgressSave *mac = [ProgressSave fromData:ProgressFixture(1, NO, 3, 2,
        @{@"first-watch": @2, @"convoy": @3, @"next-chapter": @2},
        @{@"outpost": @100, @"asteroids": @300})];
    ProgressSave *merged = [phone merging:mac];
    CHECK(merged.started && merged.unlocked == 4 && merged.completed == 2);
    CHECK(([merged.missionStars isEqual:@{@"first-watch": @3, @"convoy": @3, @"next-chapter": @2}]));
    CHECK(([merged.arenaScores isEqual:@{@"outpost": @150, @"asteroids": @300}]));
    CHECK([merged isEqual:[mac merging:phone]]);
    CHECK([merged isEqual:[merged merging:phone]] && [merged isEqual:[merged merging:mac]]);
    CHECK([merged isEqual:[ProgressSave fromData:merged.encodedData]]);
    CHECK([merged isEqual:[[ProgressSave empty] merging:merged]]);
    CHECK(![ProgressSave fromData:ProgressFixture(2, YES, 4, 0, @{}, @{})]);
    CHECK(![ProgressSave fromData:[@"invalid" dataUsingEncoding:NSUTF8StringEncoding]]);
    ProgressSave *invalidRatings = [ProgressSave fromData:ProgressFixture(1, NO, 1, 0,
        @{@"mission": @4, @"fractional": @2.5}, @{@"arena": @301, @"negative": @(-10)})];
    CHECK(invalidRatings && !invalidRatings.missionStars.count && !invalidRatings.arenaScores.count);

    // Seed the old defaults in a volatile domain so the migration does not
    // Achievements follow from the record alone: missions finished, missions at three stars and the best match.
    CHECK(CampaignAchievements().count == 12);
    NSMutableSet<NSString *> *achievementIDs = [NSMutableSet set];
    for (AchievementProgress *none in ProgressAchievements([ProgressSave empty])) {
        CHECK(none.percent == 0 && [none.identifier hasPrefix:@"com.corepunch.spacefight."]);
        [achievementIDs addObject:none.identifier];
    }
    CHECK(achievementIDs.count == 12);
    NSMutableDictionary<NSString *, NSNumber *> *earned = [NSMutableDictionary dictionary];
    ProgressSave *pilot = [ProgressSave fromData:ProgressFixture(1, YES, 3, 0,
        @{CampaignLevelName(0): @3, CampaignLevelName(1): @1, @"retired-level": @3}, @{@"field": @250, @"rocks": @100})];
    for (AchievementProgress *progress in ProgressAchievements(pilot)) earned[progress.identifier] = @(progress.percent);
    CHECK(earned[@"com.corepunch.spacefight.first_sortie"].doubleValue == 100 && earned[@"com.corepunch.spacefight.chapter_1"].doubleValue == 40);
    CHECK(earned[@"com.corepunch.spacefight.campaign"].doubleValue == 10 && earned[@"com.corepunch.spacefight.perfect_1"].doubleValue == 100);
    CHECK(earned[@"com.corepunch.spacefight.perfect_5"].doubleValue == 20 && earned[@"com.corepunch.spacefight.first_kill"].doubleValue == 100);
    CHECK(earned[@"com.corepunch.spacefight.match_ace"].doubleValue == 100 && earned[@"com.corepunch.spacefight.match_flawless"].doubleValue < 100);

    // change anyone's campaign save when the headless checks run locally.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *previous = [defaults volatileDomainForName:NSArgumentDomain];
    NSMutableDictionary *legacy = [previous mutableCopy] ?: [NSMutableDictionary dictionary];
    [legacy addEntriesFromDictionary:@{
        @"SFPilotProgress": [NSData data],
        @"SFCampaignStarted": @YES,
        @"SFMissionsUnlocked": @3,
        @"SFCampaignCompletedCount": @0,
        @"SFLegacyStarsCount": @2,
        @"SFMissionStars": @{@"0": @3},
        @"SFArenaScores": @{@"field": @200},
    }];
    [defaults setVolatileDomain:legacy forName:NSArgumentDomain];
    ProgressSave *migrated = ProgressSnapshot();
    [defaults setVolatileDomain:previous forName:NSArgumentDomain];
    CHECK(migrated.started && migrated.unlocked == 3 && !migrated.completed);
    CHECK(migrated.missionStars[CampaignLevelName(0)].unsignedIntegerValue == 3);
    CHECK(migrated.missionStars[CampaignLevelName(1)].unsignedIntegerValue == 1);
    CHECK(migrated.arenaScores[@"field"].unsignedIntegerValue == 200);
}

static void CheckInputButtonEdges(void) {
    InputButtonEdges held = 0, pending = 0;
    InputRecordButton(InputButtonEdgeA, YES, YES, &held, &pending);
    InputRecordButton(InputButtonEdgeA, NO, YES, &held, &pending);
    InputRecordButton(InputButtonEdgeX, YES, YES, &held, &pending);
    CHECK(pending == (InputButtonEdgeA | InputButtonEdgeX) && held == InputButtonEdgeX);
    pending = 0;
    InputRecordButton(InputButtonEdgeX, YES, YES, &held, &pending);
    InputRecordButton(InputButtonEdgeY, YES, NO, &held, &pending);
    InputRecordButton(InputButtonEdgeY, YES, YES, &held, &pending);
    CHECK(pending == 0);
    InputRecordButton(InputButtonEdgeX, NO, YES, &held, &pending);
    InputRecordButton(InputButtonEdgeX, YES, YES, &held, &pending);
    CHECK(pending == InputButtonEdgeX);
}

int main(void) {
    @autoreleasepool {
        // The bare test executable has no FSDefaultGame in its Info.plist.
        FSSetGame(@"KestrelFrontier");
        CheckInputButtonEdges();
        CheckHUDInterpreter();
        CHECK(FlightShadowVolumesPass());
        CheckStoreReceipt();
        CheckProgressSaves();
        CheckShop();
        CheckHangarShelfModel();
        CheckShipMove();
        CheckHullTrace();
        CheckPluginSelection();
        CheckWorldLoader();
        CheckWorldRenderer();
        CheckPipeEffects();
        CheckAtmosphericFlight();
        CheckShipWeapons();
        CheckAimAssist();
        CheckTransportFragments();
        CheckTransportReliability();
        CheckEntityDeltas();
        CheckPlayerState();
        CheckEventsAndCommands();
        CheckLANSettings();
        CheckLANMatchResults();
        CheckScreenModels();
        CheckScreenTrees();
        CheckRating();
        CheckConsole();
        CheckCampaign();
        CheckKestrelFreeFlights();
        CheckDefinitions();
        CheckLocalization();
        CheckStory();
        CheckGameChain();
        CheckOtherGames();
        CheckMissionRuntime();
        CheckCrosswind1944();
        if (failures) {
            fprintf(stderr, "%d check(s) failed\n", failures);
            return 1;
        }
        printf("PASS: flight model, wire format, console, campaign, definition data, localization, mission runtime and story data\n");
    }
    return 0;
}
