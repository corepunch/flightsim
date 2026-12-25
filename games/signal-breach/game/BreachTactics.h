#ifndef BREACH_TACTICS_H
#define BREACH_TACTICS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "BreachBalance.h"
#include "../../../plugins/grid/Grid.h"

enum {
    BreachTacticsMaxWidth = 64, BreachTacticsMaxHeight = 64, BreachTacticsMaxLevels = 2,
    BreachTacticsMaxPath = BreachTacticsMaxWidth * BreachTacticsMaxHeight * BreachTacticsMaxLevels,
    BreachTacticsMaxUnits = 16, BreachTacticsMaxDestinations = 16,
    BreachElevationMax = 8, BreachElevationMaxStep = 3,
};

extern const float BreachTacticsCellMeters, BreachTacticsLevelMeters, BreachElevationMeters;

typedef GridCell BreachTacticsCell;
typedef enum {
    BreachTacticsFloor, BreachTacticsWall, BreachTacticsCover, BreachTacticsExit,
    BreachTacticsVoid, BreachTacticsLift, BreachTacticsGap,
} BreachTacticsTile;
typedef enum { BreachTacticsPlaying, BreachTacticsWon, BreachTacticsLost } BreachTacticsStatus;

#define BREACH_ROLE_ID(name,...) Breach##name##Role,
typedef enum { BREACH_ENEMY_ROWS(BREACH_ROLE_ID) BreachRoleCount } BreachRole;
#undef BREACH_ROLE_ID
typedef enum { BreachProjectile, BreachContact, BreachCharged } BreachAttackKind;
typedef struct { const char *key,*rig; uint8_t hp,stride,range,damage,side,attackKind,ap; } BreachRoleDef;
extern const BreachRoleDef BreachRoles[BreachRoleCount];
typedef enum { BreachVisit, BreachRally, BreachSecure, BreachUse } BreachGoal;
typedef struct { uint8_t kind, subject; } BreachObjective;

typedef struct {
    BreachTacticsCell cell;
    int hp, ap;
    bool enemy;
    uint8_t role;
} BreachTacticsUnit;

// The cell is always the minimum X/Z corner, never a rounded centre.
static inline int BreachFootprintSide(BreachTacticsUnit unit) {
    return unit.enemy ? (unit.role<BreachRoleCount ? BreachRoles[unit.role].side : 0) : 1;
}
static inline float BreachFootprintOffset(int side) { return .5f*(side-1)*BreachTacticsCellMeters; }
struct BreachTacticsMap;
typedef bool (*BreachHullBlocked)(const struct BreachTacticsMap *map, int side, GridCell from, GridCell to);

// Level-major cells. originX/Z are the world coordinates of the center of (0,0).
// Arrays contain width * height * levels entries. Tiles: " .#CEL~". A gap (~) permits sight only.
// Edge bits block north (-z), east (+x), south (+z), west (-x), respectively.
// Either endpoint can block an edge. A null sightMask reuses the movement mask.
typedef struct BreachTacticsMap {
    int width, height, levels;
    float originX, originZ;
    const char *tiles;
    const uint8_t *edgeMask, *sightMask;
    // Optional single-deck terrain centres, in 15 cm units (0..1.20 m).
    // NULL keeps existing flat/deck behavior exactly; no per-tile objects.
    const uint8_t *elevation;
    BreachTacticsUnit starts[BreachTacticsMaxUnits];
    int unitCount;
    int corporal; // Friendly spawn that must survive, independent of selection.
    BreachTacticsCell exit;
    // Optional ordered squad waypoints; the last cell must be the exit.
    BreachTacticsCell destinations[BreachTacticsMaxDestinations];
    int destinationCount;
    bool requireExtraction;
    BreachObjective objectives[BreachTacticsMaxDestinations];
    bool telegraphArrivals;
    uint16_t heldUnits; // Authored enemies not in the world until a spawn action.
    // Extra native BSP/mover collision for wide actors. The grid remains authoritative
    // for occupied cells, pits, closed edges and lift size even on purely tile maps.
    BreachHullBlocked hullBlocked;
    const void *hullContext;
} BreachTacticsMap;
static inline uint8_t BreachElevationAt(const BreachTacticsMap *map,GridCell cell) {
    return map && map->elevation && cell.level==0 && cell.x>=0 && cell.x<map->width &&
        cell.z>=0 && cell.z<map->height ? map->elevation[cell.z*map->width+cell.x] : 0;
}
static inline float BreachGroundHeight(const BreachTacticsMap *map,GridCell cell) {
    return cell.level*BreachTacticsLevelMeters+BreachElevationAt(map,cell)*BreachElevationMeters;
}

typedef struct {
    const BreachTacticsMap *map;
    BreachTacticsUnit units[BreachTacticsMaxUnits];
    int unitCount, turn, destinationIndex;
    uint16_t heldUnits, freshArrivals, pinned;
    // 0 is unarmed; otherwise the exact locked board index + 1. Never homes.
    uint16_t chargeCell[BreachTacticsMaxUnits];
    uint32_t shotSeed; // Copied with the game so previews and playback never reroll shots.
    BreachTacticsStatus status;
    BreachTacticsCell exit;
} BreachTactics;

// The caller retains the immutable map and its arrays for the lifetime of the game.
bool BreachTacticsInit(BreachTactics *game, const BreachTacticsMap *map);
// The next required waypoint, or the exit if omitted or completed.
BreachTacticsCell BreachTacticsDestination(const BreachTactics *game);
BreachTacticsTile BreachTacticsTileAt(const BreachTacticsMap *map, BreachTacticsCell cell); // Outside is void.
int BreachTacticsUnitAt(const BreachTactics *game, BreachTacticsCell cell); // -1 when empty.
// All factions: legal single step for this actor, including both diagonal swings.
bool BreachTacticsCanStep(const BreachTactics *game,int actor,GridCell from,GridCell to);
// The preview excludes the origin, honors AP and occupancy, and returns -1 if invalid.
// Deck changes occur only between the two matching lift cells and cost one AP.
// Pass NULL for out to obtain only the cost, or provide enough room for the unit's AP.
// The selected unit's cell costs 0.
int BreachTacticsPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination,
                     BreachTacticsCell *out);
// Write up to capacity reachable cells and their remaining AP, excluding the origin. Return the number written.
int BreachTacticsReachable(const BreachTactics *game, int unitIndex, BreachTacticsCell *cells, int *apRemaining, int capacity);
// A cell preview uses the same validated route cost as a committed move.
// -1 means no move; zero is a valid result when the move consumes all AP.
static inline int BreachTacticsAPAfterMove(const BreachTactics *game, int unitIndex, BreachTacticsCell destination) {
    int cost=BreachTacticsPath(game,unitIndex,destination,NULL);
    return cost>0 ? game->units[unitIndex].ap-cost : -1;
}
// Commits one legal ordinary order. Returns its actual ordered path (up to
// MaxAP cells) and origin for event/visual replay, or zero without side effects.
int BreachTacticsCommitMove(BreachTactics *game,int unitIndex,BreachTacticsCell destination,
                            BreachTacticsCell *origin,BreachTacticsCell *steps);
// Atomic named-wave operation. Dead enemies cannot be resurrected. Occupied
// arrivals keep the whole wave held so the host may retry on a subsequent tick.
bool BreachTacticsSpawnHeld(BreachTactics *game,uint16_t slots);
// Consoles require a deliberate 1 AP interaction in reach; passing through never activates them.
bool BreachTacticsCanUse(const BreachTactics *game,int marine);
bool BreachTacticsUse(BreachTactics *game,int marine);
bool BreachTacticsMove(BreachTactics *game, int unitIndex, BreachTacticsCell destination);
bool BreachTacticsHasSight(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to);

// MARK: - Squad visibility

enum { BreachUnseen, BreachExplored, BreachVisible, BreachFogSamples = 4 };
typedef struct { uint8_t cells[BreachTacticsMaxPath]; } BreachTacticsFog;

// Start with an empty fog on retry. Only living marines contribute sight.
void BreachTacticsUpdateFog(BreachTacticsFog *fog, const BreachTactics *game);
int BreachTacticsVisibility(const BreachTacticsFog *fog, const BreachTacticsMap *map, BreachTacticsCell cell);
// Most visible occupied cell (stable row order); useful for fog and native picking.
int BreachTacticsFootprintVisibility(const BreachTacticsFog *fog,const BreachTacticsMap *map,
                                      BreachTacticsUnit unit,GridCell *visibleCell);
// One byte per sample, in deck row order, with soft edges between tiles.
void BreachTacticsFogMask(const BreachTacticsFog *fog, const BreachTacticsMap *map, int level, uint8_t *pixels);

// MARK: - Combat

bool BreachTacticsChargeCell(const BreachTactics *game,int actor,GridCell *cell);
bool BreachTacticsCanAttack(const BreachTactics *game, int unitIndex, int targetIndex);
// For a legal shot, preview its accuracy in percent and damage on a hit.
int BreachTacticsHitChance(BreachTacticsCell from, BreachTacticsCell to);
// Chosen exposed cells, shared by targeting, HUD and deterministic combat.
typedef struct { GridCell from,to; int damage,chance; } BreachAttackLine;
BreachAttackLine BreachTacticsAttackLine(const BreachTactics *game,int attacker,GridCell from,int target);
uint8_t BreachTacticsAttackLane(BreachAttackLine line,BreachTacticsUnit from,BreachTacticsUnit to);
int BreachTacticsAttackDamage(const BreachTactics *game, int unitIndex, int targetIndex);
// A miss still fires and spends AP. Only an illegal order returns false.
bool BreachTacticsAttack(BreachTactics *game, int unitIndex, int targetIndex);
typedef struct {
    uint8_t unit;
    int8_t target; // -1 means no attack; only a projectile can miss.
    uint8_t damage,pathCount,attackKind,attackLane; // source/target local tile indices use four bits each.
    BreachTacticsCell path[BreachTacticsEnemyAP];
} BreachTacticsEnemyAction;

// An observer sees an accepted enemy path before its shot. New arrivals cannot
// act in an enemy turn already in progress.
typedef void (*BreachTacticsMoveObserver)(void *ctx,BreachTactics *game,int actor,BreachTacticsCell origin,const BreachTacticsCell *steps,int count);
int BreachTacticsResolveTurnObserving(BreachTactics *game,BreachTacticsEnemyAction out[BreachTacticsMaxUnits],
                                     BreachTacticsMoveObserver observer,void *context);
// Reports the same ordered cell steps and shots applied by the rules.
int BreachTacticsResolveTurn(BreachTactics *game, BreachTacticsEnemyAction out[BreachTacticsMaxUnits]);
void BreachTacticsEndTurn(BreachTactics *game);

#endif
