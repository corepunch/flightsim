#ifndef SIGNAL_BREACH_RULES_H
#define SIGNAL_BREACH_RULES_H

#include <stdbool.h>
#include <stdint.h>

// Rules are Foundation-free. +Z is yaw zero and X/Z is the walkable plane.
enum {
    BreachWeaponCount = 3, BreachEnemyTypeCount = 4, BreachSectorCount = 4,
    BreachWaveCount = BreachSectorCount, BreachSectorSpawnCount = 3,
    BreachObstacleCount = 27, BreachMaxPellets = 7,
    BreachMaxEnemies = 32, BreachMaxProjectiles = 64, BreachMaxPickups = 96,
    BreachMaxEvents = 192, BreachMaxCorners = BreachObstacleCount * 4,
};
#define BreachGridMeters .25f
enum { BreachRouteHalfCells = 52 };
#define BreachRouteHalfX (BreachRouteHalfCells * BreachGridMeters)
#define BreachRouteNearZ 14.0f
#define BreachRouteFarZ (-77.0f)
#define BreachStartX 0.0f
#define BreachStartZ 10.0f
#define BreachDefaultSeed UINT32_C(0x0f0f64a3)

typedef enum { BreachPulse, BreachScatter, BreachArc } BreachWeapon;
typedef enum { BreachScout, BreachSentry, BreachTitanKind, BreachRollerKind } BreachEnemyKind;
typedef enum { BreachAttackContact, BreachAttackPulse } BreachEnemyAttack;
typedef enum { BreachAmmo, BreachRepair, BreachCoin, BreachPickupKindCount } BreachPickupKind;
typedef enum { BreachBuyAmmo, BreachBuyRepair, BreachBuyRange, BreachBuyDamage, BreachOfferCount } BreachOffer;
enum { BreachUpgradeTierCount = 2 };
typedef enum { BreachPlaying, BreachWon, BreachLost } BreachPhase;
typedef enum { BreachIncoming, BreachActive, BreachClear } BreachWaveState;
typedef enum {
    BreachEventShot, BreachEventEnemyShot, BreachEventHit, BreachEventKill,
    BreachEventPlayerHit, BreachEventPickup, BreachEventWave, BreachEventReload,
    BreachEventSwitch, BreachEventSpawn, BreachEventWindup, BreachEventClear,
    BreachEventWon, BreachEventLost, BreachEventBoltImpact,
} BreachEventKind;

typedef struct { float x, z; } BreachPoint;
typedef struct {
    BreachPoint gate, forward; // Unit normal pointing past the gate toward extraction.
    float halfWidth;
    BreachPoint spawns[BreachSectorSpawnCount];
} BreachRouteSector;

typedef struct {
    BreachPoint arrival;
    float heading;
    BreachRouteSector sectors[BreachSectorCount];
} BreachRoute;

typedef enum { BreachTraceMotion, BreachTraceWeapon } BreachTraceKind;
// A sweep returns the first hit fraction in [0, 1], or INFINITY when clear.
// Zero-length sweeps test occupancy. The provider owns its context and boundaries.
typedef struct {
    void *context;
    float (*sweep)(void *context, BreachPoint from, BreachPoint to, float radius, BreachTraceKind kind);
    // Optional radius-specific navigation candidates, written to points, up to capacity.
    int (*corners)(void *context, float radius, BreachPoint *points, int capacity);
    const BreachRoute *route; // Optional directed route, with the same lifetime as context.
} BreachWorld;
typedef enum {
    BreachCoverObstacle, BreachGateFlank, BreachBankWall, BreachBridgeRail, BreachReactorBase,
} BreachObstacleKind;
typedef struct { float x, z, w, d, height; BreachObstacleKind kind; } BreachObstacle;
typedef struct { float northZ, southZ, halfWidth; } BreachCrossing;
typedef struct {
    float entryZ, exitZ, gateX, gateHalfWidth;
    BreachPoint spawns[BreachSectorSpawnCount];
} BreachSector;
typedef struct {
    const char *name;
    int capacity, startingReserve;
    float reloadTime, cadence, damage, range;
    int pellets;
    float spread;
    int pierce;
    uint32_t color;
} BreachWeaponSpec;
typedef struct {
    const char *name;
    float radius, height, speed, hp, damage, holdDistance, windup, recovery;
    uint32_t color;
    int score;
    BreachEnemyAttack attack;
    // Contact attacks add these clearances to the combined collision radii.
    float engageRange, releaseRange;
} BreachEnemySpec;
extern const BreachObstacle BreachObstacles[BreachObstacleCount];
extern const BreachCrossing BreachSpillwayCrossing;
extern const BreachSector BreachSectors[BreachSectorCount];
extern const BreachWeaponSpec BreachWeapons[BreachWeaponCount];
extern const BreachEnemySpec BreachEnemyTypes[BreachEnemyTypeCount];

typedef enum { BreachAimNone, BreachAimPoint, BreachAimDirection, BreachAimAutomatic } BreachAimMode;
struct BreachEnemy;
typedef struct {
    float dx, dz, aimX, aimZ;
    BreachAimMode aim;
    bool fire, reload, nextTarget;
    int switchTo; // -1 leaves the current weapon selected.
    // Presentation may limit automatic aim to hostiles in the playfield.
    bool (*targetVisible)(void *context, const struct BreachEnemy *enemy);
    void *targetContext;
} BreachInput;
static inline BreachInput BreachInputMake(void) { return (BreachInput){ .switchTo = -1 }; }

typedef struct { int ammo, reserve; } BreachMagazine;
typedef struct { int range, damage; } BreachWeaponTuning;
typedef struct {
    float x, z, hp, maxHp, angle, reload, cooldown, invulnerable;
    BreachWeapon weapon;
    int ammo, reserve, coins;
    bool moving;
    BreachMagazine magazines[BreachWeaponCount];
    BreachWeaponTuning tuning[BreachWeaponCount];
} BreachPlayer;
typedef struct BreachEnemy {
    uint32_t id;
    BreachEnemyKind type;
    float x, z, hp, maxHp, angle, windup, cooldown;
    bool moving, repairCarrier;
} BreachEnemy;
typedef struct { BreachEnemyKind type; bool repairCarrier; } BreachSpawn;
typedef struct { uint32_t id; float x, z, vx, vz, radius, life, damage; } BreachProjectile;
typedef struct { uint32_t id; BreachPickupKind type; float x, z, life; } BreachPickup;
typedef struct { float x, z, endX, endZ; bool hit, hitCover; } BreachSegment;
typedef struct {
    BreachEventKind type;
    uint32_t id;
    BreachWeapon weapon;
    BreachEnemyKind enemyType;
    BreachPickupKind pickupType;
    int wave, segmentCount;
    float x, z, vx, vz, damage, sourceX, sourceZ;
    BreachSegment segments[BreachMaxPellets];
} BreachEvent;
typedef struct {
    BreachPoint corners[BreachMaxCorners];
    float distance[BreachMaxCorners][BreachMaxCorners];
    int count;
    float radius;
} BreachNavigation;
typedef struct { uint32_t id; bool manual; } BreachTargetLock;
typedef struct { int tier; float current, next; } BreachUpgradeReadout;
typedef struct {
    int coins, prices[BreachOfferCount];
    bool available[BreachOfferCount];
    BreachWeapon weapon;
    BreachUpgradeReadout range, damage;
} BreachShopReadout;
typedef struct {
    BreachWorld world;
    BreachPlayer player;
    BreachEnemy enemies[BreachMaxEnemies];
    BreachProjectile projectiles[BreachMaxProjectiles];
    BreachPickup pickups[BreachMaxPickups];
    BreachEvent events[BreachMaxEvents]; // Replaced at each update; consume this tick.
    int enemyCount, projectileCount, pickupCount, eventCount;
    int sector, wave, score, kills;
    float elapsed, waveTimer;
    BreachPhase phase;
    BreachWaveState waveState;
    uint32_t nextID, randomState;
    BreachTargetLock target;
    bool nextTargetPending, firePending;
    double accumulator;
    BreachSpawn spawnQueue[BreachMaxEnemies];
    int spawnIndex, spawnCount;
    float spawnTimer;
    BreachNavigation navigation[BreachEnemyTypeCount];
} BreachGame;

void BreachInit(BreachGame *game, uint32_t seed);
void BreachInitWithWorld(BreachGame *game, uint32_t seed, BreachWorld world);
void BreachUpdate(BreachGame *game, BreachInput input, float dt);

// Supplies share pickup effects. Upgrades belong to the equipped weapon for this run.
BreachShopReadout BreachShopReadoutMake(const BreachGame *game);
bool BreachPurchase(BreachGame *game, BreachOffer offer);

// The live automatic target in this snapshot, if any.
const BreachEnemy *BreachAimTarget(const BreachGame *game);

// Follow the centre of the current weapon's aim up to the first target or cover.
BreachPoint BreachAimGuide(const BreachGame *game, float distance);

// Queries for movement, sight lines and navigation through the depot.
bool BreachRouteClear(const BreachGame *game, BreachPoint from, BreachPoint to, float padding);
BreachPoint BreachRouteWaypoint(const BreachGame *game, BreachPoint from, BreachPoint toward);

#endif
