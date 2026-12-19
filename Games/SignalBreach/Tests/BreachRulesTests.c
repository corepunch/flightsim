#include "BreachRules.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

static void Tick(BreachGame *g, BreachInput input, int frames) {
    for (int i = 0; i < frames; i++) BreachUpdate(g, input, 1.0f / 60);
}

static BreachInput Aim(float x, float z) {
    return (BreachInput){.switchTo = -1, .aim = BreachAimPoint, .aimX = x, .aimZ = z, .fire = true};
}

static BreachEnemy *Spawn(BreachGame *g, BreachEnemyKind type, float x, float z) {
    const BreachEnemySpec s = BreachEnemyTypes[type];
    BreachEnemy *e = &g->enemies[g->enemyCount++];
    *e = (BreachEnemy){.id = g->nextID++, .type = type, .x = x, .z = z, .hp = s.hp, .maxHp = s.hp, .cooldown = 5};
    return e;
}

static const BreachEvent *Find(const BreachGame *g, BreachEventKind type) {
    for (int i = 0; i < g->eventCount; i++) if (g->events[i].type == type) return &g->events[i];
    return 0;
}

typedef struct { int motion, weapon; } TestWorld;
static float TestSweep(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind) {
    TestWorld *world = context;
    if (kind == BreachTraceMotion) world->motion++; else world->weapon++;
    (void)radius;
    if (kind == BreachTraceWeapon && from.x < 1 && to.x >= 1)
        return (1 - from.x) / (to.x - from.x);
    if (kind == BreachTraceMotion && to.x >= 1) return 0;
    return INFINITY;
}
static int NoCorners(void *context, float radius, BreachPoint *points, int capacity) {
    (void)context; (void)radius; (void)points; (void)capacity;
    return 0;
}
static void InjectedWorld(void) {
    TestWorld world = {0};
    BreachGame g;
    BreachInitWithWorld(&g, 1, (BreachWorld){.context=&world,.sweep=TestSweep,.corners=NoCorners});
    g.waveTimer = 999;
    g.player.x = 0; g.player.z = 10;
    assert(BreachRouteClear(&g, (BreachPoint){0, 10}, (BreachPoint){.5f, 10}, .48f));
    assert(!BreachRouteClear(&g, (BreachPoint){0, 10}, (BreachPoint){2, 10}, .48f));
    BreachEnemy *enemy = Spawn(&g, BreachScout, 3, 10);
    Tick(&g, Aim(3, 10), 1);
    assert(enemy->hp == enemy->maxHp && world.weapon > 0);
    const BreachEvent *shot = Find(&g, BreachEventShot);
    assert(shot && shot->segments[0].hitCover && fabsf(shot->segments[0].endX - 1) < .001f);
    const BreachPoint guide = BreachAimGuide(&g, 4);
    assert(fabsf(guide.x - 1) < .001f && fabsf(guide.z - 10) < .001f);
    BreachInput move = BreachInputMake(); move.dx = 1;
    Tick(&g, move, 60);
    assert(g.player.x < 1 && world.motion > 0);
    g.player.x = 1.01f; move.dx = -1;
    Tick(&g, move, 2);
    assert(g.player.x < 1);
}

static float NoContact(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind) {
    (void)context; (void)from; (void)to; (void)radius; (void)kind;
    return INFINITY;
}

static void DirectedRoute(void) {
    BreachGame g;
    const BreachRoute route={.arrival={4,16},.heading=3.14f,.sectors={
        {.gate={4,14},.forward={0,-1},.halfWidth=2,.spawns={{4,6},{2,6},{6,6}}},
        {.gate={32,12},.forward={0,1},.halfWidth=2,.spawns={{32,1},{30,1},{34,1}}},
        {.gate={32,20},.forward={0,1},.halfWidth=2,.spawns={{32,27},{30,27},{34,27}}},
        {.gate={57,12},.forward={0,-1},.halfWidth=2,.spawns={{57,1},{55,1},{59,1}}},
    }};
    BreachInitWithWorld(&g,1,(BreachWorld){.sweep=NoContact,.corners=NoCorners,.route=&route});
    assert(g.player.x==4 && g.player.z==16);
    BreachInput move=BreachInputMake(); move.dz=-1;
    g.waveTimer=999;
    Tick(&g,move,40);
    assert(g.sector==1);
    // Crossing the middle plane from the wrong direction or out of its span
    // must not advance, even when the point is beyond the old z-only exit.
    g.player.x=32; g.player.z=13;
    g.waveTimer=999;
    Tick(&g,move,12);
    assert(g.sector==1);
    g.player.x=36; g.player.z=11; move.dz=1;
    Tick(&g,move,20);
    assert(g.sector==1);
    g.player.x=32; g.player.z=11;
    Tick(&g,move,20);
    assert(g.sector==2);
    g.player.z=19;
    Tick(&g,move,20);
    assert(g.sector==3);
    g.player.x=57; g.player.z=13; move.dz=-1;
    Tick(&g,move,20);
    assert(g.phase==BreachWon);
}

static bool TargetInView(void *context, const BreachEnemy *enemy) {
    return enemy->z < *(const float *)context;
}

static void AutomaticAim(void) {
    TestWorld world = {0};
    BreachGame g;
    BreachInitWithWorld(&g, 1, (BreachWorld){.context=&world,.sweep=TestSweep,.corners=NoCorners});
    g.waveTimer = 999;
    Spawn(&g, BreachScout, 0, 12);   // Behind the camera's view boundary.
    Spawn(&g, BreachScout, 2, 10);   // Closer, but behind the wall at x = 1.
    const uint32_t first = Spawn(&g, BreachScout, 0, 7)->id;
    const uint32_t second = Spawn(&g, BreachScout, -5, 10)->id;
    const uint32_t third = Spawn(&g, BreachScout, 0, 2)->id;
    Spawn(&g, BreachScout, 0, -30);  // Beyond the carbine's reach.
    float viewEdge = 11;
    BreachInput input = BreachInputMake();
    input.aim = BreachAimAutomatic;
    input.targetVisible = TargetInView;
    input.targetContext = &viewEdge;
    Tick(&g, input, 1);
    assert(g.target.id == first && !Find(&g, BreachEventShot));
    assert(fabsf(g.player.angle) > 3);

    input.nextTarget = true;
    BreachUpdate(&g, input, .001f);
    assert(g.target.id == first);
    input.nextTarget = false;
    BreachUpdate(&g, input, 1.0f / 30);
    assert(g.target.id == second && g.target.manual);
    Tick(&g, input, 1);
    assert(g.target.id == second && !Find(&g, BreachEventShot));

    input.nextTarget = true;
    Tick(&g, input, 1);
    assert(g.target.id == third);
    Tick(&g, input, 1);
    assert(g.target.id == first);
    input.nextTarget = false;

    for (int i = 0; i < g.enemyCount; ++i)
        if (g.enemies[i].id == first) g.enemies[i].hp = 1;
    input.fire = true;
    BreachUpdate(&g, input, .001f);
    input.fire = false;
    Tick(&g, input, 1);
    const BreachEvent *kill = Find(&g, BreachEventKill);
    assert(kill && kill->id == first && Find(&g, BreachEventShot));
    assert(g.target.id == second && !g.target.manual);

    viewEdge = 5;
    Tick(&g, input, 1);
    assert(g.target.id == third);
    viewEdge = 0;
    input.dx = -1;
    Tick(&g, input, 1);
    assert(!BreachAimTarget(&g) && fabsf(g.player.angle + 1.5708f) < .001f);
}

static void LootAndShop(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed);
    g.waveTimer = 999;
    BreachEnemy *regular = Spawn(&g, BreachScout, 0, 7);
    regular->hp = 1;
    Tick(&g, Aim(0, 7), 1);
    assert(g.pickupCount == 1 && g.pickups[0].type == BreachCoin && g.player.coins == 0);
    g.player.z = 7;
    Tick(&g, BreachInputMake(), 10);
    assert(g.pickupCount == 0 && g.player.coins == 1);

    BreachEnemy *carrier = Spawn(&g, BreachScout, 0, 4);
    carrier->hp = 1;
    carrier->repairCarrier = true;
    Tick(&g, Aim(0, 4), 1);
    assert(g.pickupCount == 2 && g.pickups[0].type == BreachCoin && g.pickups[1].type == BreachRepair);
    g.player.z = 4;
    Tick(&g, BreachInputMake(), 1);
    assert(g.player.coins == 2 && g.pickupCount == 1 && g.pickups[0].type == BreachRepair);
    g.player.hp = 60;
    Tick(&g, BreachInputMake(), 1);
    assert(g.player.hp == 94 && g.pickupCount == 0);

    assert(!BreachPurchase(&g, BreachBuyRepair) && g.player.hp == 94 && g.player.coins == 2);
    const BreachShopReadout shop = BreachShopReadoutMake(&g);
    g.player.coins = shop.prices[BreachBuyAmmo] + shop.prices[BreachBuyRepair];
    assert(!BreachPurchase(&g, BreachBuyAmmo));
    g.player.magazines[BreachPulse].reserve = 10;
    assert(BreachPurchase(&g, BreachBuyAmmo) && g.player.reserve > 10 &&
           g.player.coins == shop.prices[BreachBuyRepair]);
    assert(BreachPurchase(&g, BreachBuyRepair) && g.player.hp == g.player.maxHp && g.player.coins == 0);
    assert(!BreachPurchase(&g, BreachOfferCount));

    g.waveState = BreachActive;
    BreachUpdate(&g, BreachInputMake(), 1.0f / 120);
    assert(Find(&g, BreachEventClear) && g.pickupCount == 1 && g.pickups[0].type == BreachAmmo);
}

static void WeaponUpgrades(void) {
    TestWorld world = {0};
    BreachGame g;
    BreachInitWithWorld(&g, BreachDefaultSeed, (BreachWorld){.context=&world,.sweep=TestSweep,.corners=NoCorners});
    g.waveTimer = 999;
    const BreachWeaponSpec pulse = BreachWeapons[BreachPulse];
    BreachEnemy *enemy = Spawn(&g, BreachSentry, 0, g.player.z - pulse.range - 3);
    const uint32_t target = enemy->id;
    const float hp = enemy->hp;
    BreachInput input = BreachInputMake();
    input.aim = BreachAimAutomatic;
    input.fire = true;
    Tick(&g, input, 1);
    const BreachEvent *shot = Find(&g, BreachEventShot);
    assert(shot && !shot->segments[0].hit && !BreachAimTarget(&g) && enemy->hp == hp);

    const BreachShopReadout base = BreachShopReadoutMake(&g);
    g.player.coins = base.prices[BreachBuyRange] - 1;
    assert(!BreachPurchase(&g, BreachBuyRange) && g.player.coins == base.prices[BreachBuyRange] - 1);
    g.player.coins = 40;
    assert(BreachPurchase(&g, BreachBuyRange) && BreachPurchase(&g, BreachBuyDamage));
    const BreachShopReadout improved = BreachShopReadoutMake(&g);
    assert(g.player.coins == 40 - base.prices[BreachBuyRange] - base.prices[BreachBuyDamage]);
    assert(improved.range.tier == 1 && improved.damage.tier == 1);
    assert(improved.range.current == base.range.next && improved.damage.current == base.damage.next);

    input.fire = false;
    Tick(&g, input, 9);
    assert(g.target.id == target);
    input.fire = true;
    Tick(&g, input, 1);
    const BreachEvent *hit = Find(&g, BreachEventHit);
    assert(hit && hit->id == target && fabsf(hit->damage - pulse.damage * 1.2f) < .001f);
    assert(fabsf(enemy->hp - (hp - hit->damage)) < .001f);

    assert(BreachPurchase(&g, BreachBuyRange) && BreachPurchase(&g, BreachBuyDamage));
    const BreachShopReadout topped = BreachShopReadoutMake(&g);
    assert(!topped.available[BreachBuyRange] && !topped.available[BreachBuyDamage]);
    assert(!BreachPurchase(&g, BreachBuyRange) && !BreachPurchase(&g, BreachBuyDamage));
    assert(g.player.coins == topped.coins);

    input.fire = false;
    input.switchTo = BreachArc;
    Tick(&g, input, 1);
    const BreachShopReadout arc = BreachShopReadoutMake(&g);
    assert(arc.weapon == BreachArc && arc.range.current == BreachWeapons[BreachArc].range &&
           arc.damage.current == BreachWeapons[BreachArc].damage);
    input.switchTo = BreachPulse;
    Tick(&g, input, 1);
    assert(BreachShopReadoutMake(&g).range.current == topped.range.current);
    BreachInit(&g, BreachDefaultSeed);
    const BreachShopReadout redeployed = BreachShopReadoutMake(&g);
    assert(redeployed.range.current == pulse.range && redeployed.damage.current == pulse.damage);
}

static void FramePacing(void) {
    BreachGame a, b;
    BreachInit(&a, 101); BreachInit(&b, 101);
    BreachInput input = Aim(6, -2);
    input.dx = .4f; input.dz = -.75f;
    for (int i = 0; i < 600; i++) BreachUpdate(&a, input, 1.0f / 120);
    for (int i = 0; i < 150; i++) BreachUpdate(&b, input, 1.0f / 30);
    assert(a.player.x == b.player.x && a.player.z == b.player.z);
    assert(a.enemyCount == b.enemyCount && a.kills == b.kills && a.score == b.score);
    assert(a.randomState == b.randomState && a.elapsed == b.elapsed);
}

static void AimAndSolidCover(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed);
    g.waveTimer = 999;
    BreachInput in = Aim(6, -8);
    in.fire = false; in.dx = 1;
    Tick(&g, in, 25);
    assert(g.player.x > 2.98f && g.player.angle > 2.8f);
    Tick(&g, in, 360);
    assert(g.player.x <= BreachRouteHalfX - .47f);
    const BreachObstacle b = BreachObstacles[1];
    g.player.x = b.x - 4; g.player.z = b.z;
    in = Aim(b.x + 8, b.z); in.dx = 1;
    BreachEnemy *e = Spawn(&g, BreachSentry, b.x + 5, b.z);
    const int initialHP = (int)e->hp;
    g.projectiles[g.projectileCount++] = (BreachProjectile){
        .id = g.nextID++, .x = e->x, .z = e->z, .vx = -12, .radius = .23f, .life = 3, .damage = 40,
    };
    bool boltImpact = false;
    for (int i = 0; i < 20; i++) {
        Tick(&g, in, 1);
        const BreachEvent *impact = Find(&g, BreachEventBoltImpact);
        if (impact) {
            assert(fabsf(impact->x - (b.x + b.w / 2 + .23f)) < .001f);
            boltImpact = true;
        }
    }
    assert(g.player.x < b.x - b.w / 2 - .47f);
    assert(boltImpact && g.player.hp == g.player.maxHp && g.projectileCount == 0);
    assert(g.enemies[0].hp == initialHP);
}

static void DirectionalAimWhileMoving(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed);
    g.waveTimer = 999;
    BreachInput input = BreachInputMake();
    input.aim = BreachAimDirection;
    input.aimX = -1;
    input.dz = -1;
    input.fire = true;
    Tick(&g, input, 10);
    assert(g.player.z < BreachStartZ);
    const BreachPoint guide = BreachAimGuide(&g, 4);
    assert(guide.x < g.player.x && fabsf(guide.z - g.player.z) < .001f);
    Tick(&g, BreachInputMake(), 1);
    assert(fabsf(BreachAimGuide(&g, 4).z - guide.z) < .001f);

    input = BreachInputMake();
    input.dz = -1;
    Tick(&g, input, 1);
    const BreachPoint movingGuide = BreachAimGuide(&g, 4);
    assert(movingGuide.z < g.player.z && fabsf(movingGuide.x - g.player.x) < .001f);
    Tick(&g, BreachInputMake(), 1);
    assert(fabsf(BreachAimGuide(&g, 4).z - movingGuide.z) < .001f);
}

static void WeaponsAndResources(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed); g.waveTimer = 999;
    g.player.z = 5;
    Spawn(&g, BreachTitanKind, 0, 1); Spawn(&g, BreachTitanKind, 0, -2);
    const BreachPoint guide = BreachAimGuide(&g, 4);
    assert(fabsf(guide.z - (1 + BreachEnemyTypes[BreachTitanKind].radius)) < .001f);
    BreachInput in = Aim(0, -20);
    Tick(&g, in, 1);
    assert(g.player.ammo == BreachWeapons[BreachPulse].capacity - 1);
    assert(g.enemies[0].hp == 186 && g.enemies[1].hp == 204);
    Tick(&g, BreachInputMake(), 9);
    in.switchTo = BreachScatter;
    Tick(&g, in, 1);
    assert(Find(&g, BreachEventShot)->segmentCount == 7);
    Tick(&g, BreachInputMake(), 40);
    in.switchTo = BreachArc;
    Tick(&g, in, 1);
    assert(Find(&g, BreachEventShot)->weapon == BreachArc);
    assert(g.enemies[1].hp < 204);
    in = BreachInputMake(); in.switchTo = BreachPulse; in.reload = true;
    Tick(&g, in, 60);
    assert(g.player.ammo == BreachWeapons[BreachPulse].capacity);
    assert(g.player.reserve == BreachWeapons[BreachPulse].startingReserve - 1);
    g.player.hp = 50;
    g.pickups[g.pickupCount++] = (BreachPickup){.type = BreachRepair, .x = g.player.x, .z = g.player.z, .life = 5};
    Tick(&g, BreachInputMake(), 1);
    assert(g.player.hp == 84 && Find(&g, BreachEventPickup));
}

static void HostileBehavior(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed); g.waveTimer = 999;
    const BreachObstacle b = BreachObstacles[1];
    g.player.x = b.x - 4; g.player.z = b.z;
    Spawn(&g, BreachScout, b.x + 4, b.z);
    Tick(&g, BreachInputMake(), 240);
    const BreachEnemy *e = &g.enemies[0];
    assert(e->x < b.x - b.w / 2 - .25f && hypotf(e->x - g.player.x, e->z - g.player.z) <= 1.6f);
    BreachInit(&g, BreachDefaultSeed); g.waveTimer = 999; g.player.z = 6; g.player.hp = 10;
    Spawn(&g, BreachSentry, 0, -2)->cooldown = 0;
    bool telegraph = false, bolt = false, damage = false;
    for (int i = 0; i < 132; i++) {
        Tick(&g, BreachInputMake(), 1);
        telegraph |= Find(&g, BreachEventWindup) != 0;
        bolt |= Find(&g, BreachEventEnemyShot) != 0;
        damage |= Find(&g, BreachEventPlayerHit) != 0;
    }
    assert(telegraph && bolt && damage && g.phase == BreachLost && g.player.hp == 0);
    const float clock = g.elapsed;
    Tick(&g, BreachInputMake(), 10);
    assert(clock == g.elapsed && g.eventCount == 0);
}

static float Dist(float ax, float az, float bx, float bz) {
    return hypotf(ax - bx, az - bz);
}

static bool Clear(const BreachGame *g, float ax, float az, float bx, float bz, float radius) {
    return BreachRouteClear(g, (BreachPoint){ax,az}, (BreachPoint){bx,bz}, radius);
}

static BreachInput Toward(const BreachGame *g, BreachPoint goal) {
    const BreachPoint from = {g->player.x,g->player.z};
    const BreachPoint at = BreachRouteWaypoint(g, from, goal);
    const float dx = at.x - from.x, dz = at.z - from.z, d = fmaxf(.1f, hypotf(dx,dz));
    return (BreachInput){.switchTo=-1,.dx=dx/d,.dz=dz/d,.aim=BreachAimPoint,.aimX=goal.x,.aimZ=goal.z};
}

static void CrossingsAndRoute(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed);
    g.waveTimer = 999;
    assert(g.player.x == BreachStartX && g.player.z == BreachStartZ);
    for (int i=0;i<BreachObstacleCount;i++) {
        const BreachObstacle o=BreachObstacles[i];
        const float edges[] = {o.x-o.w*.5f, o.x+o.w*.5f, o.z-o.d*.5f, o.z+o.d*.5f};
        for (int j=0;j<4;j++) assert(fmodf(edges[j],BreachGridMeters)==0);
    }
    for (int i=0;i<BreachSectorCount;i++) {
        const BreachSector s = BreachSectors[i];
        assert(s.entryZ > s.exitZ);
        if (i > 0) assert(s.entryZ == BreachSectors[i-1].exitZ);
        for (int j=0;j<BreachSectorSpawnCount;j++) {
            const BreachPoint p=s.spawns[j];
            assert(Clear(&g,p.x,p.z,p.x,p.z,1.22f));
            assert(p.z < s.entryZ && p.z > s.exitZ);
        }
        assert(Clear(&g,s.gateX,s.exitZ+1.6f,s.gateX,s.exitZ-1.6f,.48f));
        assert(!Clear(&g,12,s.exitZ+1.6f,12,s.exitZ-1.6f,.48f));
    }
    const BreachCrossing bridge = BreachSpillwayCrossing;
    const float northApproach = bridge.northZ + 1.4f, southApproach = bridge.southZ - 1.4f;
    const float middle = (bridge.northZ + bridge.southZ) * .5f;
    assert(Clear(&g, 0, northApproach, 0, southApproach, BreachEnemyTypes[BreachTitanKind].radius));
    for (int side = -1; side <= 1; side += 2) {
        const float shore = side * (bridge.halfWidth + 2);
        assert(!Clear(&g, shore, northApproach, shore, middle, .48f));
        assert(!Clear(&g, shore, southApproach, shore, middle, .48f));
        assert(!Clear(&g, 0, middle, shore, middle, .48f));
        assert(!Clear(&g, shore, middle, shore, middle, .48f));
    }
    const BreachSector a = BreachSectors[0];
    g.player.x=a.gateX; g.player.z=a.exitZ+2;
    BreachInput south=BreachInputMake(); south.dz=-1;
    Spawn(&g, BreachSentry, 10, 10);
    g.waveState=BreachActive;
    Tick(&g,south,30);
    assert(g.sector==1 && g.wave==2 && g.enemyCount>0 && g.kills==0);
    const BreachSector last=BreachSectors[BreachSectorCount-1];
    g.sector=BreachSectorCount-1; g.wave=BreachSectorCount;
    g.waveState=BreachActive; g.player.x=last.gateX; g.player.z=last.exitZ+2;
    Tick(&g,BreachInputMake(),10);
    assert(g.phase==BreachPlaying);
    Tick(&g,south,30);
    assert(g.phase==BreachWon && g.player.z < last.exitZ);
}

static BreachInput ThroughRouteInput(const BreachGame *g) {
    const BreachPlayer p = g->player;
    const BreachSector sector = BreachSectors[g->sector];
    BreachInput input = Toward(g, (BreachPoint){sector.gateX, sector.exitZ - 1.25f});
    input.aim = BreachAimAutomatic;
    float nearest = 22;
    for (int i = 0; i < g->enemyCount; ++i) {
        const BreachEnemy e = g->enemies[i];
        const float distance = Dist(p.x, p.z, e.x, e.z);
        if (e.hp <= 0 || distance >= nearest || !Clear(g, p.x, p.z, e.x, e.z, 0)) continue;
        nearest = distance;
        input.fire = true;
        input.switchTo = e.type == BreachTitanKind ? BreachArc : distance < 9 ? BreachScatter : BreachPulse;
    }
    return input;
}

// Verify that the player can cross live encounters on the way to extraction.
static void RunToExtraction(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed);
    unsigned crossed=0;
    for (int frame=0; frame<60*50 && g.phase==BreachPlaying; frame++) {
        const int sector=g.sector;
        Tick(&g, ThroughRouteInput(&g), 1);
        if (g.sector!=sector && g.enemyCount>0) crossed |= 1u<<sector;
    }
    printf("Through-route: %d kills, %.1f seconds, HP %.0f\n",g.kills,g.elapsed,g.player.hp);
    assert(g.phase==BreachWon && g.kills<62 && crossed==7);
}

static BreachInput ChooseInput(const BreachGame *g) {
    const BreachPlayer p = g->player;
    const BreachSector sector = BreachSectors[g->sector];
    if (g->waveState == BreachClear) {
        BreachPoint goal = {sector.gateX, sector.exitZ - 1.1f};
        const int repairPrice = BreachShopReadoutMake(g).prices[BreachBuyRepair];
        float distance = INFINITY;
        if (p.coins < repairPrice * 2) {
            for (int i = 0; i < g->pickupCount; ++i) {
                const BreachPickup coin = g->pickups[i];
                const float range = Dist(p.x, p.z, coin.x, coin.z);
                if (coin.type != BreachCoin || coin.z <= sector.exitZ || coin.z > sector.entryZ || range >= distance)
                    continue;
                goal = (BreachPoint){coin.x, coin.z};
                distance = range;
            }
        }
        return Toward(g, goal);
    }
    const BreachEnemy *nearest = 0, *visible = 0;
    float nearestDistance = INFINITY, visibleDistance = INFINITY;
    for (int i = 0; i < g->enemyCount; i++) {
        const BreachEnemy *e = &g->enemies[i];
        const float distance = Dist(p.x, p.z, e->x, e->z);
        if (distance < nearestDistance) { nearest = e; nearestDistance = distance; }
        if (distance < visibleDistance && Clear(g, p.x, p.z, e->x, e->z, 0)) { visible = e; visibleDistance = distance; }
    }
    const BreachEnemy *target = visible ? visible : nearest;
    const float range = visible ? visibleDistance : nearestDistance;
    const BreachPickup *repair = 0;
    for (int i = 0; i < g->pickupCount; i++)
        if (g->pickups[i].type == BreachRepair && p.hp < 76) { repair = &g->pickups[i]; break; }
    BreachInput in = Aim(target ? target->x : 0, target ? target->z : 0);
    in.fire = visible != 0 && range < 22;
    in.switchTo = target && target->type == BreachTitanKind ? BreachArc : range < 9 ? BreachScatter : BreachPulse;
    if (p.magazines[in.switchTo].ammo + p.magazines[in.switchTo].reserve == 0) {
        for (int i=0;i<BreachWeaponCount;i++)
            if (p.magazines[i].ammo + p.magazines[i].reserve > 0) { in.switchTo=i; break; }
    }
    const BreachPoint goal = target && !visible
        ? (BreachPoint){target->x,target->z}
        : (BreachPoint){(sector.gateX+2.25f)*.38f, sector.exitZ+9.4f};
    const BreachPoint corner = BreachRouteWaypoint(g, (BreachPoint){p.x,p.z}, goal);
    float best = -INFINITY;
    for (int i = 0; i <= 16; i++) {
        const float angle = (float)i * .3926990817f;
        const float dx = i < 16 ? cosf(angle) : 0, dz = i < 16 ? sinf(angle) : 0;
        const float x = p.x + 1.35f * dx, z = p.z + 1.35f * dz;
        if (!Clear(g, p.x, p.z, x, z, .48f)) continue;
        float cost = fmaxf(0, fabsf(x) - 10.5f) * .23f;
        cost += fmaxf(0, z - sector.entryZ + 3.2f) * 1.65f;
        cost += fmaxf(0, sector.exitZ + 1.8f - z) * .7f;
        for (int j = 0; j < g->enemyCount; j++) {
            const BreachEnemy e = g->enemies[j];
            float r = fmaxf(0, 8 - Dist(x, z, e.x, e.z)); cost += r * r * .38f;
        }
        for (int j = 0; j < g->projectileCount; j++) {
            const BreachProjectile b = g->projectiles[j];
            float r = fmaxf(0, 2.4f - Dist(x, z, b.x + b.vx * .24f, b.z + b.vz * .24f));
            cost += r * r * 2;
        }
        if (repair && Clear(g,p.x,p.z,repair->x,repair->z,.48f))
            cost += Dist(x, z, repair->x, repair->z) * 1.4f;
        else if (visible) cost += fabsf(Dist(x, z, target->x, target->z) - 9) * .24f;
        else cost += Dist(x,z,corner.x,corner.z) * 2.1f;
        if (-cost > best) { best = -cost; in.dx = dx; in.dz = dz; }
    }
    return in;
}

static void FullRun(void) {
    BreachGame g;
    BreachInit(&g, BreachDefaultSeed);
    BreachInput input = BreachInputMake();
    int fired = 0, started = 0, repairs = 0;
    for (int frame = 0; frame < 60 * 195 && g.phase == BreachPlaying; frame++) {
        if (g.player.hp <= g.player.maxHp - 34 && BreachPurchase(&g, BreachBuyRepair)) ++repairs;
        if (frame % 6 == 0) input = ChooseInput(&g);
        Tick(&g, input, 1);
        for (int i = 0; i < g.eventCount; i++) {
            const BreachEvent e = g.events[i];
            if (e.type == BreachEventShot) fired |= 1 << e.weapon;
            if (e.type == BreachEventWave) {
                started |= 1 << (e.wave - 1);
                int carriers = 0;
                for (int j = 0; j < g.spawnCount; ++j) {
                    if (!g.spawnQueue[j].repairCarrier) continue;
                    assert(g.spawnQueue[j].type == BreachScout);
                    ++carriers;
                }
                assert(carriers == 1);
            }
        }
    }
    printf("Input-only run: wave %d, kills %d, HP %.0f, %.1f seconds, score %d\n",
           g.wave, g.kills, g.player.hp, g.elapsed, g.score);
    assert(g.phase == BreachWon && g.kills == 62 && fired == 7 && started == 15 && repairs > 0);
    assert(g.sector == BreachSectorCount - 1 && g.player.z < BreachSectors[g.sector].exitZ);
}

int main(void) {
    InjectedWorld();
    DirectedRoute();
    AutomaticAim();
    LootAndShop();
    WeaponUpgrades();
    FramePacing();
    AimAndSolidCover();
    DirectionalAimWhileMoving();
    WeaponsAndResources();
    HostileBehavior();
    CrossingsAndRoute();
    RunToExtraction();
    FullRun();
    puts("PASS: movement, automatic aim, cover, weapons, loot, purchases, AI and four linked sectors.");
    return 0;
}
