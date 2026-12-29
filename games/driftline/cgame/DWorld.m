#import "LocalPreviewStorage.h"
#import "Driftline.h"
#import "DStationRooms.h"
#import "World.h"
#import "Shared.h"
#import "Common.h"
#import "Sandbox.h"
#import "DGate.h"
#import "DCrewDuty.h"
#import "DParking.h"
#import "DHumanContact.h"
#include <limits.h>

static const simd_float3 kHangarMin = {-35.2f, 0, -47.2f};
static const simd_float3 kHangarMax = {35.2f, 14.5f, 47.2f};
static const simd_float3 kHullMins = {-0.32f, 0.05f, -0.32f};
static const simd_float3 kHullMaxs = {0.32f, 1.65f, 0.32f};

static BOOL InsideHangar(simd_float3 p) {
    return p.x > kHangarMin.x && p.x < kHangarMax.x && p.y >= 0 && p.y < kHangarMax.y && p.z > kHangarMin.z && p.z < kHangarMax.z;
}

static simd_float3 ClampHangar(simd_float3 p, float radius) {
    p.x = clampf(p.x, kHangarMin.x + radius, kHangarMax.x - radius);
    p.y = clampf(p.y, radius, kHangarMax.y - radius);
    p.z = clampf(p.z, kHangarMin.z + radius, kHangarMax.z - radius);
    return p;
}

static NSDictionary *DSector(void) {
    static NSDictionary *sector;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sector = FSJSON(FSURL(@"data", @"sector", @"json")) ?: @{}; });
    return sector;
}

@implementation DPerson @end
@implementation DCraft @end
@implementation DBody @end
@implementation DShot @end

BOOL DSegmentHits(simd_float3 p0, simd_float3 p1, simd_float3 center, float radius) {
    simd_float3 span = p1 - p0;
    float length2 = simd_length_squared(span);
    float t = length2 > 1e-6f ? clampf(simd_dot(center - p0, span) / length2, 0, 1) : 0;
    return simd_distance(p0 + span * t, center) <= radius;
}

BOOL DCanScoop(float distance, float speed) {
    return distance <= 22.f && speed <= 42.f;
}

int DRepairCost(float hull, float maxHull) {
    float cap = MAX(1.f, maxHull);
    float missing = MAX(0.f, cap - hull);
    if (missing < 0.5f) return 0;
    return MAX(12, (int)lroundf(missing / cap * 90.f));
}

int DRescueFee(int credits) {
    return MIN(MAX(0, credits), MAX(40, credits / 10));
}

float DRockImpactDamage(float speed) {
    if (speed <= 36.f) return 0;
    return (speed - 36.f) * 0.42f;
}

const float DCustomsScanRange = 180.f;
const float DCustomsScanSeconds = 4.5f;

BOOL DCustomsScanTriggered(float patrolDistance, BOOL inLawfulCorridor, int contraband, int heat) {
    if (contraband <= 0 && heat <= 0) return NO;
    return inLawfulCorridor || (patrolDistance >= 0 && patrolDistance <= DCustomsScanRange);
}

float DCustomsScanAdvance(float progress, BOOL inRange, float dt) {
    if (!inRange) return 0;
    if (dt <= 0) return clampf(progress, 0, 1);
    return clampf(progress + dt / DCustomsScanSeconds, 0, 1);
}

BOOL DLawfulDockRefused(int heat, BOOL lawful) {
    return lawful && heat >= 3;
}

NSArray<NSString *> *DCueNames(void) {
    return @[@"footstep", @"airlock", @"trade", @"contract", @"shipyard", @"dock", @"scan", @"heat", @"jettison", @"boost", @"laser", @"impact", @"explosion", @"radio", @"spray", @"rank"];
}

NSString *DCueForToast(NSString *toast) {
    if ([toast isEqual:@"driftline.toast.stolen"]) return @"heat";
    if ([toast isEqual:@"driftline.toast.captured"]) return @"airlock";
    if ([toast isEqual:@"driftline.toast.mined"] || [toast isEqual:@"driftline.toast.seam"]) return @"trade";
    if ([toast containsString:@"boarded"] || [toast containsString:@"disembarked"]) return @"airlock";
    if ([toast containsString:@"boughtship"] || [toast containsString:@"upgraded"] || [toast containsString:@"switched"]) return @"shipyard";
    if ([toast containsString:@"bought"] || [toast containsString:@"sold"] || [toast containsString:@"profit"]) return @"trade";
    if ([toast containsString:@"accepted"] || [toast containsString:@"paid"] || [toast containsString:@"cancelled"]) return @"contract";
    if ([toast containsString:@"landed"] || [toast containsString:@"docked"] || [toast containsString:@"dockfine"]) return @"dock";
    if ([toast containsString:@"scan"] || [toast containsString:@"bribe"]) return @"scan";
    if ([toast containsString:@"heat"] || [toast containsString:@"caught"] || [toast containsString:@"fled"] || [toast containsString:@"refused"] || [toast containsString:@"wanted"]) return @"heat";
    if ([toast containsString:@"jettison"]) return @"jettison";
    if ([toast containsString:@"ambush"] || [toast containsString:@"kill"] || [toast containsString:@"bounty"]) return @"ui-alert";
    if ([toast containsString:@"scoop"] || [toast containsString:@"repaired"] || [toast containsString:@"escape"]) return @"ui-success";
    if ([toast containsString:@"event."] || [toast containsString:@"oreboom"] || [toast containsString:@"shortage"]
        || [toast containsString:@"crunch"] || [toast containsString:@"smuggler"] || [toast containsString:@"expo"]) return @"radio";
    if ([toast containsString:@"painted"] || [toast containsString:@"sprayed"]) return @"spray";
    if ([toast containsString:@"rock"] || [toast containsString:@"lurkers"]) return @"impact";
    if ([toast containsString:@"driftline.toast.rank"]) return @"rank";
    return nil;
}

BOOL DInCorridor(simd_float3 point, simd_float3 entry, simd_float3 gate, float radius) {
    simd_float3 span = gate - entry;
    float length = simd_length(span);
    if (length < 0.01f) return simd_distance(point, gate) <= radius;
    float t = clampf(simd_dot(point - entry, span) / (length * length), 0, 1);
    simd_float3 closest = entry + span * t;
    return simd_distance(point, closest) <= radius;
}

void DStepTraffic(simd_float3 *position, simd_float3 *velocity, NSInteger *pathIndex,
                  NSArray *path, float speed, float dt,
                  const simd_float3 *hazards, const float *radii, int hazardCount) {
    if (!position || !velocity || !pathIndex || path.count < 2) return;
    NSInteger index = *pathIndex;
    if (index < 0 || index >= (NSInteger)path.count) index = 0;
    simd_float3 target = Vec3(path[index]);
    simd_float3 delta = target - *position;
    float dist = simd_length(delta);
    if (dist < 20) {
        index = (index + 1) % (NSInteger)path.count;
        target = Vec3(path[index]);
        delta = target - *position;
        dist = simd_length(delta);
    }
    if (dist > 0.01f) {
        *velocity = delta / dist * speed;
        *position += *velocity * dt;
    } else {
        *velocity = simd_make_float3(0, 0, 0);
    }
    for (int i = 0; i < hazardCount; i++) {
        simd_float3 offset = *position - hazards[i];
        float range = simd_length(offset);
        float keep = radii[i];
        if (range < keep && range > 0.01f) {
            *position = hazards[i] + offset / range * keep;
            *velocity *= 0.35f;
        }
    }
    *pathIndex = index;
}

#import "DStationFrame.h"
#import "DSectorTraffic.h"
@interface DOutpostPort : NSObject
@property(nonatomic,copy) NSString *station;
@property(nonatomic) DStationFrame frame;
@property(nonatomic) DGate gate;
@property(nonatomic) float mooringDepth;
@property(nonatomic) simd_float3 berthMin,berthMax;
@property(nonatomic,strong) id<WorldCollisionV1> collision;
@property(nonatomic) BOOL tried;
@end
@implementation DOutpostPort @end

static const int DFleetVersion = 2;

@interface DParkingSlot : NSObject
@property(nonatomic,copy) NSString *identifier,*station,*stock;
@property(nonatomic) int stockSince;
@property(nonatomic,copy) NSArray<NSString *> *fits;
@property(nonatomic) simd_float3 floor;
@end
@implementation DParkingSlot @end

@interface DParkingPoint : NSObject
@property(nonatomic) simd_float3 position;
@property(nonatomic) simd_quatf orientation;
@end
@implementation DParkingPoint @end

@interface DWorld ()
@property (nonatomic, copy) NSString *interior;
@property (nonatomic) BOOL aboard;
@property (nonatomic) NSInteger cargoRevision;
- (DCraft *)playerCraft;
- (void)spawnCrew;
- (void)spawnSector;
- (BOOL)spawnCraft;
- (void)configurePorts;
- (NSDictionary *)mapNamed:(NSString *)name;
- (id<WorldCollisionV1>)loadPortCollision:(DOutpostPort *)port;
- (void)placeCraft:(DCraft *)craft slot:(DParkingSlot *)slot;
- (DParkingSlot *)freeSlotForCraft:(DCraft *)craft station:(NSString *)station;
- (BOOL)beginParkingTransit:(DCraft *)craft station:(NSString *)station destination:(nullable DParkingSlot *)slot;
- (void)stepParkingTransit:(float)dt;
- (void)advancePursuer:(DBody *)body toward:(simd_float3)goal dt:(float)dt;
- (void)moveSectorNPC:(DBody *)body desired:(simd_float3)desired dt:(float)dt ambient:(BOOL)ambient;
- (void)stepDockedPirates:(float)dt;
- (void)completeLanding:(DCraft *)craft station:(NSString *)station slot:(DParkingSlot *)slot;
- (BOOL)admitDocking:(NSString *)station;
- (void)refreshSalvage;
- (DBody *)activeBountyTarget;
- (void)retireInactiveBountyEncounters;
- (BOOL)restoreBountyEncounter:(NSDictionary *)receipt;
- (void)note:(NSString *)text;
@end

typedef NS_ENUM(NSInteger, DFootAction) {
    DFootNone = -1, DFootHelm, DFootDisembark, DFootAirlock, DFootBoard,
    DFootMarket, DFootShipyard, DFootContracts, DFootSecurity, DFootTalk
};

typedef NS_ENUM(NSInteger, DServicePanel) { DServiceNone, DServiceMarket, DServiceShipyard, DServiceContracts };

NSURL *DLocalPreviewSaveDirectory(NSURL *applicationSupport,NSString *bundleIdentifier) {
    return LocalPreviewDirectory(applicationSupport,@"Driftline",bundleIdentifier);
}
static NSURL *DExplicitSaveURL(NSURL *directory) {
    return LocalPreviewFileURL(directory,@"save.json");
}

@implementation DWorld {
    DServicePanel _servicePanel;
    NSURL *_explicitSaveDirectory;
    NSMutableArray<DPerson *> *_crew;
    DCrewDuty *_crewDuty;
    NSMutableArray<DCraft *> *_craft;
    NSDictionary<NSString *,NSArray<DParkingSlot *> *> *_parking;
    NSDictionary<NSString *,NSDictionary *> *_hangarRules;
    NSMutableDictionary<NSString *,NSString *> *_ownedInstances;
    float _deckClearance;
    NSArray<DParkingPoint *> *_parkingRoute;
    NSUInteger _parkingStep;
    NSString *_parkingStation;
    DParkingSlot *_parkingDestination; // nil for launch. Station-local verified path.
    BOOL _landAfterTransit;
    NSMutableArray<DBody *> *_bodies;
    NSDictionary *_map;
    DStationRooms *_rooms;
    NSMutableSet<NSString *> *_visitedRooms;
    id<WorldAssetV1> _asset;
    NSDictionary<NSString *,DOutpostPort *> *_ports;
    NSString *_enteredPort; // A real inward plane crossing, never persistent career state.
    DGate _driftGate;
    id<WorldCollisionV1> _driftCollision;
    BOOL _marketLatch;
    BOOL _scanActive;
    float _scanProgress;
    float _fireCool;
    BOOL _scanResolvedInRange;
    NSMutableArray<NSMutableDictionary *> *_feed;
    NSString *_lastCue;
    NSInteger _cueSerial;
    float _toastAge;
    float _settle;
    BOOL _boosting;
    BOOL _boostLatch;
    BOOL _dockLatch;
    NSString *_lastDock;
    NSMutableArray<DShot *> *_shots;
    float _gunCool;
    BOOL _waitForRelease;
    NSString *_actionID;
    NSString *_utilityHint;
    float _ambushCool;
    float _lurkerCool;
    int _pirateSerial;
    NSString *_dialogue;
    float _dialogueAge;
    int _heardEvent;
}

// A single typed service panel is the authoritative interaction mode. The
// HUD getters remain stable and cannot represent simultaneous open panels.
- (BOOL)marketOpen { return _servicePanel==DServiceMarket; }
- (BOOL)shipyardOpen { return _servicePanel==DServiceShipyard; }
- (BOOL)contractsOpen { return _servicePanel==DServiceContracts; }
- (void)showServicePanel:(DServicePanel)panel {
    _servicePanel=panel;
    _marketLatch=NO;
    _marketLot=1;
}

- (instancetype)initWithTrade:(DTrade *)trade {
    return [self initWithTrade:trade saveDirectory:nil];
}

- (instancetype)initWithTrade:(DTrade *)trade saveDirectory:(NSURL *)directory {
    if (!(self = [super init])) return nil;
    // Fail an explicit location before any career read. Never silently
    // substitute the existing release save after a local-preview failure.
    if (directory && (!DExplicitSaveURL(directory) ||
        ![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL] ||
        !DExplicitSaveURL(directory))) return nil;
    _explicitSaveDirectory=directory.copy;
    _trade = trade;
    _visitedRooms=[NSMutableSet new];
    _player = [DPerson new];
    _player.identifier = @"player";
    _player.appearance = @"player";
    _player.yaw = M_PI;
    _lookYaw = M_PI;
    _lookPitch = -0.12f;
    _activity = DOnFoot;
    _crew = [NSMutableArray array];
    _craft = [NSMutableArray array];
    _bodies = [NSMutableArray array];
    _feed = [NSMutableArray array];
    _shots = [NSMutableArray array];
    _lastDock = @"drift";
    _dockedStation = @"drift";
    _heardEvent = _trade.eventEpoch;
    [self enterInterior:@"drift" spawn:@"start"];
    [self configurePorts];
    if (![self spawnCraft]) return nil;
    [self spawnSector];
    [self loadSave];
    [self refreshPrompt];
    return self;
}

- (NSDictionary *)mapNamed:(NSString *)name {
    return FSJSON(FSURL(@"maps", name, @"json")) ?: @{};
}

- (void)enterInterior:(NSString *)name spawn:(NSString *)spawn {
    _scanActive=NO;_scanProgress=0;_scanResolvedInRange=NO;
    _interior = [name copy];
    _map = [self mapNamed:name];
    __weak DWorld *weakSelf=self;
    _rooms=[[DStationRooms alloc]initWithZones:_map[@"zones"]?:@[] entered:^(NSString *room) {
        DWorld *owner=weakSelf;
        if(owner&&room)[owner->_visitedRooms addObject:[owner->_interior stringByAppendingFormat:@"/%@",room]];
    }];
    if(!_rooms)NSLog(@"Driftline: invalid room triggers in %@",name);
    _aboard = [name isEqualToString:@"ship"];
    NSURL *url = FSURL(@"maps", JSONString(_map, @"bsp") ?: name, @"bsp");
    id<WorldLoaderV1> loader = [EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
                                                                  interface:@protocol(WorldLoaderV1)
                                                                    version:PluginInterfaceV1 error:NULL];
    _asset = url && loader ? [loader loadWorldAtURL:url unitsPerMeter:JSONFloat(_map, @"unitsPerMeter", 32) error:NULL] : nil;
    if ([name isEqualToString:@"drift"]) {
        _driftGate = DGateRead(JSONObject(_map, @"dockingPortal"));
        // Keep the actual station collision, not the most recently visited cabin.
        _driftCollision = _asset.collision;
    }
    NSDictionary *spawns = JSONObject(_map, @"spawns");
    simd_float3 point = JSONVec3(spawns, spawn, JSONVec3(_map, @"spawn", simd_make_float3(0, 0.05f, 0)));
    _player.position = point;[self sampleFootRoom];
    _player.speed = 0;
    ++_interiorRevision;
    [self spawnCrew];
}

- (void)configurePorts {
    NSMutableDictionary *ports=[NSMutableDictionary dictionary];
    for(DStationDef *station in _trade.stations){
        if(station.hangar)continue;
        NSDictionary *row=[self corridorRowForStation:station.identifier];
        DStationFrame frame=DReadFrame(row[@"frame"],station.asset,station.position);
        NSDictionary *portal=[self mapNamed:station.identifier][@"dockingPortal"],*bounds=portal[@"berthBounds"];
        DGate gate=DGateRead(portal);if(![bounds isKindOfClass:NSDictionary.class])continue;
        simd_float3 lo=JSONVec3(bounds,@"min",0),hi=JSONVec3(bounds,@"max",0);
        if(!simd_all(hi>lo) || hi.x<=gate.width || hi.y<=gate.center.y+gate.height || hi.z<=gate.center.z-gate.inside)continue;
        if(!frame.valid || !gate.valid || simd_distance(DSectorPoint(frame,gate.center),JSONVec3(row,@"gate",0))>.02f)continue;
        DOutpostPort *port=[DOutpostPort new];port.station=station.identifier;port.frame=frame;port.gate=gate;port.berthMin=lo;port.berthMax=hi;
        // Extent of real mooring arms beyond the door, not a sector-wide bubble.
        float endZ=JSONFloat(portal,@"mooringEndZ",gate.center.z+gate.out.z*gate.outside);
        port.mooringDepth=fmaxf(gate.outside,simd_dot((simd_float3){0,0,endZ-gate.center.z},gate.out));
        ports[station.identifier]=port;
    }
    _ports=[ports copy];
}

- (id<WorldCollisionV1>)loadPortCollision:(DOutpostPort *)port {
    if(!port || port.tried)return port.collision;
    port.tried=YES;
    NSURL *url=FSURL(@"maps",port.station,@"bsp");
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
                    interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:NULL];
    port.collision=url && loader ? [loader loadWorldAtURL:url unitsPerMeter:32 error:NULL].collision:nil;
    return port.collision;
}

- (DOutpostPort *)nearestPort:(simd_float3)p maxDistance:(float)radius {
    DOutpostPort *best=nil;float distance=radius;
    for(DOutpostPort *port in _ports.allValues){float d=simd_distance(DSectorPoint(port.frame,port.gate.center),p);
        if(d<distance){distance=d;best=port;}}
    return best;
}
- (NSString *)flightPort {
    if(_activity!=DFlying)return nil;
    DOutpostPort *port=[self nearestPort:self.cameraFocus maxDistance:200];
    return port.station;
}
- (simd_float4x4)sectorFromPort:(NSString *)station {
    DOutpostPort *p=station?_ports[station]:nil;return p?DFrameMatrix(p.frame):matrix_identity_float4x4;
}
- (BOOL)port:(DOutpostPort *)port containsShip:(DCraft *)craft {
    if(!port)return NO;
    DShipFit *ship=[_trade fitNamed:craft.identifier];simd_float3 lo,hi;
    DRotatedHull(ship.hullMin,ship.hullMax,simd_mul(simd_inverse(port.frame.attitude),craft.orientation),&lo,&hi);
    return DGateContains(port.gate,DLocalPoint(port.frame,craft.position),lo,hi);
}
// Closed-hull clearance + centre station + facing + velocity. Being near a
// station or steering into the side of it is never sufficient for docking.
- (BOOL)canLand:(DCraft *)craft atPort:(DOutpostPort *)port {
    if(![_enteredPort isEqual:port.station] || ![self port:port containsShip:craft] || ![self loadPortCollision:port])return NO;
    DGate g=port.gate;simd_float3 p=DLocalPoint(port.frame,craft.position);
    simd_float3 v=simd_act(simd_inverse(port.frame.attitude),craft.move.velocity);
    simd_float3 forward=simd_act(simd_inverse(port.frame.attitude),QuatForward(craft.orientation));
    float depth=simd_dot(p-g.center,g.out);
    return depth<=g.inside+4.f && depth>=g.inside-.002f && simd_length(v)<=12.f
        && simd_dot(forward,-g.out)>.8f && simd_dot(v,g.out)<=1.f;
}
- (BOOL)port:(DOutpostPort *)port containsBerthHull:(DCraft *)craft {
    if(!port||!craft)return NO;
    DShipFit *ship=[_trade fitNamed:craft.identifier];simd_float3 lo,hi;
    DRotatedHull(ship.hullMin,ship.hullMax,simd_mul(simd_inverse(port.frame.attitude),craft.orientation),&lo,&hi);
    simd_float3 p=DLocalPoint(port.frame,craft.position);
    return simd_all(p+lo>=port.berthMin)&&simd_all(p+hi<=port.berthMax);
}
- (BOOL)touchesPort:(NSString *)station {
    DOutpostPort *port=station?_ports[station]:nil;
    return [self port:port containsShip:self.playerCraft]||[self port:port containsBerthHull:self.playerCraft];
}

- (BOOL)hangarVisible {
    if (_activity == DOnFoot) return [_interior isEqualToString:@"drift"];
    simd_float3 p = self.cameraFocus;
    return p.z > -78 && p.z < 65 && fabsf(p.x) < 50 && p.y > -12 && p.y < 30;
}

- (SandboxHull)playerHull {
    return (SandboxHull){ .mins = kHullMins, .maxs = kHullMaxs, .stepHeight = 0.38f };
}

- (simd_float3)slideFrom:(simd_float3)start to:(simd_float3)end {
    id<WorldCollisionV1> collision=_asset.collision;
    if(!collision)return [_interior isEqual:@"drift"]?ClampHangar(end,.45f):start;
    simd_float3 pos=start,remaining=end-start;
    NSArray<DCraft *> *parked=_aboard?@[]:[self parkedCraftAt:_interior];
    for(int pass=0;pass<3&&simd_length_squared(remaining)>1e-10f;pass++){
        simd_float3 want=SandboxSlideMove(collision,pos,pos+remaining,[self playerHull]);
        float earliest=1;simd_float3 n=0;BOOL hit=NO;
        for(DCraft *other in parked){
            DShipFit *fit=[_trade fitNamed:other.identifier];simd_float3 lo,hi;
            DRotatedHull(fit.hullMin,fit.hullMax,[self localOrientationForCraft:other],&lo,&hi);
            simd_float3 q=[self localPositionForCraft:other],normal=0;float at=0;
            if(DParkedHullContact(pos,want,kHullMins,kHullMaxs,q+lo,q+hi,&at,&normal)&&at<=earliest){
                earliest=at;n=normal;hit=YES;
            }
        }
        // Treat crew as the same real upright walking footprint as the
        // player. The authored BSP and parked craft remain authoritative;
        // resolve the earliest human contact and slide along its tangent.
        for(DPerson *npc in _crew){
            float at=0;simd_float3 normal=0;
            if(DHumanContact(pos,want,kHullMins.y,kHullMaxs.y,npc.position,DHumanPairGap,&at,&normal)&&at<=earliest){
                earliest=at;n=normal;hit=YES;
            }
        }
        if(!hit)return want;
        simd_float3 segment=want-pos;
        float len=simd_length(segment);
        simd_float3 at=pos+segment*fmaxf(0,earliest-.002f/fmaxf(len,.002f));
        remaining=want-at;remaining-=fminf(0,simd_dot(remaining,n))*n;pos=at;
    }
    return pos;
}

- (simd_float3)pullCameraFrom:(simd_float3)focus to:(simd_float3)desired radius:(float)radius {
    simd_float3 pulled=SandboxPullCamera(_asset.collision,focus,desired,radius);
    if(_aboard||_activity!=DOnFoot)return pulled;
    float first=1;
    for(DCraft *craft in [self parkedCraftAt:_interior]){
        DShipFit *fit=[_trade fitNamed:craft.identifier];simd_float3 lo,hi,p=[self localPositionForCraft:craft];
        DRotatedHull(fit.hullMin,fit.hullMax,[self localOrientationForCraft:craft],&lo,&hi);
        float at=0;if(DParkedHullContact(focus,pulled,(simd_float3){-radius,-radius,-radius},(simd_float3){radius,radius,radius},p+lo,p+hi,&at,NULL))first=fminf(first,at);
    }
    simd_float3 delta=pulled-focus;return focus+delta*fmaxf(0,first-(first<1?.008f/fmaxf(simd_length(delta),.008f):0));
}

- (NSDictionary *)nearTerminal:(NSString *)kind {
    for (NSDictionary *terminal in JSONArray(_map, @"terminals")) {
        if (![JSONString(terminal, @"kind") isEqualToString:kind]) continue;
        if (simd_distance(_player.position, JSONVec3(terminal, @"pos", simd_make_float3(0, 0, 0))) < 3.2f)
            return terminal;
    }
    return nil;
}

- (NSArray<DPerson *> *)crew { return _crew; }
- (NSArray<DCraft *> *)craft { return _craft; }
- (NSArray<DBody *> *)bodies { return _bodies; }

- (void)spawnCrew {
    [_crew removeAllObjects];
    NSDictionary *rosters = FSJSON(FSURL(@"maps", @"crew-shifts", @"json"));
    NSDictionary *roster = rosters[@"interiors"][_interior];
    _crewDuty = nil;
    if (roster) {
        _crewDuty = [[DCrewDuty alloc] initWithInterior:_interior specification:roster collision:_asset.collision];
        [_crew addObjectsFromArray:_crewDuty.people];
        return;
    }
    // Compatibility for explicitly authored older interior maps only.
    NSArray *looks = @[@"street", @"woman", @"hoodie", @"local", @"street", @"woman"];
    NSArray *patrols = JSONArray(_map, @"patrols");
    for (NSUInteger i = 0; i < patrols.count; i++) {
        NSArray *route = patrols[i];
        if (![route isKindOfClass:NSArray.class] || !route.count) continue;
        DPerson *npc = [DPerson new];
        npc.identifier = [NSString stringWithFormat:@"%@-crew%lu", _interior ?: @"map", (unsigned long)i];
        npc.appearance = looks[i % looks.count];
        npc.position = Vec3(route[0]);
        npc.crew = YES;
        npc.role = (i == 0 && ![_interior isEqualToString:@"ship"]) ? @"mechanic" : @"crew";
        npc.yaw = i * 0.7f;
        npc.waypoint = 0;
        [_crew addObject:npc];
    }
    if (![_interior isEqualToString:@"ship"]) {
        simd_float3 lounge = [_interior isEqualToString:@"drift"]
            ? simd_make_float3(24.f, 1.25f, 63.f) : simd_make_float3(15.f, 0.05f, 18.f);
        DPerson *broker = [DPerson new];
        broker.identifier = [NSString stringWithFormat:@"%@-broker", _interior ?: @"map"];
        broker.appearance = @"local";
        broker.role = @"broker";
        broker.position = lounge;
        broker.crew = YES;
        broker.yaw = (float)M_PI;
        [_crew addObject:broker];
    }
}

- (DParkingSlot *)slotNamed:(NSString *)slot atStation:(NSString *)station {
    if(![slot isKindOfClass:NSString.class]||![station isKindOfClass:NSString.class])return nil;
    for(DParkingSlot *p in _parking[station]) if([p.identifier isEqual:slot])return p;
    return nil;
}
- (BOOL)slot:(DParkingSlot *)slot fitsCraft:(DCraft *)craft {
    return slot && (!slot.fits.count||[slot.fits containsObject:craft.identifier]);
}
- (simd_float3)parkedOrigin:(DCraft *)craft at:(DParkingSlot *)slot {
    DShipFit *fit=[_trade fitNamed:craft.identifier];
    return slot.floor+(simd_float3){0,_deckClearance-fit.hullMin.y,0};
}
- (simd_quatf)dockAttitude {
    return LookRotation((simd_float3){0,0,-1},(simd_float3){0,1,0});
}
- (simd_float3)sectorPoint:(simd_float3)p atStation:(NSString *)station {
    DOutpostPort *port=_ports[station];return port?DSectorPoint(port.frame,p):p;
}
- (simd_quatf)sectorAttitude:(simd_quatf)q atStation:(NSString *)station {
    DOutpostPort *port=_ports[station];return port?simd_mul(port.frame.attitude,q):q;
}
- (simd_float3)localPositionForCraft:(DCraft *)craft {
    DOutpostPort *port=_ports[craft.station];return port?DLocalPoint(port.frame,craft.position):craft.position;
}
- (simd_quatf)localOrientationForCraft:(DCraft *)craft {
    DOutpostPort *port=_ports[craft.station];return port?simd_mul(simd_inverse(port.frame.attitude),craft.orientation):craft.orientation;
}
- (void)placeCraft:(DCraft *)craft slot:(DParkingSlot *)slot {
    craft.station=slot.station;craft.slotID=slot.identifier;craft.parked=YES;
    craft.position=[self sectorPoint:[self parkedOrigin:craft at:slot] atStation:slot.station];
    craft.orientation=[self sectorAttitude:[self dockAttitude] atStation:slot.station];
    ShipMoveState move=craft.move;ShipMoveReset(&move,craft.position,craft.orientation);move.velocity=0;move.throttle=0;craft.move=move;
}
- (DCraft *)craftInstance:(NSString *)key {
    for(DCraft *c in _craft)if([c.instanceID isEqual:key])return c;
    return nil;
}
- (BOOL)ownsCraft:(DCraft *)craft {
    return craft && [_ownedInstances[craft.identifier] isEqual:craft.instanceID] && [_trade ownsShip:craft.identifier];
}
- (NSString *)ownedCraftStation:(NSString *)fit {
    DCraft *c=[self craftInstance:_ownedInstances[fit]];
    return c.parked?c.station:nil;
}
- (NSArray<DCraft *> *)parkedCraftAt:(NSString *)station {
    NSMutableArray *result=[NSMutableArray array];
    for(DCraft *c in _craft)if(c.parked&&[c.station isEqual:station])[result addObject:c];
    return result;
}
- (DCraft *)availableCraft:(NSString *)fit atStation:(NSString *)station {
    if([_trade ownsShip:fit]){
        DCraft *c=[self craftInstance:_ownedInstances[fit]];
        return c.parked&&[c.station isEqual:station]?c:nil;
    }
    for(DCraft *c in _craft)if(c.parked&&[c.station isEqual:station]&&[c.identifier isEqual:fit])return c;
    return nil;
}
- (NSString *)shipyardStationForFit:(NSString *)fit {
    // Prefer a local sale. Once purchased, only the actual owned unit counts.
    if ([_trade ownsShip:fit]) return [self ownedCraftStation:fit];
    NSString *here = _dockedStation ?: _interior;
    NSString *first = nil;
    for (DCraft *craft in _craft) {
        if (!craft.parked || ![craft.identifier isEqual:fit]) continue;
        if ([craft.station isEqual:here]) return here;
        if (!first) first = craft.station;
    }
    return first;
}
- (BOOL)slotFree:(DParkingSlot *)slot except:(DCraft *)craft {
    for(DCraft *other in _craft)
        if(other!=craft&&other.parked&&[other.station isEqual:slot.station]&&[other.slotID isEqual:slot.identifier])return NO;
    return YES;
}
- (DParkingSlot *)freeSlotForCraft:(DCraft *)craft station:(NSString *)station {
    // Prefer the old/default pad, then the innermost available certified pad.
    DParkingSlot *preferred=[self slotNamed:craft.slotID atStation:station];
    if([craft.station isEqual:station]&&[self slot:preferred fitsCraft:craft]&&[self slotFree:preferred except:craft])return preferred;
    for(DParkingSlot *slot in _parking[station])
        if([self slot:slot fitsCraft:craft]&&[self slotFree:slot except:craft])return slot;
    return nil;
}
- (BOOL)spawnCraft {
    NSDictionary *doc=FSJSON(FSURL(@"data",@"hangars",@"json"));
    if(![doc isKindOfClass:NSDictionary.class]||[doc[@"version"] intValue]!=1)return NO;
    _deckClearance=JSONFloat(doc,@"clearanceMetres",.12f);
    if(!isfinite(_deckClearance)||_deckClearance<.05f||_deckClearance>.4f)return NO;
    _hangarRules=doc[@"stations"];
    if(![_hangarRules isKindOfClass:NSDictionary.class])return NO;
    NSMutableDictionary *parking=[NSMutableDictionary dictionary];
    _ownedInstances=[NSMutableDictionary dictionary];
    [_craft removeAllObjects];
    for(DStationDef *station in _trade.stations){
        NSString *sid=station.identifier;
        NSDictionary *rule=_hangarRules[sid];
        NSArray *rows=rule[@"slots"];
        if(![rule isKindOfClass:NSDictionary.class]||![rows isKindOfClass:NSArray.class]||!rows.count
           ||(!station.hangar&&!_ports[sid]))return NO;
        float height=JSONFloat(rule,@"transferHeight",0);
        NSArray *release=rule[@"release"];
        if(!isfinite(height)||height<4||height>12||![release isKindOfClass:NSArray.class]||release.count!=3)return NO;
        NSMutableArray *slots=[NSMutableArray array];NSMutableSet *ids=[NSMutableSet set];
        for(NSDictionary *row in rows){
            NSString *key=JSONString(row,@"id"),*stock=JSONString(row,@"stock");
            NSArray *floor=row[@"floor"],*fits=row[@"fit"];
            if(!key.length||[key containsString:@"/"]||[ids containsObject:key]||![floor isKindOfClass:NSArray.class]||floor.count!=3
                ||(stock.length&&![_trade fitNamed:stock])||(fits&&![fits isKindOfClass:NSArray.class]))return NO;
            for(id value in floor)if(![value isKindOfClass:NSNumber.class]||!isfinite([value floatValue]))return NO;
            for(id fit in fits)if(![fit isKindOfClass:NSString.class]||![_trade fitNamed:fit])return NO;
            [ids addObject:key];
            DParkingSlot *slot=[DParkingSlot new];slot.identifier=key;slot.station=sid;slot.stock=stock?:@"";
            slot.stockSince=JSONInt(row,@"stockSince",1);
            if(slot.stockSince<1||slot.stockSince>DFleetVersion)return NO;
            slot.floor=Vec3(floor);slot.fits=fits?:@[];[slots addObject:slot];
            if(!stock.length)continue;
            DCraft *craft=[DCraft new];craft.identifier=stock;craft.instanceID=[NSString stringWithFormat:@"%@/%@",sid,key];
            if(![self slot:slot fitsCraft:craft])return NO;
            [self placeCraft:craft slot:slot];[_craft addObject:craft];
            // Legacy duplicate fits prefer Drift. Outpost-only models also
            // need a provisional owner until the exact saved ID is restored.
            if([_trade ownsShip:stock]&&(station.hangar||!_ownedInstances[stock]))
                _ownedInstances[stock]=craft.instanceID;
        }
        parking[sid]=slots;
    }
    _parking=parking;
    for(NSString *fit in _trade.ledger.owned)if(!_ownedInstances[fit])return NO;
    return _craft.count>0 && [self playerCraft]!=nil;
}
- (simd_float3)boardingPointForCraft:(DCraft *)craft {
    simd_float3 p=[self localPositionForCraft:craft],lo,hi;
    DShipFit *fit=[_trade fitNamed:craft.identifier];
    DRotatedHull(fit.hullMin,fit.hullMax,[self localOrientationForCraft:craft],&lo,&hi);
    DParkingSlot *slot=[self slotNamed:craft.slotID atStation:craft.station];
    // Walk to the inner aisle, not into rear machinery or under a wing.
    p.x+=p.x<0?hi.x+.75f:lo.x-.75f;
    p.y=slot?slot.floor.y:0;
    return p;
}
- (simd_float3)nearestHullAccess:(DCraft *)craft from:(simd_float3)p {
    simd_float3 origin=[self localPositionForCraft:craft],lo,hi;
    DShipFit *fit=[_trade fitNamed:craft.identifier];
    DRotatedHull(fit.hullMin,fit.hullMax,[self localOrientationForCraft:craft],&lo,&hi);
    simd_float3 q=simd_clamp(p,origin+lo,origin+hi);
    q.y=p.y; // foot approach distance, independent of the model's height
    return q;
}

- (DBody *)addBody:(NSString *)identifier asset:(NSString *)asset style:(NSString *)style
              name:(NSString *)name position:(simd_float3)position radius:(float)radius station:(BOOL)station {
    DBody *body = [DBody new];
    body.identifier = identifier;
    body.asset = asset;
    body.style = style;
    body.name = name;
    body.position = position;
    body.radius = radius;
    body.station = station;
    [_bodies addObject:body];
    return body;
}

- (void)spawnSector {
    for (DStationDef *station in _trade.stations) {
        float radius = station.hangar ? 90 : 48;
        [self addBody:station.identifier asset:station.asset style:station.style
                 name:station.name position:station.position radius:radius station:YES];
    }
    for (NSDictionary *row in JSONArray(DSector(), @"landmarks")) {
        NSString *identifier = JSONString(row, @"id");
        float radius = [JSONString(row, @"asset") isEqualToString:@"JumpGate"] ? 80 : 28;
        if ([identifier isEqualToString:@"belt"]) radius = 0;
        if ([identifier isEqualToString:@"wreck"]) radius = 42;
        DBody *mark = [self addBody:identifier asset:JSONString(row, @"asset") style:JSONString(row, @"style") ?: @"concord"
                               name:JSONString(row, @"name") position:JSONVec3(row, @"pos", simd_make_float3(0, 0, 0))
                             radius:radius station:NO];
        if ([identifier isEqualToString:@"wreck"]) {
            mark.role = @"{#driftline.landmark.wreck}";
            mark.callsign = @"DERELICT";
        } else if ([identifier isEqualToString:@"belt"]) {
            mark.role = @"{#driftline.landmark.belt}";
            mark.callsign = @"CINDER DRIFT";
        }
    }
    [self refreshSalvage];
    NSDictionary *field = JSONObject(DSector(), @"asteroids");
    simd_float3 center = JSONVec3(field, @"center", simd_make_float3(-800, -40, -1600));
    float radius = JSONFloat(field, @"radius", 520);
    int count = JSONInt(field, @"count", 18);
    uint32_t seed = (uint32_t)JSONInt(field, @"seed", 9);
    NSArray *rocks = @[@"AsteroidA", @"AsteroidB", @"AsteroidC"];
    NSArray *deposits=JSONArray(field,@"deposits"), *yields=JSONArray(field,@"tonnes");
    for (int i = 0; i < count; i++) {
        seed = seed * 1664525u + 1013904223u;
        float u = (seed & 0xffff) / 65535.0f;
        seed = seed * 1664525u + 1013904223u;
        float v = (seed & 0xffff) / 65535.0f;
        seed = seed * 1664525u + 1013904223u;
        float w = (seed & 0xffff) / 65535.0f;
        simd_float3 p = center + simd_make_float3((u * 2 - 1) * radius, (v * 2 - 1) * radius * 0.35f, (w * 2 - 1) * radius);
        DBody *rock=[self addBody:[NSString stringWithFormat:@"rock%d", i] asset:rocks[i % 3] style:@"rock"
                 name:@"Rock" position:p radius:18 + (i % 5) * 4 station:NO];
        if (deposits.count && deposits.count==yields.count) {
            NSUInteger seam=i%deposits.count;
            DCommodity *good=[_trade commodityNamed:deposits[seam]];
            if (good && [yields[seam] intValue]>0) {
                rock.commodity=good.identifier;
                rock.name=good.name;
                rock.oreLeft=rock.oreCapacity=[yields[seam] intValue];
            }
        }
    }
    for (NSDictionary *row in JSONArray(DSector(), @"traffic")) {
        DBody *body = [self addBody:JSONString(row, @"id") asset:JSONString(row, @"asset")
                              style:JSONString(row, @"style") ?: @"civil" name:JSONString(row, @"name")
                           position:simd_make_float3(0, 0, 0) radius:36 station:NO];
        body.traffic = YES;
        body.callsign = JSONString(row, @"callsign") ?: body.identifier;
        body.role = JSONString(row, @"role") ?: @"";
        body.path = JSONArray(row, @"path");
        body.speed = JSONFloat(row, @"speed", 30);
        if (body.path.count) body.position = Vec3(body.path[0]);
    }
    for (NSDictionary *row in JSONArray(DSector(), @"corridors")) {
        NSString *station = JSONString(row, @"station") ?: @"dock";
        simd_float3 entry = JSONVec3(row, @"entry", simd_make_float3(0, 0, 0));
        simd_float3 gate = JSONVec3(row, @"gate", entry);
        // The three real NavBuoy bodies used to sit on the centreline. With
        // physical body collision they obstruct the very route they advertise.
        // Leave the maximum half-width + buoy sphere + ship sphere + slack.
        DGate aperture=DGateRead([self mapNamed:station][@"dockingPortal"]);
        float buoyRadius=10.f, craftContactRadius=6.f;
        float halfWidth=aperture.valid?aperture.width:JSONFloat(row,@"radius",22);
        simd_float3 side=simd_cross(entry-gate,(simd_float3){0,1,0});
        if(simd_length_squared(side)<.00001f)side=(simd_float3){1,0,0};else side=simd_normalize(side);
        simd_float3 flank=side*(halfWidth+buoyRadius+craftContactRadius+.5f);
        simd_float3 mid = (entry + gate) * 0.5f-flank;
        entry+=flank;gate+=flank;
        NSArray *points = @[
            @[ @(entry.x), @(entry.y), @(entry.z) ],
            @[ @(mid.x), @(mid.y), @(mid.z) ],
            @[ @(gate.x), @(gate.y), @(gate.z) ],
        ];
        for (NSUInteger i = 0; i < points.count; i++) {
            simd_float3 p = Vec3(points[i]);
            DBody *buoy = [self addBody:[NSString stringWithFormat:@"%@-gate%lu", station, (unsigned long)i]
                                 asset:@"NavBuoy" style:@"concord"
                                  name:[NSString stringWithFormat:@"{#driftline.station.%@}", station]
                              position:p radius:buoyRadius station:NO];
            buoy.beacon = YES;
        }
    }
}

- (DCraft *)craftNamed:(NSString *)identifier {
    DCraft *owned=[self craftInstance:_ownedInstances[identifier]];
    if(owned)return owned;
    // Never return an unowned craft from another station. All owned instances
    // have a stable identity; a local unowned dealership hull is the only
    // permitted fit-based fallback for legacy test/access callers.
    return _dockedStation.length?[self availableCraft:identifier atStation:_dockedStation]:nil;
}
- (DBody *)bodyNamed:(NSString *)identifier {
    for (DBody *body in _bodies) if ([body.identifier isEqualToString:identifier]) return body;
    return nil;
}

- (DCraft *)playerCraft { return [self craftInstance:_ownedInstances[_trade.ledger.ship]]; }

- (simd_float3)cameraFocus {
    if (_activity == DOnFoot) return _player.position + simd_make_float3(0, 1.45f, 0);
    return self.playerCraft.position;
}
- (simd_quatf)shipOrientation { return self.playerCraft.orientation; }

- (simd_float3)marketTerminal {
    for (NSDictionary *terminal in JSONArray(_map, @"terminals")) {
        if ([JSONString(terminal, @"kind") isEqualToString:@"market"])
            return JSONVec3(terminal, @"pos", simd_make_float3(0, 0, 78));
    }
    return JSONVec3(JSONObject(DSector(), @"hangar"), @"market", simd_make_float3(0, 0, 42));
}

- (DCraft *)nearestParkedShip {
    if (_aboard||_activity!=DOnFoot) return nil;
    DCraft *best=nil;float bestD=2.f;
    for(DCraft *craft in [self parkedCraftAt:_interior]){
        simd_float3 point=[self nearestHullAccess:craft from:_player.position];
        float d=simd_distance(point,_player.position);
        if(d>=bestD)continue;
        // A hull behind a room bulkhead cannot steal the interaction prompt.
        simd_float3 eye=_player.position+(simd_float3){0,.95f,0},q=point+(simd_float3){0,.95f,0};
        if(_asset.collision&&[_asset.collision traceFrom:eye to:q mins:0 maxs:0 purpose:WorldTraceSolid].hit)continue;
        bestD=d;best=craft;
    }
    return best;
}

- (NSDictionary *)corridorRowForStation:(NSString *)station {
    for (NSDictionary *row in JSONArray(DSector(), @"corridors")) {
        if ([JSONString(row, @"station") isEqualToString:station]) return row;
    }
    return nil;
}

- (DStationDef *)corridorStation {
    if (_activity != DFlying) return nil;
    simd_float3 p = self.playerCraft.position;
    for (DStationDef *station in _trade.stations) {
        NSDictionary *row = [self corridorRowForStation:station.identifier];
        if (!row) continue;
        if (DInCorridor(p, JSONVec3(row, @"entry", p), JSONVec3(row, @"gate", p), JSONFloat(row, @"radius", 22)))
            return station;
    }
    return nil;
}

- (NSDictionary *)corridorHint {
    DStationDef *station = [self corridorStation];
    if (!station) return nil;
    return @{@"station": station.identifier, @"name": station.name ?: station.identifier};
}

- (DStationDef *)nearbyOutpost {
    if (_activity != DFlying) return nil;
    DCraft *ship = self.playerCraft;
    for(DStationDef *station in _trade.stations){
        if(station.hangar)continue;
        DOutpostPort *port=_ports[station.identifier];
        if(port && simd_distance(ship.position,DSectorPoint(port.frame,port.gate.center))<150
           && [self loadPortCollision:port]){
            if([self canLand:ship atPort:port])return station;
            continue; // Authored, working aperture: no sphere/corridor shortcut.
        }
        // A missing physical port cannot create a usable hangar or teleport a hull.
    }
    return nil;
}

- (NSArray<DBody *> *)navStations {
    NSMutableArray *list = [NSMutableArray array];
    for (DStationDef *station in _trade.stations) {
        DBody *body = [self bodyNamed:station.identifier];
        if (body) [list addObject:body];
    }
    return list;
}

- (NSArray<DBody *> *)navBodies {
    NSMutableArray *list = [[self navStations] mutableCopy];
    for (NSString *identifier in @[@"belt", @"wreck"]) {
        DBody *body = [self bodyNamed:identifier];
        if (body) [list addObject:body];
    }
    return list;
}

- (DBody *)navTarget {
    DBody *bounty=[self activeBountyTarget];
    if(bounty)return bounty;
    NSArray<DBody *> *marks = [self navBodies];
    if (!marks.count) return nil;
    if (_navIndex < 0 || _navIndex >= (NSInteger)marks.count) _navIndex = 0;
    return marks[_navIndex];
}

- (NSArray<DBody *> *)radarContacts {
    simd_float3 origin = self.cameraFocus;
    NSMutableArray *list = [NSMutableArray array];
    for (DBody *body in _bodies) {
        if (body.beacon) continue;
        if ([body.identifier hasPrefix:@"rock"] && (!_utilityMode || !body.oreLeft)) continue;
        if (body.pirate && body.hull <= 0) continue;
        if (([body.identifier hasPrefix:@"can"] || [body.identifier hasPrefix:@"salvage"])
            && (!body.canister || body.position.y < -1000)) continue;
        if (simd_distance(body.position, origin) > 900) continue;
        [list addObject:body];
    }
    return list;
}

- (void)sampleFootRoom {
    simd_float3 p=_player.position;p.y+=kHullMins.y;[_rooms sampleSole:p];
}
- (BOOL)visitedRoom:(NSString *)room atInterior:(NSString *)interior {
    return room&&interior&&[_visitedRooms containsObject:[interior stringByAppendingFormat:@"/%@",room]];
}
- (NSString *)zoneName {
    if(_activity!=DOnFoot)return @"driftline.zone.sector";
    simd_float3 p=_player.position;p.y+=kHullMins.y;
    NSString *name=[_rooms nameAtSole:p];if(name)return name;
    // Legacy maps without a matching authored zone still have broad ship labels.
    if ([_interior isEqualToString:@"ship"]) {
        if (p.z < 4.2f) return @"driftline.zone.ramp";
        if (p.z < 15.4f) return @"driftline.zone.hold";
        if (p.z < 22.4f) return @"driftline.zone.corridor";
        return @"driftline.zone.bridge";
    }
    return [_interior isEqualToString:@"drift"] ? @"driftline.zone.hangar" : @"driftline.zone.dock";
}

- (NSDictionary *)spreadHintForStation:(NSString *)station {
    return [_trade spreadHintAt:station];
}

- (BOOL)scanActive { return _scanActive; }
- (float)scanProgress { return _scanProgress; }
- (int)heat { return _trade.heat; }
- (NSArray<NSDictionary *> *)contractBoard {
    return [_trade boardAt:_dockedStation.length ? _dockedStation : @"drift"];
}

- (BOOL)lawfulSpace {
    DStationDef *lined = [self corridorStation];
    if (lined) return [_trade lawfulStation:lined.identifier];
    simd_float3 p = _activity == DFlying ? self.playerCraft.position : _player.position;
    for (DStationDef *station in _trade.stations) {
        if (![_trade lawfulStation:station.identifier]) continue;
        if (simd_distance(p, station.position) < (station.hangar ? 280 : 220)) return YES;
    }
    return NO;
}

- (float)nearestPatrolDistance {
    if (_activity != DFlying) return 1.0e9f;
    simd_float3 p = self.playerCraft.position;
    float best = 1.0e9f;
    for (DBody *body in _bodies) {
        if (!body.traffic) continue;
        if (![body.role containsString:@"patrol"]) continue;
        if ([body.style isEqualToString:@"corsair"]) continue;
        best = MIN(best, simd_distance(p, body.position));
    }
    return best;
}

- (void)raiseHeat:(int)amount bounty:(int)bounty {
    SandboxHeat heat = { .level = _trade.heat, .bounty = MAX(0,_trade.bounty), .cool = _trade.heatCool };
    // Existing outstanding bounty can saturate on a long or legacy career.
    // The shared heat helper expects a bounded addition.
    SandboxHeatRaise(&heat, amount, MIN(MAX(0,bounty), INT_MAX-heat.bounty));
    _trade.heat = heat.level;
    _trade.bounty = heat.bounty;
    _trade.heatCool = heat.cool;
}

- (void)syncHeat:(SandboxHeat)heat {
    _trade.heat = heat.level;
    _trade.bounty = heat.bounty;
    _trade.heatCool = heat.cool;
}

// Resolve the same authored interaction for both the displayed prompt and
// its actual Confirm action. The alternate market button is a terminal-only
// shortcut; it cannot open two modal panels simultaneously. Nearby service
// terminals have equal priority so their actual closest anchor wins.
- (DFootAction)footActionTerminalOnly:(BOOL)terminalOnly ship:(DCraft **)ship talker:(DPerson **)talker {
    SandboxHint hints[12]; int count=0;
    if (ship) *ship=nil;
    if (talker) *talker=nil;
    if (!terminalOnly) {
        NSDictionary *helm=[self nearTerminal:@"helm"], *ramp=[self nearTerminal:@"disembark"];
        NSDictionary *airlock=[self nearTerminal:@"ship"];
        if (!airlock && ![_interior isEqualToString:@"drift"]) airlock=[self nearTerminal:@"airlock"];
        DCraft *parked=[self nearestParkedShip];DPerson *npc=[self nearestTalker];
        if (helm) hints[count++]=(SandboxHint){JSONVec3(helm,@"pos",_player.position),3.2f,10,DFootHelm};
        if (ramp) hints[count++]=(SandboxHint){JSONVec3(ramp,@"pos",_player.position),3.2f,9,DFootDisembark};
        if (airlock && self.playerCraft.parked && [self.playerCraft.station isEqual:_interior])
            hints[count++]=(SandboxHint){JSONVec3(airlock,@"pos",_player.position),3.2f,8,DFootAirlock};
        if (parked) {
            hints[count++]=(SandboxHint){[self nearestHullAccess:parked from:_player.position],2.f,7,DFootBoard};
            if (ship) *ship=parked;
        }
        if (npc) {
            // Existing broker/mechanic service prompts retain their original
            // priority. Optional role-specific conversation never steals a
            // terminal, helm, hatch or physical hull boarding interaction.
            BOOL service=[npc.role isEqual:@"broker"]||[npc.role isEqual:@"mechanic"];
            hints[count++]=(SandboxHint){npc.position,service?2.8f:2.2f,service?6:5,DFootTalk};
            if (talker) *talker=npc;
        }
    }
    NSArray *kinds=@[@"market",@"shipyard",@"contracts",@"security"];
    for (int i=0;i<(terminalOnly?3:4);++i) {
        NSDictionary *terminal=[self nearTerminal:kinds[i]];
        if (terminal) hints[count++]=(SandboxHint){JSONVec3(terminal,@"pos",_player.position),3.2f,6,DFootMarket+i};
    }
    return (DFootAction)SandboxNearestHint(hints,count,_player.position);
}

- (void)refreshPrompt {
    if (_helpOpen) { _prompt = @"driftline.prompt.help"; return; }
    if (self.marketOpen) { _prompt = @"driftline.prompt.market"; return; }
    if (self.shipyardOpen) { _prompt = @"driftline.prompt.shipyard"; return; }
    if (self.contractsOpen) { _prompt = @"driftline.prompt.contracts"; return; }
    if (self.parkingTransit) { _prompt=@"driftline.prompt.berthtransfer"; return; }
    if (_scanActive) { _prompt = @"driftline.prompt.scan"; return; }
    if (_activity == DOnFoot) {
        NSArray *prompts = @[
            @"driftline.prompt.helm", @"driftline.prompt.disembark", @"driftline.prompt.airlock",
            @"driftline.prompt.board", @"driftline.prompt.terminal", @"driftline.prompt.shipyard",
            @"driftline.prompt.boardjobs", @"driftline.prompt.security",
        ];
        DPerson *talker=nil;
        DCraft *ship=nil;
        DFootAction choice=[self footActionTerminalOnly:NO ship:&ship talker:&talker];
        if (choice==DFootBoard && ship && ![_trade ownsShip:ship.identifier]) {
            _prompt=@"driftline.prompt.steal";
            return;
        }
        if (choice == DFootTalk) {
            _prompt = [talker.role isEqual:@"broker"] ? @"driftline.prompt.broker" :
                      [talker.role isEqual:@"mechanic"] ? @"driftline.prompt.mechanic" : @"driftline.prompt.crew";
            return;
        }
        if (choice >= DFootHelm && choice <= DFootSecurity) { _prompt=prompts[choice]; return; }
        _prompt = _aboard ? @"driftline.prompt.ship" : @"driftline.prompt.hangar";
    } else if (_activity == DDocked) {
        _prompt = @"driftline.prompt.docked";
    } else if (_utilityMode && _utilityHint) {
        _prompt = _utilityHint;
    } else if (InsideHangar(self.playerCraft.position) && simd_length(self.playerCraft.move.velocity) < 22) {
        _prompt = @"driftline.prompt.land";
    } else if ([self corridorStation] && [[self corridorStation].identifier isEqualToString:@"drift"]) {
        _prompt = DLawfulDockRefused(_trade.heat, YES) ? @"driftline.prompt.wanted" : @"driftline.prompt.corridor";
    } else if ([self nearbyOutpost]) {
        DStationDef *outpost = [self nearbyOutpost];
        if (DLawfulDockRefused(_trade.heat, [_trade lawfulStation:outpost.identifier]))
            _prompt = @"driftline.prompt.wanted";
        else
            _prompt = [self corridorStation] ? @"driftline.prompt.corridor" : @"driftline.prompt.outpost";
    } else {
        _prompt = @"driftline.prompt.flight";
    }
}

- (NSString *)lastCue { return _lastCue; }
- (NSInteger)cueSerial { return _cueSerial; }
- (float)toastAge { return _toastAge; }
- (float)settle { return _settle; }
- (BOOL)boosting { return _boosting; }
- (float)flightThrottle { return _activity == DFlying ? self.playerCraft.move.throttle : 0; }
- (NSString *)lastDock { return _lastDock; }
- (NSArray<DShot *> *)shots { return _shots; }
- (float)hull { return [_trade hullForShip:_trade.ledger.ship]; }
- (float)maxHull { return [_trade maxHullForShip:_trade.ledger.ship]; }
- (NSString *)dialogue { return _dialogue; }
- (float)dialogueAge { return _dialogueAge; }
- (DBody *)combatTarget {
    if (_activity != DFlying) return nil;
    DBody *best = nil;
    float bestD = 700.f;
    simd_float3 p = self.playerCraft.position;
    NSString *wanted = _trade.activeContract[@"commodity"];
    for (DBody *body in _bodies) {
        if (!body.pirate || body.hull <= 0) continue;
        float d = simd_distance(p, body.position);
        if (wanted.length && [body.callsign isEqualToString:wanted]) return body;
        if (d < bestD) { bestD = d; best = body; }
    }
    return best;
}

- (void)cue:(NSString *)name {
    if (!name.length) return;
    _lastCue = [name copy];
    _cueSerial++;
}

- (void)noteRankFrom:(NSInteger)before {
    if (_trade.ratingTier > before)
        [self note:@"driftline.toast.rank"];
}

- (void)note:(NSString *)text {
    if (!text.length) return;
    [_feed addObject:[@{@"text": text, @"age": @2.4f} mutableCopy]];
    if (_feed.count > 4) [_feed removeObjectAtIndex:0];
    _toast = text;
    _toastAge = 2.4f;
    [self cue:DCueForToast(text)];
}

- (void)stepFeed:(float)dt {
    for (NSMutableDictionary *row in _feed) row[@"age"] = @([row[@"age"] floatValue] - dt);
    NSIndexSet *dead = [_feed indexesOfObjectsPassingTest:^BOOL(NSDictionary *row, NSUInteger idx, BOOL *stop) {
        return [row[@"age"] floatValue] <= 0;
    }];
    [_feed removeObjectsAtIndexes:dead];
    NSDictionary *latest = _feed.lastObject;
    _toast = latest[@"text"];
    _toastAge = [latest[@"age"] floatValue];
}

- (BOOL)clearCrewConversation:(DPerson *)npc {
    if(!DHumanHeightOverlap(_player.position.y,npc.position.y)||!_asset.collision)return NO;
    simd_float3 eye=_player.position+(simd_float3){0,1.05f,0},chest=npc.position+(simd_float3){0,1.05f,0};
    WorldTrace trace=[_asset.collision traceFrom:eye to:chest mins:0 maxs:0 purpose:WorldTraceSolid];
    if(trace.hit||trace.startSolid)return NO;
    // The local physical ships move and aren't static BSP geometry. Their
    // real parked hull volumes also occlude a conversation, like walking.
    if(!_aboard)for(DCraft *craft in [self parkedCraftAt:_interior]){
        DShipFit *fit=[_trade fitNamed:craft.identifier];simd_float3 lo,hi,p=[self localPositionForCraft:craft];
        DRotatedHull(fit.hullMin,fit.hullMax,[self localOrientationForCraft:craft],&lo,&hi);
        if(DParkedHullContact(eye,chest,0,0,p+lo,p+hi,NULL,NULL))return NO;
    }
    return YES;
}
- (DPerson *)nearestTalker {
    DPerson *service=nil,*worker=nil;float serviceD=2.8f,workerD=2.2f;
    simd_float3 forward=SandboxWalkForward(_lookYaw);
    for(DPerson *npc in _crew){
        BOOL legacy=[npc.role isEqual:@"broker"]||[npc.role isEqual:@"mechanic"];
        simd_float3 delta=npc.position-_player.position;float d=simd_length(delta);
        if(legacy){if(d>=serviceD)continue;}
        else {
            // New authored tasks are optional conversation, intentionally
            // requiring an ordinary close, facing approach. Passers-by need
            // not interrupt player navigation just because they're nearest.
            if(!npc.dutyTask.length||d>=workerD)continue;
            simd_float3 horizontal={delta.x,0,delta.z};float planar=simd_length(horizontal);
            if(planar<.01f||simd_dot(forward,horizontal)<.60f*planar)continue;
        }
        if(![self clearCrewConversation:npc])continue;
        if(legacy){service=npc;serviceD=d;}else{worker=npc;workerD=d;}
    }
    return service?:worker;
}

- (void)say:(NSString *)line cue:(NSString *)cue {
    _dialogue = [line copy];
    _dialogueAge = 3.6f;
    [self cue:cue];
}

- (void)talkTo:(DPerson *)npc {
    if ([npc.role isEqualToString:@"mechanic"]) {
        NSString *remark = [_trade crewRemark];
        if ([remark isEqualToString:@"driftline.crew.heat"]) remark = L10n(@"driftline.crew.heat");
        else if ([remark isEqualToString:@"driftline.crew.hull"]) remark = L10n(@"driftline.crew.hull");
        else if ([remark isEqualToString:@"driftline.crew.full"]) remark = L10n(@"driftline.crew.full");
        else if ([remark isEqualToString:@"driftline.crew.empty"]) remark = L10n(@"driftline.crew.empty");
        else if ([remark isEqualToString:@"driftline.crew.elite"]) remark = L10n(@"driftline.crew.elite");
        else if ([remark isEqualToString:@"driftline.crew.rated"]) remark = L10n(@"driftline.crew.rated");
        else remark = L10n(@"driftline.crew.ready");
        [self say:remark cue:@"radio"];
        return;
    }
    if(![npc.role isEqual:@"broker"]){
        // The authored task names map one-to-one to ordinary localized factual
        // briefings. No new service, stock, price, repair or reward is created.
        if(npc.dutyTask.length)[self say:L10n([@"driftline.duty." stringByAppendingString:npc.dutyTask]) cue:@"radio"];
        return;
    }
    NSString *station = _dockedStation.length ? _dockedStation : (_interior.length ? _interior : @"drift");
    NSDictionary *intel = [_trade brokerIntelAt:station];
    NSString *kind = intel[@"kind"];
    if ([kind isEqualToString:@"patrol"]) {
        [self say:L10n(@"driftline.rumor.patrol") cue:@"radio"];
        return;
    }
    BOOL pirates = NO;
    for (DBody *body in _bodies) if (body.pirate && body.hull > 0) pirates = YES;
    if (pirates) {
        [self say:L10n(@"driftline.rumor.pirates") cue:@"radio"];
        return;
    }
    if ([station isEqualToString:@"cinder"] || [station isEqualToString:@"freeport"]) {
        [self say:L10n(@"driftline.rumor.wreck") cue:@"radio"];
        return;
    }
    if ([_trade ratingTier] >= 7) {
        [self say:L10n(@"driftline.rumor.deadly") cue:@"radio"];
        return;
    }
    if ([_trade ratingTier] >= 4) {
        [self say:L10n(@"driftline.rumor.known") cue:@"radio"];
        return;
    }
    if ([kind isEqualToString:@"event"]) {
        DStationDef *mark = [_trade stationNamed:intel[@"station"]];
        DCommodity *good = [_trade commodityNamed:intel[@"commodity"]];
        NSString *title = intel[@"name"];
        if ([title isEqualToString:@"driftline.event.oreboom"]) title = L10n(@"driftline.event.oreboom");
        else if ([title isEqualToString:@"driftline.event.medshortage"]) title = L10n(@"driftline.event.medshortage");
        else if ([title isEqualToString:@"driftline.event.fuelcrunch"]) title = L10n(@"driftline.event.fuelcrunch");
        else if ([title isEqualToString:@"driftline.event.smugglerrun"]) title = L10n(@"driftline.event.smugglerrun");
        else title = L10n(@"driftline.event.techexpo");
        [self say:[NSString stringWithFormat:@"%@  %@  %@", title,
                   L10nExpand(mark.name), L10nExpand(good.name)] cue:@"radio"];
        return;
    }
    NSDictionary *hot = intel[@"hot"];
    if (hot) {
        DCommodity *good = [_trade commodityNamed:hot[@"commodity"]];
        DStationDef *dest = [_trade stationNamed:hot[@"to"]];
        [self say:[NSString stringWithFormat:@"%@  %@  %@", L10n(@"driftline.rumor.hot"),
                   L10nExpand(good.name), L10nExpand(dest.name)] cue:@"radio"];
        return;
    }
    [self say:L10n(@"driftline.rumor.quiet") cue:@"radio"];
}

- (void)board:(DCraft *)craft {
    if(!craft.parked||![craft.station isEqual:_interior])return;
    if(![self ownsCraft:craft]){
        [self showServicePanel:DServiceShipyard];
        _shipyardIndex=[_trade.fleet indexOfObject:[_trade fitNamed:craft.identifier]];
        if(_shipyardIndex==NSNotFound)_shipyardIndex=0;
        [self note:@"driftline.prompt.shipyard"];
        return;
    }
    NSString *error=nil;
    if(![_trade selectShip:craft.identifier error:&error]){
        [self note:error?:@"driftline.error.overflow"];return;
    }
    _cargoRevision++;
    _dockedStation=craft.station;
    [self enterInterior:@"ship" spawn:@"ramp"];
    _activity=DOnFoot;
    [self note:@"driftline.toast.boarded"];
    [self save];
}
- (void)launchFromHelm {
    DCraft *craft=self.playerCraft;
    if(!craft.parked||![craft.station isEqual:_dockedStation]||![self beginParkingTransit:craft station:craft.station destination:nil]){
        [self note:@"driftline.error.berthblocked"];return;
    }
    [self note:@"driftline.toast.launched"];
    [self save];
}

- (BOOL)admitDocking:(NSString *)station {
    BOOL lawful = [_trade lawfulStation:station];
    if (DLawfulDockRefused(_trade.heat, lawful)) {
        [self note:@"driftline.toast.refused"];
        return NO;
    }
    if (lawful && _trade.heat > 0) {
        NSString *error = nil;
        if (![_trade payCredits:[_trade dockingFine] error:&error]) {
            [self note:@"driftline.toast.refused"];
            return NO;
        }
        [self note:@"driftline.toast.dockfine"];
    }
    if (_scanActive) [self finishScanCaught];
    return YES;
}

- (BOOL)parkingTransit { return _parkingRoute.count>0; }
- (DParkingPoint *)parkingPoint:(simd_float3)p orientation:(simd_quatf)q {
    DParkingPoint *v=[DParkingPoint new];v.position=p;v.orientation=q;return v;
}
// A station tug moves the real craft pose. Vertical lifts preserve heading;
// each horizontal aisle is entered only after turning the hull toward it.
- (void)appendParkingPoseTo:(NSMutableArray<DParkingPoint *> *)route
                       point:(simd_float3)p attitude:(simd_quatf)attitude {
    DParkingPoint *last=route.lastObject;
    if(simd_distance(last.position,p)<.0001f &&
       fabsf(simd_dot(last.orientation.vector,attitude.vector))>1.f-1.e-6f)return;
    [route addObject:[self parkingPoint:p orientation:attitude]];
}
- (void)appendParkingLegTo:(NSMutableArray<DParkingPoint *> *)route point:(simd_float3)p {
    DParkingPoint *last=route.lastObject;
    simd_float3 horizontal=p-last.position;horizontal.y=0;
    simd_quatf attitude=last.orientation;
    if(simd_length_squared(horizontal)>.000001f){
        attitude=LookRotation(horizontal,(simd_float3){0,1,0});
        [self appendParkingPoseTo:route point:last.position attitude:attitude];
    }
    [self appendParkingPoseTo:route point:p attitude:attitude];
}
- (id<WorldCollisionV1>)parkingCollision:(NSString *)station {
    return [station isEqual:@"drift"]?_driftCollision:[self loadPortCollision:_ports[station]];
}
- (BOOL)clearParkingStep:(DCraft *)craft station:(NSString *)station from:(DParkingPoint *)a to:(DParkingPoint *)b {
    id<WorldCollisionV1> collision=[self parkingCollision:station];
    if(!collision)return NO;
    DShipFit *fit=[_trade fitNamed:craft.identifier];simd_float3 lo,hi,oldLo,oldHi;
    DRotatedHull(fit.hullMin,fit.hullMax,a.orientation,&oldLo,&oldHi);
    DRotatedHull(fit.hullMin,fit.hullMax,b.orientation,&lo,&hi);
    float radius=simd_length(simd_max(simd_abs(fit.hullMin),simd_abs(fit.hullMax)));
    float sag=radius*(1-clampf(fabsf(simd_dot(a.orientation.vector,b.orientation.vector)),0,1));
    lo=simd_min(lo,oldLo)-sag;hi=simd_max(hi,oldHi)+sag;
    WorldTrace wall=[collision traceFrom:a.position to:b.position mins:lo maxs:hi purpose:WorldTraceSolid];
    if(wall.hit||wall.startSolid)return NO;
    for(DCraft *other in [self parkedCraftAt:station]){
        if(other==craft)continue;
        simd_float3 ol,oh,q=[self localPositionForCraft:other];DShipFit *f=[_trade fitNamed:other.identifier];
        DRotatedHull(f.hullMin,f.hullMax,[self localOrientationForCraft:other],&ol,&oh);ol+=q;oh+=q;
        // Exact conservative endpoint and swept volume. A planned transfer
        // does not use the foot-movement inside-hull recovery exception.
        if((simd_all(a.position+hi>ol)&&simd_all(a.position+lo<oh))||
           (simd_all(b.position+hi>ol)&&simd_all(b.position+lo<oh))||
           DParkedHullContact(a.position,b.position,lo,hi,ol,oh,NULL,NULL))return NO;
    }
    return YES;
}
- (BOOL)certifyParkingRoute:(NSArray<DParkingPoint *> *)route craft:(DCraft *)craft station:(NSString *)station {
    for(NSUInteger i=1;i<route.count;i++){
        DParkingPoint *a=route[i-1],*b=route[i];
        float angle=2*acosf(clampf(fabsf(simd_dot(a.orientation.vector,b.orientation.vector)),0,1));
        int pieces=MAX(1,(int)ceilf(angle/.10f));
        DParkingPoint *prev=a;
        for(int k=1;k<=pieces;k++){
            float t=(float)k/pieces;
            DParkingPoint *next=[self parkingPoint:a.position+(b.position-a.position)*t orientation:simd_slerp(a.orientation,b.orientation,t)];
            if(![self clearParkingStep:craft station:station from:prev to:next])return NO;
            prev=next;
        }
    }
    return YES;
}
// Blend turns into the adjacent lift or a tangent arc rather than inserting
// an extra wait. The radius follows the tug's authored speed and slew rate:
// a 90-degree arc at the yaw limit takes the same time as the two straight
// approaches it replaces. Short aisles use a smaller, slower turn.
static const float DTugCruise=13.f, DTugLift=5.f, DTugSlew=1.6f;
- (NSArray<DParkingPoint *> *)blendedParkingRoute:(NSArray<DParkingPoint *> *)raw {
    NSMutableArray<DParkingPoint *> *path=[raw mutableCopy];
    for(NSUInteger i=2;i+1<path.count;i++){
        DParkingPoint *left=path[i-2],*a=path[i-1],*b=path[i],*right=path[i+1];
        if(simd_distance(a.position,b.position)>.0001f)continue;
        simd_float3 in=a.position-left.position,out=right.position-b.position;
        float lenIn=simd_length(in),lenOut=simd_length(out);
        if(lenIn<.001f||lenOut<.001f)continue;
        in/=lenIn;out/=lenOut;
        if(fabsf(in.y)>.999f){[path removeObjectAtIndex:i-1];i--;continue;}
        if(fabsf(out.y)>.999f){[path removeObjectAtIndex:i];i--;continue;}
        // Tangent corners only. A constrained sideways tow or a reversal
        // keeps its already-certified stop/turn rather than cutting a bay.
        if(fabsf(in.y)>.001f||fabsf(out.y)>.001f||fabsf(simd_dot(in,out))>.001f||
           simd_dot(QuatForward(a.orientation),in)<.999f||
           simd_dot(QuatForward(b.orientation),out)<.999f)continue;
        const float arc=M_PI_2;
        float radius=fminf(.5f*DTugCruise*arc/DTugSlew,fminf(lenIn,lenOut)-.0001f);
        simd_float3 center=a.position-in*radius+out*radius;
        NSMutableArray *curve=[NSMutableArray array];
        int pieces=(int)ceilf(arc/.10f);
        for(int k=0;k<=pieces;k++){
            float theta=arc*k/pieces,c=cosf(theta),sn=sinf(theta);
            simd_float3 point=center+radius*(in*sn-out*c);
            [curve addObject:[self parkingPoint:point orientation:LookRotation(in*c+out*sn,(simd_float3){0,1,0})]];
        }
        [path replaceObjectsInRange:NSMakeRange(i-1,2) withObjectsFromArray:curve];i+=curve.count-2;
    }
    return path;
}
// The elevated spine and its lateral bay spurs have fixed geometry. When a
// full turn hits a wall over a pad, tow just far enough toward the spine to
// reach turning clearance. Never change a berth, hull or collision tolerance.
- (NSArray<DParkingPoint *> *)parkingRouteFrom:(simd_float3)start attitude:(simd_quatf)initial
        to:(simd_float3)destination height:(float)height outward:(simd_quatf)outward
        pullout:(float)pullout approach:(float)approach {
    NSMutableArray *route=[NSMutableArray arrayWithObject:[self parkingPoint:start orientation:initial]];
    simd_float3 raised={start.x,height,start.z},center={0,height,start.z};
    [self appendParkingLegTo:route point:raised];
    [self appendParkingPoseTo:route point:(simd_float3){raised.x-copysignf(fminf(fabsf(raised.x),pullout),raised.x),height,raised.z} attitude:initial];
    [self appendParkingLegTo:route point:center];
    [self appendParkingLegTo:route point:(simd_float3){0,height,destination.z}];
    simd_float3 pivot={destination.x-copysignf(fminf(fabsf(destination.x),approach),destination.x),height,destination.z};
    [self appendParkingLegTo:route point:pivot];
    [self appendParkingPoseTo:route point:pivot attitude:outward];
    [self appendParkingPoseTo:route point:(simd_float3){destination.x,height,destination.z} attitude:outward];
    [self appendParkingLegTo:route point:destination];
    return route;
}
- (BOOL)beginParkingTransit:(DCraft *)craft station:(NSString *)station destination:(DParkingSlot *)slot {
    if(self.parkingTransit||!craft||!_parking[station])return NO;
    DOutpostPort *port=_ports[station];
    simd_float3 local=port?DLocalPoint(port.frame,craft.position):craft.position;
    simd_quatf attitude=port?simd_mul(simd_inverse(port.frame.attitude),craft.orientation):craft.orientation;
    simd_quatf outward=[self dockAttitude];
    float height=JSONFloat(_hangarRules[station],@"transferHeight",9);
    simd_float3 destination;
    if(slot){
        if(![self slot:slot fitsCraft:craft]||![self slotFree:slot except:craft])return NO;
        destination=[self parkedOrigin:craft at:slot];
    }else{
        if(!craft.parked||![craft.station isEqual:station])return NO;
        destination=JSONVec3(_hangarRules[station],@"release",0);
        DGate gate=port?port.gate:_driftGate;DShipFit *fit=[_trade fitNamed:craft.identifier];simd_float3 lo,hi;
        DRotatedHull(fit.hullMin,fit.hullMax,outward,&lo,&hi);
        if(!DGateContains(gate,destination,lo,hi))return NO;
    }
    // Minimize sideways travel; in open spaces the first candidate has none.
    // Metre-spaced candidates change only the location of the turn, never
    // the continuous sweep used to certify its translations and rotations.
    NSArray<DParkingPoint *> *route=nil;
    NSUInteger startReach=(NSUInteger)ceilf(fabsf(local.x)),endReach=(NSUInteger)ceilf(fabsf(destination.x));
    for(NSUInteger span=0;!route&&span<=startReach+endReach;span++){
        for(NSUInteger i=span>endReach?span-endReach:0;i<=MIN(startReach,span);i++){
            NSArray *candidate=[self parkingRouteFrom:local attitude:attitude to:destination height:height
                    outward:outward pullout:i approach:span-i];
            if(candidate.count<2)continue;
            NSArray *blended=[self blendedParkingRoute:candidate];
            if([self certifyParkingRoute:blended craft:craft station:station]){route=blended;break;}
            if([self certifyParkingRoute:candidate craft:craft station:station]){route=candidate;break;}
        }
    }
    // Only a collision-certified real berth can charge a pilot or launch.
    if(!route)return NO;
    if(slot&&![self admitDocking:station])return NO;
    _parkingRoute=[route copy];_parkingStep=1;_parkingStation=[station copy];_parkingDestination=slot;_landAfterTransit=slot!=nil;
    _activity=DFlying;_aboard=NO;craft.parked=NO;_dockedStation=station;_enteredPort=nil;
    ShipMoveState move=craft.move;ShipMoveReset(&move,craft.position,craft.orientation);move.velocity=0;move.throttle=0;craft.move=move;
    return YES;
}
- (void)stepParkingTransit:(float)dt {
    if(!self.parkingTransit||dt<=0)return;
    DCraft *craft=self.playerCraft;
    NSString *station=_parkingStation;DOutpostPort *port=_ports[station];
    simd_float3 tickStart=craft.position;
    for(float remaining=dt;remaining>1.e-7f;){
        DParkingPoint *target=_parkingRoute[_parkingStep];
        simd_float3 local=port?DLocalPoint(port.frame,craft.position):craft.position;
        simd_quatf attitude=port?simd_mul(simd_inverse(port.frame.attitude),craft.orientation):craft.orientation;
        float length=simd_distance(local,target.position);
        float angle=2*acosf(clampf(fabsf(simd_dot(attitude.vector,target.orientation.vector)),0,1));
        // Station lifts/tugs travel deliberately. Rotation takes real time, and
        // the player can see the same hull move through the real room.
        float speed=fabsf(target.position.y-local.y)>length*.8f?DTugLift:DTugCruise;
        float seconds=fmaxf(length/speed,angle/DTugSlew);
        float consumed=fminf(remaining,seconds);
        float t=seconds<1e-5f?1:fminf(1,remaining/seconds);
        DParkingPoint *a=[self parkingPoint:local orientation:attitude];
        DParkingPoint *b=[self parkingPoint:local+(target.position-local)*t orientation:simd_slerp(attitude,target.orientation,t)];
        if(![self clearParkingStep:craft station:station from:a to:b]){
            // A runtime obstruction leaves the spacecraft at its last certified
            // pose. Never snap to a destination or penetrate the new obstruction.
            _parkingRoute=nil;_parkingDestination=nil;_parkingStation=nil;_landAfterTransit=NO;
            ShipMoveState move=craft.move;ShipMoveReset(&move,craft.position,craft.orientation);move.velocity=0;move.throttle=0;craft.move=move;
            [self note:@"driftline.error.berthblocked"];return;
        }
        craft.position=[self sectorPoint:b.position atStation:station];
        craft.orientation=[self sectorAttitude:b.orientation atStation:station];
        ShipMoveState move=craft.move;ShipMoveReset(&move,craft.position,craft.orientation);
        move.velocity=(craft.position-tickStart)/dt;move.throttle=0;craft.move=move;
        if(t<1)return;
        remaining-=consumed;
        if(++_parkingStep<_parkingRoute.count)continue;
        BOOL landed=_landAfterTransit;DParkingSlot *slot=_parkingDestination;
        _parkingRoute=nil;_parkingDestination=nil;_parkingStation=nil;_landAfterTransit=NO;
        if(landed){[self completeLanding:craft station:station slot:slot];return;}
        ShipMoveState released=craft.move;ShipMoveReset(&released,craft.position,craft.orientation);
        released.velocity=QuatForward(craft.orientation)*18.f;released.throttle=.4f;craft.move=released;return;
    }
}

- (void)landAtStation:(NSString *)station {
    DCraft *craft=self.playerCraft;
    DParkingSlot *slot=[self freeSlotForCraft:craft station:station];
    if(!slot){[self note:@"driftline.error.berthfull"];return;}
    NSInteger cueBefore=_cueSerial;
    if(![self beginParkingTransit:craft station:station destination:slot]){
        if(_cueSerial==cueBefore)[self note:@"driftline.error.berthblocked"];return;
    }
}
- (void)landInHangar { [self landAtStation:@"drift"]; }
- (void)dockOutpost:(DStationDef *)station { [self landAtStation:station.identifier]; }
- (void)completeLanding:(DCraft *)craft station:(NSString *)station slot:(DParkingSlot *)slot {
    // The last transit step already reached this exact pose by a real sweep.
    [self placeCraft:craft slot:slot];
    _activity=DOnFoot;_dockedStation=station;_enteredPort=nil;
    BOOL home=[station isEqual:@"drift"];
    [self enterInterior:home?@"ship":station spawn:home?@"helm":@"airlock"];
    [self note:home?@"driftline.toast.landed":@"driftline.toast.docked"];
    _settle=.45f;_lastDock=station;[self refreshSalvage];[self retireInactiveBountyEncounters];[self save];
}
- (void)undock {
    [self showServicePanel:DServiceNone];[self launchFromHelm];
}

// One move per stick deflection. A diagonal must never change both the
// commodity and the transaction size on the same input.
- (int)stepList:(NSInteger *)index count:(NSInteger)count move:(simd_float2)move {
    float strength = fmaxf(fabsf(move.x),fabsf(move.y));
    if (strength < .3f) _marketLatch = NO;
    if (_marketLatch || strength <= .6f || count <= 0) return 0;
    _marketLatch = YES;
    if (fabsf(move.x) > fabsf(move.y)) return move.x > 0 ? 1 : -1;
    *index = (*index + (move.y > 0 ? count - 1 : 1)) % count;
    return 0;
}

- (int)marketUnitsForSale:(BOOL)selling {
    NSString *good = _trade.commodities[_marketIndex].identifier;
    NSString *station = _dockedStation ?: @"drift";
    int available = selling ? [_trade maxSellUnits:good at:station] : [_trade maxBuyUnits:good at:station];
    return _marketLot ? MIN(_marketLot,available) : available;
}

- (void)stepMarket:(DInput)input {
    if (input.back || input.market) { [self showServicePanel:DServiceNone]; return; }
    NSInteger count = (NSInteger)_trade.commodities.count;
    int step = [self stepList:&_marketIndex count:count move:input.move];
    if (step) {
        static const int lots[] = {1, 5, 0};
        int i = _marketLot == 1 ? 0 : _marketLot == 5 ? 1 : 2;
        _marketLot = lots[(i + step + 3) % 3];
    }
    DCommodity *good = _trade.commodities[_marketIndex];
    NSString *station = _dockedStation ?: @"drift";
    NSString *error = nil;
    if (input.confirm) {
        // Let the ledger explain a zero limit (full hold, no stock, etc.).
        int units = MAX(1,[self marketUnitsForSale:NO]);
        if (![_trade buy:good.identifier tonnes:units at:station error:&error]) [self note:error];
        else { [self note:@"driftline.toast.bought"]; _cargoRevision++; }
        [self save];
    } else if (input.sell) {
        NSInteger rankBefore=_trade.ratingTier;
        int profitBefore=_trade.profit;
        int units = MAX(1,[self marketUnitsForSale:YES]);
        if (![_trade sell:good.identifier tonnes:units at:station error:&error]) [self note:error];
        else {
            [self note:_trade.profit>profitBefore?@"driftline.toast.profit":@"driftline.toast.sold"];
            [self noteRankFrom:rankBefore];
            _cargoRevision++;
        }
        [self save];
    }
}

- (void)stepShipyard:(DInput)input {
    if (input.back || input.market) { [self showServicePanel:DServiceNone]; return; }
    NSInteger ships = (NSInteger)_trade.fleet.count;
    NSInteger upgrades = (NSInteger)_trade.upgrades.count;
    NSInteger paints = (NSInteger)_trade.liveries.count;
    NSInteger count = ships + upgrades + 1 + paints;
    if ([self stepList:&_shipyardIndex count:count move:input.move])
        _shipyardIndex = _shipyardIndex < ships ? ships : 0;
    if (input.sell && !input.confirm && _shipyardIndex < ships) {
        NSString *target = [self shipyardStationForFit:_trade.fleet[_shipyardIndex].identifier];
        if (!target || [target isEqual:(_dockedStation ?: _interior)]) return;
        if ([self activeBountyTarget]) { [self note:@"driftline.yard.bounty"]; return; }
        DBody *station = [self bodyNamed:target];
        if (!station) return;
        NSUInteger index = [[self navBodies] indexOfObject:station];
        if (index != NSNotFound) {
            _navIndex = (NSInteger)index;
            [self note:@"driftline.yard.plotted"];
        }
        return;
    }
    NSString *error = nil;
    if (input.confirm) {
        if (_shipyardIndex < ships) {
            DShipFit *fit = _trade.fleet[_shipyardIndex];
            BOOL owned = [_trade ownsShip:fit.identifier];
            NSString *here=_dockedStation?:_interior;
            DCraft *local=[self availableCraft:fit.identifier atStation:here];
            if(!local) [self note:@"driftline.error.remoteship"];
            else if (![_trade buyShip:fit.identifier error:&error]) [self note:error];
            else {
                _ownedInstances[fit.identifier]=local.instanceID;
                [self note:owned ? @"driftline.toast.switched" : @"driftline.toast.boughtship"];
                _cargoRevision++;
            }
        } else if (_shipyardIndex < ships + upgrades) {
            DUpgrade *upgrade = _trade.upgrades[_shipyardIndex - ships];
            if (![_trade buyUpgrade:upgrade.identifier onShip:_trade.ledger.ship error:&error]) [self note:error];
            else [self note:@"driftline.toast.upgraded"];
        } else if (_shipyardIndex == ships + upgrades) {
            if (![_trade repairHullOnShip:_trade.ledger.ship error:&error]) [self note:error ?: @"driftline.error.sound"];
            else [self note:@"driftline.toast.repaired"];
        } else {
            NSInteger paintIndex = _shipyardIndex - ships - upgrades - 1;
            NSDictionary *livery = paintIndex >= 0 && paintIndex < paints ? _trade.liveries[paintIndex] : nil;
            NSString *station = _dockedStation.length ? _dockedStation : @"drift";
            int heatBefore = _trade.heat;
            if (!livery || ![_trade paintShip:_trade.ledger.ship livery:livery[@"id"] atStation:station error:&error]) {
                [self note:error ?: @"driftline.error.painted"];
            } else if (heatBefore > _trade.heat) {
                [self note:@"driftline.toast.sprayed"];
            } else {
                [self note:@"driftline.toast.painted"];
            }
        }
        [self save];
    }
}

- (void)stepCrew:(float)dt {
    if (_crewDuty) { if (_activity == DOnFoot) [_crewDuty step:dt player:_player]; return; }
    NSArray *patrols = JSONArray(_map, @"patrols");
    NSUInteger i = 0;
    for (DPerson *npc in _crew) {
        if ([npc.role isEqualToString:@"broker"]) { i++; continue; }
        NSArray *route = i < patrols.count ? patrols[i] : nil;
        if (![route isKindOfClass:NSArray.class] || !route.count) { i++; continue; }
        simd_float3 points[16];
        int count = (int)MIN(route.count, 16u);
        for (int p = 0; p < count; p++) points[p] = Vec3(route[p]);
        SandboxPatrol actor = {
            .position = npc.position,
            .yaw = npc.yaw,
            .speed = npc.speed,
            .waypoint = (int)npc.waypoint,
        };
        SandboxPatrolAdvance(&actor, points, count, 1.15f + (i % 3) * 0.18f, 0.6f, dt);
        npc.position = actor.position;
        npc.yaw = actor.yaw;
        npc.speed = actor.speed;
        npc.waypoint = actor.waypoint;
        i++;
    }
}

- (void)stepTraffic:(float)dt {
    for(DBody *body in _bodies){
        if(body.pirate||body.canister||!body.traffic||body.path.count<2)continue;
        simd_float3 desired=0;NSInteger index=body.pathIndex;
        BOOL hunt=_activity==DFlying&&[body.role containsString:@"patrol"]&&
            ![body.style isEqualToString:@"corsair"]&&(_trade.heat>=3||[self nearestPirateTo:body.position]!=nil);
        if(hunt){
            DBody *pirate=_trade.heat>=3?nil:[self nearestPirateTo:body.position];
            simd_float3 goal=pirate?pirate.position:self.playerCraft.position;
            simd_float3 motion=pirate?pirate.velocity:self.playerCraft.move.velocity;
            float radius=pirate?pirate.radius:6.f;
            float chase=body.speed+(_trade.heat>=3?_trade.heat*4.f:8.f);
            desired=DSectorPatrolVelocity(body.position,body.radius,goal,motion,radius,chase);
        }else{
            // The authored route still determines its desired course and
            // waypoint. Apply the actual movement only through the shared
            // swept sector collision path (no old sphere-position snap).
            simd_float3 trial=body.position;
            DStepTraffic(&trial,&desired,&index,body.path,body.speed,dt,NULL,NULL,0);
        }
        [self moveSectorNPC:body desired:desired dt:dt ambient:YES];
        body.pathIndex=index;
    }
}

- (void)cancelAction {
    _actionID=nil;
    _actionProgress=0;
}

- (BOOL)holdAction:(NSString *)identifier dt:(float)dt duration:(float)seconds {
    if (![_actionID isEqual:identifier]) {
        _actionID=identifier;
        _actionProgress=0;
    }
    _actionProgress+=dt/seconds;
    if (_actionProgress<1.f-1e-5f) return NO;
    [self cancelAction];
    return YES;
}

- (void)stepOnFoot:(float)dt input:(DInput)input {
    _lookYaw += input.lookDelta.x + input.look.x * dt * 1.8f;
    _lookPitch = clampf(_lookPitch + input.lookDelta.y + input.look.y * dt * 1.2f, -0.8f, 0.45f);
    SandboxWalk walk = SandboxWalkWish(_lookYaw, input.move, 2.6f, 5.4f, 0.85f);
    simd_float3 start = _player.position;
    if (walk.moving) {
        simd_float3 end = start + walk.wish * walk.speed * dt;
        _player.position = [self slideFrom:start to:end];
        float turn = atan2f(sinf(walk.yaw - _player.yaw), cosf(walk.yaw - _player.yaw));
        _player.yaw += turn * MIN(1.f, dt * 10.f);
        _player.speed=dt>0?simd_distance(_player.position,start)/dt:0;
    } else {
        _player.speed = 0;
    }
    if (_asset.collision) {
        _player.position = SandboxStickToFloor(_asset.collision, _player.position, [self playerHull], 0.35f, 1.4f);
    } else if ([_interior isEqualToString:@"drift"]) {
        simd_float3 grounded = _player.position;
        grounded.y = 0;
        _player.position = grounded;
    }
    [self sampleFootRoom]; // Resolved, floor-supported sole, never raw input or camera.
    if (input.fire && !input.confirm && !input.market) {
        DCraft *target=nil;
        if ([self footActionTerminalOnly:NO ship:&target talker:NULL]==DFootBoard &&
            target && ![_trade ownsShip:target.identifier]) {
            if ([self holdAction:target.instanceID dt:dt duration:2.f]) {
                NSString *error=nil;
                if (![_trade claimShip:target.identifier error:&error]) { [self note:error]; return; }
                _ownedInstances[target.identifier]=target.instanceID;
                NSString *faction=[_trade stationNamed:target.station].faction;
                [_trade changeReputation:-20 forFaction:faction];
                if (![faction isEqual:@"syndicate"]) [_trade changeReputation:5 forFaction:@"syndicate"];
                [self raiseHeat:3 bounty:MAX(300,[_trade fitNamed:target.identifier].price/3)];
                [self board:target];
                [self note:@"driftline.toast.stolen"];
            }
            return;
        }
    }
    [self cancelAction];
    if (!input.confirm && !input.market) return;
    DCraft *ship=nil; DPerson *talker=nil;
    DFootAction action=[self footActionTerminalOnly:!input.confirm ship:&ship talker:&talker];
    switch (action) {
        case DFootHelm: [self launchFromHelm]; break;
        case DFootDisembark: {
            NSString *station=_dockedStation.length?_dockedStation:@"drift";
            DCraft *craft=self.playerCraft;
            [self enterInterior:station spawn:[station isEqualToString:@"drift"]?@"from-ship":@"airlock"];
            if(craft.parked&&[craft.station isEqual:station])
                _player.position=[self boardingPointForCraft:craft];
            [self sampleFootRoom];
            [self note:@"driftline.toast.disembarked"];
            [self save];
            break;
        }
        case DFootAirlock:
            [self enterInterior:@"ship" spawn:@"ramp"];
            [self cue:@"airlock"];
            [self save];
            break;
        case DFootBoard: if (ship) [self board:ship]; break;
        case DFootMarket: case DFootShipyard: case DFootContracts:
            if (!_dockedStation.length) _dockedStation=@"drift";
            [self showServicePanel:action==DFootMarket?DServiceMarket:action==DFootShipyard?DServiceShipyard:DServiceContracts];
            break;
        case DFootSecurity: [self clearHeatHere]; break;
        case DFootTalk: if (talker) [self talkTo:talker]; break;
        case DFootNone: break;
    }
}

- (void)cycleNav {
    NSArray *marks = [self navBodies];
    if (marks.count) _navIndex = (_navIndex + 1) % (NSInteger)marks.count;
}

- (void)sweepOutpostShells:(DCraft *)craft from:(simd_float3)before previous:(simd_quatf)previous fit:(DShipFit *)fit reach:(float)r angularPadding:(float)sag {
    float first=0,last=0;
    // Staged maps use their own rigid frame. Sweep the segment (not only its
    // destination) and include rotational bulge; do not exempt unrelated bodies.
    for(DOutpostPort *port in _ports.allValues){
        DStationFrame f=port.frame;simd_quatf inv=simd_inverse(f.attitude);
        simd_float3 a=DLocalPoint(f,before),b=DLocalPoint(f,craft.position);
        // Run through the actual rear wall, not just the landing anchor. Off-axis
        // motion must not pass through the personnel hatch or the two side walls.
        DGate chamber=port.gate;
        simd_float3 bmid=(port.berthMin+port.berthMax)*.5f,bhalf=(port.berthMax-port.berthMin)*.5f;
        chamber.inside=simd_dot(bmid-chamber.center,chamber.out)-simd_dot(bhalf,simd_abs(chamber.out))-r;
        chamber.width=simd_dot(bhalf,simd_abs(chamber.right));chamber.height=bhalf.y+fabsf(bmid.y-chamber.center.y);
        if(!DGateSegment(chamber,a,b,r+1,&first,&last) || ![self loadPortCollision:port])continue;
        simd_float3 l,h,ol,oh;DRotatedHull(fit.hullMin,fit.hullMax,simd_mul(inv,craft.orientation),&l,&h);
        DRotatedHull(fit.hullMin,fit.hullMax,simd_mul(inv,previous),&ol,&oh);l=simd_min(l,ol)-sag;h=simd_max(h,oh)+sag;
        simd_float3 start=a+(b-a)*first,end=a+(b-a)*last;
        WorldTrace t=[port.collision traceFrom:start to:end mins:l maxs:h purpose:WorldTraceSolid];
        if(t.hit){float length=simd_length(end-start);
            craft.position=t.startSolid?before:DSectorPoint(f,start+(end-start)*fmaxf(0,t.fraction-.002f/fmaxf(length,.002f)));
            simd_float3 n=simd_act(f.attitude,t.normal);ShipMoveState move=craft.move;move.origin=craft.position;
            if(t.startSolid)move.velocity=0;else move.velocity-=fminf(0,simd_dot(move.velocity,n))*n;craft.move=move;}
    }
}

- (void)collideCraft:(DCraft *)craft from:(simd_float3)before previousAttitude:(simd_quatf)previous {
    DShipFit *fit=[_trade fitNamed:craft.identifier];
    simd_float3 lo,hi,wasLo,wasHi;
    DRotatedHull(fit.hullMin,fit.hullMax,craft.orientation,&lo,&hi);
    DRotatedHull(fit.hullMin,fit.hullMax,previous,&wasLo,&wasHi);
    float r=simd_length(simd_max(simd_abs(fit.hullMin),simd_abs(fit.hullMax)));
    // A rotated corner can bow outside the chord between its two orientations.
    float cosHalf=clampf(fabsf(simd_dot(previous.vector,craft.orientation.vector)),0,1);
    float sag=r*(1-cosHalf);
    lo=simd_min(lo,wasLo)-sag; hi=simd_max(hi,wasHi)+sag;
    float first=0,last=0;
    BOOL nearGate=DGateSegment(_driftGate,before,craft.position,r+1,&first,&last);
    if(nearGate && _driftCollision){
        simd_float3 delta=craft.position-before;
        simd_float3 a=before+delta*first,b=before+delta*last;
        WorldTrace t=[_driftCollision traceFrom:a to:b mins:lo maxs:hi purpose:WorldTraceSolid];
        if(t.hit){
            float len=simd_length(b-a),fraction=t.startSolid?0:fmaxf(0,t.fraction-.002f/fmaxf(len,.002f));
            craft.position=t.startSolid?before:a+(b-a)*fraction;
            ShipMoveState move=craft.move;move.origin=craft.position;
            if(t.startSolid)move.velocity=0;
            else move.velocity-=fminf(0,simd_dot(move.velocity,t.normal))*t.normal;
            craft.move=move;
        }
    } else if (InsideHangar(before) || InsideHangar(craft.position)) {
        if(_driftCollision){
            simd_float3 delta=craft.position-before;
            WorldTrace wall=[_driftCollision traceFrom:before to:craft.position mins:lo maxs:hi purpose:WorldTraceSolid];
            if(wall.hit){
                float at=wall.startSolid?0:fmaxf(0,wall.fraction-.002f/fmaxf(simd_length(delta),.002f));
                craft.position=before+delta*at;
                ShipMoveState held=craft.move;held.origin=craft.position;
                if(wall.startSolid)held.velocity=0;else held.velocity-=fminf(0,simd_dot(held.velocity,wall.normal))*wall.normal;
                craft.move=held;
            }
        }else{
            craft.position=ClampHangar(craft.position,3.2f);
            ShipMoveState held=craft.move;held.origin=craft.position;craft.move=held;
        }
    }
    [self sweepOutpostShells:craft from:before previous:previous fit:fit reach:r angularPadding:sag];
    // Other actual parked hulls are physical, including the dealership stock.
    // These are sector-space bounds; no parked craft is rendered/collided at the
    // wrong station. The 10+ metre-high tow lane passes over real hulls.
    float earliest=1;simd_float3 stopNormal=0;BOOL hitParked=NO;
    for(DCraft *other in _craft){
        if(other==craft||!other.parked)continue;
        DShipFit *f=[_trade fitNamed:other.identifier];simd_float3 ol,oh,n=0;float at=0;
        DRotatedHull(f.hullMin,f.hullMax,other.orientation,&ol,&oh);
        if(DParkedHullContact(before,craft.position,lo,hi,other.position+ol,other.position+oh,&at,&n)&&at<=earliest){
            earliest=at;stopNormal=n;hitParked=YES;
        }
    }
    if(hitParked){
        simd_float3 delta=craft.position-before;craft.position=before+delta*fmaxf(0,earliest-.002f/fmaxf(simd_length(delta),.002f));
        ShipMoveState m=craft.move;m.origin=craft.position;m.velocity-=fminf(0,simd_dot(m.velocity,stopNormal))*stopNormal;craft.move=m;
    }
    // Local geometry never exempts the ship from unrelated sector bodies.
    for (DBody *body in _bodies) {
        if (body.radius <= 0 || body.canister || (body.pirate && body.hull <= 0)) continue;
        float limit = body.radius + 6;
        if(body.station && [body.identifier isEqualToString:@"drift"] &&
           (InsideHangar(craft.position)||DGateContains(_driftGate,craft.position,lo,hi))) continue;
        if(body.station && _ports[body.identifier].collision &&
           ([self port:_ports[body.identifier] containsShip:craft]||[self port:_ports[body.identifier] containsBerthHull:craft]))continue;
        simd_float3 delta = craft.position - body.position;
        float dist = simd_length(delta);
        if (dist < limit && dist > 0.01f) {
            simd_float3 beforePair=craft.position;
            craft.position = body.position + delta / dist * limit;
            // The final contact correction is movement too. A larger moving
            // neighbour must never depenetrate the player through a station wall.
            [self sweepOutpostShells:craft from:beforePair previous:craft.orientation fit:fit reach:r angularPadding:0];
            ShipMoveState bounced = craft.move;
            float speed=simd_length(bounced.velocity);
            bounced.origin=craft.position;
            simd_float3 normal=delta/dist;
            // Resolve the inward relative normal only. The old whole-vector
            // reversal erased tangential flight on every glancing contact
            // and let a moving pursuer pin a much faster ship indefinitely.
            simd_float3 other=body.traffic?body.velocity:0;
            float approach=simd_dot(bounced.velocity-other,normal);
            if(approach<0)bounced.velocity-=approach*1.15f*normal;
            craft.move=bounced;
            if ([body.identifier hasPrefix:@"rock"] || [body.style isEqualToString:@"rock"]) {
                float hit = DRockImpactDamage(speed);
                if (hit > 0 && craft == self.playerCraft) {
                    BOOL dead = [_trade damageHull:hit onShip:_trade.ledger.ship];
                    [self cue:@"impact"];
                    [self note:@"driftline.toast.rock"];
                    if (dead) [self escapePod];
                }
            }
        }
    }
    // Observe the final applied pose, including finite swept contact corrections.
    if(_enteredPort && ![self port:_ports[_enteredPort] containsShip:craft])_enteredPort=nil;
    for(DOutpostPort *port in _ports.allValues){
        if(!port.collision)continue;
        DGate g=port.gate;simd_float3 a=DLocalPoint(port.frame,before),b=DLocalPoint(port.frame,craft.position);
        float d0=simd_dot(a-g.center,g.out),d1=simd_dot(b-g.center,g.out);
        if(d0>=0 && d1<0 && [self port:port containsShip:craft])_enteredPort=port.station;
        if(d0<=0 && d1>0 && [_enteredPort isEqual:port.station])_enteredPort=nil;
    }
}

- (void)stepFlight:(float)dt input:(DInput)input {
    DCraft *craft = self.playerCraft;
    const ShipDef *def = ShipDefNamed(craft.identifier);
    if (!def) return;
    ShipParams params = def->params;
    float turn = [_trade turnRateForShip:craft.identifier];
    float turnRatio = def->params.turnRate > 0.01f ? turn / def->params.turnRate : 1;
    params.maxSpeed = [_trade maxSpeedForShip:craft.identifier];
    params.turnRate = turn;
    params.pitchRate *= turnRatio;
    params.yawRate *= turnRatio;
    _boosting = input.boost;
    if (input.boost && !_boostLatch) {
        [self cue:@"boost"];
        _boostLatch = YES;
    } else if (!input.boost) {
        _boostLatch = NO;
    }
    ShipInput control = {
        .pitch = input.pitch, .yaw = input.yaw, .roll = input.roll,
        .throttle = input.throttle, .boost = input.boost
    };
    simd_float3 before = craft.position;
    ShipMoveState flying = craft.move;
    simd_quatf previous=craft.orientation;
    ShipMove(&flying, &params, control, dt);
    craft.move = flying;
    craft.position = flying.origin;
    craft.orientation = flying.orientation;
    [self collideCraft:craft from:before previousAttitude:previous];
    if (_scanActive) return;
    if (input.confirm && InsideHangar(craft.position) && simd_length(craft.move.velocity) < 22) [self landInHangar];
    else if (input.confirm) {
        DStationDef *outpost = [self nearbyOutpost];
        if (outpost) [self dockOutpost:outpost];
    }
}

// Unlike a voluntary purchase or bribe, a mandatory scan penalty cannot
// silently disappear when a pilot lacks the whole fee. Seize at most the
// existing balance and transfer only the unpaid portion to the outstanding
// bounty already handled by normal security, cooling and rescue.
- (int)collectMandatoryFine:(int)fine {
    int due=MAX(0,fine),paid=MIN(due,MAX(0,_trade.ledger.credits));
    return [_trade payCredits:paid error:NULL] ? due-paid : due;
}
- (void)finishScanCaught {
    int hot = [_trade contrabandTonnes];
    if (hot > 0) {
        int fine = [_trade scanFine]; // charge for the actual seized cargo
        [_trade jettisonContraband];
        [_trade changeReputation:-5 forFaction:@"concord"];
        _cargoRevision++;
        int unpaid=[self collectMandatoryFine:fine];
        [self raiseHeat:2 bounty:(int)MIN((int64_t)INT_MAX,80+(int64_t)hot*20+unpaid)];
        [self note:@"driftline.toast.caught"];
    } else if (_trade.heat > 0) {
        int unpaid=[self collectMandatoryFine:30 + _trade.heat * 20];
        [self raiseHeat:1 bounty:(int)MIN((int64_t)INT_MAX,40+(int64_t)unpaid)];
        [self note:@"driftline.toast.wantedscan"];
    }
    _scanActive = NO;
    _scanProgress = 0;
    _scanResolvedInRange = YES;
}

- (void)stepCustoms:(float)dt input:(DInput)input {
    if (_activity != DFlying) {
        _scanActive = NO;
        _scanProgress = 0;
        _scanResolvedInRange = NO;
        return;
    }
    BOOL lawful = [self lawfulSpace];
    DStationDef *lined = [self corridorStation];
    BOOL corridor = lined && [_trade lawfulStation:lined.identifier];
    int hot = [_trade contrabandTonnes];
    float dist = [self nearestPatrolDistance];
    BOOL triggered = lawful && DCustomsScanTriggered(dist, corridor, hot, _trade.heat);
    // A completed inspection/bribe closes only this continuous detection
    // window. Leaving it or reaching another station does not grant immunity.
    if (!triggered) _scanResolvedInRange = NO;
    if (_scanResolvedInRange && !_scanActive) return;
    if (_scanActive) {
        if (input.sell) {
            if ([_trade contrabandTonnes] > 0) [self dumpContrabandCanisters];
            if ([_trade jettisonContraband]) {
                _cargoRevision++;
                [self note:@"driftline.toast.jettison"];
            }
            hot = [_trade contrabandTonnes];
            if (hot <= 0 && _trade.heat <= 0) {
                _scanActive = NO;
                _scanProgress = 0;
                _scanResolvedInRange = NO;
                [self save];
                return;
            }
        }
        if (input.confirm && !input.sell) {
            NSString *error = nil;
            if ([_trade payCredits:[_trade scanBribe] error:&error]) {
                _scanActive = NO;
                _scanProgress = 0;
                _scanResolvedInRange = YES;
                [self note:@"driftline.toast.bribe"];
                [self save];
                return;
            }
            [self note:error ?: @"driftline.error.credits"];
        }
        BOOL inRange = triggered || (lawful && (corridor || dist <= DCustomsScanRange) && (hot > 0 || _trade.heat > 0));
        if (!inRange) {
            if (_scanProgress > 0.35f) {
                [self raiseHeat:1 bounty:50];
                [self note:@"driftline.toast.fled"];
            }
            _scanActive = NO;
            _scanProgress = 0;
            _scanResolvedInRange = NO;
            return;
        }
        _scanProgress = DCustomsScanAdvance(_scanProgress, YES, dt);
        if (_scanProgress >= 1.f) {
            [self finishScanCaught];
            [self save];
        }
        return;
    }
    if (triggered) {
        _scanActive = YES;
        _scanProgress = 0;
        [self note:@"driftline.toast.scan"];
    }
}

- (void)stepHeat:(float)dt input:(DInput)input {
    if (_fireCool > 0) _fireCool -= dt;
    BOOL defending = _activity == DFlying && [self nearestPirateTo:self.playerCraft.position] != nil;
    if (_activity == DFlying && input.fire && [self lawfulSpace] && !defending && _fireCool <= 0) {
        [self raiseHeat:1 bounty:60];
        _fireCool = 2.4f;
        [self note:@"driftline.toast.heat"];
    }
    if (_trade.heat <= 0) return;
    BOOL seen = _activity == DFlying && [self nearestPatrolDistance] < 280.f;
    if (seen) {
        _trade.heatCool = 0;
        return;
    }
    float span = _activity == DOnFoot ? 10.f : 16.f;
    if (_activity == DOnFoot && [_dockedStation isEqualToString:@"freeport"]) span = 8.f;
    SandboxHeat heat = { .level = _trade.heat, .bounty = _trade.bounty, .cool = _trade.heatCool };
    SandboxHeatCool(&heat, dt, span);
    [self syncHeat:heat];
}

- (void)markContractProgress {
    NSDictionary *job = _trade.activeContract;
    if (!job) return;
    NSString *type = job[@"type"];
    if ([type isEqualToString:@"patrol"] && _activity == DFlying) {
        DBody *mark = [self bodyNamed:job[@"waypoint"]];
        if (mark && simd_distance(self.playerCraft.position, mark.position) < 90.f) _trade.contractReady = YES;
    } else if ([type isEqualToString:@"courier"] && _dockedStation.length && [_dockedStation isEqualToString:job[@"to"]]) {
        _trade.contractReady = YES;
    }
}

- (void)clearHeatHere {
    NSString *station = _dockedStation.length ? _dockedStation : @"drift";
    NSString *error = nil;
    if (![_trade clearHeatAt:station error:&error]) [self note:error ?: @"driftline.error.clean"];
    else {
        [self note:@"driftline.toast.cleared"];
        [self save];
    }
}

- (void)stepContracts:(DInput)input {
    if (input.back || input.market) { [self showServicePanel:DServiceNone]; return; }
    NSArray *jobs = self.contractBoard;
    NSInteger count = (NSInteger)jobs.count;
    if (count <= 0) { [self showServicePanel:DServiceNone]; return; }
    if (fabsf(input.move.y) < 0.3f) _marketLatch = NO;
    if (!_marketLatch && input.move.y > 0.6f) { _contractIndex = (_contractIndex + count - 1) % count; _marketLatch = YES; }
    if (!_marketLatch && input.move.y < -0.6f) { _contractIndex = (_contractIndex + 1) % count; _marketLatch = YES; }
    if (_contractIndex < 0 || _contractIndex >= count) _contractIndex = 0;
    NSString *station = _dockedStation.length ? _dockedStation : @"drift";
    NSString *error = nil;
    if (input.confirm) {
        if ([_trade contractCompletableAt:station waypointReady:_trade.contractReady]) {
            NSInteger rankBefore = _trade.ratingTier;
            if ([_trade completeContractAt:station waypointReady:_trade.contractReady error:&error]) {
                [self note:@"driftline.toast.paid"];
                [self noteRankFrom:rankBefore];
                _cargoRevision++;
            } else [self note:error];
        } else if (![_trade acceptContract:jobs[_contractIndex] error:&error]) {
            [self note:error];
        } else {
            [self note:@"driftline.toast.accepted"];
            if ([_trade.activeContract[@"type"] isEqualToString:@"bounty"]) [self spawnBountyTarget];
        }
        [self save];
    } else if (input.sell && [_trade cancelContract]) {
        [self retireInactiveBountyEncounters];
        [self note:@"driftline.toast.cancelled"];
        [self save];
    }
}

- (DBody *)nearestPirateTo:(simd_float3)point {
    DBody *best = nil;
    float bestD = 420.f;
    for (DBody *body in _bodies) {
        if (!body.pirate || body.hull <= 0) continue;
        float d = simd_distance(point, body.position);
        if (d < bestD) { bestD = d; best = body; }
    }
    return best;
}

- (BOOL)highValueCargo {
    NSDictionary *hold = [_trade.ledger holdForShip:_trade.ledger.ship];
    for (NSString *commodity in @[@"narcotics", @"firearms", @"luxuries", @"computers", @"radioactives"]) {
        if ([hold[commodity] intValue] > 0) return YES;
    }
    return NO;
}

- (DBody *)addCombatBody:(NSString *)identifier asset:(NSString *)asset style:(NSString *)style
                    name:(NSString *)name position:(simd_float3)position {
    DBody *body = [self addBody:identifier asset:asset style:style name:name position:position radius:18 station:NO];
    body.traffic = YES;
    return body;
}

- (DBody *)spawnPirateAt:(simd_float3)position callsign:(NSString *)callsign {
    _pirateSerial++;
    NSString *identifier = [NSString stringWithFormat:@"pirate%d", _pirateSerial];
    DBody *body = [self addCombatBody:identifier asset:@"CorsairCutter" style:@"corsair"
                                 name:callsign position:position];
    body.pirate = YES;
    NSArray *fits=JSONArray(DSector(),@"raiderFits");
    if (fits.count) body.prizeFit=[_trade fitNamed:fits[(_pirateSerial-1)%fits.count]].identifier;
    body.hostile = YES;
    body.callsign = callsign;
    body.role = @"{#driftline.traffic.pirate}";
    body.hull = body.maxHull = 48;
    body.speed = 46;
    body.fireCool = 0.6f;
    // Real local pirate loiter circuit based on its actual spawn in space. A
    // hostile that loses the pilot on docking returns to a sector patrol; it
    // does not freeze at the airlock and shoot the same departure forever.
    float flank=(_pirateSerial&1)?1:-1;
    body.path=@[@[@(position.x),@(position.y),@(position.z)],
                @[@(position.x+flank*132),@(position.y+12),@(position.z-76)],
                @[@(position.x-flank*94),@(position.y-8),@(position.z+116)]];
    body.pathIndex=0;
    return body;
}

- (DBody *)spawnCanister:(NSString *)commodity tonnes:(int)tonnes at:(simd_float3)position {
    _pirateSerial++;
    DBody *body = [self addCombatBody:[NSString stringWithFormat:@"can%d", _pirateSerial]
                                asset:@"NavBuoy" style:@"civil" name:commodity position:position];
    body.canister = YES;
    body.commodity = commodity;
    body.tonnes = MAX(1, tonnes);
    body.radius = 8;
    return body;
}

- (void)dumpContrabandCanisters {
    NSDictionary *hold = [_trade.ledger holdForShip:_trade.ledger.ship];
    simd_float3 origin = self.playerCraft.position;
    int slot = 0;
    for (NSString *commodity in hold) {
        DCommodity *good = [_trade commodityNamed:commodity];
        if (!good || good.legality == DLegal) continue;
        int qty = [hold[commodity] intValue];
        if (qty <= 0) continue;
        DBody *can = [self spawnCanister:commodity tonnes:qty at:origin + simd_make_float3(8.f * slot, -4, -10)];
        can.acquisitionCosts = [_trade cargoAcquisitionCosts:commodity onShip:_trade.ledger.ship];
        can.awaitsScoopSeparation = YES;
        slot++;
    }
}

- (void)refreshSalvage {
    DBody *wreck = [self bodyNamed:@"wreck"];
    if (!wreck) return;
    NSArray *rows = JSONArray(JSONObject(DSector(), @"salvage"), @"canisters");
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *row = rows[i];
        NSString *identifier = [NSString stringWithFormat:@"salvage%lu", (unsigned long)i];
        simd_float3 offset = JSONVec3(row, @"offset", simd_make_float3(8, 4, 0));
        DBody *can = [self bodyNamed:identifier];
        if (!can) {
            can = [self addCombatBody:identifier asset:@"NavBuoy" style:@"civil"
                                 name:JSONString(row, @"commodity") position:wreck.position + offset];
        }
        can.canister = YES;
        can.commodity = JSONString(row, @"commodity") ?: @"alloys";
        can.tonnes = MAX(1, JSONInt(row, @"tonnes", 1));
        can.radius = 8;
        can.position = wreck.position + offset;
        can.fireCool = 0;
    }
}

- (void)maybeLurkers {
    if (_activity != DFlying || _lurkerCool>0) return;
    DBody *wreck = [self bodyNamed:@"wreck"];
    if (!wreck || simd_distance(self.playerCraft.position, wreck.position) > 300.f) return;
    int live = 0;
    for (DBody *body in _bodies) {
        if (body.pirate && body.hull > 0 && [body.callsign hasPrefix:@"LURK"]) live++;
    }
    if (live > 0) return;
    _lurkerCool=90.f;
    [self spawnPirateAt:wreck.position + simd_make_float3(70, 16, -40) callsign:@"LURK-1"];
    [self spawnPirateAt:wreck.position + simd_make_float3(-55, -10, 60) callsign:@"LURK-3"];
    [self note:@"driftline.toast.lurkers"];
}

- (DBody *)activeBountyTarget {
    NSDictionary *job=_trade.activeContract;
    if(![job[@"type"] isEqualToString:@"bounty"] || _trade.contractLeft<=0)return nil;
    NSString *identifier=JSONString(job,@"id");
    if(!identifier.length)return nil;
    for(DBody *body in _bodies)
        if(body.pirate&&body.hull>0&&[body.bountyContractID isEqualToString:identifier])return body;
    return nil;
}

// The sector is a separate scene. A cancelled/expired bounty remains a
// physical live raider while the pilot is in space; retire old contract-only
// encounters at a genuine dock/checkpoint, never visibly despawn mid-flight.
- (void)retireInactiveBountyEncounters {
    if(_activity==DFlying)return;
    DBody *active=[self activeBountyTarget];
    NSIndexSet *old=[_bodies indexesOfObjectsPassingTest:^BOOL(DBody *body,NSUInteger index,BOOL *stop){
        return body.bountyContractID.length&&body!=active;
    }];
    [_bodies removeObjectsAtIndexes:old];
}

- (BOOL)restoreBountyEncounter:(NSDictionary *)receipt {
    NSDictionary *job=_trade.activeContract;
    if(![job[@"type"] isEqualToString:@"bounty"])return YES;
    NSString *identifier=JSONString(job,@"id"),*callsign=JSONString(job,@"commodity"),*waypoint=JSONString(job,@"waypoint");
    DBody *mark=waypoint.length?[self bodyNamed:waypoint]:nil;
    if(!identifier.length||!callsign.length||!mark||_trade.contractLeft<=0)return NO;
    _trade.contractReady=NO; // an older waypoint flag cannot claim a bounty
    if([self activeBountyTarget])return YES;
    // Place a newly authored encounter outside its actual landmark bound.
    // Existing checkpoints retain the exact saved position and hull.
    simd_float3 offset={80,20,-40};
    float safe=fmaxf(simd_length(offset),mark.radius+18.f+12.f);
    simd_float3 p=mark.position+simd_normalize(offset)*safe;
    DBody *body=[self spawnPirateAt:p callsign:callsign];
    body.bountyContractID=identifier;
    body.prizeFit=nil;
    // The exact contract ID determines the patrol's local path, independent
    // of unrelated pirate/canister creation order or a cold reload.
    unsigned seed=0;
    for(const unsigned char *p=(const unsigned char *)identifier.UTF8String;*p;++p)seed=seed*33u+*p;
    const float flank=(seed&1u)?1.f:-1.f;
    body.path=@[@[@(p.x),@(p.y),@(p.z)],
                @[@(p.x+flank*132),@(p.y+12),@(p.z-76)],
                @[@(p.x-flank*94),@(p.y-8),@(p.z+116)]];
    // Safe-dock reload restores the real mission target's last checkpoint.
    // Older files have no receipt and recreate it at its authored waypoint.
    if([receipt isKindOfClass:NSDictionary.class]&&[receipt[@"version"] intValue]==1&&[receipt[@"contract"] isEqualToString:identifier]){
        NSArray *raw=receipt[@"position"];id hp=receipt[@"hull"],idx=receipt[@"pathIndex"];
        if([raw isKindOfClass:NSArray.class]&&raw.count==3&&[hp isKindOfClass:NSNumber.class]&&
           [idx isKindOfClass:NSNumber.class]){
            BOOL finite=YES;
            for(id value in raw)if(![value isKindOfClass:NSNumber.class]||!isfinite([value doubleValue]))finite=NO;
            float hull=[hp floatValue];NSInteger index=[idx integerValue];
            if(finite&&isfinite(hull)&&hull>0&&hull<=body.maxHull&&index>=0&&index<(NSInteger)body.path.count){
                simd_float3 saved=Vec3(raw);
                if(simd_length(saved)<100000.f){body.position=saved;body.hull=hull;body.pathIndex=index;body.hostile=NO;}
            }
        }
    }
    return YES;
}

- (void)spawnBountyTarget {
    [self retireInactiveBountyEncounters];
    if([self restoreBountyEncounter:nil])[self note:@"driftline.toast.bounty"];
    else{[_trade cancelContract];[self note:@"driftline.toast.bountylost"];}
}

- (void)maybeAmbush {
    if (_activity != DFlying || _ambushCool > 0) return;
    if (InsideHangar(self.playerCraft.position) || DGateContains(_driftGate,self.playerCraft.position,0,0)) return;
    simd_float3 p=self.playerCraft.position;
    int live=0,local=0;
    for(DBody *body in _bodies)if(body.pirate&&body.hull>0&&![body.callsign hasPrefix:@"LURK"]){
        live++;if(simd_distance(p,body.position)<1100)local++;
    }
    if(local>0||live>=6)return; // other stations still have activity, bounded sector population
    BOOL outer = NO;
    for (NSString *station in @[@"cinder", @"helix", @"freeport"]) {
        DStationDef *def = [_trade stationNamed:station];
        if (def && simd_distance(p, def.position) < 980) outer = YES;
    }
    if (!outer && ![self highValueCargo]) return;
    [self spawnPirateAt:p + simd_make_float3(90, 12, -70) callsign:@"RAVEN-4"];
    [self spawnPirateAt:p + simd_make_float3(-70, -8, -110) callsign:@"JACK-2"];
    _ambushCool = 28.f;
    [self note:@"driftline.toast.ambush"];
}

- (DShot *)fireFrom:(simd_float3)origin direction:(simd_float3)direction speed:(float)speed
          damage:(float)damage fromPlayer:(BOOL)fromPlayer owner:(NSString *)owner {
    if (simd_length(direction) < 0.01f) return nil;
    DShot *shot = [DShot new];
    shot.position = origin;
    shot.velocity = simd_normalize(direction) * speed;
    shot.life = 1.6f;
    shot.damage = damage;
    shot.fromPlayer = fromPlayer;
    shot.owner = owner;
    [_shots addObject:shot];
    if (!fromPlayer) [self cue:@"laser"];
    return shot;
}

- (void)destroyPirate:(DBody *)pirate playerKill:(BOOL)playerKill {
    // Capture encounter identity before marking the hull dead.
    NSDictionary *job=_trade.activeContract;
    BOOL bounty=[job[@"type"] isEqualToString:@"bounty"]&&_trade.contractLeft>0&&
        pirate.bountyContractID.length&&[pirate.bountyContractID isEqualToString:job[@"id"]];
    pirate.hull=0;pirate.hostile=NO;
    NSInteger rankBefore=_trade.ratingTier;
    [self spawnCanister:@"alloys" tonnes:1 at:pirate.position+simd_make_float3(6,0,4)];
    if([self highValueCargo]||[_trade contrabandTonnes]>0)
        [self spawnCanister:@"narcotics" tonnes:1 at:pirate.position+simd_make_float3(-5,2,-3)];
    [self cue:@"explosion"];
    if(playerKill){
        _trade.piratesDestroyed++;
        [_trade changeReputation:1 forFaction:@"concord"];
        [_trade changeReputation:-1 forFaction:@"syndicate"];
        [_trade addRating:8];
        [self note:@"driftline.toast.kill"];
        if(bounty){
            NSString *error=nil;
            if([_trade claimBountyContract:pirate.bountyContractID error:&error])
                [self note:@"driftline.toast.bountypaid"];
            else{[_trade cancelContract];[self note:error?:@"driftline.toast.bountylost"];}
        }
        [self noteRankFrom:rankBefore];
        [self save];
    }else if(bounty){
        // A lawful patrol can defeat the real target first. The contract no
        // longer exists, and the player receives neither money nor kill/rank.
        [_trade cancelContract];
        [self note:@"driftline.toast.bountylost"];
        [self save];
    }
}

- (void)escapePod {
    int fee = [_trade rescueFee];
    NSString *error = nil;
    [_trade payCredits:fee error:&error];
    [_trade clearHoldOnShip:_trade.ledger.ship];
    [_trade setHull:[_trade maxHullForShip:_trade.ledger.ship] onShip:_trade.ledger.ship];
    SandboxHeat heat = {0};
    [self syncHeat:heat];
    _cargoRevision++;
    [_shots removeAllObjects];
    NSString *dock = _lastDock.length ? _lastDock : @"drift";
    _dockedStation = dock;
    _activity = DOnFoot;
    DCraft *craft = self.playerCraft;
    craft.parked = YES;
    ShipMoveState parked = craft.move;
    parked.velocity = 0;
    craft.move = parked;
    _parkingRoute=nil;_parkingDestination=nil;_parkingStation=nil;_landAfterTransit=NO;
    DParkingSlot *slot=[self freeSlotForCraft:craft station:dock];
    if(!slot){
        for(DStationDef *station in _trade.stations)if((slot=[self freeSlotForCraft:craft station:station.identifier]))break;
    }
    if(slot){
        dock=slot.station;_dockedStation=dock;_lastDock=dock;[self placeCraft:craft slot:slot];
    }
    [self enterInterior:dock spawn:@"start"];
    [self note:@"driftline.toast.escape"];
    [self save];
}

// A sector pursuer larger than the berth aperture cannot fly through its
// outfitted envelope to reach a target. Preserve ordinary ship contact and
// pursuit everywhere outside that finite obstacle and slide along its wall.
static BOOL DSectorSolidNPCObstacle(DBody *other,BOOL ambient) {
    if(other.radius<=0||other.canister||(other.pirate&&other.hull<=0))return NO;
    if(other.station)return ambient; // preserve the existing authored station exclusion
    // This shared contact concerns actual movable NPC hulls. Preserve the
    // previous player-facing pursuit, station shell and landmark rules;
    // do not add another predictive player obstacle or static sector sphere.
    return other.traffic&&(other.pirate||other.path.count>=2);
}

- (void)moveSectorNPC:(DBody *)body desired:(simd_float3)desired dt:(float)dt ambient:(BOOL)ambient {
    simd_float3 a=body.position,avoid=0;float cap=fmaxf(body.speed,simd_length(desired));
    // Same exact body bounds already used by the player's sector contact.
    // Nearby dynamic neighbours choose a course before the final sweep.
    for(DBody *other in _bodies){
        if(other==body||!DSectorSolidNPCObstacle(other,ambient))continue;
        avoid+=DSectorAvoidance(a,desired,body.radius,other.position,other.traffic?other.velocity:0,other.radius,cap);
    }
    // Preserve the real Drift station exclusion volume from the earlier
    // authored traffic route helper; against other stations use real bounds.
    simd_float3 central={0,4,-10};
    if(ambient)avoid+=DSectorAvoidance(a,desired,body.radius,central,0,fmaxf(0,70-body.radius),cap);
    simd_float3 v=DSectorLimitSpeed(desired+avoid,cap);float left=dt;
    for(int pass=0;pass<4&&left>1.e-6f&&simd_length_squared(v)>1.e-8f;pass++){
        simd_float3 b=a+v*left,n=0;float first=1;BOOL hit=NO;
        for(DBody *other in _bodies){
            if(other==body||!DSectorSolidNPCObstacle(other,ambient))continue;
            float at=0;simd_float3 normal=0;
            if(DSectorSphereSweep(a,b,other.position,body.radius+other.radius,&at,&normal)&&at<=first){first=at;n=normal;hit=YES;}
        }
        float at=0;simd_float3 normal=0;
        if(ambient&&DSectorSphereSweep(a,b,central,70,&at,&normal)&&at<=first){first=at;n=normal;hit=YES;}
        for(DOutpostPort *port in _ports.allValues){DGate gate=port.gate;
            if(body.radius<=fminf(gate.width,gate.height))continue;
            DStationFrame f=port.frame;float t=0;simd_float3 norm=0;
            simd_float3 tip=gate.center+gate.out*port.mooringDepth;
            simd_float3 ext=simd_abs(gate.right)*gate.width+simd_abs(gate.up)*gate.height;
            simd_float3 min[2]={port.berthMin,simd_min(tip,gate.center)-ext};
            simd_float3 max[2]={port.berthMax,simd_max(tip,gate.center)+ext};
            for(int i=0;i<2;i++)if(DLargeContact(DLocalPoint(f,a),DLocalPoint(f,b),min[i],max[i],body.radius,&t,&norm)&&t<=first){
                n=simd_act(f.attitude,norm);first=t;hit=YES;
            }
        }
        if(!hit){a=b;break;}
        a+=(b-a)*first+n*.002f;left*=1-first;
        v-=fminf(0,simd_dot(v,n))*n;
    }
    body.position=a;body.velocity=v;
}

- (void)advancePursuer:(DBody *)body toward:(simd_float3)goal dt:(float)dt {
    simd_float3 delta=goal-body.position;float distance=simd_length(delta);
    simd_float3 desired=distance>.01f?delta*(body.speed/distance):0;
    [self moveSectorNPC:body desired:desired dt:dt ambient:NO];
}
- (void)patrolPirate:(DBody *)body dt:(float)dt {
    if (body.drivesDown) { body.velocity=0; return; }
    if(body.path.count<2)return;
    NSInteger index=body.pathIndex;
    if(index<0||index>=(NSInteger)body.path.count)index=0;
    simd_float3 goal=Vec3(body.path[index]);
    if(simd_distance(body.position,goal)<12.f){
        index=(index+1)%(NSInteger)body.path.count;goal=Vec3(body.path[index]);
    }
    body.pathIndex=index;
    [self advancePursuer:body toward:goal dt:dt];
}
- (void)stepDockedPirates:(float)dt {
    for(DBody *body in _bodies)if(body.pirate&&body.hull>0){
        body.hostile=NO;body.fireCool=fmaxf(.6f,body.fireCool);
        [self patrolPirate:body dt:dt];
    }
    [_shots removeAllObjects];
}

// Finite visible berth surfaces occlude a transient scene effect on either
// side. Clip to the actual local shell before asking its collision provider;
// the enclosing compiler sky must not affect effects out in the sector.
- (BOOL)clipSectorEffectFrom:(simd_float3)a to:(simd_float3 *)end {
    simd_float3 segment=*end-a;float upper=1;BOOL touched=NO;
    for(DOutpostPort *port in _ports.allValues){
        DStationFrame f=port.frame;
        simd_float3 start=DLocalPoint(f,a),delta=DLocalPoint(f,a+segment)-start;
        float first=0,last=upper;simd_float3 lo=port.berthMin-.06f,hi=port.berthMax+.06f;
        for(int k=0;k<3 && first<=last;k++){
            if(fabsf(delta[k])<1e-6f){if(start[k]<lo[k]||start[k]>hi[k])first=2;continue;}
            float t0=(lo[k]-start[k])/delta[k],t1=(hi[k]-start[k])/delta[k];
            first=fmaxf(first,fminf(t0,t1));last=fminf(last,fmaxf(t0,t1));
        }
        if(first>last)continue;id<WorldCollisionV1> c=[self loadPortCollision:port];if(!c)continue;
        WorldTrace t=[c traceFrom:start+first*delta to:start+last*delta mins:0 maxs:0 purpose:WorldTraceSolid];
        if(t.hit){upper=fminf(upper,first+(last-first)*(t.startSolid?0:t.fraction));touched=YES;}
    }
    if(touched)*end=a+upper*segment;return touched;
}

- (DBody *)aimedUtilityTarget {
    DCraft *player=self.playerCraft;
    simd_float3 p=player.position, forward=QuatForward(player.orientation);
    DBody *best=nil;
    float nearest=360.f;
    for (DBody *body in _bodies) {
        if (!body.oreCapacity && !(body.pirate && body.hull>0)) continue;
        simd_float3 d=body.position-p;
        float distance=simd_length(d);
        if (distance<1 || distance>=nearest || simd_dot(d,forward)<distance*.97f) continue;
        nearest=distance;
        best=body;
    }
    if (!best) return nil;
    simd_float3 end=best.position;
    if ([self clipSectorEffectFrom:p to:&end]) return nil;
    for (DBody *body in _bodies) {
        if (body==best || body.radius<=0 || body.canister || (body.pirate && body.hull<=0)) continue;
        if (DSegmentHits(p,end,body.position,body.radius)) return nil;
    }
    return best;
}

// Keep the departing hull's checkpoint for the prize. Send the original
// to the nearest station that will still have a second pad for a visitor.
- (DParkingSlot *)recoverySlotFor:(DCraft *)old {
    DParkingSlot *best=nil;
    float nearest=INFINITY;
    for (DStationDef *port in _trade.stations) {
        float distance=simd_distance(old.position,port.position);
        if (distance>=nearest) continue;
        DParkingSlot *candidate=nil;
        for (DParkingSlot *pad in _parking[port.identifier]) {
            if ([old.station isEqual:pad.station] && [old.slotID isEqual:pad.identifier]) continue;
            if (![self slot:pad fitsCraft:old] || ![self slotFree:pad except:old]) continue;
            if (!candidate) { candidate=pad; continue; }
            best=candidate;
            nearest=distance;
            break;
        }
    }
    return best;
}

- (void)transportTo:(DBody *)body {
    DCraft *old=self.playerCraft, *prize=[DCraft new];
    prize.identifier=body.prizeFit;
    prize.instanceID=[@"prize/" stringByAppendingString:prize.identifier];
    DParkingSlot *checkpoint=[self slotNamed:old.slotID atStation:old.station];
    DParkingSlot *recovery=[self recoverySlotFor:old];
    if (!recovery || ![self slot:checkpoint fitsCraft:prize] || ![self slotFree:checkpoint except:old]) {
        [self note:@"driftline.error.recovery"];
        return;
    }
    NSString *error=nil;
    if (![_trade claimShip:prize.identifier error:&error]) { [self note:error]; return; }
    [self placeCraft:old slot:recovery];
    _recoveryStation=recovery.station;
    prize.station=checkpoint.station;
    prize.slotID=checkpoint.identifier;
    prize.position=body.position;
    prize.orientation=body.disabledAttitude;
    ShipMoveState move={0};
    ShipMoveReset(&move,prize.position,prize.orientation);
    move.velocity=0;
    prize.move=move;
    [_craft addObject:prize];
    _ownedInstances[prize.identifier]=prize.instanceID;
    [_trade setHull:fmaxf(1,body.hull/body.maxHull*[_trade maxHullForShip:prize.identifier]) onShip:prize.identifier];
    body.hull=0;
    body.hostile=NO;
    _cargoRevision++;
    _utilityTarget=nil;
    _utilityMode=NO;
    _waitForRelease=YES;
    _boosting=NO;
    _gunCool=.4f;
    _enteredPort=nil;
    [_trade changeReputation:-8 forFaction:@"syndicate"];
    [self raiseHeat:2 bounty:180];
    [self note:@"driftline.toast.captured"];
    [self save];
}

- (void)stepUtility:(float)dt firing:(BOOL)fire {
    _utilityTarget=[self aimedUtilityTarget];
    DBody *body=_utilityTarget;
    DCraft *player=self.playerCraft;
    float range=body?simd_distance(player.position,body.position):0;
    if (!body) _utilityHint=@"driftline.prompt.utility";
    else if (body.bountyContractID.length) _utilityHint=@"driftline.prompt.bountylock";
    else if (body.pirate && [_trade ownsShip:body.prizeFit]) _utilityHint=@"driftline.prompt.duplicate";
    else if (body.pirate && !body.drivesDown) _utilityHint=@"driftline.prompt.disable";
    else if (body.oreCapacity && !body.oreLeft) _utilityHint=@"driftline.prompt.depleted";
    else if (range>140) _utilityHint=@"driftline.prompt.range";
    else if (simd_length(player.move.velocity)>25 || _boosting) _utilityHint=@"driftline.prompt.brake";
    else if (body.oreCapacity && [_trade.ledger tonnageOnShip:player.identifier]>=
             [_trade cargoCapacityForShip:player.identifier]) _utilityHint=@"driftline.error.full";
    else {
        _utilityHint=body.pirate?@"driftline.prompt.transport":@"driftline.prompt.mine";
        if (fire) {
            if (![self holdAction:body.identifier dt:dt duration:body.pirate?2.f:1.f]) return;
            if (body.pirate) { [self transportTo:body]; return; }
            NSString *error=nil;
            if (![_trade addCargo:body.commodity tonnes:1 error:&error]) { [self note:error]; return; }
            body.oreLeft--;
            _cargoRevision++;
            if (!body.oreLeft) [_trade changeReputation:2 forFaction:@"union"];
            [self note:body.oreLeft?@"driftline.toast.mined":@"driftline.toast.seam"];
            [self save];
            return;
        }
    }
    [self cancelAction];
}

- (void)stepCombat:(float)dt input:(DInput)input {
    if (_gunCool > 0) _gunCool -= dt;
    if (_ambushCool > 0) _ambushCool -= dt;
    if (_lurkerCool > 0) _lurkerCool -= dt;
    if (_activity != DFlying) {
        [_shots removeAllObjects];
        return;
    }
    [self maybeAmbush];
    [self maybeLurkers];
    DCraft *player = self.playerCraft;
    if (InsideHangar(player.position) || DGateContains(_driftGate,player.position,0,0)) {
        [_shots removeAllObjects];
        return;
    }
    if (input.fire && _gunCool <= 0) {
        simd_float3 nose = player.position + QuatForward(player.orientation) * 10.f;
        DWeapon weapon=[_trade fitNamed:player.identifier].weapon;
        for (int i=0;i<weapon.pellets;i++) {
            DShot *shot=[self fireFrom:nose direction:DWeaponDirection(weapon,i,player.orientation)
                                 speed:weapon.speed damage:weapon.damage fromPlayer:YES owner:@"player"];
            shot.life=weapon.life;
        }
        [self cue:@"laser"];
        _gunCool=weapon.interval;
    }
    for (DBody *body in _bodies) {
        if (body.pirate && body.hull > 0) {
            simd_float3 delta = player.position - body.position;
            float dist = simd_length(delta);
            // Real bounded sensor reacquisition; a pirate in another district
            // of the sector does not track the player omnisciently forever.
            if(body.hostile&&dist>1250.f)body.hostile=NO;
            if(!body.hostile&&dist<420.f)body.hostile=YES;
            if(!body.hostile){
                [self patrolPirate:body dt:dt];body.fireCool=fmaxf(.6f,body.fireCool);continue;
            }
            // The pirate is a maneuvering spacecraft, not a homing collision
            // sphere. Close to firing range, approach/retreat radially and
            // orbit across the pilot's line rather than ramming its centre
            // every frame. Real hull contacts and projectile damage remain.
            simd_float3 toward=dist>.01f?delta/dist:QuatForward(player.orientation);
            simd_float3 side=simd_cross(toward,(simd_float3){0,1,0});
            if(simd_length_squared(side)<.001f)side=(simd_float3){1,0,0};else side=simd_normalize(side);
            float sign=([[body.identifier stringByReplacingOccurrencesOfString:@"pirate" withString:@""] intValue]&1)?1:-1;
            float radial=clampf((dist-105.f)/70.f,-1,1);
            float lateral=dist>300.f?.12f:.60f;
            simd_float3 direction=simd_normalize(toward*radial+side*(lateral*sign));
            if (body.drivesDown) body.velocity=0;
            else [self advancePursuer:body toward:body.position+direction*150.f dt:dt];
            body.fireCool -= dt;
            if (body.fireCool <= 0 && dist < 240) {
                [self fireFrom:body.position direction:delta speed:160 damage:9 fromPlayer:NO owner:body.identifier];
                body.fireCool = body.drivesDown?2.4f:1.15f;
            }
        } else if ([body.role containsString:@"patrol"] && ![body.style isEqualToString:@"corsair"] && _trade.heat < 3) {
            DBody *pirate = [self nearestPirateTo:body.position];
            if (pirate) {
                body.fireCool -= dt;
                simd_float3 delta = pirate.position - body.position;
                if (body.fireCool <= 0 && simd_length(delta) < 260) {
                    [self fireFrom:body.position direction:delta speed:180 damage:12 fromPlayer:NO owner:body.identifier];
                    body.fireCool = 0.9f;
                }
            }
        } else if ([body.role containsString:@"patrol"] && ![body.style isEqualToString:@"corsair"] && _trade.heat >= 3) {
            body.fireCool -= dt;
            simd_float3 delta = player.position - body.position;
            if (body.fireCool <= 0 && simd_length(delta) < 260) {
                [self fireFrom:body.position direction:delta speed:180 damage:11 fromPlayer:NO owner:body.identifier];
                body.fireCool = 0.85f;
            }
        } else if (body.canister) {
            float speed = simd_length(player.move.velocity);
            float gap = simd_distance(player.position, body.position);
            // Newly released cargo must first leave the capture radius. Do not
            // vacuum it back into the hold in the same customs/jettison tick.
            if (body.awaitsScoopSeparation && gap > 24.f) body.awaitsScoopSeparation = NO;
            if (!body.awaitsScoopSeparation && DCanScoop(gap, speed)) {
                NSString *error = nil;
                if ([_trade addCargo:body.commodity tonnes:body.tonnes acquisitionCosts:body.acquisitionCosts error:&error]) {
                    body.canister = NO;
                    body.position = simd_make_float3(0, -9999, 0);
                    _cargoRevision++;
                    [self note:@"driftline.toast.scoop"];
                    [self save];
                } else if (error && body.fireCool <= 0) {
                    [self note:error];
                    body.fireCool = 1.2f;
                }
            }
            if (body.fireCool > 0) body.fireCool -= dt;
        }
    }
    NSMutableArray *live = [NSMutableArray array];
    for (DShot *shot in _shots) {
        simd_float3 next = shot.position + shot.velocity * dt;
        BOOL wall=[self clipSectorEffectFrom:shot.position to:&next];
        shot.life -= dt;
        BOOL hit = NO;
        BOOL pirateShot = !shot.fromPlayer && [shot.owner hasPrefix:@"pirate"];
        BOOL patrolShot = !shot.fromPlayer && !pirateShot;
        if (shot.fromPlayer || patrolShot) {
            for (DBody *body in _bodies) {
                if (!body.pirate || body.hull <= 0) continue;
                if (DSegmentHits(shot.position, next, body.position, 16)) {
                    body.hull -= shot.damage;
                    // Only the pilot's disabling shot opens a transport lock.
                    // Patrol fire continues the normal moving pursuit.
                    if (shot.fromPlayer && body.prizeFit.length && !body.bountyContractID.length &&
                        !body.drivesDown && body.hull>0 && body.hull<=body.maxHull*.5f) {
                        body.drivesDown=YES;
                        body.disabledAttitude=simd_length_squared(body.velocity)>1
                            ? LookRotation(simd_normalize(body.velocity),(simd_float3){0,1,0}) : player.orientation;
                        body.velocity=0;
                        [self note:@"driftline.toast.disabled"];
                    }
                    [self cue:@"impact"];
                    hit = YES;
                    if (body.hull <= 0) [self destroyPirate:body playerKill:shot.fromPlayer];
                    break;
                }
            }
        }
        BOOL hitsPlayer = pirateShot || (patrolShot && _trade.heat >= 3);
        if (!hit && hitsPlayer && DSegmentHits(shot.position, next, player.position, 10)) {
            float plating = [_trade maxHullForShip:_trade.ledger.ship] / fmaxf(1,[_trade baseHullForShip:_trade.ledger.ship]);
            BOOL dead = [_trade damageHull:shot.damage / MAX(1.f, plating) onShip:_trade.ledger.ship];
            [self cue:@"impact"];
            hit = YES;
            if (dead) { [self escapePod]; return; }
        }
        shot.position = next;
        if (!hit && !wall && shot.life > 0) [live addObject:shot];
    }
    [_shots setArray:live];
}

- (void)step:(float)dt input:(DInput)input {
    if (!input.fire) _waitForRelease=NO;
    if (_waitForRelease) input.fire=false;
    _utilityTarget=nil;
    _utilityHint=nil;
    if (!input.fire || input.help || _helpOpen || input.chart || self.parkingTransit ||
        _servicePanel!=DServiceNone || input.cycleWeapon) [self cancelAction];
    if (_activity!=DFlying || self.parkingTransit) _utilityMode=NO;
    [self stepFeed:dt];
    if (_settle > 0) _settle = MAX(0, _settle - dt);
    [self stepCrew:dt];
    [self stepTraffic:dt];
    if(_activity!=DFlying||self.parkingTransit)[self stepDockedPirates:dt];
    BOOL expiring = _trade.activeContract && _trade.contractLeft - dt <= 0;
    [_trade tickContract:dt];
    [_trade tickEvents:dt];
    if (_trade.eventEpoch != _heardEvent) {
        _heardEvent = _trade.eventEpoch;
        NSString *rumor = [_trade eventRumor];
        if ([rumor isEqualToString:@"driftline.event.oreboom"]) [self note:@"driftline.event.oreboom"];
        else if ([rumor isEqualToString:@"driftline.event.medshortage"]) [self note:@"driftline.event.medshortage"];
        else if ([rumor isEqualToString:@"driftline.event.fuelcrunch"]) [self note:@"driftline.event.fuelcrunch"];
        else if ([rumor isEqualToString:@"driftline.event.smugglerrun"]) [self note:@"driftline.event.smugglerrun"];
        else [self note:@"driftline.event.techexpo"];
    }
    if (_dialogueAge > 0) {
        _dialogueAge = MAX(0, _dialogueAge - dt);
        if (_dialogueAge <= 0) _dialogue = nil;
    }
    if(expiring){
        [self retireInactiveBountyEncounters];
        [self note:@"driftline.toast.expired"];
        [self save];
    }
    [self markContractProgress];
    BOOL chartToggle = input.chart && (_helpOpen || _activity != DFlying);
    if (input.help || chartToggle) { _helpOpen = !_helpOpen; [self refreshPrompt]; return; }
    if (_helpOpen && input.back) { _helpOpen = NO; [self refreshPrompt]; return; }
    if (_helpOpen) {
        [self refreshPrompt];
        return;
    }
    if(self.parkingTransit){
        [self stepParkingTransit:dt];[self refreshPrompt];return;
    }
    if (self.marketOpen) [self stepMarket:input];
    else if (self.shipyardOpen) [self stepShipyard:input];
    else if (self.contractsOpen) [self stepContracts:input];
    else if (_activity == DOnFoot) [self stepOnFoot:dt input:input];
    else if (_activity == DDocked) {
        if (input.confirm) [self undock];
        else if (input.market) [self showServicePanel:DServiceMarket];
    } else {
        if (input.market) [self cycleNav];
        if (input.cycleWeapon) {
            _utilityMode=!_utilityMode;
            if (!_utilityMode && input.fire) { _waitForRelease=YES; input.fire=false; }
        }
        BOOL firing=input.fire;
        if (_utilityMode) input.fire=false;
        [self stepFlight:dt input:input];
        if(!self.parkingTransit){
            [self stepCustoms:dt input:input];
            [self stepCombat:dt input:input];
            if (_utilityMode && _activity==DFlying && !_scanActive && !InsideHangar(self.playerCraft.position)
                && !DGateContains(_driftGate,self.playerCraft.position,0,0))
                [self stepUtility:dt firing:firing];
            else [self cancelAction];
        }
    }
    [self stepHeat:dt input:input];
    if (_activity == DFlying && !InsideHangar(self.playerCraft.position) && !DGateContains(_driftGate,self.playerCraft.position,0,0) && ![self touchesPort:_dockedStation])
        _dockedStation = nil;
    DStationDef *lined = [self corridorStation];
    if (lined && !_dockLatch) {
        [self cue:@"dock"];
        _dockLatch = YES;
    } else if (!lined) {
        _dockLatch = NO;
    }
    [self refreshPrompt];
}

- (NSURL *)saveURL {
    if (_explicitSaveDirectory) return DExplicitSaveURL(_explicitSaveDirectory);
    NSURL *root=[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL *dir=[root URLByAppendingPathComponent:@"Driftline" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"save.json"];
}

- (NSDictionary *)careerState {
    NSMutableDictionary *state = [[_trade saveState] mutableCopy] ?: [NSMutableDictionary dictionary];
    state[@"dock"] = _dockedStation ?: @"";
    state[@"lastDock"] = _lastDock.length ? _lastDock : @"drift";
    state[@"interior"] = _interior ?: @"drift";
    state[@"visitedRooms"]=[_visitedRooms.allObjects sortedArrayUsingSelector:@selector(compare:)];
    NSMutableDictionary *ore=[NSMutableDictionary dictionary];
    for (DBody *rock in _bodies)
        if (rock.oreCapacity>rock.oreLeft) ore[rock.identifier]=@(rock.oreLeft);
    state[@"oreRemaining"]=ore;
    NSMutableDictionary *locations=[NSMutableDictionary dictionary];
    // A flight checkpoint deliberately restores the previous safe pad, not
    // an arbitrary in-flight coordinate. The real slot remains explicit.
    for(DCraft *craft in _craft)if(craft.instanceID.length&&craft.station.length&&craft.slotID.length)
        locations[craft.instanceID]=@{@"station":craft.station,@"slot":craft.slotID};
    state[@"fleetWorld"]=@{@"version":@(DFleetVersion),@"owned":[_ownedInstances copy],@"locations":locations};
    DBody *target=[self activeBountyTarget];
    if(target)state[@"bountyEncounter"]=@{@"version":@1,@"contract":target.bountyContractID,
        @"position":@[@(target.position.x),@(target.position.y),@(target.position.z)],
        @"hull":@(target.hull),@"pathIndex":@(target.pathIndex)};
    return state;
}

- (BOOL)restoreFleet:(NSDictionary *)saved lastDock:(NSString *)dock {
    if(![saved isKindOfClass:NSDictionary.class])return NO;
    int version=JSONInt(saved,@"version",0);
    if(version<1||version>DFleetVersion)return NO;
    NSDictionary *owners=saved[@"owned"],*locations=saved[@"locations"];
    if(![owners isKindOfClass:NSDictionary.class]||![locations isKindOfClass:NSDictionary.class]||
       owners.count!=_trade.ledger.owned.count)return NO;
    // Only the authored raider fits can produce a prize. It is an extra
    // physical hull, never a renamed dealer instance at a remote station.
    for (NSString *fit in JSONArray(DSector(),@"raiderFits")) {
        NSString *key=[@"prize/" stringByAppendingString:fit];
        if (![owners[fit] isEqual:key]) continue;
        if (version<2 || ![_trade ownsShip:fit] || [self craftInstance:key]) return NO;
        DCraft *prize=[DCraft new];
        prize.identifier=fit;
        prize.instanceID=key;
        [_craft addObject:prize];
    }
    for(NSString *fit in _trade.ledger.owned){
        DCraft *craft=[self craftInstance:owners[fit]];
        if(!craft||![craft.identifier isEqual:fit])return NO;
    }
    NSMutableDictionary<NSString *,DParkingSlot *> *slots=[NSMutableDictionary dictionary];
    NSMutableSet<DParkingSlot *> *occupied=[NSMutableSet set];
    NSMutableArray<DCraft *> *visitors=[NSMutableArray array];
    // An older packet must still account for every instance from its own
    // catalogue. New dealer stock cannot be claimed by an older owner ID.
    for(DCraft *craft in _craft){
        DParkingSlot *home=[self slotNamed:craft.slotID atStation:craft.station];
        NSDictionary *row=locations[craft.instanceID];
        BOOL owned=[owners[craft.identifier] isEqual:craft.instanceID];
        if(home.stockSince>version){
            if(row||owned)return NO;
            slots[craft.instanceID]=home;
            continue;
        }
        if(![row isKindOfClass:NSDictionary.class])return NO;
        DParkingSlot *slot=[self slotNamed:row[@"slot"] atStation:row[@"station"]];
        if(![self slot:slot fitsCraft:craft]||[occupied containsObject:slot])return NO;
        if(!owned&&slot!=home)return NO;
        [occupied addObject:slot];
        slots[craft.instanceID]=slot;
        if(slot.stockSince>version)[visitors addObject:craft];
    }
    if(occupied.count!=locations.count)return NO;
    // Keep visitors on the same station if their former pad now has stock.
    // Wait until all old positions are known before choosing a spare pad.
    for(DCraft *craft in visitors){
        DParkingSlot *replacement=nil;
        for(DParkingSlot *pad in _parking[slots[craft.instanceID].station]){
            if(pad.stockSince>version||[occupied containsObject:pad])continue;
            if([self slot:pad fitsCraft:craft]){replacement=pad;break;}
        }
        if(!replacement)return NO;
        slots[craft.instanceID]=replacement;
        [occupied addObject:replacement];
    }
    DCraft *active=[self craftInstance:owners[_trade.ledger.ship]];
    DParkingSlot *activeSlot=slots[active.instanceID];if(![activeSlot.station isEqual:dock])return NO;
    _ownedInstances=[owners mutableCopy];
    for(DCraft *c in _craft)[self placeCraft:c slot:slots[c.instanceID]];
    return YES;
}
- (BOOL)restoreOre:(NSDictionary *)ore {
    if (![ore isKindOfClass:NSDictionary.class] || ore.count>_bodies.count) return NO;
    for (NSString *key in ore) {
        DBody *rock=[self bodyNamed:key];
        NSNumber *n=ore[key];
        if (!rock.oreCapacity || ![n isKindOfClass:NSNumber.class] || n.doubleValue!=n.intValue ||
            n.intValue<0 || n.intValue>rock.oreCapacity) return NO;
    }
    for (DBody *rock in _bodies)
        if (rock.oreCapacity) rock.oreLeft=ore[rock.identifier]?[ore[rock.identifier] intValue]:rock.oreCapacity;
    _utilityMode=NO;
    _utilityTarget=nil;
    _waitForRelease=NO;
    _utilityHint=nil;
    [self cancelAction];
    return YES;
}

- (BOOL)loadCareer:(NSDictionary *)state {
    if (![state isKindOfClass:NSDictionary.class])return NO;
    id records=state[@"visitedRooms"]?:@[];if(![records isKindOfClass:NSArray.class]||[records count]>512)return NO;
    NSMutableSet *visits=[NSMutableSet set];
    for(id entry in records) {
        if(![entry isKindOfClass:NSString.class]||[entry length]>160)return NO;
        NSArray *pair=[entry componentsSeparatedByString:@"/"];
        if(pair.count!=2||![pair[0] length]||![pair[1] hasPrefix:@"driftline.zone."]||[visits containsObject:entry])return NO;
        [visits addObject:entry];
    }
    if(![_trade loadState:state] || ![self restoreOre:state[@"oreRemaining"]?:@{}])return NO;
    NSString *dock = JSONString(state, @"lastDock") ?: JSONString(state, @"dock");
    if (![dock isEqualToString:@"drift"] && ![_trade stationNamed:dock]) dock=@"drift";
    _lastDock=dock.length?dock:@"drift";_dockedStation=_lastDock;_activity=DOnFoot;
    _parkingRoute=nil;_parkingStation=nil;_parkingDestination=nil;_landAfterTransit=NO;
    [self showServicePanel:DServiceNone];_helpOpen=NO;
    if(![self spawnCraft])return NO;
    if(state[@"fleetWorld"]){
        // A current malformed placement is never interpreted as an old save
        // and must not silently relocate owned hulls to a different station.
        if(![self restoreFleet:state[@"fleetWorld"] lastDock:_lastDock])return NO;
    }else{
        // Migrate old career files without manufacturing a new owned ship or
        // losing the actual credit/cargo/rating ledger. Old inactive owned
        // ships were all catalogue home hulls; active ship was at lastDock.
        DCraft *active=self.playerCraft;
        DParkingSlot *slot=[self freeSlotForCraft:active station:_lastDock];
        if(!slot)return NO;
        [self placeCraft:active slot:slot];
    }
    _visitedRooms=visits;
    [self enterInterior:_lastDock spawn:@"start"];
    // Loading a checkpoint into an already running world is also supported:
    // discard its previous contract-only sector objects before restoration.
    NSIndexSet *old=[_bodies indexesOfObjectsPassingTest:^BOOL(DBody *body,NSUInteger index,BOOL *stop){return body.bountyContractID.length!=0;}];
    [_bodies removeObjectsAtIndexes:old];
    if(![self restoreBountyEncounter:state[@"bountyEncounter"]])[_trade cancelContract];
    _heardEvent=_trade.eventEpoch;return YES;
}

- (void)resetCareer {
    [_visitedRooms removeAllObjects];
    [self restoreOre:@{}];
    [_trade resetCareer];
    _heardEvent = _trade.eventEpoch;
    _lastDock = @"drift";
    _dockedStation = @"drift";
    _activity = DOnFoot;
    [self showServicePanel:DServiceNone];
    _helpOpen = NO;
    _parkingRoute=nil;_parkingStation=nil;_parkingDestination=nil;_landAfterTransit=NO;
    [self spawnCraft];
    [self enterInterior:@"drift" spawn:@"start"];
    [self retireInactiveBountyEncounters];
    [self note:@"driftline.toast.fresh"];
}

- (void)save {
    NSURL *url=[self saveURL];
    if (!url) return;
    NSData *data=[NSJSONSerialization dataWithJSONObject:[self careerState] options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToURL:url atomically:YES];
}

- (void)loadSave {
    NSURL *url=[self saveURL];
    NSData *data=url?[NSData dataWithContentsOfURL:url]:nil;
    if (!data) {
        [self note:@"driftline.toast.fresh"];
        return;
    }
    id state = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![self loadCareer:state]) {
        [self resetCareer];
        [self note:@"driftline.toast.corrupt"];
        return;
    }
    [self note:@"driftline.toast.loaded"];
}

@end
