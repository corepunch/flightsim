#import "CitySolid.h"
#import <CommonCrypto/CommonDigest.h>

@interface LCFixture ()
@property(nonatomic) LCFixtureKind kind;
@property(nonatomic) int8_t lamp, treeModel, seatFinish, containerVariant;
@property(nonatomic) BOOL backrest;
@property(nonatomic, copy, nullable) NSString *decorationName,*transitLabel;
@property(nonatomic) simd_float3 position;
@property(nonatomic) simd_float2 canopy;
@property(nonatomic) float yaw, scale;
@end
@implementation LCFixture
@end



typedef NS_ENUM(uint8_t, RailStyle) { RailDeck, RailBeam, RailConcrete, RailBridge };
typedef struct { simd_float3 a,b; RailStyle style; } Rail;
typedef NS_ENUM(uint8_t, RoadLayer) { LegacyBridge, RoadCut, RoadTunnel, RoadViaduct, RoadSuspension };
enum { TunnelClearanceTenths = 53 };
typedef struct { simd_float2 center,right; float level,rise,widthScale; uint8_t open; BOOL pier,landing; } Station;
typedef struct { Station start,end; float width,distance,extent; int lanes,slot; RoadLayer layer; BOOL first,last; } Bridge;

@interface LCCityBlock : NSObject
// 32-bit indices into the survey's collision solids table. A footprint can
// cover several cells, so storing a pointer in each cell needlessly doubles
// the per-cell index bandwidth and retains one object reference per overlap.
@property(nonatomic, nullable) NSMutableData *solids;
@property(nonatomic, nullable) NSMutableData *fixtures; // uint32_t indices into _allFixtures
// Only populated cells own backing. Unoccupied layers return zero length
// without allocating on a collision query.
@property(nonatomic, nullable) NSMutableData *decks, *rails, *underways;
@property(nonatomic) NSMutableArray<LCRailWalkway *> *walkways;
@property(nonatomic) NSMutableArray<LCLocalZebraCrossing *> *localZebras;
@end
@implementation LCCityBlock
@end

typedef struct {
    simd_float2 low,high;
    float bottom,top;
    LCSolidSlice slice;
    LCRailWalkway *__unsafe_unretained walkway;
} LCCollisionSolid;

static NSData *CityRead(NSURL *directory, NSString *name, NSError **error) {
    return [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:name]
                                options:NSDataReadingMappedIfSafe error:error];
}
static LCCitySolid *Solid(LCSolidPointStore *store,const simd_float2 *points,NSUInteger count,NSData *ends,float bottom,float top) {
    if(ends&&(!ends.length||ends.length%sizeof(NSUInteger)))return nil;
    return [[LCCitySolid alloc] initWithStore:store points:points count:count
                                       ends:ends?ends.bytes:&count loopCount:ends?ends.length/sizeof(NSUInteger):1
                                     bottom:bottom top:top];
}
static float Projection(simd_float2 p, simd_float2 a, simd_float2 b, float minimum) {
    simd_float2 d = b-a;
    return simd_clamp(simd_dot(p-a,d)/fmaxf(simd_length_squared(d),minimum),0,1);
}
static BOOL IsPier(LCFixtureKind kind) {
    return kind == LCFixtureLaunchPier || kind == LCFixtureLinerPier;
}

// Full footprints of both baked levels, measured in the kit's local X/Z
// plane. A parasol's canopy is overhead; only its mast obstructs travel.
static simd_float2 FixtureHalf(LCFixture *fixture) {
    static const simd_float2 reaches[] = {
        {0.13,0.13},{0.29,0.29},{0.94,0.32},{0.29,0.223},{0.13,0.13},{0.36,0.32},
        {0.25,0.25},{0.06,0.06},{0.13,0.13},{0.35,0.28},{0.25,0.25},{0.10,0.10},{0,0},
        {.11,.11},{.33,.98},{.33,.98},{.96,.83},{.385,.21},{.11,.11},{.412,.205},{.92,.304},{.278,.278},
        {1.6,11},{2,14.5},
    };
    if (fixture.kind == LCFixtureContainer) return (simd_float2){1.22f,fixture.containerVariant>=4 ? 6.095f : 3.03f};
    if (fixture.kind == LCFixtureGantry) return (simd_float2){6.5f,3.5f};
    if (fixture.kind == LCFixtureBush) {
        // Actual union of the near/far Scener bush visual envelopes. The
        // same variant half-box is used by city.landscape.foliage_outline.
        static const simd_float2 bushHalf[]={{.65f,.65f},{.75f,.75f},{.65f,.62f}};
        return bushHalf[fixture.treeModel]*fixture.scale;
    }
    return fixture.kind == LCFixtureShelter ? (simd_float2){fixture.canopy.x/2,0.06f} : reaches[fixture.kind]*fixture.scale;
}
static simd_float3 FixtureWorld(LCFixture *fixture,float x,float y,float z) {
    float c = cosf(fixture.yaw), s = sinf(fixture.yaw), scale = fixture.scale;
    return fixture.position+scale*(simd_float3){x*c+z*s,y,z*c-x*s};
}
static BOOL FixtureBlocks(LCFixture *fixture, simd_float2 p, float radius, float altitude, float level) {
    if (IsPier(fixture.kind) || fixture.kind==LCFixtureGantry) return NO; // Structural volumes use their own indexes.
    simd_float2 half = FixtureHalf(fixture);
    if (fixture.kind>=LCFixtureParasol && isfinite(altitude)) {
        static const float tops[] = {2.49,.584,.87,.75,1.6,.62,.346,.46,.74};
        float relative = altitude-fixture.position.y, scale = fixture.scale;
        static const float bushHeight[]={.74f,.64f,.89f};
        float top = fixture.kind==LCFixtureBush ? bushHeight[fixture.treeModel] :
            fixture.kind==LCFixtureContainer ? 2.59f : tops[fixture.kind-LCFixtureParasol];
        if (relative-radius>top*scale || relative+radius<-(fixture.kind==LCFixtureBush ? .05f : .035f)*scale) return NO;
        if (fixture.kind==LCFixtureParasol && relative+radius>=1.86f*scale)
            half = (simd_float2){1.66,1.66}*scale;
    } else if (fabsf(fixture.position.y-level)>=2) return NO;
    simd_float2 delta = p-LCXZ(fixture.position);
    float c = cosf(fixture.yaw), s = sinf(fixture.yaw);
    simd_float2 local = {simd_dot(delta,(simd_float2){c,-s}),simd_dot(delta,(simd_float2){s,c})};
    return simd_length(simd_max((simd_float2){0},simd_abs(local)-half)) <= radius;
}
static float RailRadius(Rail rail) { return rail.style == RailConcrete ? 0.24f : 0.14f; }
static simd_int2 CollisionCell(simd_float2 point) {
    return (simd_int2){floorf(point.x/50),floorf(point.y/50)};
}
static NSNumber *CollisionKey(int x, int z) {
    return @(((uint64_t)(uint32_t)x<<32)|(uint32_t)z);
}
static float ReadMetres(LCCityReader *r) {
    float x = LCCityFloat(r);
    if (!(fabsf(x)<10000)) r->failed = YES;
    return x;
}
static simd_float2 ReadPosition(LCCityReader *r) {
    float x = ReadMetres(r), z = ReadMetres(r);
    return (simd_float2){x,z};
}
static Station ReadStation(LCCityReader *r,BOOL layered) {
    Station station;
    station.center = ReadPosition(r);
    station.level = ReadMetres(r);
    station.right = ReadPosition(r);
    station.rise = ReadMetres(r);
    station.widthScale = layered ? ReadMetres(r) : 1;
    uint8_t flags=LCCityByte(r); station.pier=(flags&1)!=0; station.open=layered ? flags&6 : 0; station.landing=layered && (flags&8)!=0;
    if (!(fabsf(simd_length(station.right)-1)<0.01f) || station.rise<0 || station.widthScale<=0 || station.widthScale>1.001f) r->failed = YES;
    return station;
}
static simd_float3 StationPoint(Station station, float offset) {
    simd_float2 p = station.center+station.right*(offset*station.widthScale);
    return (simd_float3){p.x,station.level,p.y};
}
static void TunnelFixtures(Bridge bridge,void (^add)(simd_float3,simd_float3,simd_float3)) {
    int first=(int)ceilf(bridge.distance/18.f), last=(int)ceilf((bridge.distance+bridge.extent)/18.f)-1;
    for (int i=first;i<=last;++i) {
        float t=simd_clamp((i*18.f-bridge.distance)/bridge.extent,0,1);
        simd_float3 a={bridge.start.center.x,bridge.start.level,bridge.start.center.y},
                    b={bridge.end.center.x,bridge.end.level,bridge.end.center.y};
        simd_float3 center=simd_mix(a,b,t)+(simd_float3){0,TunnelClearanceTenths*.1f-.06f,0};
        simd_float3 right=simd_normalize((simd_float3){bridge.start.right.x+bridge.end.right.x,0,bridge.start.right.y+bridge.end.right.y});
        add(center,simd_normalize(b-a),right);
    }
}
static simd_float3 GroundStation(LCCityReader *r, LCTerrainPlan *terrain) {
    simd_float2 p = ReadPosition(r);
    if (!LCInside(p,terrain.low,terrain.high)) r->failed = YES;
    if (r->failed) return (simd_float3){0};
    return (simd_float3){p.x,[terrain relief:p],p.y};
}
static void AddSegmentBarrier(NSMutableSet *result, simd_float2 p, float radius,
                              simd_float2 a, simd_float2 b, float thickness) {
    simd_float2 edge = b-a;
    float size = simd_length(edge);
    if (size <= 0.001f) return;
    float t = Projection(p,a,b,0);
    if (simd_distance(a+edge*t,p) < radius+thickness) {
        HBarrier barrier = {(a+b)*0.5f,{size/2,thickness},atan2f(-edge.y,edge.x)};
        [result addObject:HBarrierValue(barrier)];
    }
}

@interface LCSignalWire : NSObject
@property(nonatomic) simd_float3 a,b;
@property(nonatomic) NSArray<LCRoadFace *> *heads;
@end
@implementation LCSignalWire
@end

typedef struct { simd_float2 along; LCFacadeRect pane; simd_float3 point; float time; } WindowHit;

@interface LCCityMap (WalkingContact)
- (BOOL)blocks:(simd_float2)p radius:(float)radius altitude:(float)altitude travelHeight:(NSNumber *)height onWalkway:(LCRailWalkway *)walkway;
@end

@interface LCLocalZebraApproach ()
@property(nonatomic) NSInteger flow,stopSegment;
@property(nonatomic) float stopOffset,sight;
@property(nonatomic) simd_float2 stopPoint,normal;
@end
@implementation LCLocalZebraApproach
@end
@interface LCLocalZebraCrossing ()
@property(nonatomic) NSInteger walk;
@property(nonatomic) BOOL ground;
@property(nonatomic) simd_float2 first,last,direction,normal;
@property(nonatomic) float length,deckMin,deckMax,paintHalfWidth,level;
@property(nonatomic,copy) NSArray<NSArray<NSValue *> *> *curbApproaches;
@property(nonatomic,copy) NSArray<LCLocalZebraApproach *> *approaches;
@end
@implementation LCLocalZebraCrossing
@end

static BOOL ZebraNumber(id value,float *out) {
    if(![value isKindOfClass:NSNumber.class])return NO;
    float x=[value floatValue];if(!isfinite(x))return NO;
    *out=x;return YES;
}
static BOOL ZebraIndex(id value,NSInteger count,NSInteger *out) {
    float x;if(!ZebraNumber(value,&x)||x<0||x>=count||floorf(x)!=x)return NO;
    *out=(NSInteger)x;return YES;
}
static BOOL ZebraPoint(id value,simd_float2 *out) {
    float x,z;
    if(![value isKindOfClass:NSArray.class]||[value count]!=2||
       !ZebraNumber(value[0],&x)||!ZebraNumber(value[1],&z))return NO;
    *out=(simd_float2){x,z};return YES;
}

// Cooked packages are immutable for the lifetime of a live survey. Include
// resolved source, ordered root search and file version metadata so another
// map, a replacement package, or an alternate layout cannot silently reuse
// the previous survey. Reading a second client's identity must not decode its
// terrain/route packets again or retain a second copy of the large layout.
static NSURL *SurveyResolvedURL(NSURL *url) {
    return url.URLByResolvingSymlinksInPath.URLByStandardizingPath;
}
static NSArray *SurveyFileVersion(NSURL *directory,NSString *name) {
    NSURL *url=SurveyResolvedURL([directory URLByAppendingPathComponent:name]);
    NSDictionary *attributes=[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL];
    return @[url,attributes[NSFileSystemNumber] ?: NSNull.null,attributes[NSFileSystemFileNumber] ?: NSNull.null,
        attributes[NSFileModificationDate] ?: NSNull.null,attributes[NSFileSize] ?: NSNull.null];
}
static NSArray *SurveyIdentity(NSURL *directory,NSArray<NSURL *> *roots,NSData *layout) {
    if(!directory.isFileURL || !layout || layout.length>UINT32_MAX)return nil;
    NSMutableArray *resolvedRoots=[NSMutableArray arrayWithCapacity:roots.count];
    for(NSURL *root in roots){if(!root.isFileURL)return nil;[resolvedRoots addObject:SurveyResolvedURL(root)];}
    unsigned char sha[CC_SHA256_DIGEST_LENGTH];CC_SHA256(layout.bytes,(CC_LONG)layout.length,sha);
    NSURL *resolved=SurveyResolvedURL(directory);
    NSMutableArray *identity=[NSMutableArray arrayWithArray:@[resolved,resolvedRoots.copy,[NSData dataWithBytes:sha length:sizeof(sha)]]];
    // Map and LCCityRoutes packet reads; the three root manifests supply
    // physical fixture/deck volumes. Update this identity with new inputs.
    for(NSString *name in @[@"terrain.plan",@"buildings.plan",@"routes.json",@"activity.json",@"traffic.bin",@"buildings.bin",@"world.bin",@"elevated-rail.json"])
        [identity addObject:SurveyFileVersion(resolved,name)];
    for(NSURL *root in resolvedRoots)
        for(NSString *name in @[@"waterfront/decks.json",@"waterfront/port-collision.json",@"street-props/decorations.json"])
            [identity addObject:SurveyFileVersion(root,name)];
    return identity.copy;
}

@interface LCCityMap ()
- (void)indexCollisionSolid:(LCCollisionSolid)record identifier:(uint32_t)identifier;
- (LCCollisionSolid)collisionSolid:(uint32_t)identifier;
- (NSArray<LCCitySolid *> *)compatibilitySolidViews;
@end

@implementation LCCityMap {
    // Only the immutable survey owner is registered weakly. Each live client
    // retains it, while clock, glass damage and hits are its own instance data.
    LCCityMap *_surveyOwner;
    NSArray *_surveyIdentity;
    NSMutableDictionary<NSNumber *, NSMutableDictionary<NSData *, NSMutableSet<NSValue *> *> *> *_damage;
    NSMutableData *_hits;
    LCSolidPointStore *_solidStore;
    NSMutableData *_solidRecords,*_infrastructureRecords;
    NSArray<LCCitySolid *> *_buildingViews,*_railSupportViews;
    NSUInteger _railSupportStart,_railSupportCount;
    NSMutableArray<LCFixture *> *_allFixtures;
    NSDictionary<NSNumber *,NSDictionary *> *_decorationCatalog;
    LCTerrainPlan *_terrain;
    LCCityRoutes *_routes;
    HCityClock _clock;
    NSMutableDictionary<NSNumber *, LCCityBlock *> *_cells;
    NSMutableDictionary<NSNumber *, NSMutableData *> *_bridges, *_roadside, *_utilities;
    NSMutableData *_suspensions,*_tunnelLamps;
    NSMutableDictionary<NSNumber *,NSMutableArray<LCWayfinding *> *> *_wayfinding;
    NSMutableDictionary<NSNumber *,NSMutableData *> *_wayfindingPaint;
    NSArray<LCLocalZebraCrossing *> *_localYieldCrossings;
    NSMutableDictionary<NSNumber *, NSMutableArray<LCSignalWire *> *> *_wires;
    NSMutableDictionary<NSNumber *, NSMutableArray<LCFixture *> *> *_fixtures;
}
+ (instancetype)open:(NSURL *)directory roots:(NSArray<NSURL *> *)roots layout:(NSData *)layout error:(NSError **)error {
    static NSHashTable<LCCityMap *> *surveys;
    layout=[layout copy];roots=[roots copy];
    NSArray *identity=SurveyIdentity(directory,roots,layout);
    if(!identity){LCCityCorrupt(error);return nil;}
    @synchronized (LCCityMap.class) {
        if(!surveys)surveys=[NSHashTable weakObjectsHashTable];
        LCCityMap *packaged=nil;
        @autoreleasepool {
            for(LCCityMap *candidate in surveys.allObjects) {
                if(candidate.class==self && [candidate->_surveyIdentity isEqual:identity]) {packaged=candidate;break;}
            }
        }
        if (!packaged) {
            // Validate each distinct layout before publishing an owner. No
            // parse needed for the identical bytes already validated above.
            NSError *failure=nil;
            @autoreleasepool {
                NSDictionary *survey = [NSJSONSerialization JSONObjectWithData:layout options:0 error:&failure];
                if (survey) {
                    if (![survey isKindOfClass:NSDictionary.class] ||
                        (survey[@"garages"] && survey[@"garages"] != NSNull.null && ![survey[@"garages"] isKindOfClass:NSArray.class])) {
                        LCCityCorrupt(&failure);
                    } else {
                        packaged = [[self alloc] initWithDirectory:directory roots:roots
                                                            garages:survey[@"garages"] == NSNull.null ? nil : survey[@"garages"]
                                                         wayfinding:survey[@"transportWayfinding"] error:&failure];
                        if(packaged && ![identity isEqual:SurveyIdentity(directory,roots,layout)]) {
                            packaged=nil;LCCityCorrupt(&failure); // source changed during decode
                        }
                    }
                }
                if(!packaged && !failure)LCCityCorrupt(&failure);
            }
            if(!packaged){if(error)*error=failure;return nil;}
            packaged->_surveyIdentity=identity;
            [surveys addObject:packaged];
        }
        LCCityMap *map = [self new];
        map->_surveyOwner=packaged;
        map->_directory = [directory copy];
        map->_roots = [roots copy];
        map->_clock = HCityClockForRoots(roots);
        map->_garages = packaged->_garages;
        map->_terrain = packaged->_terrain;
        map->_routes = packaged->_routes;
        map->_architecture = packaged->_architecture;
        map->_traffic = packaged->_traffic;
        map->_elevatedRail = packaged->_elevatedRail;
        map->_cells = packaged->_cells;
        map->_bridges = packaged->_bridges;
        map->_roadside = packaged->_roadside;
        map->_fixtures = packaged->_fixtures;
        map->_wires = packaged->_wires;
        map->_utilities = packaged->_utilities;
        map->_suspensions = packaged->_suspensions;
        map->_tunnelLamps = packaged->_tunnelLamps;
        map->_wayfinding = packaged->_wayfinding;
        map->_wayfindingPaint = packaged->_wayfindingPaint;
        map->_localYieldCrossings=packaged->_localYieldCrossings;
        map->_allFixtures = packaged->_allFixtures;
        map->_solidStore = packaged->_solidStore;
        map->_solidRecords = packaged->_solidRecords;
        map->_infrastructureRecords = packaged->_infrastructureRecords;
        map->_buildingViews = packaged->_buildingViews;
        map->_railSupportViews = packaged->_railSupportViews;
        map->_railSupportStart = packaged->_railSupportStart;
        map->_railSupportCount = packaged->_railSupportCount;
        return map;
    }
}

- (instancetype)initWithDirectory:(NSURL *)directory roots:(NSArray<NSURL *> *)roots garages:(NSArray *)garages
                       wayfinding:(id)wayfinding error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _directory = [directory copy];
    _roots = [roots copy];
    _clock = HCityClockForRoots(roots);
    NSMutableArray<LCGarage *> *bays = [NSMutableArray arrayWithCapacity:garages.count];
    for (NSDictionary *record in garages) {
        if (![record isKindOfClass:NSDictionary.class]) { LCCityCorrupt(error); return nil; }
        LCGarage *bay = [[LCGarage alloc] initWithDictionary:record];
        if (!bay) { LCCityCorrupt(error); return nil; }
        [bays addObject:bay];
    }
    _garages = [bays copy];
    NSData *terrain = CityRead(directory,@"terrain.plan",error);
    if (!terrain || !(_terrain = [[LCTerrainPlan alloc] initWithData:terrain error:error])) return nil;
    NSData *plans = CityRead(directory,@"buildings.plan",error);
    if (!plans || !(_architecture = [[LCRegionalPlans alloc] initWithData:plans error:error])) return nil;
    LCTerrainPlan *wallTerrain = _terrain;
    _architecture.siteGround = ^float(simd_float2 point) { return [wallTerrain bed:point]; };
    if (!simd_equal(_terrain.low,_architecture.low)) { LCCityCorrupt(error); return nil; }
    // The JSON reader expands routes into temporary boxed coordinates.
    // Release them before allocating the collision and fixture stores.
    NSError *failure=nil;
    @autoreleasepool {
        _routes = [[LCCityRoutes alloc] initWithDirectory:directory limit:self.high error:&failure];
    }
    if (!_routes) { if(error)*error=failure; return nil; }
    NSData *traffic = CityRead(directory,@"traffic.bin",error);
    if (!traffic || !(_traffic = [[LCTrafficRules alloc] initWithData:traffic error:error])) return nil;
    _cells = [NSMutableDictionary dictionary];
    _bridges = [NSMutableDictionary dictionary];
    _roadside = [NSMutableDictionary dictionary];
    _fixtures = [NSMutableDictionary dictionary];
    _wires = [NSMutableDictionary dictionary];
    _utilities = [NSMutableDictionary dictionary];
    _suspensions = [NSMutableData data];
    _tunnelLamps = [NSMutableData data];
    _wayfinding = [NSMutableDictionary dictionary];
    _wayfindingPaint = [NSMutableDictionary dictionary];
    _solidStore = [LCSolidPointStore new];
    _solidRecords = [NSMutableData data];
    _infrastructureRecords = [NSMutableData data];
    _allFixtures = [NSMutableArray array];
    BOOL valid;
    @autoreleasepool {
        NSData *solids=CityRead(directory,@"buildings.bin",&failure);
        valid=solids && [self loadSolids:solids];
    }
    if (!valid) { if (failure && error) *error=failure; else LCCityCorrupt(error); return nil; }
    @autoreleasepool {
        NSData *world=CityRead(directory,@"world.bin",&failure);
        valid=world && [self loadWorld:world];
    }
    if (!valid) { if (failure && error) *error=failure; else LCCityCorrupt(error); return nil; }
    if (![self loadWayfinding:wayfinding]) { LCCityCorrupt(error); return nil; }
    if (![self loadLocalYieldCrossings:wayfinding]) { LCCityCorrupt(error); return nil; }
    if(![self bindTransitFixtures]){LCCityCorrupt(error);return nil;}
    NSUInteger beforeRail = _solidRecords.length/sizeof(LCCollisionSolid);
    if (![self loadElevatedRail:error]) return nil;
    _railSupportStart=beforeRail;
    _railSupportCount=_solidRecords.length/sizeof(LCCollisionSolid)-beforeRail;
    // The survey footprints stop at the upper wall. Keep the low projections
    // separate so a sidewalk collision never extends to the roof.
    for (NSInteger key = 0; key < LCSurveyGridCount(self.grid); key++) @autoreleasepool {
        NSArray *plans = [_architecture plansForKey:key error:error];
        if (!plans) return nil;
        for (LCRegionalBuilding *plan in plans) for (LCBuildingWall *wall in plan.walls) {
            LCStreetVolumes(plan,wall,^(const simd_float2 *corners,float bottom,float top) {
                [self indexSolid:Solid(_solidStore,corners,4,nil,bottom,top)];
            });
        }
    }
    if(![_solidStore seal]){LCCityCorrupt(error);return nil;}
    return self;
}

- (LCCityBlock *)block:(int)x z:(int)z create:(BOOL)create {
    NSNumber *key = CollisionKey(x,z);
    LCCityBlock *block = _cells[key];
    if (!block && create) _cells[key] = block = [LCCityBlock new];
    return block;
}
- (void)indexFrom:(simd_float2)low to:(simd_float2)high add:(void (^)(LCCityBlock *))add {
    simd_int2 a = CollisionCell(low), b = CollisionCell(high);
    for (int x = a.x; x <= b.x; ++x)
        for (int z = a.y; z <= b.y; ++z) add([self block:x z:z create:YES]);
}
- (void)indexSolid:(LCCitySolid *)solid {
    if (!solid || _solidRecords.length/sizeof(LCCollisionSolid)>=UINT32_C(0x80000000)) return;
    uint32_t identifier=(uint32_t)(_solidRecords.length/sizeof(LCCollisionSolid));
    LCCollisionSolid record={solid.low,solid.high,solid.bottom,solid.top,solid.slice,solid.walkway};
    [_solidRecords appendBytes:&record length:sizeof(record)];
    [self indexCollisionSolid:record identifier:identifier];
}
- (void)indexCollisionSolid:(LCCollisionSolid)record identifier:(uint32_t)identifier {
    [self indexFrom:record.low to:record.high add:^(LCCityBlock *block) {
        if (!block.solids) block.solids=[NSMutableData data];
        [block.solids appendBytes:&identifier length:sizeof(identifier)];
    }];
}
- (LCCollisionSolid)collisionSolid:(uint32_t)identifier {
    const LCCollisionSolid *records=(identifier&UINT32_C(0x80000000))?_infrastructureRecords.bytes:_solidRecords.bytes;
    return records[identifier&UINT32_C(0x7fffffff)];
}
- (void)indexRail:(Rail)rail {
    float reach = RailRadius(rail);
    simd_float2 a = LCXZ(rail.a), b = LCXZ(rail.b);
    [self indexFrom:simd_min(a,b)-reach to:simd_max(a,b)+reach add:^(LCCityBlock *block) {
        if (!block.rails) block.rails = [NSMutableData data];
        [block.rails appendBytes:&rail length:sizeof(rail)];
    }];
}
- (void)indexDeck:(LCCityTriangle)triangle {
    simd_float2 a = LCXZ(triangle.a), b = LCXZ(triangle.b), c = LCXZ(triangle.c);
    [self indexFrom:simd_min(a,simd_min(b,c)) to:simd_max(a,simd_max(b,c)) add:^(LCCityBlock *block) {
        if (!block.decks) block.decks = [NSMutableData data];
        [block.decks appendBytes:&triangle length:sizeof(triangle)];
    }];
}
- (NSNumber *)keyAt:(simd_float2)point {
    simd_int2 cell = [_terrain cell:point];
    return @(LCSurveyGridKey(self.grid,cell.x,cell.y));
}

- (BOOL)loadSolids:(NSData *)data {
    LCCityReader r = LCCityRead(data);
    if (LCCityWord(&r) != 0x32444c42) return NO;
    uint32_t count = LCCityWord(&r);
    if (!count || count >= 100000) return NO;
    // Reuse two parser scratch buffers. The survey store copies validated
    // ranges synchronously; it never retains an individual polygon packet.
    NSMutableData *points=[NSMutableData data],*ends=[NSMutableData data];
    for (uint32_t i = 0; i < count; ++i) @autoreleasepool {
        float bottom = LCCityFloat(&r), top = LCCityFloat(&r);
        int loops = LCCityShort(&r);
        if (!loops || !isfinite(bottom) || !isfinite(top) || top <= bottom) return NO;
        [points setLength:0];[ends setLength:0];
        for (int loop = 0; loop < loops; ++loop) {
            int n = LCCityShort(&r);
            if (n < 3 || (NSUInteger)n > (r.length-r.offset)/sizeof(simd_float2)) return NO;
            for (int j = 0; j < n; ++j) {
                simd_float2 point = LCCityPoint(&r);
                if (!LCInside(point,self.low,self.high)) return NO;
                [points appendBytes:&point length:sizeof(point)];
            }
            NSUInteger end = points.length/sizeof(simd_float2);
            [ends appendBytes:&end length:sizeof(end)];
        }
        [self indexSolid:Solid(_solidStore,points.bytes,points.length/sizeof(simd_float2),ends,bottom,top)];
    }
    return !r.failed && r.offset==r.length;
}
// Infrastructure solids are collision-only, not building facade records.
- (void)indexInfrastructure:(LCCitySolid *)solid {
    if(!solid||_infrastructureRecords.length/sizeof(LCCollisionSolid)>=UINT32_C(0x80000000))return;
    uint32_t identifier=UINT32_C(0x80000000)|(uint32_t)(_infrastructureRecords.length/sizeof(LCCollisionSolid));
    LCCollisionSolid record={solid.low,solid.high,solid.bottom,solid.top,solid.slice,solid.walkway};
    [_infrastructureRecords appendBytes:&record length:sizeof(record)];
    [self indexCollisionSolid:record identifier:identifier];
}
- (BOOL)loadWayfinding:(id)value {
    if (!value) return YES;
    if (![value isKindOfClass:NSDictionary.class]) return NO;
    NSArray *boards=value[@"boards"],*markings=value[@"markings"];
    if (![boards isKindOfClass:NSArray.class] || ![markings isKindOfClass:NSArray.class] || boards.count>128 || markings.count>256) return NO;
    for (id row in boards) {
        LCWayfinding *board=[LCWayfinding read:row];if(!board)return NO;
        simd_float2 center=LCXZ(board.center),right={-board.travel.y,board.travel.x};
        NSNumber *floor=[self deck:center];
        if (!floor || fabsf(floor.floatValue-board.center.y)>.05f) return NO;
        for (NSUInteger i=0;i<board.bases.count;i++) {
            simd_float2 post=center+right*board.offset*(board.bases.count==2 && !i ? -1.f:1.f);
            float base=board.bases[i].floatValue,bed=[self bed:post];NSNumber *deck=[self deck:post];
            if (!LCInside(post,self.low,self.high) || (fabsf(base-bed)>.4f && (!deck || fabsf(deck.floatValue-base)>.05f)))return NO;
        }
        __block BOOL clear=YES;
        [board solids:^(LCTransportSolid s) {
            simd_float2 a=s.along*s.halfAlong,b=s.right*s.halfAcross,c=s.center;
            simd_float2 points[]={c-a-b,c+a-b,c+a+b,c-a+b};
            for(int j=0;j<4;j++) if(!LCInside(points[j],self.low,self.high))clear=NO;
            // Low supports and side plates never occupy a travel lane; a
            // gantry's solid plates and beam are above the actual clearance.
            if (s.bottom<board.center.y+5.8f && fabsf(simd_dot(c-center,right))-s.halfAcross<board.width/2-1.f)clear=NO;
            if (clear)[self indexInfrastructure:Solid(_solidStore,points,4,nil,s.bottom,s.top)];
        }];
        if(!clear)return NO;
        NSNumber *key=[self keyAt:center];if(!_wayfinding[key])_wayfinding[key]=[NSMutableArray array];
        [_wayfinding[key] addObject:board];
    }
    for(id row in markings){
        NSData *data=LCWayfindingPaintRead(row);if(!data)return NO;
        const LCCityTriangle *faces=data.bytes;
        for(NSUInteger i=0;i<data.length/sizeof(*faces);i++){
            LCCityTriangle f=faces[i];
            for(int j=0;j<3;j++){
                simd_float3 p=(simd_float3[]){f.a,f.b,f.c}[j];simd_float2 xz=LCXZ(p);
                NSNumber *floor=[self deck:xz];if(!floor || fabsf(p.y-floor.floatValue-.021f)>.035f)return NO;
            }
            NSNumber *key=[self keyAt:LCXZ(f.a+f.b+f.c)/3];
            if(!_wayfindingPaint[key])_wayfindingPaint[key]=[NSMutableData data];
            [_wayfindingPaint[key] appendBytes:&f length:sizeof(f)];
        }
    }
    return YES;
}
- (void)indexUnderway:(LCCityTriangle)t {
    simd_float2 a=LCXZ(t.a), b=LCXZ(t.b), c=LCXZ(t.c);
    [self indexFrom:simd_min(a,simd_min(b,c)) to:simd_max(a,simd_max(b,c)) add:^(LCCityBlock *block) {
        if (!block.underways) block.underways = [NSMutableData data];
        [block.underways appendBytes:&t length:sizeof(t)];
    }];
}
- (BOOL)readBridge:(LCCityReader *)r rails:(NSMutableData *)rails layered:(BOOL)layered {
    int count = LCCityShort(r);
    float width = ReadMetres(r);
    int lanes = LCCityByte(r), slot = LCCityByte(r);
    RoadLayer layer=layered ? LCCityByte(r) : LegacyBridge;
    if (count < 2 || width <= 0 || width > 20 || lanes < 1 || lanes > 6 ||
        !(slot==1 || slot==11 || slot==35 || slot==36 || slot==37) || layer>RoadSuspension) return NO;
    Station a = ReadStation(r,layered), start=a;
    float distance = 0;
    for (int i = 1; i < count; ++i) {
        Station b = ReadStation(r,layered);
        float extent = simd_distance(a.center,b.center);
        if (r->failed || extent <= 0 || (layered && (extent>5.02f || fabsf(b.level-a.level)>extent*.135f ||
            !LCInside(a.center,self.low,self.high) || !LCInside(b.center,self.low,self.high)))) return NO;
        Bridge span = {a,b,width,distance,extent,lanes,slot,layer,i==1,i==count-1};
        NSNumber *key = [self keyAt:a.center];
        NSMutableData *spans = _bridges[key];
        if (!spans) _bridges[key] = spans = [NSMutableData data];
        [spans appendBytes:&span length:sizeof(span)];
        float half = width/2;
        simd_float3 l = StationPoint(a,-half), p = StationPoint(a,half);
        simd_float3 q = StationPoint(b,half), s = StationPoint(b,-half);
        LCCityTriangle ta={l,p,q}, tb={l,q,s};
        [self indexDeck:ta]; [self indexDeck:tb];
        BOOL landing=layer==RoadViaduct && a.landing;
        if (layer==RoadCut || layer==RoadTunnel || landing) {
            [self indexUnderway:ta]; [self indexUnderway:tb];
            float low=fminf(a.level,b.level), high=fmaxf(a.level,b.level);
            for (int side=-1;side<=1;side+=2) {
                simd_float2 innerA=LCXZ(StationPoint(a,side*half)), innerB=LCXZ(StationPoint(b,side*half));
                float groundA=[_terrain relief:innerA], groundB=[_terrain relief:innerB];
                // At-grades and merges open to their neighbouring road.
                if (layer!=RoadTunnel && (fminf(groundA-a.level,groundB-b.level)<.35f || ((a.open|b.open)&(side<0 ? 2:4)))) continue;
                simd_float2 edge[]={innerA,innerB,innerB+b.right*.34f*side,innerA+a.right*.34f*side};
                float top=layer==RoadTunnel ? high+TunnelClearanceTenths*.1f+.35f : fmaxf(groundA,groundB)+.6f;
                [self indexInfrastructure:Solid(_solidStore,edge,4,nil,low-.3f,top)];
            }
            if (layer==RoadTunnel) {
                TunnelFixtures(span,^(simd_float3 p,__unused simd_float3 u,__unused simd_float3 v){
                    p.y-=.20f; [_tunnelLamps appendBytes:&p length:sizeof(p)];
                });
                simd_float2 floor[]={LCXZ(l),LCXZ(p),LCXZ(q),LCXZ(s)};
                [self indexInfrastructure:Solid(_solidStore,floor,4,nil,low+TunnelClearanceTenths*.1f,high+TunnelClearanceTenths*.1f+.35f)];
            }
        } else {
            if (a.pier && layer!=RoadSuspension) {
                simd_float2 f = (simd_float2){a.right.y,-a.right.x}*0.6f;
                simd_float2 left = a.center-a.right*(width*0.24f), right = a.center+a.right*(width*0.24f);
                simd_float2 corners[] = {left-f,right-f,right+f,left+f};
                LCCitySolid *solid=Solid(_solidStore,corners,4,nil,a.level-a.rise-1,a.level-0.5f);
                if (layered) [self indexInfrastructure:solid]; else [self indexSolid:solid];
            }
            if (fminf(a.rise,b.rise)>=0.2f) {
                Rail sides[] = {{l,s,RailDeck},{p,q,RailDeck}};
                for (int side = 0; side < 2; ++side) {
                    [self indexRail:sides[side]];
                    [rails appendBytes:&sides[side] length:sizeof(sides[side])];
                }
            }
        }
        distance += extent;
        a = b;
    }
    if (layer==RoadSuspension) {
        LCSuspensionBridge bridge={.start=start.center,.end=a.center,.deckLevel=start.level,.width=width,
                                   .towerNear=.15f,.towerFar=.85f,.foundation=-2};
        if (!LCSuspensionValid(bridge) || fabsf(start.level-a.level)>.01f) return NO;
        [_suspensions appendBytes:&bridge length:sizeof(bridge)];
        LCSuspensionSolids(bridge,^(LCSuspensionSolid solid) {
            simd_float2 da=solid.along*solid.halfAlong, db=solid.right*solid.halfAcross, c=solid.center;
            simd_float2 points[]={c-da-db,c+da-db,c+da+db,c-da+db};
            [self indexInfrastructure:Solid(_solidStore,points,4,nil,solid.bottom,solid.top)];
        });
    }
    return YES;
}
- (BOOL)indexPier:(LCFixture *)fixture {
    BOOL liner = fixture.kind == LCFixtureLinerPier;
    simd_float2 half = FixtureHalf(fixture);
    float halfWidth = half.x, length = half.y;
    NSDictionary *profiles = nil;
    for (NSURL *root in _roots) {
        id profile = LCReadCityJSON(root,@"waterfront/decks.json",NULL);
        if ([profile isKindOfClass:NSDictionary.class]) { profiles = profile; break; }
    }
    id rows = profiles[liner ? @"linerPier" : @"launchPier"];
    if (![rows isKindOfClass:NSArray.class] || [rows count]!=(liner ? 7 : 4)) return NO;
    simd_float3 lastLeft = {0},lastRight = {0};
    float previous = -INFINITY;
    // Near geometry splits each span from its right corner to the next
    // left corner. Reuse that exact walking surface, not a flat collider.
    for (NSUInteger i=0;i<[rows count];++i) {
        id row = rows[i];
        if (![row isKindOfClass:NSDictionary.class]) return NO;
        for (NSString *name in @[@"z",@"left",@"right"])
            if (![row[name] isKindOfClass:NSNumber.class]) return NO;
        float z = [row[@"z"] floatValue], left = [row[@"left"] floatValue], right = [row[@"right"] floatValue];
        if (!(z>previous && fabsf(z)<=length && fabsf(left)<=.05f && fabsf(right)<=.05f) ||
            (!i && z != -length) || (i==[rows count]-1 && z != length)) return NO;
        simd_float3 a = FixtureWorld(fixture,-halfWidth,left,z), b = FixtureWorld(fixture,halfWidth,right,z);
        if (!LCInside(LCXZ(a),self.low,self.high) || !LCInside(LCXZ(b),self.low,self.high)) return NO;
        if (i) {
            [self indexDeck:(LCCityTriangle){lastLeft,lastRight,a}];
            [self indexDeck:(LCCityTriangle){lastRight,a,b}];
        }
        lastLeft = a; lastRight = b; previous = z;
    }
    // Register the original 24 cm piles and caps, not the whole deck as
    // a solid obstacle. Keep them out of the surveyed building inventory.
    int count = liner ? 6 : 4;
    float spacing = liner ? 5.6f : 7, edge = liner ? 1.83f : 1.43f;
    for (int side=-1;side<=1;side+=2) for (int i=0;i<count;++i) {
        float x = side*edge,z = (i-(count-1)*.5f)*spacing;
        simd_float2 corners[] = {
            LCXZ(FixtureWorld(fixture,x-.12f,0,z-.12f)),LCXZ(FixtureWorld(fixture,x+.12f,0,z-.12f)),
            LCXZ(FixtureWorld(fixture,x+.12f,0,z+.12f)),LCXZ(FixtureWorld(fixture,x-.12f,0,z+.12f)),
        };
        LCCitySolid *pile = Solid(_solidStore,corners,4,nil,fixture.position.y-3.7f,fixture.position.y+.55f);
        [self indexInfrastructure:pile];
    }
    return YES;
}

- (BOOL)indexGantry:(LCFixture *)fixture {
    NSDictionary *port = nil;
    for (NSURL *root in _roots) {
        id profile = LCReadCityJSON(root,@"waterfront/port-collision.json",NULL);
        if ([profile isKindOfClass:NSDictionary.class]) { port = profile; break; }
    }
    id gantry = port[@"gantry"], rows = [gantry isKindOfClass:NSDictionary.class] ? gantry[@"solids"] : nil;
    if (![rows isKindOfClass:NSArray.class] || ![rows count] || [rows count]>64) return NO;
    for (id row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) return NO;
        float values[2][3];
        for (int i=0;i<2;++i) {
            id vector = row[i ? @"high" : @"low"];
            if (![vector isKindOfClass:NSArray.class] || [vector count]!=3) return NO;
            for (int j=0;j<3;++j) {
                if (![vector[j] isKindOfClass:NSNumber.class]) return NO;
                float n=[vector[j] floatValue];
                if (!isfinite(n) || fabsf(n)>20) return NO;
                values[i][j]=n;
            }
        }
        float *a=values[0],*b=values[1];
        if (!(a[0]<b[0] && a[1]<b[1] && a[2]<b[2])) return NO;
        simd_float2 corners[]={
            LCXZ(FixtureWorld(fixture,a[0],0,a[2])),LCXZ(FixtureWorld(fixture,b[0],0,a[2])),
            LCXZ(FixtureWorld(fixture,b[0],0,b[2])),LCXZ(FixtureWorld(fixture,a[0],0,b[2]))
        };
        LCCitySolid *solid=Solid(_solidStore,corners,4,nil,a[1]+fixture.position.y,b[1]+fixture.position.y);
        if (!solid) return NO;
        [self indexInfrastructure:solid];
    }
    return YES;
}

// New prefab IDs are serialized as VIL6 variants, not native enum entries.
// A malformed or unknown model is rejected; old worlds need no manifest.
- (nullable NSDictionary *)decoration:(int)code {
    if (!_decorationCatalog) {
        id manifest=nil;
        for (NSURL *root in _roots) {
            manifest=LCReadCityJSON(root,@"street-props/decorations.json",NULL);
            if (manifest) break;
        }
        if (![manifest isKindOfClass:NSDictionary.class] || ![manifest[@"version"] isEqual:@1]) return nil;
        id rows=manifest[@"models"];
        if (![rows isKindOfClass:NSArray.class] || ![rows count] || [rows count]>256) return nil;
        NSMutableDictionary *catalog=[NSMutableDictionary dictionary];
        NSMutableSet *names=[NSMutableSet set];
        NSCharacterSet *invalid=[[NSCharacterSet alphanumericCharacterSet] invertedSet];
        for (id row in rows) {
            if (![row isKindOfClass:NSDictionary.class]) return nil;
            id identifier=row[@"id"], name=row[@"name"], half=row[@"half"], height=row[@"height"];
            if (![identifier isKindOfClass:NSNumber.class] || [identifier doubleValue]!=[identifier intValue] ||
                [identifier intValue]<0 || [identifier intValue]>255 || catalog[identifier] ||
                ![name isKindOfClass:NSString.class] || ![name length] || [name length]>64 ||
                [name rangeOfCharacterFromSet:invalid].location!=NSNotFound || [names containsObject:name] ||
                ![half isKindOfClass:NSArray.class] || [half count]!=2 || ![height isKindOfClass:NSNumber.class]) return nil;
            for (id n in @[half[0],half[1],height]) {
                if (![n isKindOfClass:NSNumber.class] || !([n doubleValue]>0 && [n doubleValue]<=24)) return nil;
            }
            catalog[identifier]=row;
            [names addObject:name];
        }
        _decorationCatalog=[catalog copy];
    }
    return _decorationCatalog[@(code)];
}

- (BOOL)indexDecoration:(LCFixture *)fixture model:(NSDictionary *)model {
    float x=[model[@"half"][0] floatValue], z=[model[@"half"][1] floatValue], h=[model[@"height"] floatValue];
    id rows=model[@"solids"] ?: @[@[@(-x),@0,@(-z),@(x),@(h),@(z)]];
    if (![rows isKindOfClass:NSArray.class] || ![rows count] || [rows count]>32) return NO;
    for (id row in rows) {
        if (![row isKindOfClass:NSArray.class] || [row count]!=6) return NO;
        float box[6];
        for (int j=0;j<6;++j) {
            if (![row[j] isKindOfClass:NSNumber.class]) return NO;
            box[j]=[row[j] floatValue];
            if (!isfinite(box[j])) return NO;
        }
        if (!(box[0]<box[3] && box[1]<box[4] && box[2]<box[5]) ||
            box[0]<-x-.02f || box[3]>x+.02f || box[2]<-z-.02f || box[5]>z+.02f || box[1]<-.1f || box[4]>h+.02f) return NO;
        simd_float2 corners[]={
            LCXZ(FixtureWorld(fixture,box[0],0,box[2])),LCXZ(FixtureWorld(fixture,box[3],0,box[2])),
            LCXZ(FixtureWorld(fixture,box[3],0,box[5])),LCXZ(FixtureWorld(fixture,box[0],0,box[5]))};
        for (int j=0;j<4;++j) if (!LCInside(corners[j],self.low,self.high)) return NO;
        LCCitySolid *solid=Solid(_solidStore,corners,4,nil,box[1]*fixture.scale+fixture.position.y,box[4]*fixture.scale+fixture.position.y);
        if (!solid) return NO;
        [self indexInfrastructure:solid];
    }
    return YES;
}

// Routes and world fixtures store coordinates to a millimetre. Key by that
// exact authoring precision, never by distance to a possibly opposite curb.
static NSString *TransitSite(float x,float z) {
    return [NSString stringWithFormat:@"%ld:%ld",lroundf(x*1000),lroundf(z*1000)];
}
- (BOOL)bindTransitFixtures {
    if(!_routes.busServices.count)return YES;
    NSMutableDictionary *poles=[NSMutableDictionary dictionary],*canopies=[NSMutableDictionary dictionary];
    for(LCFixture *f in _allFixtures) {
        NSMutableDictionary *index=f.kind==LCFixtureStop?poles:f.kind==LCFixtureShelter?canopies:nil;
        if(!index)continue;
        NSString *k=TransitSite(f.position.x,f.position.z);
        if(index[k])return NO;
        index[k]=f;
    }
    NSMapTable<LCFixture *,NSMutableSet<NSString *> *> *labels=[NSMapTable strongToStrongObjectsMapTable];
    for(NSDictionary *line in _routes.busServices) {
        NSString *number=LCCityServiceNumber(line[@"id"]);
        for(NSArray *p in line[@"stops"]) {
            LCFixture *f=poles[TransitSite([p[0] floatValue],[p[1] floatValue])];if(!f)return NO;
            NSMutableSet *s=[labels objectForKey:f];if(!s){s=[NSMutableSet set];[labels setObject:s forKey:f];}[s addObject:number];
        }
        for(NSArray *pair in line[@"stopShelters"]){
            NSArray *p=line[@"stops"][[pair[0] unsignedIntegerValue]];
            LCFixture *pole=poles[TransitSite([p[0] floatValue],[p[1] floatValue])];
            LCFixture *f=canopies[TransitSite([pair[1] floatValue],[pair[2] floatValue])];
            if(!f||!pole||fabsf(pole.position.y-f.position.y)>.65f||cosf(f.yaw-pole.yaw)<.75f)return NO;
            NSMutableSet *s=[labels objectForKey:f];if(!s){s=[NSMutableSet set];[labels setObject:s forKey:f];}[s addObject:number];
        }
    }
    for(LCFixture *f in labels.keyEnumerator)
        f.transitLabel=[[[[labels objectForKey:f] allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"/"];
    return YES;
}
- (BOOL)readFixture:(LCCityReader *)r surveyed:(BOOL)surveyed variants:(BOOL)variants {
    uint32_t kind = LCCityWord(r);
    float x = LCCityFloat(r), y = LCCityFloat(r), z = LCCityFloat(r);
    float yaw = LCCityFloat(r), scale = LCCityFloat(r);
    if (kind > LCFixtureBush || (kind>LCFixtureShelter && !variants) ||
        ((IsPier(kind) || kind==LCFixtureContainer || kind==LCFixtureGantry) && scale!=1) || (kind>=LCFixtureParasol && !(fabsf(y)<10000)) || !isfinite(x) || !isfinite(y) || !isfinite(z) || !isfinite(yaw) ||
        !(kind == LCFixtureTree ? scale >= 0.01f && scale <= 12 : scale >= 0.5f && scale <= 4)) return NO;
    LCFixture *fixture = [LCFixture new];
    fixture.kind = (LCFixtureKind)kind;
    if (kind == LCFixturePalm) fixture.treeModel = _allFixtures.count%3;
    fixture.position = (simd_float3){x,y,z};
    fixture.yaw = yaw;
    fixture.scale = scale;
    fixture.seatFinish = -1;
    fixture.backrest = YES;
    if (kind == LCFixtureShelter) {
        simd_float2 canopy = ReadPosition(r);
        if (!variants || canopy.x < canopy.y || canopy.y <= 0 || canopy.x >= 100) return NO;
        fixture.canopy = canopy;
    } else {
        int code = surveyed ? LCCityByte(r) : 0;
        if (kind==LCFixtureDecoration) {
            NSDictionary *row=[self decoration:code];
            if (!row) return NO;
            fixture.decorationName=row[@"name"];
            if (![self indexDecoration:fixture model:row]) return NO;
        } else if (kind==LCFixtureContainer) {
            if (code>=8) return NO;
            fixture.containerVariant=code;
        } else if (variants && kind == LCFixtureBench && code) {
            if (code >= 8 || (code&3)==3) return NO;
            fixture.seatFinish = code&3;
            fixture.backrest = !(code&4);
        } else if (variants && (kind == LCFixtureTree || kind == LCFixtureBush)) {
            if (code >= 3) return NO;
            fixture.treeModel = code;
        } else if (variants && kind==LCFixturePalm && code) {
            if (code>3) return NO;
            // Legacy palms have code zero and keep their original sequence.
            // New landscape palms explicitly bind a real model (1..3).
            fixture.treeModel=code-1;
        } else {
            if (code > 9 || (kind != LCFixtureLamp && code != 0)) return NO;
            fixture.lamp = code;
        }
    }
    simd_float2 point = LCXZ(fixture.position);
    if (kind>=LCFixtureParasol && !LCInside(point,self.low,self.high)) return NO;
    NSNumber *key = [self keyAt:point];
    NSMutableArray *fixtures = _fixtures[key];
    if (!fixtures) _fixtures[key] = fixtures = [NSMutableArray array];
    if(_allFixtures.count>=UINT32_MAX)return NO;
    uint32_t fixtureIndex=(uint32_t)_allFixtures.count;
    [fixtures addObject:fixture];
    [_allFixtures addObject:fixture];
    if (IsPier(kind)) return !r->failed && [self indexPier:fixture];
    if (kind==LCFixtureGantry) return !r->failed && [self indexGantry:fixture];
    if (kind==LCFixtureDecoration) return !r->failed; // indexed spatial solids, not a second full-box obstacle
    float reach = kind==LCFixtureParasol ? 2.35f*scale : fmaxf(1,simd_length(FixtureHalf(fixture)));
    [self indexFrom:point-reach to:point+reach add:^(LCCityBlock *block) {
        if(!block.fixtures)block.fixtures=[NSMutableData data];
        [block.fixtures appendBytes:&fixtureIndex length:sizeof(fixtureIndex)];
    }];
    return !r->failed;
}

- (BOOL)loadWorld:(NSData *)data {
    LCCityReader r = LCCityRead(data);
    uint32_t version = LCCityWord(&r), spans = LCCityWord(&r), props = LCCityWord(&r);
    BOOL layered=version==0x384c4956;
    BOOL utilities=layered || version==0x374c4956;
    BOOL variants = utilities || version == 0x364c4956, surveyed = variants || version == 0x354c4956;
    if ((!surveyed && version != 0x344c4956) || spans >= 100000) return NO;
    NSMutableData *bridgeRails = [NSMutableData data];
    for (uint32_t i = 0; i < spans; ++i) if (![self readBridge:&r rails:bridgeRails layered:layered]) return NO;
    if (props > (r.length-r.offset)/(surveyed ? 25 : 24)) return NO;
    for (uint32_t i = 0; i < props; ++i) @autoreleasepool {
        if (![self readFixture:&r surveyed:surveyed variants:variants]) return NO;
    }
    if (surveyed) {
        uint32_t lines = LCCityWord(&r);
        const Rail *edges = bridgeRails.bytes;
        NSUInteger edgeCount = bridgeRails.length/sizeof(*edges);
        for (uint32_t line = 0; line < lines; ++line) {
            RailStyle style = LCCityByte(&r);
            int n = LCCityShort(&r);
            if (style < RailBeam || style > RailBridge || n < 2) return NO;
            simd_float3 a = GroundStation(&r,_terrain);
            for (int i = 1; i < n; ++i) {
                simd_float3 b = GroundStation(&r,_terrain);
                float distance = simd_distance(LCXZ(a),LCXZ(b));
                if (r.failed || distance > 3.01f) return NO;
                BOOL overlaps = NO;
                if (style == RailBridge) {
                    simd_float2 p = LCXZ(a+b)*0.5f;
                    for (NSUInteger j = 0; j < edgeCount; ++j) {
                        simd_float2 start = LCXZ(edges[j].a), end = LCXZ(edges[j].b);
                        if (simd_distance(start+(end-start)*Projection(p,start,end,0.0001f),p)<4) {
                            overlaps = YES;
                            break;
                        }
                    }
                }
                if (!overlaps && distance >= 0.01f) {
                    Rail rail = {a,b,style};
                    NSNumber *key = [self keyAt:LCXZ(a)];
                    NSMutableData *rails = _roadside[key];
                    if (!rails) _roadside[key] = rails = [NSMutableData data];
                    [rails appendBytes:&rail length:sizeof(rail)];
                    [self indexRail:rail];
                }
                a = b;
            }
        }
        int wires = LCCityShort(&r);
        for (int i = 0; i < wires; ++i) {
            simd_float3 a = GroundStation(&r,_terrain), b = GroundStation(&r,_terrain);
            float span = simd_distance(LCXZ(a),LCXZ(b));
            int heads = LCCityShort(&r);
            if (r.failed || span < 5 || span > 75 || heads < 2 || heads > 64) return NO;
            NSMutableArray<LCRoadFace *> *faces = [NSMutableArray arrayWithCapacity:heads];
            for (int j = 0; j < heads; ++j) {
                LCRoadFace *face = [LCRoadFace read:&r pole:LCXZ(a) extended:YES reach:77];
                if (!face) return NO;
                [faces addObject:face];
            }
            LCSignalWire *wire = [LCSignalWire new];
            wire.a = a;
            wire.b = b;
            wire.heads = faces;
            NSNumber *key = [self keyAt:LCXZ(a+b)*0.5f];
            NSMutableArray *cables = _wires[key];
            if (!cables) _wires[key] = cables = [NSMutableArray array];
            [cables addObject:wire];
        }
    }
    if (utilities) {
        unsigned count=LCCityShort(&r);
        if (count>(r.length-r.offset)/8) return NO;
        NSMutableSet *seen=[NSMutableSet new];
        // Attachment coordinates live beside the matching Scener prefab.
        NSArray *anchors=nil;
        for (NSDictionary *row in _decorationCatalog.allValues)
            if ([row[@"name"] isEqual:@"utilityPole"]) anchors=row[@"wireAttachments"];
        if (![anchors isKindOfClass:NSArray.class] || anchors.count!=4) return NO;
        for (unsigned i=0;i<count;++i) {
            uint32_t a=LCCityWord(&r),b=LCCityWord(&r);
            if (r.failed || a>=_allFixtures.count || b>=_allFixtures.count || a==b) return NO;
            NSNumber *pair=@(((uint64_t)MIN(a,b)<<32)|MAX(a,b));
            if ([seen containsObject:pair]) return NO;
            [seen addObject:pair];
            LCFixture *start=_allFixtures[a],*end=_allFixtures[b];
            if (![start.decorationName isEqual:@"utilityPole"] || ![end.decorationName isEqual:@"utilityPole"]) return NO;
            float span=simd_distance(LCXZ(start.position),LCXZ(end.position));
            if (span<17.99f || span>58.01f) return NO;
            NSNumber *key=[self keyAt:LCXZ(start.position+end.position)*.5f];
            NSMutableData *lines=_utilities[key];
            if (!lines) _utilities[key]=lines=[NSMutableData data];
            for (NSArray *anchor in anchors) {
                if (![anchor isKindOfClass:NSArray.class] || anchor.count!=3) return NO;
                for (id component in anchor) if (![component isKindOfClass:NSNumber.class]) return NO;
                float x=[anchor[0] floatValue],y=[anchor[1] floatValue],z=[anchor[2] floatValue];
                if (!(fabsf(x)<1 && y>5.5f && y<7 && fabsf(z)<.5f)) return NO;
                LCUtilityCable cable={FixtureWorld(start,x,y,z),FixtureWorld(end,x,y,z)};
                for (int j=0;j<=ceilf(span);++j) {
                    simd_float3 p=LCUtilityPoint(cable,fminf(1,j/ceilf(span)));
                    if (!LCInside(LCXZ(p),self.low,self.high) || p.y-[_terrain relief:LCXZ(p)]<4.77f) return NO;
                }
                [lines appendBytes:&cable length:sizeof(cable)];
            }
        }
    }
    return !r.failed && r.offset==r.length;
}

- (BOOL)loadElevatedRail:(NSError **)error {
    NSURL *file = [_directory URLByAppendingPathComponent:@"elevated-rail.json"];
    if (![NSFileManager.defaultManager fileExistsAtPath:file.path]) return YES;
    NSDictionary *rail = LCReadCityJSON(_directory,@"elevated-rail.json",error);
    if (!rail) return NO;
    if ((id)rail == NSNull.null) return YES;
    if (![rail isKindOfClass:NSDictionary.class]) return LCCityCorrupt(error);
    NSArray *portals = rail[@"portals"], *stations = rail[@"stations"], *tracks = rail[@"tracks"];
    float height = [rail[@"height"] isKindOfClass:NSNumber.class] ? [rail[@"height"] floatValue] : NAN;
    if (!(height >= 5 && height <= 15) || ![portals isKindOfClass:NSArray.class] || portals.count > 512 ||
        ![stations isKindOfClass:NSArray.class] || ![tracks isKindOfClass:NSArray.class] ||
        tracks.count < 1 || tracks.count > 8) return LCCityCorrupt(error);
    for (NSDictionary *track in tracks) {
        if (![track isKindOfClass:NSDictionary.class]) return LCCityCorrupt(error);
        NSArray *points = track[@"points"];
        NSNumber *speed = track[@"speed"], *phase = track[@"phase"], *headway = track[@"headway"];
        if (![points isKindOfClass:NSArray.class] || points.count < 2 || points.count > 4096 ||
            ![speed isKindOfClass:NSNumber.class] || !(speed.floatValue >= 2 && speed.floatValue <= 25) ||
            ![phase isKindOfClass:NSNumber.class] || !isfinite(phase.floatValue) ||
            ![headway isKindOfClass:NSNumber.class] || !(headway.floatValue >= 15 && headway.floatValue <= 600))
            return LCCityCorrupt(error);
        simd_float2 previous = {0};
        for (NSUInteger i = 0; i < points.count; ++i) {
            simd_float2 p;
            if (!LCJSONPoint(points[i],&p) || !LCInside(p,self.low,self.high) || (i && simd_distance(previous,p)<=0.001f))
                return LCCityCorrupt(error);
            previous = p;
        }
    }
    for (NSArray *portal in portals) {
        simd_float2 a,b;
        if (![portal isKindOfClass:NSArray.class] || portal.count!=2 ||
            !LCJSONPoint(portal[0],&a) || !LCJSONPoint(portal[1],&b) ||
            !LCInside(a,self.low,self.high) || !LCInside(b,self.low,self.high)) return LCCityCorrupt(error);
        float extent = simd_distance(a,b);
        if (extent < 4 || extent > 22) return LCCityCorrupt(error);
        simd_float2 u = (b-a)/extent, v = (simd_float2){-u.y,u.x}*0.32f;
        u *= 0.26f;
        simd_float2 feet[] = {a,b};
        for (int i = 0; i < 2; ++i) {
            simd_float2 p = feet[i], corners[] = {p-u-v,p+u-v,p+u+v,p-u+v};
            [self indexSolid:Solid(_solidStore,corners,4,nil,0,height-0.65f)];
        }
    }
    for (NSDictionary *station in stations) {
        if (![station isKindOfClass:NSDictionary.class]) return LCCityCorrupt(error);
        NSArray *stairs = station[@"stairs"], *platforms = station[@"platforms"];
        NSString *name = station[@"name"];
        simd_float2 center, along;
        if (![name isKindOfClass:NSString.class] || !name.length ||
            !LCJSONPoint(station[@"center"],&center) || !LCInside(center,self.low,self.high) ||
            !LCJSONPoint(station[@"along"],&along) || fabsf(simd_length(along)-1)>=0.001f ||
            ![platforms isKindOfClass:NSArray.class] || platforms.count!=2 ||
            ![stairs isKindOfClass:NSArray.class] || stairs.count<2 || stairs.count>8) return LCCityCorrupt(error);
        for (NSDictionary *platform in platforms) {
            if (![platform isKindOfClass:NSDictionary.class]) return LCCityCorrupt(error);
            for (NSString *key in @[@"start",@"end",@"width",@"offset",@"shelter",@"tactile"])
                if (![platform[key] isKindOfClass:NSNumber.class]) return LCCityCorrupt(error);
            float start = [platform[@"start"] floatValue], end = [platform[@"end"] floatValue];
            float width = [platform[@"width"] floatValue], offset = [platform[@"offset"] floatValue];
            if (!(start<0 && end>0 && end-start<=simd_distance(self.high,self.low) && width>=1 && fabsf(offset)>width/2))
                return LCCityCorrupt(error);
        }
        LCRailWalkway *walkway=nil;
        if(station[@"sideAccess"]){
            walkway=[[LCRailWalkway alloc] initWithStation:station height:height];
            if(!walkway)return LCCityCorrupt(error);
            simd_int2 lo=CollisionCell(walkway.low-1),hi=CollisionCell(walkway.high+1);
            for(int x=lo.x;x<=hi.x;x++)for(int z=lo.y;z<=hi.y;z++){
                LCCityBlock *block=[self block:x z:z create:YES];
                if(!block.walkways)block.walkways=[NSMutableArray array];
                [block.walkways addObject:walkway];
            }
        }
        for (NSDictionary *stair in stairs) {
            if (![stair isKindOfClass:NSDictionary.class]) return LCCityCorrupt(error);
            simd_float2 a,b;
            NSNumber *width = stair[@"width"];
            if (![width isKindOfClass:NSNumber.class] || width.floatValue<1.5f || width.floatValue>2.6f ||
                !LCJSONPoint(stair[@"low"],&a) || !LCJSONPoint(stair[@"high"],&b) ||
                !LCInside(a,self.low,self.high) || !LCInside(b,self.low,self.high)) return LCCityCorrupt(error);
            float extent = simd_distance(a,b);
            if (extent < 5 || extent > 14) return LCCityCorrupt(error);
            simd_float2 u = (b-a)/extent, v = (simd_float2){-u.y,u.x}*(width.floatValue/2);
            simd_float2 corners[] = {a-v,b-v,b+v,a+v};
            LCCitySolid *solid=Solid(_solidStore,corners,4,nil,0,LCRailMezzanine);
            solid.walkway=walkway;[self indexSolid:solid];
        }
    }
    _elevatedRail = rail;
    return YES;
}

- (simd_float2)low { return _terrain.low; }
- (simd_float2)high { return _terrain.high; }
- (LCSurveyGrid)grid { return _terrain.grid; }
- (simd_int2)cell:(simd_float2)point { return [_terrain cell:point]; }
- (NSArray<NSDictionary *> *)signals { return _routes.signals; }
- (BOOL)hasSignals { return self.signals.count != 0; }
- (id<HNavigation>)navigation { return _routes.navigation; }
- (NSInteger)flowCount { return _routes.flows.count; }
- (NSInteger)throughFlowCount { return _routes.throughCount; }
- (NSDictionary *)vehicleTrips { return _routes.vehicleTrips; }
- (NSArray *)serviceBays { return _routes.serviceBays; }
- (NSArray<NSDictionary *> *)busServices { return _routes.busServices; }
- (NSDictionary *)yardService { return _routes.yardService; }
- (NSInteger)walkCount { return _routes.walks.count; }
- (NSInteger)parkingCount { return _routes.parked.count; }
- (NSArray<NSDictionary *> *)fittedParking { return _routes.fittedParking; }
- (NSArray<NSValue *> *)flowPoints:(NSInteger)index { return _routes.flows[index]; }
- (float)flowSpeed:(NSInteger)index { return [_routes speed:index]; }
- (float)flowSpacing:(NSInteger)index { return [_routes spacing:index]; }
- (NSArray<NSNumber *> *)flowSpawns:(NSInteger)index { return [_routes spawns:index]; }
- (BOOL)hasGradeTraffic { return _routes.hasGradeTraffic; }
- (NSData *)flowHeights:(NSInteger)index { return [_routes heights:index]; }
- (NSData *)flowSpeedProfile:(NSInteger)index { return [_routes speedProfile:index]; }
- (NSData *)flowYieldScopes:(NSInteger)index { return [_routes yieldScopes:index]; }
- (NSIndexSet *)flowYieldSegments:(NSInteger)index { return [_routes yieldSegments:index]; }
- (NSDictionary *)roadInfoAt:(simd_float2)point heading:(simd_float2)heading level:(float)level {
    LCTrafficSample sample;
    if (![_traffic roadAt:point heading:heading level:level sample:&sample])return nil;
    return @{@"name":[_traffic nameForSample:sample],@"limitKph":@(sample.limit),@"direction":@(sample.direction),@"lanes":@(sample.lanes)};
}
- (float)trafficGround:(simd_float2)point { return [_terrain relief:point]; }
// Validate the source-fitted stop plane against ACTUAL native deck paint and
// the exact indexed directed lane. No signal clock or arbitrary world point
// can be substituted for an occupied local zebra.
- (BOOL)loadLocalYieldCrossings:(NSDictionary *)wayfinding {
    id deckRows=wayfinding[@"crossings"],groundRows=wayfinding[@"groundCrossings"];
    _localYieldCrossings=@[];
    if(!deckRows&&!groundRows)return YES;
    if((deckRows&&(![deckRows isKindOfClass:NSArray.class]||[deckRows count]>64))||
       (groundRows&&(![groundRows isKindOfClass:NSArray.class]||[groundRows count]>512)))return NO;
    NSArray *decks=deckRows?:@[],*grounds=groundRows?:@[];
    NSArray *markings=wayfinding[@"markings"];
    if(decks.count&&![markings isKindOfClass:NSArray.class])return NO;
    NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
    NSMutableArray *validated=[NSMutableArray array];
    NSArray *rows=[decks arrayByAddingObjectsFromArray:grounds];
#define ZEBRA_REJECT() do { NSLog(@"Invalid physical local crossing certificate row %lu at validation line %d",(unsigned long)rowIndex,__LINE__);return NO; } while(0)
    // Route and surface probes live only until this crossing is certified.
    // The validated approaches are retained by their crossing and cell.
    for(NSUInteger rowIndex=0;rowIndex<rows.count;rowIndex++) @autoreleasepool {
        id item=rows[rowIndex];
        if(![item isKindOfClass:NSDictionary.class])ZEBRA_REJECT();
        NSDictionary *row=item;NSInteger w,mark=-1;BOOL ground=rowIndex>=decks.count;
        if(!ZebraIndex(row[@"walk"],self.walkCount,&w)||[seen containsIndex:w]||[self crossing:w])ZEBRA_REJECT();
        if(ground){
            if(![row[@"surface"] isEqual:@"ground"]||row[@"markingIndex"]||row[@"curbApproaches"])ZEBRA_REJECT();
        }else if(!ZebraIndex(row[@"markingIndex"],markings.count,&mark))ZEBRA_REJECT();
        NSArray<NSValue *> *walk=[self walkPoints:w];
        if(walk.count<4||walk.count%2)ZEBRA_REJECT();
        NSArray *ends=row[@"endpoints"];simd_float2 a,b;
        if(![ends isKindOfClass:NSArray.class]||ends.count!=2||!ZebraPoint(ends[0],&a)||!ZebraPoint(ends[1],&b)||
           simd_distance(a,HRoutePointAt(walk,0))>.003f||simd_distance(b,HRoutePointAt(walk,walk.count/2))>.003f)ZEBRA_REJECT();
        float length=simd_distance(a,b),half;
        if(length<3||length>(ground?30:14)||!ZebraNumber(row[@"paintHalfWidth"],&half)||half<.5f||half>2.f)ZEBRA_REJECT();
        simd_float2 direction=(b-a)/length,normal={-direction.y,direction.x};
        float deckMin=INFINITY,deckMax=-INFINITY,normalMin=INFINITY,normalMax=-INFINITY,minLevel=INFINITY,maxLevel=-INFINITY;
        if(ground){
            // The original ground zebra is baked through the ordinary
            // street paint path, not separate deck triangles. Its exact
            // clipped source outline is the physical corridor receipt.
            id outline=row[@"paintOutline"];
            if(![outline isKindOfClass:NSArray.class]||[outline count]<3||[outline count]>512)ZEBRA_REJECT();
            for(id value in outline){
                simd_float2 q;if(!ZebraPoint(value,&q)||![self contains:q margin:0])ZEBRA_REJECT();
                NSNumber *surface=[self groundSurfaceAt:q];if(!surface)ZEBRA_REJECT();
                simd_float2 delta=q-a;float axial=simd_dot(delta,direction),side=simd_dot(delta,normal);
                deckMin=fminf(deckMin,axial);deckMax=fmaxf(deckMax,axial);
                normalMin=fminf(normalMin,side);normalMax=fmaxf(normalMax,side);
                minLevel=fminf(minLevel,surface.floatValue);maxLevel=fmaxf(maxLevel,surface.floatValue);
            }
            // Validate actual native pedestrian foot support across the
            // whole original route, including both existing curb approaches.
            // No fallback to retained terrain relief inside a physical cut.
            int samples=MAX(1,(int)ceilf(length/.25f));
            for(int i=0;i<=samples;i++)for(int lateral=-1;lateral<=1;lateral++){
                simd_float2 q=a+direction*(length*i/samples)+normal*(.35f*lateral);
                NSNumber *surface=[self groundSurfaceAt:q];
                if(!surface||[self blocks:q radius:lateral?.038f:.38f altitude:-INFINITY travelHeight:surface])ZEBRA_REJECT();
                float axial=length*i/samples;
                if(axial>=deckMin&&axial<=deckMax){
                    minLevel=fminf(minLevel,surface.floatValue);maxLevel=fmaxf(maxLevel,surface.floatValue);
                }
            }
        }else{
            NSData *paint=LCWayfindingPaintRead(markings[mark]);
            if(!paint.length||paint.length%sizeof(LCCityTriangle))ZEBRA_REJECT();
            const LCCityTriangle *faces=paint.bytes;
            for(NSUInteger i=0;i<paint.length/sizeof(*faces);i++){
                simd_float3 points[]={faces[i].a,faces[i].b,faces[i].c};
                for(int j=0;j<3;j++){
                    simd_float3 p=points[j];
                    simd_float2 q=LCXZ(p),delta=q-a;
                    NSNumber *surface=[self deckSurfaceAt:q elevation:p.y-.021f tolerance:.035f];
                    if(!surface||fabsf(p.y-surface.floatValue-.021f)>.035f)ZEBRA_REJECT();
                    float axial=simd_dot(delta,direction),side=simd_dot(delta,normal);
                    deckMin=fminf(deckMin,axial);deckMax=fmaxf(deckMax,axial);
                    normalMin=fminf(normalMin,side);normalMax=fmaxf(normalMax,side);
                    minLevel=fminf(minLevel,surface.floatValue);maxLevel=fmaxf(maxLevel,surface.floatValue);
                }
            }
        }
        float tolerance=ground?.035f:.015f;
        if(maxLevel-minLevel>(ground?.47f:.22f)||deckMin<-.02f||deckMax>length+.02f||deckMax-deckMin<3.f||
           fabsf(normalMin+half)>tolerance||fabsf(normalMax-half)>tolerance)ZEBRA_REJECT();
        NSMutableArray *access=[NSMutableArray array];
        if(!ground){
            id rawAccess=row[@"curbApproaches"];
            if(![rawAccess isKindOfClass:NSArray.class]||[rawAccess count]!=2)ZEBRA_REJECT();
            for(NSUInteger side=0;side<2;side++){
                id path=rawAccess[side];
                if(![path isKindOfClass:NSArray.class]||[path count]<2||[path count]>64)ZEBRA_REJECT();
                NSMutableArray *points=[NSMutableArray array];float span=0;simd_float2 prior=0;
                for(id value in path){
                    simd_float2 p;if(!ZebraPoint(value,&p)||![self contains:p margin:.38f]||![self groundSurfaceAt:p])ZEBRA_REJECT();
                    if(points.count){float d=simd_distance(prior,p);if(d<.015f||d>2.51f)ZEBRA_REJECT();span+=d;}
                    [points addObject:HBox(p)];prior=p;
                }
                if(span<.05f||span>32.1f||simd_distance(prior,side?b:a)>.003f)ZEBRA_REJECT();
                [access addObject:points.copy];
            }
        }
        id rawApproaches=row[@"actualApproaches"];
        if(![rawApproaches isKindOfClass:NSArray.class]||![rawApproaches count]||[rawApproaches count]>(ground?64:16))ZEBRA_REJECT();
        NSMutableArray *approaches=[NSMutableArray array];NSMutableIndexSet *flows=[NSMutableIndexSet indexSet];
        for(id value in rawApproaches){
            if(![value isKindOfClass:NSDictionary.class])ZEBRA_REJECT();
            NSDictionary *r=value;NSInteger flow;float stop,center,leave,sight,speed;simd_float2 stopPoint;
            if(!ZebraIndex(r[@"flow"],self.flowCount,&flow)||[flows containsIndex:flow]||
               !ZebraNumber(r[@"stopAt"],&stop)||!ZebraNumber(r[@"centerAt"],&center)||!ZebraNumber(r[@"exitAt"],&leave)||
               !ZebraNumber(r[@"brakingSight"],&sight)||!ZebraNumber(r[@"speed"],&speed)||!ZebraPoint(r[@"stopPoint"],&stopPoint)||
               speed<=0||speed>10.05f||sight<speed*speed/4.5f+2.99f||sight>45||
               stop<=0||center-stop<.6f||center-stop>3.f||leave-center<.6f||leave-center>3.f)ZEBRA_REJECT();
            NSArray<NSValue *> *line=[self flowPoints:flow];double at=0;
            NSData *profile=ground?[self flowSpeedProfile:flow]:nil;
            if(profile&&profile.length!=line.count*sizeof(float))ZEBRA_REJECT();
            const float *posted=profile.bytes;float maximumPosted=0;
            NSInteger segment=-1;float offset=0;simd_float2 lane=0,actual=0;
            for(NSUInteger i=0;i+1<line.count;i++){
                simd_float2 from=HRoutePointAt(line,i),v=HRoutePointAt(line,i+1)-from;
                float d=simd_length(v);
                if(d<.015f||!isfinite(d))ZEBRA_REJECT();
                if(segment<0&&stop<=at+d+.001f){
                    segment=i;offset=(float)fmax(0.,fmin((double)d,stop-at));lane=v/d;actual=from+lane*offset;
                }
                if(ground&&at+d>stop-sight+.001&&at<leave-.001){
                    float value=posted?fminf(posted[i],posted[i+1]):[self flowSpeed:flow];
                    maximumPosted=fmaxf(maximumPosted,value);
                }
                at+=d;
            }
            if(segment<0||leave>=at||simd_distance(actual,stopPoint)>.018f||fabsf(simd_dot(lane,normal))<.5f)ZEBRA_REJECT();
            if(ground&&(maximumPosted<=0||maximumPosted>10.05f||fabsf(maximumPosted-speed)>.015f||stop<sight-.015f))ZEBRA_REJECT();
            simd_float2 travelNormal=simd_dot(lane,normal)>0?normal:-normal;
            // Source stop lies on the upstream edge of the very same paint.
            float axial=simd_dot(actual-a,direction);
            if(fabsf(simd_dot(actual-a,travelNormal)+half)>(ground?.04f:.025f)||axial<deckMin-.02f||axial>deckMax+.02f)ZEBRA_REJECT();
            if(ground){
                NSNumber *floor=[self groundSurfaceAt:actual];
                if(!floor||fabsf(floor.floatValue-(minLevel+maxLevel)*.5f)>.50f)ZEBRA_REJECT();
            }
            LCLocalZebraApproach *approach=[LCLocalZebraApproach new];
            approach.flow=flow;approach.stopSegment=segment;approach.stopOffset=offset;approach.sight=sight;
            approach.stopPoint=actual;approach.normal=travelNormal;
            [approaches addObject:approach];[flows addIndex:flow];
        }
        LCLocalZebraCrossing *cross=[LCLocalZebraCrossing new];
        cross.walk=w;cross.ground=ground;cross.first=a;cross.last=b;cross.direction=direction;cross.normal=normal;
        cross.length=length;cross.deckMin=deckMin;cross.deckMax=deckMax;cross.paintHalfWidth=half;
        cross.level=(minLevel+maxLevel)*.5f;cross.curbApproaches=access.copy;cross.approaches=approaches.copy;
        [validated addObject:cross];[seen addIndex:w];
        // Bind actual crossing and its verified sidewalk approaches to
        // existing 50m map cells. One live person queries only their own
        // nearby handful of candidates, not hundreds of entire-city rows.
        simd_float2 low=simd_min(a,b)-half-.40f,high=simd_max(a,b)+half+.40f;
        for(NSArray<NSValue *> *path in access)for(NSValue *v in path){
            simd_float2 q=HVec(v);low=simd_min(low,q-.40f);high=simd_max(high,q+.40f);
        }
        [self indexFrom:low to:high add:^(LCCityBlock *block){
            if(!block.localZebras)block.localZebras=[NSMutableArray array];
            [block.localZebras addObject:cross];
        }];
    }
#undef ZEBRA_REJECT
    _localYieldCrossings=validated.copy;return YES;
}
- (NSArray<LCLocalZebraCrossing *> *)localYieldCrossings {return _localYieldCrossings;}
- (NSArray<LCLocalZebraCrossing *> *)localYieldCrossingsAt:(simd_float2)point {
    simd_int2 cell=CollisionCell(point);
    return [self block:cell.x z:cell.y create:NO].localZebras?:@[];
}

- (NSArray<NSValue *> *)walkPoints:(NSInteger)index { return _routes.walks[index]; }
- (NSDictionary *)pedestrianNetwork { return _routes.pedestrianNetwork; }
- (id<HSignal>)crossing:(NSInteger)index { return [_routes crossing:index]; }
- (LCSignalCycle)signalCycle:(NSInteger)index { return [_routes cycle:index]; }
- (simd_float3)parkingPose:(NSInteger)index {
    float point[3];
    [_routes.parked[index] getValue:point size:sizeof(point)];
    return (simd_float3){point[0],point[1],point[2]};
}
- (NSString *)parkingModel:(NSInteger)index { return _routes.parkedModels[index]; }
- (float)forecastTravelForFlow:(NSInteger)flow fromStation:(float)at distance:(float)distance frontLead:(float)lead cruise:(float)cruise time:(float)time {
    return [_routes forecastTravelForFlow:flow fromStation:at distance:distance frontLead:lead cruise:cruise time:time];
}
- (NSNumber *)signalLimitForFlow:(NSInteger)flow segment:(NSInteger)segment frontOffset:(float)offset speed:(float)speed time:(float)time {
    return [_routes limitForFlow:flow segment:segment frontOffset:offset speed:speed time:time];
}
- (NSArray<LCFixture *> *)fixtures { return _allFixtures; }
- (LCSolidPointStore *)solidPointStore { return _solidStore; }
- (NSArray<LCCitySolid *> *)compatibilitySolidViews {
    if(_surveyOwner)return [_surveyOwner compatibilitySolidViews];
    @synchronized(self){
        if(_buildingViews)return _buildingViews;
        NSUInteger count=_solidRecords.length/sizeof(LCCollisionSolid);
        NSMutableArray *views=[NSMutableArray arrayWithCapacity:count];
        const LCCollisionSolid *records=_solidRecords.bytes;
        for(NSUInteger i=0;i<count;++i){
            LCCollisionSolid r=records[i];
            LCCitySolid *solid=[[LCCitySolid alloc]initWithStore:_solidStore slice:r.slice low:r.low high:r.high bottom:r.bottom top:r.top walkway:r.walkway];
            if(solid)[views addObject:solid];
        }
        _buildingViews=views.copy;
        if(_railSupportStart<=_buildingViews.count&&_railSupportCount<=_buildingViews.count-_railSupportStart)
            _railSupportViews=[_buildingViews subarrayWithRange:NSMakeRange(_railSupportStart,_railSupportCount)];
        else _railSupportViews=@[];
        return _buildingViews;
    }
}
- (NSArray<LCCitySolid *> *)buildings { return [self compatibilitySolidViews]; }
- (NSArray<LCCitySolid *> *)railSupports {
    if(_surveyOwner)return [_surveyOwner railSupports];
    [self compatibilitySolidViews];return _railSupportViews?:@[];
}
- (NSArray<LCFixture *> *)fixturesForKey:(NSInteger)key { return _fixtures[@(key)] ?: @[]; }
- (NSArray<LCFixture *> *)streetlightsForKey:(NSInteger)key {
    NSMutableArray *fixtures = [NSMutableArray array];
    for (LCRoadSign *sign in [_terrain signsForKey:key]) {
        if (!sign.streetlight) continue;
        LCFixture *fixture = [LCFixture new];
        fixture.kind = LCFixtureLamp;
        fixture.lamp = 3;
        fixture.position = sign.base;
        fixture.yaw = atan2f(-sign.streetlight.normal.x,-sign.streetlight.normal.z);
        fixture.scale = 1;
        fixture.seatFinish = -1;
        [fixtures addObject:fixture];
    }
    return fixtures;
}
- (LCMesh *)terrainMesh:(NSInteger)key detail:(BOOL)detail error:(NSError **)error { return [_terrain mesh:key detail:detail error:error]; }
- (float)hourAtSimulationTime:(double)seconds { return HCityClockHour(_clock,seconds); }
- (float)bed:(simd_float2)p { return [_terrain bed:p]; }
- (NSNumber *)groundSurfaceAt:(simd_float2)p { return [_terrain playableGroundAt:p]; }
- (NSNumber *)deckSurfaceAt:(simd_float2)p elevation:(float)elevation tolerance:(float)tolerance {
    if(!isfinite(elevation)||!isfinite(tolerance)||tolerance<0||![self contains:p margin:0])return nil;
    simd_int2 cell=CollisionCell(p);NSData *decks=[self block:cell.x z:cell.y create:NO].decks;
    const LCCityTriangle *faces=decks.bytes;float chosen=NAN,best=tolerance;
    for(NSUInteger i=0;i<decks.length/sizeof(*faces);i++){
        float level=LCTriangleHeight(faces[i],p),gap=fabsf(level-elevation);
        if(level>=0&&gap<=best){chosen=level;best=gap;}
    }
    return isfinite(chosen)?@(chosen):nil;
}
- (NSNumber *)deck:(simd_float2)p {
    simd_int2 cell = CollisionCell(p);
    NSData *decks = [self block:cell.x z:cell.y create:NO].decks;
    const LCCityTriangle *faces = decks.bytes;
    float height = NAN;
    for (NSUInteger i = 0; i < decks.length/sizeof(*faces); ++i) height = fmaxf(height,LCTriangleHeight(faces[i],p));
    return isfinite(height) ? @(height) : nil;
}
- (float)surface:(simd_float2)p from:(NSNumber *)height {
    float ground = [self bed:p];
    NSNumber *deck = [self deck:p];
    float reference = height ? height.floatValue : ground;
    return deck && fabsf(deck.floatValue-reference)<=fabsf(ground-reference)+0.4f ? deck.floatValue : ground;
}
- (BOOL)contains:(simd_float2)p margin:(float)margin { return LCInside(p,self.low+margin,self.high-margin); }
// Building damage is visual; surveyed collision solids, rails and fixtures remain immutable.
- (BOOL)staticWalkCollision { return YES; }
- (NSArray<LCRailWalkway *> *)walkwaysAt:(simd_float2)p {
    simd_int2 c=CollisionCell(p);
    return [self block:c.x z:c.y create:NO].walkways;
}
- (float)pedestrianSurface:(simd_float2)p from:(NSNumber *)height {
    if(height)for(LCRailWalkway *walk in [self walkwaysAt:p]){
        float y=[walk floorAt:p ground:[self bed:p] reference:height.floatValue radius:.38f];
        if(isfinite(y))return y;
    }
    return [self surface:p from:height];
}
- (float)pedestrianStepFrom:(simd_float2)from to:(simd_float2)p height:(float)height radius:(float)radius {
    if(![self contains:p margin:radius])return NAN;
    for(LCRailWalkway *walk in [self walkwaysAt:p]){
        float ground=[self bed:p],y=[walk floorAt:p ground:ground reference:height radius:radius];
        if(isfinite(y)){
            // Do not jump between disjoint patches even if their heights
            // match. Raised contact must be reached through the actual toe.
            float fromGround=[self bed:from];
            float old=[walk floorAt:from ground:fromGround reference:height radius:radius];
            if(isfinite(old)||fabsf(y-ground)<.03f){
                return [self blocks:p radius:radius altitude:-INFINITY travelHeight:@(y) onWalkway:walk]?NAN:y;
            }
        }
        // A ground actor may cross underneath a landing; a rider on that
        // landing cannot leave its footprint by snapping to the street.
        float fromGround=[self bed:from];
        if(height>fromGround+.08f&&isfinite([walk floorAt:from ground:fromGround reference:height radius:radius]))return NAN;
    }
    float y=[self surface:p from:@(height)];
    return y>=0&&![self blocks:p radius:radius altitude:-INFINITY travelHeight:@(height)]?y:NAN;
}
- (BOOL)blocks:(simd_float2)p radius:(float)radius altitude:(float)altitude travelHeight:(NSNumber *)height {
    return [self blocks:p radius:radius altitude:altitude travelHeight:height except:nil];
}
- (BOOL)hasPublicBench:(NSUInteger)index at:(simd_float3)center yaw:(float)yaw {
    if(index>=_allFixtures.count)return NO;LCFixture *f=_allFixtures[index];
    return f.kind==LCFixtureBench&&f.seatFinish<0&&fabsf(f.scale-1)<.001f&&simd_distance(f.position,center)<.003f&&fabsf(remainderf(f.yaw-yaw,2*M_PI))<.003f;
}
- (BOOL)publicBench:(NSUInteger)index clearAt:(simd_float2)p radius:(float)radius floor:(float)floor {
    if(index>=_allFixtures.count||radius<.24f||radius>.36f)return NO;
    LCFixture *f=_allFixtures[index];if(f.kind!=LCFixtureBench||f.seatFinish>=0||fabsf(f.scale-1)>.001f||fabsf(f.position.y-floor)>.02f)return NO;
    simd_float2 delta=p-LCXZ(f.position);float c=cosf(f.yaw),s=sinf(f.yaw);
    if(fabsf(simd_dot(delta,(simd_float2){c,-s}))>.13f||simd_dot(delta,(simd_float2){s,c})<.12f||simd_dot(delta,(simd_float2){s,c})>.84f)return NO;
    return ![self blocks:p radius:radius altitude:floor travelHeight:nil except:f];
}
- (BOOL)blocks:(simd_float2)p radius:(float)radius altitude:(float)altitude travelHeight:(NSNumber *)height except:(LCFixture *)allowed {
    return [self blocks:p radius:radius altitude:altitude travelHeight:height onWalkway:nil except:allowed];
}
- (BOOL)blocks:(simd_float2)p radius:(float)radius altitude:(float)altitude travelHeight:(NSNumber *)height onWalkway:(LCRailWalkway *)walkway {
    return [self blocks:p radius:radius altitude:altitude travelHeight:height onWalkway:walkway except:nil];
}
- (BOOL)blocks:(simd_float2)p radius:(float)radius altitude:(float)altitude travelHeight:(NSNumber *)height onWalkway:(LCRailWalkway *)walkway except:(LCFixture *)allowed {
    simd_int2 a = CollisionCell(p-radius), b = CollisionCell(p+radius);
    float level = height ? height.floatValue : altitude;
    for (int x = a.x; x <= b.x; ++x) {
        for (int z = a.y; z <= b.y; ++z) {
            LCCityBlock *block = [self block:x z:z create:NO];
            const uint32_t *solidIndices=block.solids.bytes;
            for (NSUInteger si=0;si<block.solids.length/sizeof(uint32_t);++si) {
                LCCollisionSolid solid=[self collisionSolid:solidIndices[si]];
                if(walkway && walkway==solid.walkway)continue;
                if (solid.top+radius <= altitude || (isfinite(altitude) && altitude+radius<solid.bottom)) continue;
                if (!LCSolidRecordBlocks(_solidStore,solid.slice,solid.low,solid.high,p,radius)) continue;
                if (isfinite(altitude)) return YES;
                if (!isfinite(level)) level = [self bed:p];
                if (level+2 >= solid.bottom && level <= solid.top) return YES;
            }
            if (!block.rails.length && !block.fixtures.length) continue;
            if (!isfinite(level)) level = [self bed:p];
            const Rail *rails = block.rails.bytes;
            for (NSUInteger i = 0; i < block.rails.length/sizeof(*rails); ++i) {
                Rail rail = rails[i];
                float t = Projection(p,LCXZ(rail.a),LCXZ(rail.b),0.0001f);
                simd_float3 q = rail.a+(rail.b-rail.a)*t;
                if (fabsf(q.y-level)<1.25f && simd_distance(p,LCXZ(q))<radius+RailRadius(rail)) return YES;
            }
            const uint32_t *fixtureIndices=block.fixtures.bytes;
            for(NSUInteger fi=0;fi<block.fixtures.length/sizeof(uint32_t);++fi){
                LCFixture *fixture=_allFixtures[fixtureIndices[fi]];
                if(fixture!=allowed&&FixtureBlocks(fixture,p,radius,altitude,level))return YES;
            }
        }
    }
    return NO;
}

- (NSSet<NSValue *> *)barriersNear:(simd_float2)p radius:(float)radius level:(float)level {
    NSMutableSet *result = [NSMutableSet set];
    simd_int2 a = CollisionCell(p-radius), b = CollisionCell(p+radius);
    for (int x = a.x; x <= b.x; ++x) {
        for (int z = a.y; z <= b.y; ++z) {
            LCCityBlock *block = [self block:x z:z create:NO];
            const uint32_t *solidIndices=block.solids.bytes;
            for (NSUInteger si=0;si<block.solids.length/sizeof(uint32_t);++si) {
                LCCollisionSolid solid=[self collisionSolid:solidIndices[si]];
                if (level+2 < solid.bottom || level > solid.top || !LCInside(p,solid.low-radius,solid.high+radius)) continue;
                LCSolidPolygonView polygon=[_solidStore view:solid.slice];
                const simd_float2 *points=polygon.points;
                uint32_t start=0;
                for (uint32_t loop=0;loop<polygon.loopCount;++loop) {
                    uint32_t end=LCSolidLoopEnd(polygon,loop);
                    simd_float2 last = points[end-1];
                    for (NSUInteger i = start; i < end; ++i) {
                        AddSegmentBarrier(result,p,radius,last,points[i],0.035f);
                        last = points[i];
                    }
                    start = end;
                }
            }
            const Rail *rails = block.rails.bytes;
            for (NSUInteger i = 0; i < block.rails.length/sizeof(*rails); ++i) {
                Rail rail = rails[i];
                float t = Projection(p,LCXZ(rail.a),LCXZ(rail.b),0.0001f);
                if (fabsf(rail.a.y+(rail.b.y-rail.a.y)*t-level)<1.25f)
                    AddSegmentBarrier(result,p,radius,LCXZ(rail.a),LCXZ(rail.b),RailRadius(rail));
            }
            const uint32_t *fixtureIndices=block.fixtures.bytes;
            for(NSUInteger fi=0;fi<block.fixtures.length/sizeof(uint32_t);++fi){
                LCFixture *fixture=_allFixtures[fixtureIndices[fi]];
                simd_float2 center = LCXZ(fixture.position), half = FixtureHalf(fixture);
                if (fabsf(fixture.position.y-level)<2 && simd_distance(center,p)<radius+simd_length(half))
                    [result addObject:HBarrierValue((HBarrier){center,half,fixture.yaw})];
            }
        }
    }
    return result;
}
- (BOOL)underwayContains:(simd_float3)point {
    simd_int2 ij=CollisionCell(LCXZ(point));
    NSData *data=[self block:ij.x z:ij.y create:NO].underways;
    const LCCityTriangle *faces=data.bytes;
    for (NSUInteger i=0;i<data.length/sizeof(*faces);++i) {
        float floor=LCTriangleHeight(faces[i],LCXZ(point));
        if (isfinite(floor) && point.y>=floor+.10f) return YES;
    }
    return NO;
}
- (NSData *)tunnelLightsNear:(simd_float3)eye {
    if (![self underwayContains:eye] || eye.y>=[self bed:LCXZ(eye)]) return [NSData data];
    simd_float3 closest[4]={0};float distances[4]={INFINITY,INFINITY,INFINITY,INFINITY};
    const simd_float3 *lights=_tunnelLamps.bytes;
    for (NSUInteger i=0;i<_tunnelLamps.length/sizeof(*lights);++i) {
        simd_float3 p=lights[i]; float dy=p.y-eye.y;
        if (dy<-.25f || dy>TunnelClearanceTenths*.1f) continue;
        float d=simd_distance_squared(eye,p);
        if (d>=42*42 || d>=distances[3]) continue;
        for (int j=0;j<4;j++) if (d<distances[j]) {
            for (int k=3;k>j;k--) {closest[k]=closest[k-1];distances[k]=distances[k-1];}
            closest[j]=p;distances[j]=d;break;
        }
    }
    NSUInteger count=0;while (count<4 && isfinite(distances[count])) count++;
    return [NSData dataWithBytes:closest length:count*sizeof(*closest)];
}
- (float)cameraScale:(simd_float3)focus boom:(simd_float3)boom {
    int steps = MAX(1,(int)ceilf(simd_length(boom)*2));
    for (int i = 1; i <= steps; ++i) {
        float t = (float)i/steps;
        simd_float3 point = focus+boom*t;
        simd_float2 p = LCXZ(point);
        NSNumber *deck = [self deck:p];
        BOOL touchesDeck = deck && point.y > deck.floatValue-0.8f && point.y < deck.floatValue+0.28f;
        if (touchesDeck || [self blocks:p radius:0.28f altitude:point.y travelHeight:nil] || ([self bed:p]>point.y-0.28f && ![self underwayContains:point]))
            return fmaxf(0.1f,t-1.0f/steps);
    }
    return 1;
}
- (BOOL)canFlyAt:(simd_float2)p height:(float)height {
    float ground = [self bed:p];
    NSNumber *deck = [self deck:p];
    return !(deck && fabsf(deck.floatValue-height)<1.9f) && [self contains:p margin:1.3f] &&
        height >= fmaxf(0,ground) && (height > 0 || ground >= 0) && ![self blocks:p radius:1.3f altitude:height travelHeight:nil];
}
- (NSSet<NSNumber *> *)facadeCellsNear:(simd_float2)p radius:(float)radius {
    simd_int2 a = CollisionCell(p-radius), b = CollisionCell(p+radius);
    NSMutableSet *keys = [NSMutableSet set];
    for (int x = a.x; x <= b.x; ++x) {
        for (int z = a.y; z <= b.y; ++z) {
            LCCityBlock *block=[self block:x z:z create:NO];
            const uint32_t *solidIndices=block.solids.bytes;
            for(NSUInteger si=0;si<block.solids.length/sizeof(uint32_t);++si){
                LCCollisionSolid solid=[self collisionSolid:solidIndices[si]];
                if (!LCSolidRecordBlocks(_solidStore,solid.slice,solid.low,solid.high,p,radius+0.02f)) continue;
                simd_int2 lo = [_terrain cell:solid.low-3], hi = [_terrain cell:solid.high+3];
                for (int row = lo.y; row <= hi.y; ++row)
                    for (int col = lo.x; col <= hi.x; ++col) [keys addObject:@(LCSurveyGridKey(self.grid,col,row))];
            }
        }
    }
    return keys;
}

- (void)strike:(simd_float2)origin direction:(simd_float2)direction reach:(float)reach height:(float)height time:(float)time {
    float nearest = reach;
    NSNumber *targetKey = nil;
    NSData *targetBay = nil;
    NSValue *targetPane = nil;
    WindowHit hit = {0};
    for (NSNumber *key in [self facadeCellsNear:origin radius:reach]) {
        for (LCRegionalBuilding *plan in [_architecture residentPlansForKey:key.integerValue error:NULL]) {
            if (!(height>plan.bottom && height<plan.top)) continue;
            for (LCBuildingWall *wall in plan.walls) {
                if (!wall.runs.count) continue;
                simd_float2 along = wall.along, inward = {-along.y,along.x};
                float incidence = simd_dot(direction,inward);
                if (incidence <= 0.15f) continue;
                simd_float2 offset = wall.start-origin;
                float projection = height < [plan floorBase:1] ? LCStreetProjection(plan,wall) : 0;
                float distance = (simd_dot(offset,inward)-projection)/incidence;
                if (!(distance>0 && distance<=nearest)) continue;
                float x = simd_dot(direction*distance-offset,along);
                if (!(x>0 && x<wall.width)) continue;
                LCWindowBay bay;
                if (!LCBuildingWallWindow(wall,(simd_float2){x,height},plan,&bay)) continue;
                float inset = bay.depth;
                float slope = simd_dot(direction,along)/incidence;
                simd_float2 local = {x+slope*(inset-0.008f),height};
                NSData *panes = LCWindowBayPanes(bay);
                const LCFacadeRect *pane = panes.bytes;
                for (NSUInteger i = 0; i < panes.length/sizeof(*pane); ++i) {
                    if (!LCFacadeRectContains(pane[i],local) ||
                        !LCFacadeRectContains(pane[i],local-(simd_float2){slope*0.035f,0})) continue;
                    nearest = distance;
                    simd_float2 p = origin+direction*(distance+(inset-0.008f)/incidence);
                    hit = (WindowHit){along,pane[i],{p.x,height,p.y},time};
                    targetKey = key;
                    targetBay = LCWindowBayKey(bay,wall);
                    targetPane = LCFacadeRectKey(pane[i]);
                    break;
                }
            }
        }
    }
    if (!targetKey) return;
    for (float d = 0.06f; d < nearest-0.045f; d += 0.08f)
        if ([self blocks:origin+direction*d radius:0.025f altitude:height travelHeight:nil]) return;
    @synchronized (self) {
        if (!_damage) _damage = [NSMutableDictionary dictionary];
        if (!_hits) _hits = [NSMutableData data];
        NSMutableDictionary *cell = _damage[targetKey];
        if (!cell) _damage[targetKey] = cell = [NSMutableDictionary dictionary];
        NSMutableSet *panes = cell[targetBay];
        if (!panes) cell[targetBay] = panes = [NSMutableSet set];
        if ([panes containsObject:targetPane]) return;
        [panes addObject:targetPane];
        [_hits appendBytes:&hit length:sizeof(hit)];
    }
}

- (LCBuildingDamage *)damageForKey:(NSInteger)key {
    @synchronized (self) {
        NSDictionary *cell = _damage[@(key)];
        if (!cell) return nil;
        return [[NSDictionary alloc] initWithDictionary:cell copyItems:YES];
    }
}
- (NSInteger)windowHitCount { @synchronized (self) { return _hits.length/sizeof(WindowHit); } }
- (simd_float3)windowHitPoint:(NSInteger)index {
    @synchronized (self) { return ((const WindowHit *)_hits.bytes)[index].point; }
}
- (float)windowHitTime:(NSInteger)index {
    @synchronized (self) { return ((const WindowHit *)_hits.bytes)[index].time; }
}
- (LCMesh *)debrisAt:(float)time {
    NSData *snapshot;
    @synchronized (self) { snapshot = [_hits copy]; }
    LCMeshBatch *batch = [LCMeshBatch new];
    const WindowHit *hits = snapshot.bytes;
    for (NSUInteger h = 0; h < snapshot.length/sizeof(*hits); ++h) {
        WindowHit hit = hits[h];
        float age = time-hit.time;
        if (age < 0 || age >= 0.9f) continue;
        simd_float3 u = {hit.along.x,0,hit.along.y}, up = {0,1,0}, normal = simd_cross(up,u);
        float width = fminf(LCFacadeRectWidth(hit.pane),1.3f), height = fminf(LCFacadeRectHeight(hit.pane),1.4f);
        simd_float2 uv = LCWindowGlassCode(100,0,0)+0.375f;
        for (int i = 0; i < 24; ++i) {
            float phase = i*2.39996323f, a = sinf(phase), b = cosf(phase);
            float radius = sqrtf((i+1)/24.0f);
            simd_float3 velocity = u*(a*1.4f)+up*(b*1.6f+0.34f)+normal*(0.6f+radius);
            simd_float3 origin = hit.point+(u*(a*width)+up*(b*height))*(radius*0.35f);
            simd_float3 center = origin+velocity*age-up*(4.905f*age*age);
            simd_quatf rotation = simd_quaternion(phase+age*(8+i),simd_normalize(u*a+up*b+normal*0.3f));
            float size = (0.045f+0.108f*radius)*simd_clamp((0.9f-age)*5,0,1);
            simd_float3 n = simd_act(rotation,normal), x = simd_act(rotation,u)*size, y = simd_act(rotation,up)*size;
            simd_float4 light = {1,0,0,1};
            uint32_t start = [batch vertex:center-x*0.45f normal:n uv:uv color:light];
            [batch vertex:center+y normal:n uv:uv color:light];
            [batch vertex:center+x*0.56f-y*0.54f normal:n uv:uv color:light];
            [batch triangle:45];
            [batch triangle:45 a:start+2 b:start+1 c:start];
        }
    }
    return [batch mesh];
}

static void BridgeQuad(LCMeshBatch *batch, int slot, simd_float3 p, simd_float3 q, simd_float3 r, simd_float3 s) {
    simd_float3 n = simd_normalize(simd_cross(q-p,r-p));
    float w = simd_distance(p,q), h = simd_distance(p,s);
    [batch vertex:p normal:n uv:(simd_float2){0,0} light:1];
    [batch vertex:q normal:n uv:(simd_float2){w,0} light:1];
    [batch vertex:r normal:n uv:(simd_float2){w,h} light:1];
    [batch vertex:s normal:n uv:(simd_float2){0,h} light:1];
    [batch quad:slot];
}
static void BridgeStripe(LCMeshBatch *batch, Bridge bridge, int slot, float x, float y, float up, float from, float to) {
    const simd_float3 normal = {0,1,0};
    simd_float2 coords[] = {{x,from},{y,from},{y,to},{x,to}};
    for (int i = 0; i < 4; ++i) {
        float offset = coords[i].x, t = coords[i].y;
        simd_float3 a = StationPoint(bridge.start,offset), b = StationPoint(bridge.end,offset), p = a+(b-a)*t+normal*up;
        float station = bridge.distance+t*bridge.extent;
        if (slot==LCMeshPavers) {
            float across = offset+bridge.width/2;
            [batch vertex:p normal:normal uv:(simd_float2){across/bridge.width,across} color:(simd_float4){1,5,5,station}];
        } else if (slot==1 || slot==9 || slot==LCMeshYellowPaint) {
            [batch vertex:p normal:normal uv:(simd_float2){station,offset*bridge.lanes/bridge.width}
                     color:(simd_float4){bridge.layer==RoadTunnel ? .42f : 1,bridge.lanes,bridge.layer==RoadTunnel ? .42f : 1,1}];
        } else [batch vertex:p normal:normal uv:LCXZ(p) light:1];
    }
    [batch quad:slot];
}
static void DrawBridge(LCMeshBatch *batch, Bridge bridge, LCTerrainPlan *terrain) {
    float half = bridge.width/2;
    simd_float3 a = StationPoint(bridge.start,-half), b = StationPoint(bridge.start,half);
    simd_float3 c = StationPoint(bridge.end,half), d = StationPoint(bridge.end,-half);
    BridgeStripe(batch,bridge,bridge.slot==LCMeshCycleway ? 1 : bridge.slot,-half,half,0,0,1);
    if (bridge.layer==LegacyBridge && bridge.slot==1 && bridge.width>=4) {
        BridgeStripe(batch,bridge,9,-half+0.20f,-half+0.32f,0.015f,0,1);
        BridgeStripe(batch,bridge,9,half-0.32f,half-0.20f,0.015f,0,1);
        for (float dash = floorf(bridge.distance/8)*8; dash < bridge.distance+bridge.extent; dash += 8) {
            float from = fmaxf(0,(dash-bridge.distance)/bridge.extent);
            float to = fminf(1,(dash+3-bridge.distance)/bridge.extent);
            if (to <= from) continue;
            for (int i = 1; i < bridge.lanes; ++i) {
                float offset = bridge.width*i/bridge.lanes-half;
                BridgeStripe(batch,bridge,9,offset-0.06f,offset+0.06f,0.018f,from,to);
            }
        }
    }
    if (bridge.layer!=LegacyBridge) {
        float travel=half-1.f;
        for (int side=-1;side<=1;side+=2)
            if (!((bridge.start.open|bridge.end.open)&(side<0 ? 2:4)))
                BridgeStripe(batch,bridge,9,side*(half-1)-.07f,side*(half-1)+.07f,.018f,0,1);
        // Narrow taper noses are fully paved; paint starts only after
        // there is room for both travel lanes.
        if (bridge.lanes>1 && fminf(bridge.start.widthScale,bridge.end.widthScale)>.6f) {
        // Keep opposing traffic separated with two yellow center lines.
        BridgeStripe(batch,bridge,LCMeshYellowPaint,-.24f,-.11f,.018f,0,1);
        BridgeStripe(batch,bridge,LCMeshYellowPaint,.11f,.24f,.018f,0,1);
        for (float dash=floorf(bridge.distance/12)*12;dash<bridge.distance+bridge.extent;dash+=12) {
            float f=fmaxf(0,(dash-bridge.distance)/bridge.extent),t=fminf(1,(dash+5-bridge.distance)/bridge.extent);
            if (t<=f) continue;
            for (int lane=1;lane<bridge.lanes;lane++) {
                if (lane==bridge.lanes/2) continue;
                float offset=2*travel*lane/bridge.lanes-travel;
                BridgeStripe(batch,bridge,9,offset-.065f,offset+.065f,.018f,f,t);
            }
        }
    }
    }
    if (bridge.layer==RoadCut || bridge.layer==RoadTunnel || (bridge.layer==RoadViaduct && bridge.start.landing)) {
        const simd_float3 up={0,1,0};
        const float clearance=TunnelClearanceTenths*.1f;
        for (int side=-1;side<=1;side+=2) {
            simd_float3 p0=StationPoint(bridge.start,side*half),p1=StationPoint(bridge.end,side*half);
            float h0=[terrain relief:LCXZ(p0)]-p0.y, h1=[terrain relief:LCXZ(p1)]-p1.y;
            if (bridge.layer==RoadTunnel) {
                // Light washable lining below the structural concrete wall,
                // plus a narrow weathered base strip.
                simd_float3 lo0=p0+up*.22f,lo1=p1+up*.22f,mid0=p0+up*2.15f,mid1=p1+up*2.15f;
                if (side<0) {
                    BridgeQuad(batch,8,p0,p1,lo1,lo0);
                    BridgeQuad(batch,7,lo0,lo1,mid1,mid0);
                    BridgeQuad(batch,8,mid0,mid1,p1+up*clearance,p0+up*clearance);
                } else {
                    BridgeQuad(batch,8,p1,p0,lo0,lo1);
                    BridgeQuad(batch,7,lo1,lo0,mid0,mid1);
                    BridgeQuad(batch,8,mid1,mid0,p0+up*clearance,p1+up*clearance);
                }
                continue;
            }
            BOOL wall=fminf(h0,h1)>=.35f && !((bridge.start.open|bridge.end.open)&(side<0 ? 2:4));
            if (wall) {
                h0+=.6f;h1+=.6f;
                if (side<0) BridgeQuad(batch,8,p0,p1,p1+up*h1,p0+up*h0);
                else BridgeQuad(batch,8,p1,p0,p0+up*h0,p1+up*h1);
            } else {
                // The cut bed's 1/256 m contours and the rendered deck have
                // independent grade samples. Close the physical seam with a
                // narrow concrete shoulder strip, not a floating sky gap.
                simd_float2 x=LCXZ(p0)+bridge.start.right*(.09f*side),z=LCXZ(p1)+bridge.end.right*(.09f*side);
                simd_float3 q0={x.x,[terrain relief:x]+.006f,x.y},q1={z.x,[terrain relief:z]+.006f,z.y};
                if (side<0) BridgeQuad(batch,8,p0,q0,q1,p1);
                else BridgeQuad(batch,8,p1,q1,q0,p0);
            }
        }
        if (bridge.layer==RoadTunnel) {
            // Opaque concrete soffit, junction portal fascia, lit strip.
            BridgeQuad(batch,8,d+up*clearance,c+up*clearance,b+up*clearance,a+up*clearance);
            if (bridge.first || bridge.last) {
                simd_float3 l=bridge.first ? a:d, r=bridge.first ? b:c;
                simd_float3 lt=l+up*clearance,rt=r+up*clearance;
                simd_float3 L=lt,R=rt;
                L.y=fmaxf(lt.y+.35f,[terrain relief:LCXZ(l)]);R.y=fmaxf(rt.y+.35f,[terrain relief:LCXZ(r)]);
                if (bridge.first) BridgeQuad(batch,8,lt,rt,R,L); else BridgeQuad(batch,8,rt,lt,L,R);
            }
            if (bridge.first || bridge.last) {
                Station station=bridge.first ? bridge.start : bridge.end;
                simd_float2 direction=simd_normalize(bridge.end.center-bridge.start.center)*(bridge.first ? 1.f:-1.f);
                LCTunnelPortalDraw(batch,(simd_float3){station.center.x,station.level,station.center.y},direction,bridge.width,clearance,@"TUNNEL");
            }
            simd_float3 startFloor={bridge.start.center.x,bridge.start.level,bridge.start.center.y};
            simd_float3 endFloor={bridge.end.center.x,bridge.end.level,bridge.end.center.y};
            LCTunnelWallDetails(batch,startFloor,endFloor,bridge.start.right,bridge.end.right,
                                bridge.width,clearance,bridge.distance);
            TunnelFixtures(bridge,^(simd_float3 center,simd_float3 along,simd_float3 right) {
                // Housing surrounds the emissive lens; no untextured quad
                // masquerading as a fixture. Its backing is photo steel.
                simd_float3 u=along*.78f,v=right*1.25f;
                simd_float3 back=center+up*.055f;
                BridgeQuad(batch,11,back-u-v,back+u-v,back+u+v,back-u+v);
                simd_float3 A=center-along*.65f-right*1.1f,B=center+along*.65f-right*1.1f;
                simd_float3 C=center+along*.65f+right*1.1f,D=center-along*.65f+right*1.1f;
                BridgeQuad(batch,LCMeshDeckLight,A,B,C,D);
            });
        }
        return;
    }
    simd_float3 up = {0,1,0}, depth = up*0.52f;
    BridgeQuad(batch,8,d-depth,c-depth,b-depth,a-depth);
    simd_float3 ends[] = {d,a,b,c};
    for (int side = 0; side < 2; ++side) {
        simd_float3 p = ends[side*2], q = ends[side*2+1];
        BridgeQuad(batch,8,p-depth,q-depth,q,p);
        if (fminf(bridge.start.rise,bridge.end.rise)>=0.2f) {
            simd_float3 inset = simd_normalize(simd_cross(up,q-p))*0.16f;
            simd_float3 u = p+up*0.8f, v = q+up*0.8f;
            BridgeQuad(batch,8,p,q,v,u);
            BridgeQuad(batch,8,q+inset,p+inset,u+inset,v+inset);
            BridgeQuad(batch,11,u,v,v+inset,u+inset);
        }
    }
    if (bridge.start.pier && bridge.layer!=RoadSuspension) {
        simd_float3 l = StationPoint(bridge.start,-bridge.width*0.24f)-up*0.5f;
        simd_float3 r = StationPoint(bridge.start,bridge.width*0.24f)-up*0.5f;
        simd_float3 f = {bridge.start.right.y*0.6f,0,-bridge.start.right.x*0.6f};
        simd_float3 corners[] = {l-f,r-f,r+f,l+f};
        simd_float3 base = up*(bridge.start.rise+0.5f);
        for (int i = 0; i < 4; ++i) {
            simd_float3 p = corners[(i+3)%4], q = corners[i];
            BridgeQuad(batch,8,q,p,p-base,q-base);
        }
    }
}
void LCCityMember(LCMeshBatch *batch, simd_float3 a, simd_float3 b, float half, int slot, BOOL capped) {
    simd_float3 up = {0,1,0};
    if (simd_distance(a,b)<=0.01f) return;
    simd_float3 axis = simd_normalize(b-a);
    simd_float3 u = fabsf(axis.y)>0.99f ? (simd_float3){1,0,0} : simd_normalize(simd_cross(axis,up));
    simd_float3 v = simd_cross(axis,u);
    simd_float3 normals[] = {u,v,-u,-v};
    for (int i = 0; i < 4; ++i) {
        simd_float3 n = normals[i], w = simd_cross(axis,n)*half;
        simd_float3 points[] = {a-w,a+w,b+w,b-w};
        for (int j = 0; j < 4; ++j) {
            simd_float3 p = points[j]+n*half;
            [batch vertex:p normal:n uv:LCXZ(p)+(simd_float2){0,p.y} light:1];
        }
        [batch quad:slot];
    }
    if (capped) {
        for (int i = 0; i < 2; ++i) {
            simd_float3 p = i ? b : a, n = i ? axis : -axis, w = simd_cross(n,u);
            simd_float3 d[] = {u+w,w-u,-u-w,u-w};
            for (int j = 0; j < 4; ++j) {
                simd_float3 q = p+d[j]*half;
                [batch vertex:q normal:n uv:LCXZ(q)+(simd_float2){0,q.y} light:1];
            }
            [batch quad:slot];
        }
    }
}
static void DrawRail(LCMeshBatch *batch, Rail rail) {
    simd_float3 up = {0,1,0};
    if (rail.style == RailConcrete) {
        LCCityMember(batch,rail.a+up*0.17f,rail.b+up*0.17f,0.24f,8,NO);
        LCCityMember(batch,rail.a+up*0.53f,rail.b+up*0.53f,0.15f,8,NO);
        LCCityMember(batch,rail.a+up*0.76f,rail.b+up*0.76f,0.10f,8,NO);
    } else if (rail.style != RailDeck) {
        float h = rail.style == RailBeam ? 0.62f : 0.92f;
        LCCityMember(batch,rail.a-up*0.15f,rail.a+up*h,0.065f,11,NO);
        LCCityMember(batch,rail.a+up*h,rail.b+up*h,0.083f,7,NO);
        simd_float3 lower = up*(rail.style == RailBeam ? h-0.16f : 0.47f);
        LCCityMember(batch,rail.a+lower,rail.b+lower,0.074f,7,NO);
    }
}
static simd_float3 WirePoint(LCSignalWire *wire, float t) {
    return wire.a+(wire.b-wire.a)*t+(simd_float3){0,7.2f-2.4f*t*(1-t),0};
}
static void DrawWire(LCMeshBatch *batch, LCSignalWire *wire) {
    simd_float3 up = {0,1,0}, span = wire.b-wire.a;
    LCCityMember(batch,wire.a,wire.a+up*7.3f,0.11f,7,NO);
    LCCityMember(batch,wire.b,wire.b+up*7.3f,0.11f,7,NO);
    for (int i = 0; i < 8; ++i) LCCityMember(batch,WirePoint(wire,i/8.0f),WirePoint(wire,(i+1)/8.0f),0.022f,11,NO);
    for (LCRoadFace *face in wire.heads) {
        float t = simd_clamp(simd_dot(face.target-LCXZ(wire.a),LCXZ(span))/simd_length_squared(LCXZ(span)),0,1);
        simd_float3 anchor = WirePoint(wire,t), center = {face.target.x,anchor.y-0.8f,face.target.y};
        LCCityMember(batch,anchor,center+up*0.39f,0.032f,11,NO);
        [face draw:batch center:center maxWidth:2.65f];
    }
}
- (LCMesh *)landmarkBridgeGeometry:(NSInteger)key detail:(BOOL)detail {
    const LCSuspensionBridge *bridges=_suspensions.bytes;
    simd_int2 ij={(int)(key%self.grid.columns),(int)(key/self.grid.columns)};
    simd_float2 lo=self.low+(simd_float2){ij.x,ij.y}*100, hi=lo+100;
    LCMeshBatch *batch=nil;
    for (NSUInteger i=0;i<_suspensions.length/sizeof(*bridges);i++) {
        LCSuspensionBridge b=bridges[i];
        float pad=b.width/2+8; simd_float2 min=simd_min(b.start,b.end)-pad,max=simd_max(b.start,b.end)+pad;
        if (min.x>hi.x || min.y>hi.y || max.x<lo.x || max.y<lo.y) continue;
        if (!batch) batch=[LCMeshBatch new];
        LCSuspensionDraw(batch,b,key,^NSInteger(simd_float2 p){return [self keyAt:p].integerValue;},detail);
    }
    return batch.mesh;
}
- (LCMesh *)bridgeGeometry:(NSInteger)key {
    NSData *spans = _bridges[@(key)], *rails = _roadside[@(key)];
    NSArray *wires = _wires[@(key)];
    NSData *utilities=_utilities[@(key)],*paint=_wayfindingPaint[@(key)];
    NSArray *signs=_wayfinding[@(key)];
    if (!spans && !rails && !wires && !utilities && !signs && !paint) return nil;
    LCMeshBatch *batch = [LCMeshBatch new];
    const Bridge *bridge = spans.bytes;
    for (NSUInteger i = 0; i < spans.length/sizeof(*bridge); ++i) DrawBridge(batch,bridge[i],_terrain);
    const Rail *rail = rails.bytes;
    for (NSUInteger i = 0; i < rails.length/sizeof(*rail); ++i) DrawRail(batch,rail[i]);
    for (LCSignalWire *wire in wires) DrawWire(batch,wire);
    const LCUtilityCable *cables=utilities.bytes;
    for (NSUInteger i=0;i<utilities.length/sizeof(*cables);++i) LCUtilityDraw(batch,cables[i]);
    for(LCWayfinding *sign in signs)[sign draw:batch];
    if(paint)LCWayfindingPaintDraw(batch,paint);
    return [batch mesh];
}
@end
