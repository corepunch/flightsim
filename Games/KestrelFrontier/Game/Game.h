#pragma once

#import <Foundation/Foundation.h>
#include "Shared.h"
#import "Shared.h"
#import "Mission.h"

// MARK: - GLocal

// Game module internals. Nothing here is visible to the engine: it only sees
// the GameExport table that KestrelFrontierRegister puts in EngineRegistry. Classes carry a G prefix so they
// never clash with engine classes when both live in one process.

extern GameImport gi;

void KestrelFrontierRegister(EngineRegistry *registry);

// Console variables the game registers in Init; read them at use.
static inline float GCvar(const char *name) { return gi.cvarValue(name); }
static inline NSString *GCvarString(const char *name) { return @(gi.cvarString(name) ?: ""); }

static inline float frand(void) { return (float)arc4random_uniform(1000000) / 1000000.0f; }
static inline float srand1(void) { return frand() * 2.0f - 1.0f; }
static inline simd_float3 randomUnit(void) {
    simd_float3 v;
    do { v = simd_make_float3(srand1(), srand1(), srand1()); } while (simd_length_squared(v) > 1 || simd_length_squared(v) < 0.01f);
    return simd_normalize(v);
}

void GPrint(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// This game's sides. The engine only knows team numbers and the relations
// the game publishes in CS_TEAMS (see GTeamRelations).
typedef enum { TeamFriend, TeamEnemy, TeamNeutral, TeamCount } Team;
BOOL GIsDeathmatch(void);

static inline bool TeamsHostile(Team a, Team b) {
    if (GIsDeathmatch()) return a != b;
    return (a == TeamFriend && b == TeamEnemy) || (a == TeamEnemy && b == TeamFriend);
}

// The CS_TEAMS configstring for TeamsHostile: a team is friendly to itself,
// hostile where TeamsHostile says so, neutral otherwise.
static inline NSString *GTeamRelations(void) {
    char s[MAX_TEAMS * MAX_TEAMS + 1];
    for (int a = 0; a < MAX_TEAMS; a++)
        for (int b = 0; b < MAX_TEAMS; b++)
            s[a * MAX_TEAMS + b] = a == b ? '1' : (TeamsHostile((Team)a, (Team)b) ? '2' : '0');
    s[MAX_TEAMS * MAX_TEAMS] = 0;
    return @(s);
}

typedef NS_ENUM(NSInteger, AIMode) { AIModeAttack, AIModeEvade, AIModeReposition };


@class GClient;

#pragma mark - Fighter

// A ship flown by a player or the AI, built from a ship definition
// (Resources/Ships/<name>.json): flight params, guns and the primary weapon
// come from there, with the definition's AI variants for AI-flown ships.
@interface GFighter : NSObject {
@public
    ShipMoveState move;
    ShipParams params;
}
+ (instancetype)fighterWithShip:(NSString *)name ai:(BOOL)ai;   // nil if there is no such definition
@property (nonatomic) uint16_t number;
@property (nonatomic, readonly) const ShipDef *definition;
- (void)fitHangarEffects:(CampaignHangarEffects)effects;
@property (nonatomic, readonly) ShipGun gun;      // the primary weapon as flown
@property (nonatomic, readonly) int model;
@property (nonatomic) int nameIndex;
@property (nonatomic, readonly) float radius;
@property (nonatomic) Team team;
@property (nonatomic) float hull, shield, laserEnergy;     // hull and shield in hull units, up to the ship's
@property (nonatomic, readonly) float hullFraction, shieldFraction;     // 0..1 of the ship's, as the wire carries them
@property (nonatomic, readonly) BOOL shielded;           // the shield still stops a hit
@property (nonatomic) float systems;                     // ion damage left before it is disabled, up to the ship's
@property (nonatomic, readonly) float systemsFraction;   // 0..1 of the ship's
// Systems down by ion fire: the ship is alive and targetable but helpless. It
// cannot fire, boost or steer, its throttle is zero, it coasts and tumbles
// slowly, its shield no longer recharges, and its AI pilot stops thinking.
// Only an ion hit sets it (-disable); -resetAt: clears it.
@property (nonatomic, readonly) BOOL disabled;
- (void)disable;
@property (nonatomic) BOOL alive;
@property (nonatomic) BOOL attacked;              // taken hostile damage
@property (nonatomic) BOOL departed;              // left the level alive (jumped out or docked); not alive
@property (nonatomic) BOOL captured;              // taken over by boarders (-[GWorld captureUnit:by:])
@property (nonatomic) double lastShot;
@property (nonatomic) double deathTime;
@property (nonatomic, weak) GClient *client;      // nil for AI ships
@property (nonatomic, readonly) simd_float3 lastGunLocal;

@property (nonatomic) simd_float3 position, velocity;
@property (nonatomic, readonly) simd_quatf orientation;
@property (nonatomic, readonly) simd_float3 forward, up, right;
@property (nonatomic, readonly) float boostEnergy;
@property (nonatomic, readonly) BOOL boosting;

- (void)resetAt:(simd_float3)position facing:(simd_quatf)orientation;
- (void)step:(ShipInput)input dt:(float)dt;
- (simd_float3)nextGunWorldPosition;
- (BOOL)takeDamage:(float)amount;   // YES if the shield took the hit
// Ion fire: drains the shield ION_SHIELD_DRAIN times as fast, then the systems,
// never the hull. Disables the ship at zero systems. YES if the shield took the hit.
- (BOOL)takeIonDamage:(float)amount;
@end

#pragma mark - Capital

@interface GSubsystem : NSObject
@property (nonatomic) SubsystemKind kind;
@property (nonatomic) int part;                 // index in the model's parts
@property (nonatomic) float hp, maxHp;
@property (nonatomic) BOOL alive;
@property (nonatomic) simd_float3 local;        // centre, capital space
@property (nonatomic) simd_float3 muzzle;       // turrets: barrel direction, capital space
@property (nonatomic) double lastShot;
@end

// A capital ship, station, prop or rock. Follows an optional path, carries
// destroyable subsystems and is hit-tested against its mesh (gi.trace).
@interface GCapital : NSObject
+ (instancetype)capitalWithAsset:(NSString *)asset style:(NSString *)style team:(Team)team;
@property (nonatomic) uint16_t number;
@property (nonatomic, readonly) int model;
@property (nonatomic, copy) NSString *identifier, *asset, *group;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *cargo;
@property (nonatomic) BOOL scanned;
@property (nonatomic) BOOL attacked;             // hit by a hostile since it arrived
@property (nonatomic, readonly) NSString *className;
@property (nonatomic) Team team;
@property (nonatomic) float hull, maxHull;
@property (nonatomic, readonly) float radius;
@property (nonatomic, readonly) float scale;
@property (nonatomic) BOOL alive;
@property (nonatomic) BOOL hidden;              // not drawn (gone for good)
@property (nonatomic) BOOL invulnerable, noHullDamage;
@property (nonatomic) float stealthRange;
@property (nonatomic) BOOL isMine, isProp, isAsteroid, isBuoy;
@property (nonatomic) BOOL collected, departed;
@property (nonatomic) BOOL captured;             // taken over by boarders (-[GWorld captureUnit:by:])
@property (nonatomic, readonly) NSArray<GSubsystem *> *subsystems;
@property (nonatomic, readonly) uint64_t deadParts;

@property (nonatomic) simd_float3 position;
@property (nonatomic) simd_quatf orientation;
@property (nonatomic, readonly) simd_float3 velocity, forward;
@property (nonatomic, copy) NSArray<NSValue *> *path;
@property (nonatomic) float speed;
@property (nonatomic) BOOL loop;
@property (nonatomic, readonly) BOOL arrived;
@property (nonatomic) float spin;
@property (nonatomic) double deathTime;

- (void)setUniformScale:(float)scale;
- (void)update:(float)dt;
- (simd_float3)worldPoint:(simd_float3)local;
- (simd_float3)worldDirection:(simd_float3)local;
- (BOOL)shielded;
- (BOOL)enginesDead;
- (NSUInteger)aliveCount:(SubsystemKind)kind;
- (NSUInteger)totalCount:(SubsystemKind)kind;
- (BOOL)hitSegmentFrom:(simd_float3)a to:(simd_float3)b point:(simd_float3 *)point
             subsystem:(GSubsystem * __autoreleasing *)subsystem;
- (BOOL)damage:(float)amount subsystem:(GSubsystem *)subsystem;
// Ion fire hurts only the shield generators and engines, never the hull. YES if absorbed.
- (BOOL)ionDamage:(float)amount subsystem:(GSubsystem *)subsystem;
@end

#pragma mark - Pilots, torpedoes, objectives, clients

// How well a pilot flies and shoots: a wave's "skill" (LevelSkill).
typedef struct {
    float aimError;         // wobble on the aim point (x 6 m)
    float jinkChance;       // chance to jink away when hit
    float fireJitter;       // up to this many extra seconds between shots
    float reaction;         // seconds between choosing targets (plus up to 1)
} PilotSkill;

// The game's own mix, for waves that name no skill: friends steady, enemies
// anywhere from sharp to sloppy.
PilotSkill PilotSkillFor(LevelSkill skill, Team team);

// A pilot on the way out of the level (a wave's departure).
typedef NS_ENUM(NSInteger, PilotLeaving) { PilotStaying, PilotDocking, PilotJumping };

// An AI-flown fighter: its ship, its team's orders, and its current target
// (a GFighter or a GCapital).
@interface GPilot : NSObject
@property (nonatomic, strong) GFighter *ship;
@property (nonatomic) AIMode mode;
@property (nonatomic) double modeUntil, retargetAt;
@property (nonatomic) simd_float3 evadePoint;
@property (nonatomic) PilotSkill skill;
@property (nonatomic, copy) NSString *order, *orderTarget, *wave, *callsign;
@property (nonatomic, copy) NSString *mothership;   // entity it launched from and docks with; nil: none
@property (nonatomic) simd_float3 home;             // where it arrived: evade and ignore loiter about it
@property (nonatomic) NSInteger patrolIndex;        // the nav of a patrol it flies to next
@property (nonatomic) double dockSince;             // boarding: when it came within docking range of its target; 0: not docking
@property (nonatomic) float dockSeconds;            // boarding: how long it must hold there
@property (nonatomic) PilotLeaving leaving;
@property (nonatomic) double leavingSince;
@property (nonatomic, weak) id target;
@end

@interface GTorpedo : NSObject
@property (nonatomic) uint16_t number;
@property (nonatomic) ShipSecondary weapon;     // the launching ship's: how it flies and hits
@property (nonatomic) int model;                // "proj:<name>" configstring index
@property (nonatomic) simd_float3 position, velocity;
@property (nonatomic) float life;
@property (nonatomic) Team team;
@property (nonatomic, weak) GClient *owner;
@property (nonatomic, weak) id target;
@property (nonatomic, weak) GSubsystem *aim;
@end

// A level's pickup spot (LevelPickup): shown until a pilot it has something
// for flies through it, then hidden for its definition's respawn time.
@interface GPickup : NSObject
@property (nonatomic) uint16_t number;
@property (nonatomic) const PickupDef *definition;
@property (nonatomic) int model;                // "pickup:<name>" configstring index
@property (nonatomic) simd_float3 position;
@property (nonatomic) double readyAt;           // game time it shows again; 0: showing
@end

@interface GClient : NSObject {
@public
    PlayerState ps;
}
@property (nonatomic) int index;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) BOOL inGame;
@property (nonatomic, strong) GFighter *ship;
@property (nonatomic) int kills, deaths, torpedoes;
@property (nonatomic, weak) id selected;
@property (nonatomic) BOOL targetIsManual; // T / target button keeps an explicit enemy lock
@property (nonatomic, weak) GSubsystem *aimSubsystem;
@property (nonatomic) double cmdTime, lastBump;     // seconds of commands run
@property (nonatomic, copy) NSString *status, *sentStatus;
@property (nonatomic, strong) GPilot *autopilot;    // g_autopilot
// Out of the world: no ship, target or status, until it spawns again.
- (void)leaveLevel;
@end

#pragma mark - World

typedef struct {
    simd_float3 position, velocity;
    float life, damage, capDamage;
    BOOL ion;                            // drains systems, not hull
    Team team;
    __unsafe_unretained GClient *owner;  // cleared on disconnect; clients outlive bolts in practice
    uint16_t id;
    BOOL active;
} GBolt;

#define MAX_BOLTS 480

@interface GWorld : NSObject {
@public
    double _time;                       // game clock, advances TICK_DT per frame
    NSMutableArray<GClient *> *_clients;    // MAX_CLIENTS slots
    NSMutableArray<GPilot *> *_pilots;
    NSMutableArray<GCapital *> *_capitals;
    NSMutableArray<GTorpedo *> *_torpedoes;
    NSMutableArray<GPickup *> *_pickups;
    GBolt _bolts[MAX_BOLTS];
    uint16_t _nextBoltId;
    uint16_t _nextEntity;

    // Mission
    BOOL _running, _over;
    const LevelDef *_level;                 // the level being flown; cached for the process
    LevelDef _matchDefinition;              // a match owns its overrides; cached arena data stays immutable
    double _missionTime;
    MissionRunner *_runner;                 // objectives, events and rules (engine runtime)
    // "hold" entities and waves, by id, until an event spawns them: pointers into _level.
    NSMutableDictionary<NSString *, NSValue *> *_heldEntities, *_heldWaves;
    NSMutableArray<NSString *> *_navOrder;  // navs sent to clients, in CS_NAVS order
    NSString *_currentNav;
    NSMutableArray *_explosionQueue;    // [time, GCapital, last] break-up sequences
    int _startTorpedoes;
    CampaignHangarEffects _hangarEffects;
    int _fighterClassNames[TeamCount];  // CS_STRINGS indices for "<faction> fighter"

    NSMutableData *_entityStates;
}
- (uint16_t)allocEntity;
- (NSArray<GFighter *> *)fighters;          // players' ships and AI ships
- (NSArray<GFighter *> *)playerShips;       // in-game clients' ships, alive or not
- (GFighter *)leadPlayer;                   // first in-game client's ship
- (void)buildEntityStates;
@end

extern GWorld *level;

@interface GWorld (Mission)
- (void)spawnLevel:(NSString *)name options:(GameLevelOptions)options;
- (void)clearWorld;
- (void)spawnPlayer:(GClient *)client;
- (void)updateMission:(float)dt;
- (NSArray *)unitsFor:(NSString *)name;      // by entity id, group, wave or callsign
- (simd_float3)navPosition:(NSString *)nav;
- (void)jumpFlashAt:(simd_float3)p scale:(float)scale;
- (GCapital *)capitalNamed:(NSString *)identifier;        // alive or not; nil when none
- (simd_float3)launchPointOf:(GCapital *)mothership;      // where its fighters leave and come aboard
- (void)fighterLeaves:(GFighter *)s jump:(BOOL)jump;      // gone from the level alive
- (void)captureUnit:(id)target by:(GFighter *)boarder;    // the target changes to the boarder's team and the players are told
@end

@interface GWorld (AI)
- (void)thinkPilot:(GPilot *)p dt:(float)dt;
- (id)pickTargetFor:(GPilot *)p;                    // nil: nothing it may attack (disabled fighters are spared)
- (BOOL)pilot:(GPilot *)p mayAttack:(id)target;       // NO for what the order forbids and for a disabled fighter, unless the pilot is ordered to destroy it
- (void)boarderLost:(GPilot *)p;                    // a docking boarder died: the others' timers start over
- (void)fireTurrets:(GCapital *)c;
- (void)checkMine:(GCapital *)m;
@end

// The secondary a ship carries, with the game's rules.json name and
// projectile filling in what its definition leaves empty.
NSString *GSecondaryProjectile(const ShipDef *def);
NSString *GSecondaryName(const ShipDef *def);
NSString *GSecondaryShort(const ShipDef *def);
// Data/rules.json, read once.
typedef struct {
    NSString *defaultShip;
    NSString *secondaryProjectile, *secondaryName, *secondaryShort;
    NSString *fighterClass[TeamCount];      // what the cockpit calls a fighter of each side
} GameRules;
const GameRules *GRules(void);

@interface GWorld (Weapons)
- (GBolt *)fireFrom:(simd_float3)pos velocity:(simd_float3)v direction:(simd_float3)dir speed:(float)speed life:(float)life
               team:(Team)team damage:(float)damage capDamage:(float)capDamage ion:(BOOL)ion owner:(GClient *)owner;
- (void)muzzleFlash:(GFighter *)s;
// The source is a world point on the incoming side; use the ship's position for unknown/scripted damage.
- (void)damageShip:(GFighter *)s amount:(float)amount from:(simd_float3)source by:(GClient *)attacker shake:(float)shake;   // hostile fire: marks the ship attacked
- (void)harmShip:(GFighter *)s amount:(float)amount from:(simd_float3)source by:(GClient *)attacker shake:(float)shake;     // the same without that (collisions, scripted kills)
- (void)ionShip:(GFighter *)s amount:(float)amount from:(simd_float3)source shake:(float)shake;
- (void)updateBolts:(float)dt;
- (void)updateTorpedoes:(float)dt;
- (void)updateExplosions;
- (void)destroyCapital:(GCapital *)c;
- (void)collidePlayer:(GClient *)cl from:(simd_float3)before;
- (void)fireTorpedoFor:(GClient *)cl;
- (void)updatePickups;      // hands pickups to the ships flying through them, brings collected ones back
@end

@interface GWorld (Targeting)
- (void)cycleTargetFor:(GClient *)cl;
- (void)updateTargetingFor:(GClient *)cl;
- (BOOL)capital:(GCapital *)c visibleTo:(GFighter *)ship;
- (simd_float3)shotDirectionFor:(GClient *)cl from:(simd_float3)muzzle;
@end

// Generic accessors over the two kinds of things that fly.
static inline simd_float3 BodyPosition(id b) { return [b isKindOfClass:[GFighter class]] ? ((GFighter *)b).position : ((GCapital *)b).position; }
static inline simd_float3 BodyVelocity(id b) { return [b isKindOfClass:[GFighter class]] ? ((GFighter *)b).velocity : ((GCapital *)b).velocity; }
static inline float BodyRadius(id b) { return [b isKindOfClass:[GFighter class]] ? ((GFighter *)b).radius : ((GCapital *)b).radius; }
static inline BOOL BodyAlive(id b) {
    if (!b) return NO;
    if ([b isKindOfClass:[GFighter class]]) return ((GFighter *)b).alive;
    GCapital *c = b;
    return c.alive && !c.departed;
}
static inline Team BodyTeam(id b) { return [b isKindOfClass:[GFighter class]] ? ((GFighter *)b).team : ((GCapital *)b).team; }
static inline uint16_t BodyNumber(id b) { return [b isKindOfClass:[GFighter class]] ? ((GFighter *)b).number : ((GCapital *)b).number; }

static inline void GEvent(GameEvent e) { gi.event(&e); }
static inline void GCommand(GClient *to, int type, NSString *a, NSString *b, NSString *c) {
    gi.command(to ? to.index : -1, type, a.UTF8String ?: "", b.UTF8String ?: "", c.UTF8String ?: "");
}
