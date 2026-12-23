#import "Driftline.h"
#import "World.h"
#import "Shared.h"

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

@interface DWorld ()
@property (nonatomic, copy) NSString *interior;
@property (nonatomic) BOOL aboard;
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

- (simd_float3)slideFrom:(simd_float3)start to:(simd_float3)end {
    id<WorldCollisionV1> collision = _asset.collision;
    if (!collision) {
        if ([_interior isEqualToString:@"drift"]) return ClampHangar(end, 0.45f);
        return start;
    }
    WorldTrace hit = [collision traceFrom:start to:end mins:kHullMins maxs:kHullMaxs purpose:WorldTraceMovement];
    if (!hit.hit) return end;
    simd_float3 stopped = start + (end - start) * MAX(0, hit.fraction - 0.02f);
    simd_float3 remain = end - stopped;
    simd_float3 slide = remain - hit.normal * simd_dot(remain, hit.normal);
    WorldTrace second = [collision traceFrom:stopped to:stopped + slide mins:kHullMins maxs:kHullMaxs purpose:WorldTraceMovement];
    simd_float3 moved = second.hit ? stopped + slide * MAX(0, second.fraction - 0.02f) : stopped + slide;
    simd_float3 raised = start + simd_make_float3(0, 0.38f, 0);
    WorldTrace up = [collision traceFrom:start to:raised mins:kHullMins maxs:kHullMaxs purpose:WorldTraceMovement];
    if (!up.hit) {
        simd_float3 stepped = raised + simd_make_float3(end.x - start.x, 0, end.z - start.z);
        WorldTrace across = [collision traceFrom:raised to:stepped mins:kHullMins maxs:kHullMaxs purpose:WorldTraceMovement];
        if (!across.hit) {
            WorldTrace down = [collision traceFrom:stepped to:stepped + simd_make_float3(0, -0.5f, 0)
                                             mins:kHullMins maxs:kHullMaxs purpose:WorldTraceMovement];
            return down.hit ? stepped + simd_make_float3(0, -0.5f, 0) * down.fraction : stepped;
        }
    }
    return moved;
}

- (simd_float3)pullCameraFrom:(simd_float3)focus to:(simd_float3)desired {
    id<WorldCollisionV1> collision = _asset.collision;
    if (!collision) return desired;
    simd_float3 mins = {-0.14f, -0.14f, -0.14f};
    simd_float3 maxs = {0.14f, 0.14f, 0.14f};
    WorldTrace hit = [collision traceFrom:focus to:desired mins:mins maxs:maxs purpose:WorldTraceSolid];
    if (!hit.hit) return desired;
    return focus + (desired - focus) * MAX(0.18f, hit.fraction - 0.08f);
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
        NSMutableArray *path = [NSMutableArray array];
        for (NSArray *point in JSONArray(row, @"path")) {
            simd_float3 p = Vec3(point);
            [path addObject:[NSValue valueWithBytes:&p objCType:@encode(simd_float3)]];
        }
        body.path = path;
        body.speed = JSONFloat(row, @"speed", 30);
        if (path.count) {
            simd_float3 p; [path[0] getValue:&p size:sizeof p];
            body.position = p;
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

- (DStationDef *)nearbyOutpost {
    if (_activity != DFlying) return nil;
    DCraft *ship = self.playerCraft;
    for (DStationDef *station in _trade.stations) {
        if (station.hangar) continue;
        if (simd_distance(ship.position, station.position) < 90 && simd_length(ship.move.velocity) < 28)
            return station;
    }
    return nil;
}

- (NSArray<DBody *> *)navBodies {
    NSMutableArray *list = [NSMutableArray array];
    for (DBody *body in _bodies) {
        if (body.station || [body.identifier isEqualToString:@"relay"] ||
            [body.identifier isEqualToString:@"beacon"] || [body.identifier isEqualToString:@"gate"])
            [list addObject:body];
    }
    return list;
}

- (DBody *)navTarget {
    NSArray<DBody *> *marks = [self navBodies];
    if (!marks.count) return nil;
    if (_navIndex < 0 || _navIndex >= (NSInteger)marks.count) _navIndex = 0;
    return marks[_navIndex];
}

- (void)refreshPrompt {
    if (_marketOpen) { _prompt = @"driftline.prompt.market"; return; }
    if (_activity == DOnFoot) {
        if ([self nearTerminal:@"helm"]) { _prompt = @"driftline.prompt.helm"; return; }
        if ([self nearTerminal:@"disembark"]) { _prompt = @"driftline.prompt.disembark"; return; }
        if ([self nearTerminal:@"ship"] || ([self nearTerminal:@"airlock"] && ![_interior isEqualToString:@"drift"])) {
            _prompt = @"driftline.prompt.airlock";
            return;
        }
        DCraft *ship = [self nearestParkedShip];
        if (ship) { _prompt = @"driftline.prompt.board"; return; }
        if ([self nearTerminal:@"market"]) { _prompt = @"driftline.prompt.terminal"; return; }
        _prompt = _aboard ? @"driftline.prompt.ship" : @"driftline.prompt.hangar";
    } else if (_activity == DDocked) {
        _prompt = @"driftline.prompt.docked";
    } else if (InsideHangar(self.playerCraft.position) && simd_length(self.playerCraft.move.velocity) < 22) {
        _prompt = @"driftline.prompt.land";
    } else if ([self nearbyOutpost]) {
        _prompt = @"driftline.prompt.outpost";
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
    if (![_trade selectShip:craft.identifier error:&error]) {
        [self note:error ?: @"driftline.error.overflow"];
        return;
    }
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
    ShipMoveReset(&craft.move, craft.position, craft.orientation);
    craft.move.velocity = QuatForward(craft.orientation) * 18;
    craft.move.throttle = 0.4f;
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
    craft.move.velocity = 0;
    _activity = DOnFoot;
    _dockedStation = @"drift";
    [self enterInterior:@"ship" spawn:@"helm"];
    [self note:@"driftline.toast.landed"];
    [self save];
}

- (void)dockOutpost:(DStationDef *)station {
    _activity = DOnFoot;
    _dockedStation = station.identifier;
    self.playerCraft.move.velocity = 0;
    self.playerCraft.parked = YES;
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
    ShipMoveReset(&craft.move, craft.position, craft.orientation);
    craft.move.velocity = QuatForward(craft.orientation) * 20;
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
    else if (input.confirm) [self note:@"driftline.toast.bought"];
    if (input.sell && ![_trade sell:good.identifier tonnes:1 at:station error:&error]) [self note:error];
    else if (input.sell) [self note:@"driftline.toast.sold"];
    if (input.back || input.market) _marketOpen = NO;
    if (input.confirm || input.sell) [self save];
}

- (void)stepCrew:(float)dt {
    NSArray *patrols = JSONArray(_map, @"patrols");
    NSUInteger i = 0;
    for (DPerson *npc in _crew) {
        NSArray *route = i < patrols.count ? patrols[i] : nil;
        if (![route isKindOfClass:NSArray.class] || !route.count) { i++; continue; }
        simd_float3 target = Vec3(route[npc.waypoint % route.count]);
        simd_float3 delta = target - npc.position;
        delta.y = 0;
        float dist = simd_length(delta);
        if (dist < 0.6f) { npc.waypoint++; npc.speed = 0; i++; continue; }
        simd_float3 dir = delta / dist;
        npc.speed = 1.15f + (i % 3) * 0.18f;
        npc.position += dir * npc.speed * dt;
        npc.position.y = target.y;
        npc.yaw = atan2f(dir.x, dir.z);
        i++;
    }
}

- (void)stepTraffic:(float)dt {
    for (DBody *body in _bodies) {
        if (!body.path.count) continue;
        simd_float3 target; [body.path[body.pathIndex] getValue:&target size:sizeof target];
        simd_float3 delta = target - body.position;
        float dist = simd_length(delta);
        if (dist < 20) body.pathIndex = (body.pathIndex + 1) % body.path.count;
        else {
            body.velocity = delta / dist * body.speed;
            body.position += body.velocity * dt;
        }
    }
}

- (void)stepOnFoot:(float)dt input:(DInput)input {
    _lookYaw += input.lookDelta.x + input.look.x * dt * 1.8f;
    _lookPitch = clampf(_lookPitch + input.lookDelta.y + input.look.y * dt * 1.2f, -0.8f, 0.45f);
    simd_float3 forward = simd_make_float3(sinf(_lookYaw), 0, cosf(_lookYaw));
    simd_float3 right = simd_make_float3(forward.z, 0, -forward.x);
    simd_float3 wish = forward * input.move.y + right * input.move.x;
    float mag = simd_length(wish);
    float speed = mag > 0.85f ? 5.4f : 2.6f;
    simd_float3 start = _player.position;
    if (mag > 0.08f) {
        wish /= mag;
        simd_float3 end = start + wish * speed * dt;
        _player.position = [self slideFrom:start to:end];
        _player.yaw = atan2f(wish.x, wish.z);
        _player.speed = speed;
    } else {
        _player.speed = 0;
    }
    if (_asset.collision) {
        WorldTrace floor = [_asset.collision traceFrom:_player.position + simd_make_float3(0, 0.35f, 0)
                                                   to:_player.position + simd_make_float3(0, -1.4f, 0)
                                                 mins:kHullMins maxs:kHullMaxs purpose:WorldTraceMovement];
        if (floor.hit) _player.position.y += 0.35f - 1.75f * floor.fraction;
    } else if ([_interior isEqualToString:@"drift"]) {
        _player.position.y = 0;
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
            }
        }
    }
    if (input.market && [self nearTerminal:@"market"]) {
        _marketOpen = YES;
        if (!_dockedStation.length) _dockedStation = @"drift";
    }
}

- (void)cycleNav {
    NSArray *marks = [self navBodies];
    if (marks.count) _navIndex = (_navIndex + 1) % (NSInteger)marks.count;
}

- (void)collideCraft:(DCraft *)craft from:(simd_float3)before {
    if (InsideHangar(before) || InsideHangar(craft.position) || InAperture(craft.position)) {
        if (!InAperture(craft.position) || craft.position.z > -47.5f)
            craft.position = ClampHangar(craft.position, 3.2f);
        craft.move.origin = craft.position;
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
            craft.move.origin = craft.position;
            craft.move.velocity *= -0.2f;
        }
    }
}

- (void)stepFlight:(float)dt input:(DInput)input {
    DCraft *craft = self.playerCraft;
    const ShipDef *def = ShipDefNamed(craft.identifier);
    if (!def) return;
    ShipParams params = def->params;
    ShipInput control = {
        .pitch = input.pitch, .yaw = input.yaw, .roll = input.roll,
        .throttle = input.throttle, .boost = input.boost
    };
    simd_float3 before = craft.position;
    ShipMove(&craft.move, &params, control, dt);
    craft.position = craft.move.origin;
    craft.orientation = craft.move.orientation;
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
