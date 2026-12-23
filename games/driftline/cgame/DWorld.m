#import "Driftline.h"
#import "World.h"
#import "Shared.h"
#import "Sandbox.h"

static const simd_float3 kHangarMin = {-35.2f, 0, -47.2f};
static const simd_float3 kHangarMax = {35.2f, 14.5f, 47.2f};
static const simd_float3 kHullMins = {-0.32f, 0.05f, -0.32f};
static const simd_float3 kHullMaxs = {0.32f, 1.65f, 0.32f};

static BOOL InsideHangar(simd_float3 p) {
    return p.x > kHangarMin.x && p.x < kHangarMax.x && p.y >= 0 && p.y < kHangarMax.y && p.z > kHangarMin.z && p.z < kHangarMax.z;
}

static BOOL InAperture(simd_float3 p) {
    return fabsf(p.x) < 13.2f && p.y < 11.4f && p.z < -44.0f;
}

static simd_float3 ClampHangar(simd_float3 p, float radius) {
    if (InAperture(p) && p.z < -46.0f) return p;
    p.x = clampf(p.x, kHangarMin.x + radius, kHangarMax.x - radius);
    p.y = clampf(p.y, radius, kHangarMax.y - radius);
    p.z = clampf(p.z, kHangarMin.z + radius, kHangarMax.z - radius);
    if (p.z < -44.0f && (fabsf(p.x) > 13.0f || p.y > 11.2f)) p.z = -44.0f;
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

@interface DWorld ()
@property (nonatomic, copy) NSString *interior;
@property (nonatomic) BOOL aboard;
@property (nonatomic) NSInteger cargoRevision;
@end

@implementation DWorld {
    NSMutableArray<DPerson *> *_crew;
    NSMutableArray<DCraft *> *_craft;
    NSMutableArray<DBody *> *_bodies;
    NSDictionary *_map;
    id<WorldAssetV1> _asset;
    float _toastAge;
    BOOL _marketLatch;
}

- (instancetype)initWithTrade:(DTrade *)trade {
    if (!(self = [super init])) return nil;
    _trade = trade;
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
    [self enterInterior:@"drift" spawn:@"start"];
    [self spawnCraft];
    [self spawnSector];
    [self loadSave];
    [self refreshPrompt];
    return self;
}

- (NSDictionary *)mapNamed:(NSString *)name {
    return FSJSON(FSURL(@"maps", name, @"json")) ?: @{};
}

- (void)enterInterior:(NSString *)name spawn:(NSString *)spawn {
    _interior = [name copy];
    _map = [self mapNamed:name];
    _aboard = [name isEqualToString:@"ship"];
    NSURL *url = FSURL(@"maps", JSONString(_map, @"bsp") ?: name, @"bsp");
    id<WorldLoaderV1> loader = [EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
                                                                  interface:@protocol(WorldLoaderV1)
                                                                    version:PluginInterfaceV1 error:NULL];
    _asset = url && loader ? [loader loadWorldAtURL:url unitsPerMeter:JSONFloat(_map, @"unitsPerMeter", 32) error:NULL] : nil;
    NSDictionary *spawns = JSONObject(_map, @"spawns");
    simd_float3 point = JSONVec3(spawns, spawn, JSONVec3(_map, @"spawn", simd_make_float3(0, 0.05f, 0)));
    _player.position = point;
    _player.speed = 0;
    [self spawnCrew];
}

- (BOOL)hangarVisible {
    if (_activity == DOnFoot) return [_interior isEqualToString:@"drift"];
    simd_float3 p = self.cameraFocus;
    return p.z > -60 && fabsf(p.x) < 50 && p.y < 24;
}

- (SandboxHull)playerHull {
    return (SandboxHull){ .mins = kHullMins, .maxs = kHullMaxs, .stepHeight = 0.38f };
}

- (simd_float3)slideFrom:(simd_float3)start to:(simd_float3)end {
    id<WorldCollisionV1> collision = _asset.collision;
    if (!collision) {
        if ([_interior isEqualToString:@"drift"]) return ClampHangar(end, 0.45f);
        return start;
    }
    return SandboxSlideMove(collision, start, end, [self playerHull]);
}

- (simd_float3)pullCameraFrom:(simd_float3)focus to:(simd_float3)desired {
    return SandboxPullCamera(_asset.collision, focus, desired, 0.14f);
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
        npc.yaw = i * 0.7f;
        npc.waypoint = 0;
        [_crew addObject:npc];
    }
}

- (void)spawnCraft {
    for (DShipFit *fit in _trade.fleet) {
        DCraft *craft = [DCraft new];
        craft.identifier = fit.identifier;
        craft.position = fit.bay;
        craft.orientation = LookRotation(simd_make_float3(0, 0, -1), simd_make_float3(0, 1, 0));
        craft.parked = YES;
        [_craft addObject:craft];
    }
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
        [self addBody:JSONString(row, @"id") asset:JSONString(row, @"asset") style:JSONString(row, @"style") ?: @"concord"
                 name:JSONString(row, @"name") position:JSONVec3(row, @"pos", simd_make_float3(0, 0, 0))
               radius:[JSONString(row, @"asset") isEqualToString:@"JumpGate"] ? 80 : 28 station:NO];
    }
    NSDictionary *field = JSONObject(DSector(), @"asteroids");
    simd_float3 center = JSONVec3(field, @"center", simd_make_float3(-800, -40, -1600));
    float radius = JSONFloat(field, @"radius", 520);
    int count = JSONInt(field, @"count", 18);
    uint32_t seed = (uint32_t)JSONInt(field, @"seed", 9);
    NSArray *rocks = @[@"AsteroidA", @"AsteroidB", @"AsteroidC"];
    for (int i = 0; i < count; i++) {
        seed = seed * 1664525u + 1013904223u;
        float u = (seed & 0xffff) / 65535.0f;
        seed = seed * 1664525u + 1013904223u;
        float v = (seed & 0xffff) / 65535.0f;
        seed = seed * 1664525u + 1013904223u;
        float w = (seed & 0xffff) / 65535.0f;
        simd_float3 p = center + simd_make_float3((u * 2 - 1) * radius, (v * 2 - 1) * radius * 0.35f, (w * 2 - 1) * radius);
        [self addBody:[NSString stringWithFormat:@"rock%d", i] asset:rocks[i % 3] style:@"rock"
                 name:@"Rock" position:p radius:18 + (i % 5) * 4 station:NO];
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
        simd_float3 mid = (entry + gate) * 0.5f;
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
                              position:p radius:10 station:NO];
            buoy.beacon = YES;
        }
    }
}

- (DCraft *)craftNamed:(NSString *)identifier {
    for (DCraft *craft in _craft) if ([craft.identifier isEqualToString:identifier]) return craft;
    return nil;
}
- (DBody *)bodyNamed:(NSString *)identifier {
    for (DBody *body in _bodies) if ([body.identifier isEqualToString:identifier]) return body;
    return nil;
}

- (DCraft *)playerCraft { return [self craftNamed:_trade.ledger.ship]; }

- (simd_float3)cameraFocus {
    if (_activity == DOnFoot) return _player.position + simd_make_float3(0, 1.5f, 0);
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
    if (_aboard || ![_interior isEqualToString:@"drift"]) return nil;
    DCraft *best = nil;
    float bestD = 8.5f;
    for (DCraft *craft in _craft) {
        if (!craft.parked) continue;
        float d = simd_distance(craft.position, _player.position);
        if (d < bestD) { bestD = d; best = craft; }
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
    DStationDef *lined = [self corridorStation];
    if (lined && !lined.hangar && simd_length(ship.move.velocity) < 32) return lined;
    for (DStationDef *station in _trade.stations) {
        if (station.hangar) continue;
        if (simd_distance(ship.position, station.position) < 90 && simd_length(ship.move.velocity) < 28)
            return station;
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
    return [self navStations];
}

- (DBody *)navTarget {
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
        if ([body.identifier hasPrefix:@"rock"]) continue;
        if (simd_distance(body.position, origin) > 900) continue;
        [list addObject:body];
    }
    return list;
}

- (NSString *)zoneName {
    if (_activity != DOnFoot) return @"driftline.zone.sector";
    simd_float3 p = _player.position;
    if ([_interior isEqualToString:@"ship"]) {
        if (p.z < 4.2f) return @"driftline.zone.ramp";
        if (p.z < 15.4f) return @"driftline.zone.hold";
        if (p.z < 22.4f) return @"driftline.zone.corridor";
        return @"driftline.zone.bridge";
    }
    for (NSDictionary *zone in JSONArray(_map, @"zones")) {
        simd_float3 lo = JSONVec3(zone, @"min", simd_make_float3(-999, -999, -999));
        simd_float3 hi = JSONVec3(zone, @"max", simd_make_float3(999, 999, 999));
        if (p.x >= lo.x && p.x <= hi.x && p.y >= lo.y && p.y <= hi.y && p.z >= lo.z && p.z <= hi.z)
            NSString *name = JSONString(zone, @"name") ?: @"driftline.zone.hangar";
            if ([name hasPrefix:@"{#"] && [name hasSuffix:@"}"])
                name = [name substringWithRange:NSMakeRange(2, name.length - 3)];
            return name;
    }
    return [_interior isEqualToString:@"drift"] ? @"driftline.zone.hangar" : @"driftline.zone.dock";
}

- (NSDictionary *)spreadHintForStation:(NSString *)station {
    return [_trade spreadHintAt:station];
}

- (void)refreshPrompt {
    if (_marketOpen) { _prompt = @"driftline.prompt.market"; return; }
    if (_shipyardOpen) { _prompt = @"driftline.prompt.shipyard"; return; }
    if (_activity == DOnFoot) {
        SandboxHint hints[8];
        int count = 0;
        NSArray *prompts = @[
            @"driftline.prompt.helm", @"driftline.prompt.disembark", @"driftline.prompt.airlock",
            @"driftline.prompt.board", @"driftline.prompt.terminal", @"driftline.prompt.shipyard",
        ];
        NSDictionary *helm = [self nearTerminal:@"helm"];
        NSDictionary *ramp = [self nearTerminal:@"disembark"];
        NSDictionary *market = [self nearTerminal:@"market"];
        NSDictionary *yard = [self nearTerminal:@"shipyard"];
        DCraft *parked = [self nearestParkedShip];
        if (helm) hints[count++] = (SandboxHint){ JSONVec3(helm, @"pos", _player.position), 3.2f, 10, 0 };
        if (ramp) hints[count++] = (SandboxHint){ JSONVec3(ramp, @"pos", _player.position), 3.2f, 9, 1 };
        if ([self nearTerminal:@"ship"] || ([self nearTerminal:@"airlock"] && ![_interior isEqualToString:@"drift"]))
            hints[count++] = (SandboxHint){ _player.position, 3.2f, 8, 2 };
        if (parked) hints[count++] = (SandboxHint){ parked.position, 8.5f, 7, 3 };
        if (market) hints[count++] = (SandboxHint){ JSONVec3(market, @"pos", _player.position), 3.2f, 6, 4 };
        if (yard) hints[count++] = (SandboxHint){ JSONVec3(yard, @"pos", _player.position), 3.4f, 5, 5 };
        int choice = SandboxNearestHint(hints, count, _player.position);
        if (choice >= 0) { _prompt = prompts[choice]; return; }
        _prompt = _aboard ? @"driftline.prompt.ship" : @"driftline.prompt.hangar";
    } else if (_activity == DDocked) {
        _prompt = @"driftline.prompt.docked";
    } else if (InsideHangar(self.playerCraft.position) && simd_length(self.playerCraft.move.velocity) < 22) {
        _prompt = @"driftline.prompt.land";
    } else if ([self corridorStation] && [[self corridorStation].identifier isEqualToString:@"drift"]) {
        _prompt = @"driftline.prompt.corridor";
    } else if ([self nearbyOutpost]) {
        _prompt = [self corridorStation] ? @"driftline.prompt.corridor" : @"driftline.prompt.outpost";
    } else {
        _prompt = @"driftline.prompt.flight";
    }
}

- (void)note:(NSString *)text {
    _toast = text;
    _toastAge = 2.4f;
}

- (void)board:(DCraft *)craft {
    NSString *error = nil;
    if (![_trade ownsShip:craft.identifier]) {
        _shipyardOpen = YES;
        _shipyardIndex = [_trade.fleet indexOfObject:[_trade fitNamed:craft.identifier]];
        if (_shipyardIndex == NSNotFound) _shipyardIndex = 0;
        [self note:@"driftline.prompt.shipyard"];
        return;
    }
    if (![_trade selectShip:craft.identifier error:&error]) {
        [self note:error ?: @"driftline.error.overflow"];
        return;
    }
    _cargoRevision++;
    [self enterInterior:@"ship" spawn:@"ramp"];
    _activity = DOnFoot;
    _dockedStation = @"drift";
    [self note:@"driftline.toast.boarded"];
    [self save];
}

- (void)launchFromHelm {
    DCraft *craft = self.playerCraft;
    craft.parked = NO;
    if ([_dockedStation isEqualToString:@"drift"] || !_dockedStation.length) {
        craft.position = simd_make_float3(0, 4, -40);
        craft.orientation = LookRotation(simd_make_float3(0, 0, -1), simd_make_float3(0, 1, 0));
        _dockedStation = @"drift";
    } else {
        DStationDef *station = [_trade stationNamed:_dockedStation];
        craft.position = station.position + simd_make_float3(0, 20, 70);
        craft.orientation = LookRotation(simd_make_float3(0, 0, -1), simd_make_float3(0, 1, 0));
        _dockedStation = nil;
    }
    ShipMoveState launched = craft.move;
    ShipMoveReset(&launched, craft.position, craft.orientation);
    launched.velocity = QuatForward(craft.orientation) * 18;
    launched.throttle = 0.4f;
    craft.move = launched;
    _activity = DFlying;
    _aboard = NO;
    [self note:@"driftline.toast.launched"];
    [self save];
}

- (void)landInHangar {
    DCraft *craft = self.playerCraft;
    DShipFit *fit = [_trade fitNamed:craft.identifier];
    craft.position = fit.bay;
    craft.orientation = LookRotation(simd_make_float3(0, 0, -1), simd_make_float3(0, 1, 0));
    craft.parked = YES;
    ShipMoveState landed = craft.move;
    landed.velocity = 0;
    craft.move = landed;
    _activity = DOnFoot;
    _dockedStation = @"drift";
    [self enterInterior:@"ship" spawn:@"helm"];
    [self note:@"driftline.toast.landed"];
    [self save];
}

- (void)dockOutpost:(DStationDef *)station {
    _activity = DOnFoot;
    _dockedStation = station.identifier;
    DCraft *docked = self.playerCraft;
    ShipMoveState dockedMove = docked.move;
    dockedMove.velocity = 0;
    docked.move = dockedMove;
    docked.parked = YES;
    [self enterInterior:station.identifier spawn:@"start"];
    [self note:@"driftline.toast.docked"];
    [self save];
}

- (void)undock {
    _activity = DFlying;
    _marketOpen = NO;
    DCraft *craft = self.playerCraft;
    if ([_dockedStation isEqualToString:@"drift"]) {
        craft.position = simd_make_float3(0, 4, -40);
        craft.orientation = LookRotation(simd_make_float3(0, 0, -1), simd_make_float3(0, 1, 0));
    } else {
        DStationDef *station = [_trade stationNamed:_dockedStation];
        craft.position = station.position + simd_make_float3(0, 20, 70);
    }
    ShipMoveState undocked = craft.move;
    ShipMoveReset(&undocked, craft.position, craft.orientation);
    undocked.velocity = QuatForward(craft.orientation) * 20;
    craft.move = undocked;
    _dockedStation = nil;
}

- (void)stepMarket:(DInput)input {
    NSInteger count = (NSInteger)_trade.commodities.count;
    if (fabsf(input.move.y) < 0.3f) _marketLatch = NO;
    if (!_marketLatch && input.move.y > 0.6f) { _marketIndex = (_marketIndex + count - 1) % count; _marketLatch = YES; }
    if (!_marketLatch && input.move.y < -0.6f) { _marketIndex = (_marketIndex + 1) % count; _marketLatch = YES; }
    DCommodity *good = _trade.commodities[_marketIndex];
    NSString *station = _dockedStation ?: @"drift";
    NSString *error = nil;
    if (input.confirm && ![_trade buy:good.identifier tonnes:1 at:station error:&error]) [self note:error];
    else if (input.confirm) { [self note:@"driftline.toast.bought"]; _cargoRevision++; }
    if (input.sell && ![_trade sell:good.identifier tonnes:1 at:station error:&error]) [self note:error];
    else if (input.sell) { [self note:@"driftline.toast.sold"]; _cargoRevision++; }
    if (input.back || input.market) _marketOpen = NO;
    if (input.confirm || input.sell) [self save];
}

- (void)stepShipyard:(DInput)input {
    NSInteger ships = (NSInteger)_trade.fleet.count;
    NSInteger upgrades = (NSInteger)_trade.upgrades.count;
    NSInteger count = ships + upgrades;
    if (fabsf(input.move.y) < 0.3f) _marketLatch = NO;
    if (!_marketLatch && input.move.y > 0.6f) { _shipyardIndex = (_shipyardIndex + count - 1) % count; _marketLatch = YES; }
    if (!_marketLatch && input.move.y < -0.6f) { _shipyardIndex = (_shipyardIndex + 1) % count; _marketLatch = YES; }
    NSString *error = nil;
    if (input.confirm) {
        if (_shipyardIndex < ships) {
            DShipFit *fit = _trade.fleet[_shipyardIndex];
            BOOL owned = [_trade ownsShip:fit.identifier];
            if (![_trade buyShip:fit.identifier error:&error]) [self note:error];
            else {
                [self note:owned ? @"driftline.toast.switched" : @"driftline.toast.boughtship"];
                _cargoRevision++;
            }
        } else {
            DUpgrade *upgrade = _trade.upgrades[_shipyardIndex - ships];
            if (![_trade buyUpgrade:upgrade.identifier onShip:_trade.ledger.ship error:&error]) [self note:error];
            else [self note:@"driftline.toast.upgraded"];
        }
        [self save];
    }
    if (input.back || input.market) _shipyardOpen = NO;
}

- (void)stepCrew:(float)dt {
    NSArray *patrols = JSONArray(_map, @"patrols");
    NSUInteger i = 0;
    for (DPerson *npc in _crew) {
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
    simd_float3 hazards[8];
    float radii[8];
    int count = 0;
    for (DStationDef *station in _trade.stations) {
        if (count >= 8) break;
        hazards[count] = station.position;
        radii[count] = (station.hangar ? 90 : 48) + 36;
        count++;
    }
    hazards[count] = simd_make_float3(0, 4, -10);
    radii[count] = 70;
    count++;
    for (DBody *body in _bodies) {
        if (!body.traffic || body.path.count < 2) continue;
        simd_float3 position = body.position;
        simd_float3 velocity = body.velocity;
        NSInteger index = body.pathIndex;
        DStepTraffic(&position, &velocity, &index, body.path, body.speed, dt, hazards, radii, count);
        body.position = position;
        body.velocity = velocity;
        body.pathIndex = index;
    }
}

- (void)stepOnFoot:(float)dt input:(DInput)input {
    _lookYaw += input.lookDelta.x + input.look.x * dt * 1.8f;
    _lookPitch = clampf(_lookPitch + input.lookDelta.y + input.look.y * dt * 1.2f, -0.8f, 0.45f);
    SandboxWalk walk = SandboxWalkWish(_lookYaw, input.move, 2.6f, 5.4f, 0.85f);
    simd_float3 start = _player.position;
    if (walk.moving) {
        simd_float3 end = start + walk.wish * walk.speed * dt;
        _player.position = [self slideFrom:start to:end];
        _player.yaw = walk.yaw;
        _player.speed = walk.speed;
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
    if (input.confirm) {
        if ([self nearTerminal:@"helm"]) [self launchFromHelm];
        else if ([self nearTerminal:@"disembark"]) {
            NSString *station = _dockedStation.length ? _dockedStation : @"drift";
            [self enterInterior:station spawn:[station isEqualToString:@"drift"] ? @"from-ship" : @"start"];
            [self note:@"driftline.toast.disembarked"];
        } else if ([self nearTerminal:@"ship"] || ([self nearTerminal:@"airlock"] && ![_interior isEqualToString:@"drift"])) {
            [self enterInterior:@"ship" spawn:@"ramp"];
        } else {
            DCraft *ship = [self nearestParkedShip];
            if (ship) [self board:ship];
            else if ([self nearTerminal:@"market"]) {
                _marketOpen = YES;
                if (!_dockedStation.length) _dockedStation = @"drift";
            } else if ([self nearTerminal:@"shipyard"]) {
                _shipyardOpen = YES;
            }
        }
    }
    if (input.market && [self nearTerminal:@"market"]) {
        _marketOpen = YES;
        if (!_dockedStation.length) _dockedStation = @"drift";
    }
    if (input.market && [self nearTerminal:@"shipyard"]) _shipyardOpen = YES;
}

- (void)cycleNav {
    NSArray *marks = [self navStations];
    if (marks.count) _navIndex = (_navIndex + 1) % (NSInteger)marks.count;
}

- (void)collideCraft:(DCraft *)craft from:(simd_float3)before {
    if (InsideHangar(before) || InsideHangar(craft.position) || InAperture(craft.position)) {
        if (!InAperture(craft.position) || craft.position.z > -47.5f)
            craft.position = ClampHangar(craft.position, 3.2f);
        ShipMoveState held = craft.move;
        held.origin = craft.position;
        craft.move = held;
        return;
    }
    for (DBody *body in _bodies) {
        float limit = body.radius + 6;
        if (body.station && [body.identifier isEqualToString:@"drift"]) {
            // The hangar sits in the station ring; keep a launch corridor into open space.
            if (InsideHangar(craft.position) || InAperture(craft.position)) continue;
            if (craft.position.z < 80 && fabsf(craft.position.x) < 48 && craft.position.y < 36) continue;
        }
        simd_float3 delta = craft.position - body.position;
        float dist = simd_length(delta);
        if (dist < limit && dist > 0.01f) {
            craft.position = body.position + delta / dist * limit;
            ShipMoveState bounced = craft.move;
            bounced.origin = craft.position;
            bounced.velocity *= -0.2f;
            craft.move = bounced;
        }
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
    ShipInput control = {
        .pitch = input.pitch, .yaw = input.yaw, .roll = input.roll,
        .throttle = input.throttle, .boost = input.boost
    };
    simd_float3 before = craft.position;
    ShipMoveState flying = craft.move;
    ShipMove(&flying, &params, control, dt);
    craft.move = flying;
    craft.position = flying.origin;
    craft.orientation = flying.orientation;
    [self collideCraft:craft from:before];
    if (input.confirm && InsideHangar(craft.position) && simd_length(craft.move.velocity) < 22) [self landInHangar];
    else if (input.confirm) {
        DStationDef *outpost = [self nearbyOutpost];
        if (outpost) [self dockOutpost:outpost];
    }
}

- (void)step:(float)dt input:(DInput)input {
    if (_toastAge > 0) { _toastAge -= dt; if (_toastAge <= 0) _toast = nil; }
    [self stepCrew:dt];
    [self stepTraffic:dt];
    if (_marketOpen) [self stepMarket:input];
    else if (_shipyardOpen) [self stepShipyard:input];
    else if (_activity == DOnFoot) [self stepOnFoot:dt input:input];
    else if (_activity == DDocked) {
        if (input.market) _marketOpen = YES;
        if (input.confirm) [self undock];
    } else {
        if (input.market) [self cycleNav];
        [self stepFlight:dt input:input];
    }
    if (_activity == DFlying && !InsideHangar(self.playerCraft.position) && !InAperture(self.playerCraft.position))
        _dockedStation = nil;
    [self refreshPrompt];
}

- (NSURL *)saveURL {
    NSURL *root = [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL *dir = [root URLByAppendingPathComponent:@"Driftline" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"save.json"];
}

- (void)save {
    NSData *data = [NSJSONSerialization dataWithJSONObject:_trade.saveState options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToURL:[self saveURL] atomically:YES];
}

- (void)loadSave {
    NSData *data = [NSData dataWithContentsOfURL:[self saveURL]];
    if (!data) return;
    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    [_trade loadState:state];
}

@end
