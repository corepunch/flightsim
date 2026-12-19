#include "BreachRules.h"
#include <math.h>
#include <string.h>

static const double Step = 1.0 / 120.0;
static const float Eps = 0.000001f;
static const float PlayerRadius = 0.48f;
static const float PlayerSpeed = 7.2f;
static const float Pi = 3.14159265358979323846f;
typedef struct { int prices[BreachUpgradeTierCount]; float gain; } UpgradeSpec;
static const UpgradeSpec RangeUpgrade = {{5, 9}, .20f};
static const UpgradeSpec DamageUpgrade = {{7, 11}, .20f};

// Footprint edges are quarter-metre grid coordinates. Midpoints can fall on half a cell.
#define Grid(cells) ((cells) * BreachGridMeters)
#define Gate0Left (-34)
#define Gate0Right (-10)
#define Gate1Left 10
#define Gate1Right 34
#define Gate2Left (-32)
#define Gate2Right (-8)
#define Gate3Left (-13)
#define Gate3Right 13
#define Gap(left, right) Grid((left) + (right)) * .5f, Grid((right) - (left)) * .5f

enum { SpillwayExit = -32, PumpExit = -128, FoundryExit = -204, LiftExit = -296 };

const BreachSector BreachSectors[BreachSectorCount] = {
    {14, Grid(SpillwayExit), Gap(Gate0Left, Gate0Right), {{-8, -3}, {0, -4.8f}, {9.8f, -2}}},
    {Grid(SpillwayExit), Grid(PumpExit), Gap(Gate1Left, Gate1Right), {{-9.2f, -24}, {2.1f, -26}, {9.4f, -27}}},
    {Grid(PumpExit), Grid(FoundryExit), Gap(Gate2Left, Gate2Right), {{-8.8f, -46}, {-2.8f, -48},{8.5f,-47}}},
    {Grid(FoundryExit), Grid(LiftExit), Gap(Gate3Left, Gate3Right), {{-8.5f, -68}, {0, -70.5f}, {8.5f,-68}}},
};

enum { NorthBank = 25, SouthBank = -1, BridgeEdge = 20, RouteEdge = BreachRouteHalfCells };
const BreachCrossing BreachSpillwayCrossing = { Grid(NorthBank), Grid(SouthBank), Grid(BridgeEdge) };

#define Footprint(x0,z0,x1,z1,h,kind) {Grid((x0)+(x1))*.5f, Grid((z0)+(z1))*.5f, \
                                      Grid((x1)-(x0)), Grid((z1)-(z0)), h, kind}
#define GateFlanks(left,right,z,approach,departure) \
    Footprint(-RouteEdge,z-1,left,(z)+(approach),1.375f,BreachGateFlank), \
    Footprint(right,(z)-(departure),RouteEdge,z+1,1.375f,BreachGateFlank)
#define Bank(z) Footprint(-RouteEdge,z-1,-BridgeEdge,z+1,1,BreachBankWall), \
                Footprint(BridgeEdge,z-1,RouteEdge,z+1,1,BreachBankWall)

const BreachObstacle BreachObstacles[BreachObstacleCount] = {
    Footprint(-43,31,-26,43,1.25f,BreachCoverObstacle),
    Footprint(11,-17,22,-5,1,BreachCoverObstacle),
    Footprint(34,-26,46,-16,1.25f,BreachCoverObstacle),
    GateFlanks(Gate0Left, Gate0Right, SpillwayExit, 5, 12),
    Footprint(-37,-77,-14,-58,.625f,BreachReactorBase),
    Footprint(-2,-92,14,-71,1.125f,BreachCoverObstacle),
    Footprint(34,-94,44,-74,1.5f,BreachCoverObstacle),
    GateFlanks(Gate1Left, Gate1Right, PumpExit, 12, 8),
    Footprint(20,-154,44,-145,1.125f,BreachCoverObstacle),
    Footprint(-36,-163,-15,-151,1.375f,BreachCoverObstacle),
    Footprint(1,-182,13,-162,1,BreachCoverObstacle),
    Footprint(35,-182,44,-172,1,BreachCoverObstacle),
    GateFlanks(Gate2Left, Gate2Right, FoundryExit, 5, 10),
    Footprint(-43,-250,-28,-234,1.625f,BreachCoverObstacle),
    Footprint(-6,-258,13,-245,1.5f,BreachCoverObstacle),
    Footprint(28,-237,42,-225,1,BreachCoverObstacle),
    GateFlanks(Gate3Left, Gate3Right, LiftExit, 2, 4),
    Bank(NorthBank), Bank(SouthBank),
    Footprint(-BridgeEdge-1,SouthBank,-BridgeEdge+1,NorthBank,1.125f,BreachBridgeRail),
    Footprint(BridgeEdge-1,SouthBank,BridgeEdge+1,NorthBank,1.125f,BreachBridgeRail),
};
const BreachWeaponSpec BreachWeapons[BreachWeaponCount] = {
    [BreachPulse] = {"Pulse Carbine", 24, 144, .85f, .125f, 18, 24, 1, .026f, 1, 0xffd989},
    [BreachScatter] = {"Scatter Lance", 6, 44, 1.10f, .58f, 13, 12, 7, .265f, 1, 0xffad74},
    [BreachArc] = {"Arc Driver", 5, 32, 1.18f, .72f, 62, 36, 1, 0, 3, 0xaaf4ff},
};
const BreachEnemySpec BreachEnemyTypes[BreachEnemyTypeCount] = {
    [BreachScout] = {"Skitter", .48f, .95f, 4.65f, 34, 9, 0, .19f, .60f, 0xcaff8f, 100,
                     BreachAttackContact, .29f, .47f},
    [BreachSentry] = {"Sentry", .73f, 1.65f, 2.35f, 66, 13, 8.5f, .49f, 1.45f, 0xff834a, 225,
                      BreachAttackPulse, 10.1f, 13},
    [BreachTitanKind] = {"Titan", 1.22f, 2.65f, 2.85f, 204, 28, 0, .58f, .95f, 0xff3769, 700,
                     BreachAttackContact, .66f, .96f},
    [BreachRollerKind] = {"Roller", .58f, 1.15f, 3.8f, 48, 12, 0, .36f, .8f, 0xd0a6ff, 150,
                          BreachAttackContact, .35f, .52f},
};
typedef struct { int enemies[BreachEnemyTypeCount], batch, activeCap; float delay; } WaveSpec;
static const WaveSpec Waves[BreachWaveCount] = {
    {{8, 0, 0, 0}, 1, 5, .78f}, {{9, 5, 0, 0}, 2, 7, 1.08f},
    {{8, 5, 2, 2}, 2, 8, .97f}, {{10, 7, 3, 3}, 2, 9, 1.10f},
};

static BreachPoint BreachPointMake(float x, float z) { return (BreachPoint){x, z}; }
static BreachPoint Add(BreachPoint a, BreachPoint b) { return BreachPointMake(a.x + b.x, a.z + b.z); }
static BreachPoint Sub(BreachPoint a, BreachPoint b) { return BreachPointMake(a.x - b.x, a.z - b.z); }
static BreachPoint Scale(BreachPoint p, float s) { return BreachPointMake(p.x * s, p.z * s); }
static float Dot(BreachPoint a, BreachPoint b) { return a.x * b.x + a.z * b.z; }
static float Length(BreachPoint p) { return hypotf(p.x, p.z); }
static float Distance(BreachPoint a, BreachPoint b) { return Length(Sub(a, b)); }
static float Clamp(float x, float lo, float hi) { return fminf(hi, fmaxf(lo, x)); }
static float finiteOr(float x, float fallback) { return isfinite(x) ? x : fallback; }
static BreachPoint PlayerAt(const BreachPlayer *p) { return BreachPointMake(p->x, p->z); }
static BreachPoint EnemyAt(const BreachEnemy *e) { return BreachPointMake(e->x, e->z); }

static float Random(BreachGame *g) {
    g->randomState = UINT32_C(1664525) * g->randomState + UINT32_C(1013904223);
    return (float)(g->randomState >> 8) * (1.0f / 16777216.0f);
}

static void Emit(BreachGame *g, BreachEvent event) {
    if (g->eventCount < BreachMaxEvents) g->events[g->eventCount++] = event;
}

static float RayBox(BreachPoint origin, BreachPoint direction, BreachObstacle box, float padding, float limit) {
    const BreachPoint half = BreachPointMake(box.w / 2 + padding, box.d / 2 + padding);
    const BreachPoint local = Sub(origin, BreachPointMake(box.x, box.z));
    float enter = 0, leave = limit;
    const float p[] = {local.x, local.z}, d[] = {direction.x, direction.z}, h[] = {half.x, half.z};
    for (int i = 0; i < 2; i++) {
        if (fabsf(d[i]) < Eps) {
            if (fabsf(p[i]) > h[i]) return INFINITY;
        } else {
            const float a = (-h[i] - p[i]) / d[i], b = (h[i] - p[i]) / d[i];
            enter = fmaxf(enter, fminf(a, b));
            leave = fminf(leave, fmaxf(a, b));
            if (enter > leave) return INFINITY;
        }
    }
    return enter;
}

static float RayCircle(BreachPoint origin, BreachPoint unit, BreachPoint center, float radius) {
    const BreachPoint delta = Sub(center, origin);
    const float projection = Dot(delta, unit);
    const float gap = radius * radius - (Dot(delta, delta) - projection * projection);
    if (gap < 0) return INFINITY;
    const float r = sqrtf(gap);
    return projection + r < 0 ? INFINITY : fmaxf(0, projection - r);
}

static float RayBoundary(BreachPoint origin, BreachPoint dir) {
    float x = fabsf(dir.x) < Eps ? INFINITY : (copysignf(BreachRouteHalfX, dir.x) - origin.x) / dir.x;
    float z = fabsf(dir.z) < Eps ? INFINITY : ((dir.z > 0 ? BreachRouteNearZ : BreachRouteFarZ) - origin.z) / dir.z;
    return fminf(x, z);
}

static float RayRoute(BreachPoint a, BreachPoint direction, float radius, float limit) {
    float hit = INFINITY;
    const float endZ = a.z + direction.z * limit;
    const float lo = fminf(a.z, endZ) - radius, hi = fmaxf(a.z, endZ) + radius;
    for (int i = 0; i < BreachObstacleCount; i++) {
        const BreachObstacle b = BreachObstacles[i];
        if (b.z + b.d / 2 < lo || b.z - b.d / 2 > hi) continue;
        hit = fminf(hit, RayBox(a, direction, b, radius, fminf(hit, limit)));
    }
    return hit;
}

static float WorldSweep(const BreachGame *g, BreachPoint a, BreachPoint b, float radius, BreachTraceKind kind) {
    if (g && g->world.sweep) {
        float hit = g->world.sweep(g->world.context, a, b, radius, kind);
        return isfinite(hit) ? Clamp(hit, 0, 1) : INFINITY;
    }
    return RayRoute(a, Sub(b, a), radius, 1);
}

static bool Blocked(const BreachGame *g, BreachPoint a, BreachPoint b, float radius, BreachTraceKind kind) {
    return isfinite(WorldSweep(g, a, b, radius, kind));
}

static bool InBounds(BreachPoint p, float radius) {
    const BreachCrossing bridge = BreachSpillwayCrossing;
    if (p.z < bridge.northZ && p.z > bridge.southZ && fabsf(p.x) > bridge.halfWidth - radius)
        return false;
    return fabsf(p.x) <= BreachRouteHalfX - radius &&
        p.z >= BreachRouteFarZ + radius && p.z <= BreachRouteNearZ - radius;
}

bool BreachRouteClear(const BreachGame *g, BreachPoint from, BreachPoint to, float padding) {
    if (g && g->world.sweep) return !Blocked(g, from, to, padding, BreachTraceMotion);
    return InBounds(from, padding) && InBounds(to, padding) && !Blocked(g, from, to, padding, BreachTraceMotion);
}

static bool FreeAt(const BreachGame *g, BreachPoint p, float radius) {
    return BreachRouteClear(g, p, p, radius);
}

static bool EnemyContact(const BreachGame *g, BreachPoint from, BreachPoint to) {
    if (!g) return false;
    for (int i = 0; i < g->enemyCount; i++) {
        const BreachEnemy *e = &g->enemies[i];
        if (e->hp <= 0) continue;
        const float gap = Distance(EnemyAt(e), to);
        if (gap < BreachEnemyTypes[e->type].radius + PlayerRadius && gap < Distance(EnemyAt(e), from))
            return true;
    }
    return false;
}

static bool MoveClear(const BreachGame *g, BreachPoint from, BreachPoint to, float radius) {
    if (BreachRouteClear(g, from, to, radius)) return true;
    // A trace starting inside solid can still escape to a free endpoint.
    return g->world.sweep && !FreeAt(g, from, radius) && FreeAt(g, to, radius);
}

static BreachPoint Move(const BreachGame *g, BreachPoint p, BreachPoint delta, float radius, bool contacts) {
    const float edgeX = BreachRouteHalfX - radius;
    BreachPoint next = BreachPointMake(g->world.sweep ? p.x + delta.x : Clamp(p.x + delta.x, -edgeX, edgeX), p.z);
    if (MoveClear(g, p, next, radius) && (!contacts || !EnemyContact(g, p, next))) p = next;
    next = BreachPointMake(p.x, g->world.sweep ? p.z + delta.z : Clamp(p.z + delta.z, BreachRouteFarZ + radius, BreachRouteNearZ - radius));
    if (MoveClear(g, p, next, radius) && (!contacts || !EnemyContact(g, p, next))) p = next;
    return p;
}

static void BuildNavigation(BreachGame *g) {
    for (int type = 0; type < BreachEnemyTypeCount; type++) {
        BreachNavigation *n = &g->navigation[type];
        n->radius = BreachEnemyTypes[type].radius;
        n->count = 0;
        if (g->world.corners) {
            BreachPoint candidates[BreachMaxCorners];
            int count = g->world.corners(g->world.context, n->radius, candidates, BreachMaxCorners);
            count = count < 0 ? 0 : count > BreachMaxCorners ? BreachMaxCorners : count;
            for (int i = 0; i < count; i++)
                if (FreeAt(g, candidates[i], n->radius)) n->corners[n->count++] = candidates[i];
        } else for (int i = 0; i < BreachObstacleCount; i++) {
            const BreachObstacle b = BreachObstacles[i];
            for (int sx = -1; sx <= 1; sx += 2) for (int sz = -1; sz <= 1; sz += 2) {
                const BreachPoint p = BreachPointMake(b.x + sx * (b.w / 2 + n->radius + .28f),
                                            b.z + sz * (b.d / 2 + n->radius + .28f));
                if (FreeAt(g, p, n->radius)) n->corners[n->count++] = p;
            }
        }
        for (int i = 0; i < n->count; i++) for (int j = 0; j < n->count; j++) {
            const BreachPoint a = n->corners[i], b = n->corners[j];
            n->distance[i][j] = i == j ? 0 : Blocked(g, a, b, n->radius, BreachTraceMotion) ? INFINITY : Distance(a, b);
        }
        for (int k = 0; k < n->count; k++) for (int i = 0; i < n->count; i++)
            for (int j = 0; j < n->count; j++)
                n->distance[i][j] = fminf(n->distance[i][j], n->distance[i][k] + n->distance[k][j]);
    }
}

// Occluded robots seek the cheapest visible route via a prop corner.
static BreachPoint Waypoint(const BreachGame *g, const BreachNavigation *n, BreachPoint start, BreachPoint goal) {
    if (!Blocked(g, start, goal, n->radius, BreachTraceMotion)) return goal;
    float goalDistance[BreachMaxCorners];
    for (int i = 0; i < n->count; i++) {
        BreachPoint c = n->corners[i];
        goalDistance[i] = Blocked(g, c, goal, n->radius, BreachTraceMotion) ? INFINITY : Distance(c, goal);
    }
    float best = INFINITY;
    BreachPoint result = goal;
    for (int i = 0; i < n->count; i++) {
        BreachPoint c = n->corners[i];
        const float approach = Distance(start, c);
        if (approach < .19f || Blocked(g, start, c, n->radius, BreachTraceMotion)) continue;
        for (int j = 0; j < n->count; j++) {
            const float cost = approach + n->distance[i][j] + goalDistance[j];
            if (cost < best) { best = cost; result = c; }
        }
    }
    return result;
}

BreachPoint BreachRouteWaypoint(const BreachGame *g, BreachPoint from, BreachPoint toward) {
    return Waypoint(g, &g->navigation[BreachScout], from, toward);
}

typedef struct { const BreachEnemy *enemy; float distance; } AimCandidate;

const BreachEnemy *BreachAimTarget(const BreachGame *g) {
    if (g->target.id) {
        for (int i = 0; i < g->enemyCount; ++i) {
            const BreachEnemy *enemy = &g->enemies[i];
            if (enemy->id == g->target.id && enemy->hp > 0) return enemy;
        }
    }
    return NULL;
}

static AimCandidate AimCandidateFor(const BreachGame *g, BreachInput input, const BreachEnemy *enemy, float range) {
    if (!enemy || enemy->hp <= 0) return (AimCandidate){0};
    const BreachPoint from = PlayerAt(&g->player), to = EnemyAt(enemy);
    const float distance = Distance(from, to);
    if (distance > range || (input.targetVisible && !input.targetVisible(input.targetContext, enemy)) ||
        Blocked(g, from, to, 0, BreachTraceWeapon)) return (AimCandidate){0};
    return (AimCandidate){enemy, distance};
}

static bool AimBefore(AimCandidate a, AimCandidate b) {
    return !b.enemy || a.distance < b.distance || (a.distance == b.distance && a.enemy->id < b.enemy->id);
}

static float UpgradedValue(float base, float gain, int tier) {
    return base * (1 + gain * tier);
}

static float WeaponRange(const BreachPlayer *player) {
    return UpgradedValue(BreachWeapons[player->weapon].range, RangeUpgrade.gain,
                         player->tuning[player->weapon].range);
}

static AimCandidate FindAimTarget(const BreachGame *g, BreachInput input, float range, AimCandidate after) {
    AimCandidate nearest = {0}, next = {0};
    for (int i = 0; i < g->enemyCount; ++i) {
        const AimCandidate candidate = AimCandidateFor(g, input, &g->enemies[i], range);
        if (!candidate.enemy) continue;
        if (AimBefore(candidate, nearest)) nearest = candidate;
        if (after.enemy && AimBefore(after, candidate) && AimBefore(candidate, next)) next = candidate;
    }
    return next.enemy ? next : nearest;
}

static const BreachEnemy *SelectAimTarget(BreachGame *g, BreachInput input) {
    const float range = WeaponRange(&g->player);
    AimCandidate current = {0};
    if (g->target.manual || input.nextTarget)
        current = AimCandidateFor(g, input, BreachAimTarget(g), range);
    const AimCandidate target = current.enemy && !input.nextTarget ? current :
                                FindAimTarget(g, input, range, current);
    g->target = (BreachTargetLock){
        .id = target.enemy ? target.enemy->id : 0,
        .manual = current.enemy && (g->target.manual || current.enemy != target.enemy),
    };
    return target.enemy;
}

static void SyncMagazine(BreachPlayer *p) {
    BreachMagazine m = p->magazines[p->weapon];
    p->ammo = m.ammo;
    p->reserve = m.reserve;
}

void BreachInit(BreachGame *g, uint32_t seed) {
    BreachInitWithWorld(g, seed, (BreachWorld){0});
}

void BreachInitWithWorld(BreachGame *g, uint32_t seed, BreachWorld world) {
    memset(g, 0, sizeof(*g));
    g->world = world;
    g->phase = BreachPlaying;
    g->wave = 1;
    g->waveState = BreachIncoming;
    g->waveTimer = 1.65f;
    g->randomState = seed;
    g->nextID = 1;
    const BreachPoint arrival=world.route ? world.route->arrival : BreachPointMake(BreachStartX,BreachStartZ);
    g->player=(BreachPlayer){.x=arrival.x,.z=arrival.z,.angle=world.route ? world.route->heading : Pi,
                             .hp=100,.maxHp=100,.weapon=BreachPulse};
    for (int i = 0; i < BreachWeaponCount; i++)
        g->player.magazines[i] = (BreachMagazine){BreachWeapons[i].capacity, BreachWeapons[i].startingReserve};
    SyncMagazine(&g->player);
    BuildNavigation(g);
}

static void BeginReload(BreachGame *g) {
    BreachPlayer *p = &g->player;
    const BreachWeaponSpec w = BreachWeapons[p->weapon];
    if (p->reload > 0 || p->ammo == w.capacity || p->reserve <= 0) return;
    p->reload = w.reloadTime;
    Emit(g, (BreachEvent){.type = BreachEventReload, .weapon = p->weapon});
}

static void FinishReload(BreachPlayer *p) {
    BreachMagazine *m = &p->magazines[p->weapon];
    const int space = BreachWeapons[p->weapon].capacity - m->ammo;
    const int rounds = space < m->reserve ? space : m->reserve;
    m->ammo += rounds;
    m->reserve -= rounds;
    SyncMagazine(p);
}

static bool SuppliesUseful(const BreachPlayer *player, BreachPickupKind kind) {
    if (kind == BreachRepair) return player->hp < player->maxHp;
    for (int i = 0; i < BreachWeaponCount; ++i)
        if (player->magazines[i].reserve < BreachWeapons[i].startingReserve) return true;
    return false;
}

static void ApplyPickup(BreachPlayer *p, BreachPickupKind type) {
    switch (type) {
        case BreachCoin:
            p->coins++;
            break;
        case BreachRepair:
            p->hp = fminf(p->maxHp, p->hp + 34);
            break;
        case BreachAmmo: {
            static const int resupply[BreachWeaponCount] = {38, 12, 9};
            for (int i = 0; i < BreachWeaponCount; ++i) {
                BreachMagazine *m = &p->magazines[i];
                const int cap = BreachWeapons[i].startingReserve;
                const int rounds = m->reserve + resupply[i];
                m->reserve = rounds < cap ? rounds : cap;
            }
            SyncMagazine(p);
            break;
        }
        case BreachPickupKindCount:
            break;
    }
}

static BreachUpgradeReadout UpgradeReadout(UpgradeSpec upgrade, float base, int tier) {
    const int next = tier < BreachUpgradeTierCount ? tier + 1 : tier;
    return (BreachUpgradeReadout){tier, UpgradedValue(base, upgrade.gain, tier),
                                      UpgradedValue(base, upgrade.gain, next)};
}

BreachShopReadout BreachShopReadoutMake(const BreachGame *g) {
    const BreachPlayer *player = &g->player;
    const BreachWeaponSpec weapon = BreachWeapons[player->weapon];
    const BreachWeaponTuning tuning = player->tuning[player->weapon];
    const bool canUpgradeRange = tuning.range < BreachUpgradeTierCount;
    const bool canUpgradeDamage = tuning.damage < BreachUpgradeTierCount;
    BreachShopReadout shop = {
        .coins = player->coins,
        .weapon = player->weapon,
        .range = UpgradeReadout(RangeUpgrade, weapon.range, tuning.range),
        .damage = UpgradeReadout(DamageUpgrade, weapon.damage, tuning.damage),
        .prices = {
            [BreachBuyAmmo] = 4,
            [BreachBuyRepair] = 6,
            [BreachBuyRange] = canUpgradeRange ? RangeUpgrade.prices[tuning.range] : 0,
            [BreachBuyDamage] = canUpgradeDamage ? DamageUpgrade.prices[tuning.damage] : 0,
        },
        .available = {
            [BreachBuyAmmo] = SuppliesUseful(player, BreachAmmo),
            [BreachBuyRepair] = SuppliesUseful(player, BreachRepair),
            [BreachBuyRange] = canUpgradeRange,
            [BreachBuyDamage] = canUpgradeDamage,
        },
    };
    for (int i = 0; i < BreachOfferCount; ++i) {
        shop.available[i] = shop.available[i] && g->phase == BreachPlaying && shop.coins >= shop.prices[i];
    }
    return shop;
}

bool BreachPurchase(BreachGame *g, BreachOffer offer) {
    if ((unsigned)offer >= BreachOfferCount) return false;
    const BreachShopReadout shop = BreachShopReadoutMake(g);
    if (!shop.available[offer]) return false;
    BreachPlayer *player = &g->player;
    BreachWeaponTuning *tuning = &player->tuning[player->weapon];
    player->coins -= shop.prices[offer];
    switch (offer) {
        case BreachBuyAmmo: ApplyPickup(player, BreachAmmo); break;
        case BreachBuyRepair: ApplyPickup(player, BreachRepair); break;
        case BreachBuyRange: ++tuning->range; break;
        case BreachBuyDamage: ++tuning->damage; break;
        case BreachOfferCount: break;
    }
    return true;
}

static void AddPickup(BreachGame *g, BreachPickupKind type, BreachPoint at) {
    if (g->pickupCount >= BreachMaxPickups) return;
    g->pickups[g->pickupCount++] = (BreachPickup){
        .id = g->nextID++, .type = type, .x = at.x, .z = at.z, .life = 37,
    };
}

static void DamageEnemy(BreachGame *g, BreachEnemy *e, float amount) {
    e->hp = fmaxf(0, e->hp - amount);
    Emit(g, (BreachEvent){.type = BreachEventHit, .id = e->id,
        .weapon = g->player.weapon, .enemyType = e->type, .x = e->x, .z = e->z, .damage = amount});
    if (e->hp > 0) return;
    g->score += BreachEnemyTypes[e->type].score;
    g->kills++;
    Emit(g, (BreachEvent){.type = BreachEventKill, .id = e->id, .enemyType = e->type, .x = e->x, .z = e->z});
    const BreachPoint at = EnemyAt(e);
    AddPickup(g, BreachCoin, at);
    if (e->repairCarrier) AddPickup(g, BreachRepair, at);
}

typedef struct { float distance; bool cover; } WeaponReach;

static BreachPoint AimDirection(float angle) {
    return BreachPointMake(sinf(angle), cosf(angle));
}

static WeaponReach TraceWeapon(const BreachGame *g, BreachPoint from, BreachPoint direction, float range) {
    const float boundary = g->world.sweep ? INFINITY : RayBoundary(from, direction);
    const float distance = fminf(range, boundary);
    const float fraction = WorldSweep(g, from, Add(from, Scale(direction, distance)), 0, BreachTraceWeapon);
    if (isfinite(fraction)) return (WeaponReach){distance * fraction, true};
    return (WeaponReach){distance, boundary <= range};
}

BreachPoint BreachAimGuide(const BreachGame *g, float distance) {
    const BreachPoint origin = PlayerAt(&g->player);
    const BreachPoint direction = AimDirection(g->player.angle);
    float reach = TraceWeapon(g, origin, direction, fminf(distance, WeaponRange(&g->player))).distance;
    for (int i = 0; i < g->enemyCount; ++i) {
        const BreachEnemy *enemy = &g->enemies[i];
        if (enemy->hp > 0)
            reach = fminf(reach, RayCircle(origin, direction, EnemyAt(enemy), BreachEnemyTypes[enemy->type].radius));
    }
    return Add(origin, Scale(direction, reach));
}

static void Fire(BreachGame *g) {
    BreachPlayer *p = &g->player;
    if (p->ammo <= 0) { BeginReload(g); return; }
    const BreachWeaponSpec w = BreachWeapons[p->weapon];
    const float range = WeaponRange(p);
    const float damage = UpgradedValue(w.damage, DamageUpgrade.gain, p->tuning[p->weapon].damage);
    const BreachPoint origin = PlayerAt(p);
    p->magazines[p->weapon].ammo--;
    SyncMagazine(p);
    p->cooldown = w.cadence;
    BreachEvent fired = {.type = BreachEventShot, .weapon = p->weapon,
        .x = p->x, .z = p->z, .segmentCount = w.pellets};
    for (int shot = 0; shot < w.pellets; shot++) {
        const float spread = w.pellets == 1 ? (Random(g) - .5f) * w.spread :
            ((float)shot / (float)(w.pellets - 1) - .5f) * 2 * w.spread;
        const BreachPoint dir = AimDirection(p->angle + spread);
        const WeaponReach reach = TraceWeapon(g, origin, dir, range);
        typedef struct { float t; int index; } Hit;
        Hit hits[BreachMaxEnemies];
        int hitCount = 0;
        for (int i = 0; i < g->enemyCount; i++) {
            const BreachEnemy *e = &g->enemies[i];
            if (e->hp <= 0) continue;
            const float t = RayCircle(origin, dir, EnemyAt(e), BreachEnemyTypes[e->type].radius);
            if (t > reach.distance) continue;
            int at = hitCount++;
            while (at > 0 && hits[at - 1].t > t) { hits[at] = hits[at - 1]; at--; }
            hits[at] = (Hit){t, i};
        }
        for (int i = 0; i < hitCount && i < w.pierce; i++)
            DamageEnemy(g, &g->enemies[hits[i].index], damage);
        const float far = hitCount >= w.pierce ? hits[w.pierce - 1].t : reach.distance;
        const BreachPoint end = Add(origin, Scale(dir, far));
        fired.segments[shot] = (BreachSegment){
            .x = origin.x, .z = origin.z, .endX = end.x, .endZ = end.z,
            .hit = hitCount > 0, .hitCover = hitCount < w.pierce && reach.cover,
        };
    }
    Emit(g, fired);
}

static void DamagePlayer(BreachGame *g, float damage, BreachPoint source) {
    BreachPlayer *p = &g->player;
    if (p->invulnerable > 0 || g->phase != BreachPlaying) return;
    p->hp = fmaxf(0, p->hp - damage);
    p->invulnerable = .43f;
    Emit(g, (BreachEvent){.type = BreachEventPlayerHit, .x = p->x, .z = p->z,
        .sourceX = source.x, .sourceZ = source.z, .damage = damage});
    if (p->hp <= 0) {
        g->phase = BreachLost;
        Emit(g, (BreachEvent){.type = BreachEventLost, .wave = g->wave});
    }
}

static void StepPlayer(BreachGame *g, BreachInput input) {
    const float dt = (float)Step;
    BreachPlayer *p = &g->player;
    p->invulnerable = fmaxf(0, p->invulnerable - dt);
    p->cooldown = fmaxf(0, p->cooldown - dt);
    if (p->reload > 0) {
        p->reload = fmaxf(0, p->reload - dt);
        if (p->reload <= Eps) { p->reload = 0; FinishReload(p); }
    }
    if (input.switchTo >= 0 && input.switchTo < BreachWeaponCount && input.switchTo != (int)p->weapon) {
        p->weapon = (BreachWeapon)input.switchTo;
        p->reload = 0;
        SyncMagazine(p);
        Emit(g, (BreachEvent){.type = BreachEventSwitch, .weapon = p->weapon});
    }
    const BreachPoint direction = BreachPointMake(Clamp(finiteOr(input.dx, 0), -1, 1),
                                       Clamp(finiteOr(input.dz, 0), -1, 1));
    const BreachPoint before = PlayerAt(p);
    const BreachPoint after = Move(g, before, Scale(direction, dt * PlayerSpeed / fmaxf(1, Length(direction))),
                                   PlayerRadius, true);
    const BreachPoint travel = Sub(after, before);
    p->x = after.x; p->z = after.z;
    p->moving = Length(travel) > Eps;
    if (input.aim == BreachAimAutomatic) {
        const BreachEnemy *target = SelectAimTarget(g, input);
        input.aim = target ? BreachAimPoint : BreachAimNone;
        if (target) { input.aimX = target->x; input.aimZ = target->z; }
    } else g->target = (BreachTargetLock){0};
    if (input.aim == BreachAimNone) {
        if (p->moving) p->angle = atan2f(travel.x, travel.z);
    } else if (isfinite(input.aimX) && isfinite(input.aimZ)) {
        BreachPoint aim = BreachPointMake(input.aimX, input.aimZ);
        if (input.aim == BreachAimPoint) aim = Sub(aim, after);
        if (Length(aim) > .06f) p->angle = atan2f(aim.x, aim.z);
    }
    if (input.reload) BeginReload(g);
    if (input.fire && p->cooldown <= Eps && p->reload <= 0) Fire(g);
}

static bool SpawnEnemy(BreachGame *g, BreachSpawn spawn) {
    if (g->enemyCount >= BreachMaxEnemies) return false;
    const BreachEnemyKind type = spawn.type;
    const BreachPoint p = PlayerAt(&g->player);
    const BreachEnemySpec spec = BreachEnemyTypes[type];
    const BreachPoint *spawns=g->world.route ? g->world.route->sectors[g->sector].spawns :
                                             BreachSectors[g->sector].spawns;
    int safe[BreachSectorSpawnCount], safeCount = 0;
    for (int i = 0; i < BreachSectorSpawnCount; i++) {
        const BreachPoint at = spawns[i];
        if (Distance(at, p) < 6.5f || !FreeAt(g, at, spec.radius)) continue;
        bool occupied = false;
        for (int j = 0; j < g->enemyCount; j++) {
            const BreachEnemy *e = &g->enemies[j];
            if (Distance(at, EnemyAt(e)) <= spec.radius + BreachEnemyTypes[e->type].radius + .38f) {
                occupied = true; break;
            }
        }
        if (!occupied) safe[safeCount++] = i;
    }
    if (!safeCount) return false;
    const BreachPoint gate = spawns[safe[(int)(Random(g) * safeCount)]];
    const BreachPoint aim = Sub(p, gate);
    const BreachEnemy e = {.id = g->nextID++, .type = type, .x = gate.x, .z = gate.z,
        .hp = spec.hp, .maxHp = spec.hp, .angle = atan2f(aim.x, aim.z), .cooldown = .78f,
        .repairCarrier = spawn.repairCarrier};
    g->enemies[g->enemyCount++] = e;
    Emit(g, (BreachEvent){.type = BreachEventSpawn, .id = e.id, .enemyType = type, .x = e.x, .z = e.z});
    return true;
}

static void ReleaseAttack(BreachGame *g, const BreachEnemy *e, const BreachEnemySpec *spec) {
    const BreachPoint p = PlayerAt(&g->player), at = EnemyAt(e);
    const float d = Distance(p, at);
    if (spec->attack == BreachAttackPulse) {
        if (d > spec->releaseRange || Blocked(g, at, p, 0, BreachTraceWeapon) || g->projectileCount >= BreachMaxProjectiles) return;
        const BreachPoint v = Scale(Sub(p, at), 8.8f / fmaxf(.1f, d));
        g->projectiles[g->projectileCount++] = (BreachProjectile){.id = g->nextID++,
            .x = e->x, .z = e->z, .vx = v.x, .vz = v.z, .radius = .23f, .life = 2.15f, .damage = spec->damage};
        Emit(g, (BreachEvent){.type = BreachEventEnemyShot, .id = e->id, .enemyType = e->type,
            .x = e->x, .z = e->z, .vx = v.x, .vz = v.z});
    } else if (d < spec->radius + PlayerRadius + spec->releaseRange && !Blocked(g, at, p, 0, BreachTraceWeapon)) {
        DamagePlayer(g, spec->damage, at);
    }
}

static void StepEnemy(BreachGame *g, BreachEnemy *e) {
    const float dt = (float)Step;
    const BreachEnemySpec *spec = &BreachEnemyTypes[e->type];
    const BreachPoint p = PlayerAt(&g->player), at = EnemyAt(e);
    const BreachPoint toward = Sub(p, at);
    const float d = Length(toward);
    const bool seeing = d < 14 && !Blocked(g, at, p, 0, BreachTraceWeapon);
    e->angle = atan2f(toward.x, toward.z);
    e->moving = false;
    e->cooldown = fmaxf(0, e->cooldown - dt);
    if (e->windup > 0) {
        e->windup = fmaxf(0, e->windup - dt);
        if (e->windup <= Eps) {
            e->windup = 0;
            e->cooldown = spec->recovery;
            ReleaseAttack(g, e, spec);
        }
        return;
    }
    const float engage = spec->attack == BreachAttackPulse ? spec->engageRange :
        spec->radius + PlayerRadius + spec->engageRange;
    if (e->cooldown <= Eps && seeing && d <= engage) {
        e->windup = spec->windup;
        Emit(g, (BreachEvent){.type = BreachEventWindup, .id = e->id, .enemyType = e->type, .x = e->x, .z = e->z});
        return;
    }
    const BreachPoint target = Waypoint(g, &g->navigation[e->type], at, p);
    BreachPoint move = Sub(target, at);
    const float targetLength = Length(move);
    if ((seeing && spec->attack == BreachAttackPulse && d < spec->holdDistance) ||
        (target.x == p.x && target.z == p.z && d < spec->radius + PlayerRadius + .08f))
        move = Scale(move, seeing && spec->attack == BreachAttackPulse && d < 5.5f ? -.5f : 0);
    move = Scale(move, 1 / fmaxf(.18f, targetLength));
    for (int i = 0; i < g->enemyCount; i++) {
        const BreachEnemy *other = &g->enemies[i];
        if (other == e || other->hp <= 0) continue;
        const float separation = spec->radius + BreachEnemyTypes[other->type].radius + .14f;
        const BreachPoint away = Sub(at, EnemyAt(other));
        const float gap = Length(away);
        if (gap < separation && gap > Eps)
            move = Add(move, Scale(away, (separation - gap) / (separation * gap) * .92f));
    }
    if (d < spec->radius + PlayerRadius && d > Eps) move = Add(move, Scale(toward, -1.2f / d));
    const BreachPoint after = Move(g, at, Scale(move, spec->speed * dt / fmaxf(1, Length(move))), spec->radius, false);
    e->x = after.x; e->z = after.z;
    e->moving = Distance(at, after) > Eps;
}

static void StepProjectiles(BreachGame *g) {
    int kept = 0;
    const BreachPoint p = PlayerAt(&g->player);
    for (int i = 0; i < g->projectileCount; i++) {
        BreachProjectile b = g->projectiles[i];
        b.life -= (float)Step;
        const BreachPoint from = BreachPointMake(b.x, b.z), v = BreachPointMake(b.vx, b.vz);
        const float speed = Length(v);
        if (b.life <= 0 || speed < Eps) continue;
        const BreachPoint dir = Scale(v, 1 / speed);
        const float travel = speed * (float)Step;
        const float playerHit = RayCircle(from, dir, p, PlayerRadius + b.radius);
        float fraction = WorldSweep(g, from, Add(from, Scale(dir, travel)), b.radius, BreachTraceWeapon);
        float blocker = isfinite(fraction) ? fraction * travel : INFINITY;
        if (!g->world.sweep) blocker = fminf(blocker, RayBoundary(from, dir));
        const float contact = fminf(playerHit, blocker);
        if (contact <= travel) {
            if (playerHit < blocker) DamagePlayer(g, b.damage, from);
            const BreachPoint impact = Add(from, Scale(dir, contact));
            Emit(g, (BreachEvent){.type = BreachEventBoltImpact, .x = impact.x, .z = impact.z});
            continue;
        }
        const BreachPoint to = Add(from, Scale(dir, travel));
        b.x = to.x; b.z = to.z;
        g->projectiles[kept++] = b;
    }
    g->projectileCount = kept;
}

static void StepPickups(BreachGame *g) {
    BreachPlayer *p = &g->player;
    int kept = 0;
    for (int i = 0; i < g->pickupCount; i++) {
        BreachPickup item = g->pickups[i];
        item.life -= (float)Step;
        if (item.life <= 0) continue;
        const BreachPoint at = BreachPointMake(item.x, item.z);
        if (Distance(at, PlayerAt(p)) > 1.06f || Blocked(g, at, PlayerAt(p), 0, BreachTraceWeapon) ||
            (item.type == BreachRepair && p->hp >= p->maxHp)) {
            g->pickups[kept++] = item;
            continue;
        }
        ApplyPickup(p, item.type);
        Emit(g, (BreachEvent){.type = BreachEventPickup, .id = item.id, .pickupType = item.type, .x = item.x, .z = item.z});
    }
    g->pickupCount = kept;
}

static void StartWave(BreachGame *g) {
    const WaveSpec spec = Waves[g->wave - 1];
    g->spawnCount = g->spawnIndex = 0;
    for (int type = 0; type < BreachEnemyTypeCount; type++)
        for (int n = 0; n < spec.enemies[type]; n++)
            g->spawnQueue[g->spawnCount++] = (BreachSpawn){.type = (BreachEnemyKind)type};
    for (int i = g->spawnCount - 1; i > 0; i--) {
        const int j = (int)(Random(g) * (i + 1));
        const BreachSpawn tmp = g->spawnQueue[i];
        g->spawnQueue[i] = g->spawnQueue[j]; g->spawnQueue[j] = tmp;
    }
    for (int i = 0; i < g->spawnCount; i++) if (g->spawnQueue[i].type == BreachScout) {
        g->spawnQueue[i] = g->spawnQueue[0]; g->spawnQueue[0] = (BreachSpawn){.type = BreachScout}; break;
    }
    // Hide one repair Skitter among the reinforcements without changing the patrol's mix.
    for (int i = 0; i < g->spawnCount; ++i) {
        const int slot = (g->spawnCount / 2 + i) % g->spawnCount;
        if (g->spawnQueue[slot].type != BreachScout) continue;
        g->spawnQueue[slot].repairCarrier = true;
        break;
    }
    g->spawnTimer = 0;
    g->waveState = BreachActive;
    Emit(g, (BreachEvent){.type = BreachEventWave, .wave = g->wave});
}

static bool GatePassed(const BreachGame *g, BreachPoint before) {
    if (!g->world.route) return g->player.z<=BreachSectors[g->sector].exitZ-PlayerRadius;
    const BreachRouteSector s=g->world.route->sectors[g->sector];
    const BreachPoint a=Sub(before,s.gate), b=Sub(PlayerAt(&g->player),s.gate);
    const float from=Dot(a,s.forward), to=Dot(b,s.forward);
    if (from>=PlayerRadius || to<PlayerRadius) return false;
    const float along=(PlayerRadius-from)/(to-from);
    const BreachPoint crossing=Add(a,Scale(Sub(b,a),along));
    const BreachPoint across={s.forward.z,-s.forward.x};
    return fabsf(Dot(crossing,across))<=s.halfWidth;
}

static void StepWave(BreachGame *g, BreachPoint before) {
    if (GatePassed(g,before)) {
        if (g->sector == BreachSectorCount - 1) {
            g->phase = BreachWon;
            Emit(g, (BreachEvent){.type = BreachEventWon, .wave = g->wave});
            return;
        }
        g->sector++;
        g->wave = g->sector + 1;
        g->waveState = BreachIncoming;
        g->waveTimer = 1.22f;
        return;
    }
    if (g->waveState == BreachClear) return;
    if (g->waveState == BreachIncoming) {
        g->waveTimer = fmaxf(0, g->waveTimer - (float)Step);
        if (g->waveTimer <= Eps) StartWave(g);
        return;
    }
    g->spawnTimer -= (float)Step;
    if (g->spawnIndex < g->spawnCount && g->spawnTimer <= Eps) {
        const WaveSpec spec = Waves[g->sector];
        bool spawned = false;
        // The close camera gives less reaction time than the old arena.
        // Keep reinforcements coming without filling the whole screen.
        for (int i = 0; i < spec.batch && g->spawnIndex < g->spawnCount &&
                        g->enemyCount < spec.activeCap; i++) {
            if (!SpawnEnemy(g, g->spawnQueue[g->spawnIndex])) break;
            g->spawnIndex++;
            spawned = true;
        }
        g->spawnTimer = spawned ? spec.delay : .15f;
    }
    if (g->enemyCount || g->spawnIndex < g->spawnCount) return;
    g->projectileCount = 0;
    g->score += g->wave * 350;
    g->waveState = BreachClear;
    Emit(g, (BreachEvent){.type = BreachEventClear, .wave = g->wave});
    AddPickup(g, BreachAmmo, PlayerAt(&g->player));
}

void BreachUpdate(BreachGame *g, BreachInput input, float dt) {
    g->eventCount = 0;
    if (g->phase != BreachPlaying) return;
    g->nextTargetPending |= input.nextTarget;
    g->firePending |= input.fire;
    g->accumulator += Clamp(finiteOr(dt, 0), 0, .15f);
    const bool fireHeld = input.fire;
    while (g->accumulator + Eps >= Step && g->phase == BreachPlaying) {
        g->accumulator = fmax(0, g->accumulator - Step);
        g->elapsed += (float)Step;
        input.nextTarget = g->nextTargetPending;
        input.fire = fireHeld || g->firePending;
        g->nextTargetPending = g->firePending = false;
        BreachPoint before=PlayerAt(&g->player);
        StepPlayer(g, input);
        int kept = 0;
        for (int i = 0; i < g->enemyCount; i++)
            if (g->enemies[i].hp > 0) g->enemies[kept++] = g->enemies[i];
        g->enemyCount = kept;
        for (int i = 0; i < g->enemyCount && g->phase == BreachPlaying; i++) StepEnemy(g, &g->enemies[i]);
        if (g->phase != BreachPlaying) break;
        StepProjectiles(g);
        if (g->phase != BreachPlaying) break;
        StepPickups(g);
        StepWave(g,before);
    }
}
