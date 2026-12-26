#ifndef BREACH_TACTICS_H
#define BREACH_TACTICS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "../../../plugins/grid/Grid.h"

enum {
    BreachTacticsMaxWidth = 64, BreachTacticsMaxHeight = 64, BreachTacticsMaxLevels = 2,
    BreachTacticsMaxPath = BreachTacticsMaxWidth * BreachTacticsMaxHeight * BreachTacticsMaxLevels,
    BreachTacticsMaxUnits = 16, BreachTacticsMaxDestinations = 16, BreachTacticsMaxAP = 4, BreachTacticsAttackCost = 2,
    BreachTacticsMaxHP = 5, BreachTacticsEnemyAP = 4, BreachTacticsDoorCost = 1,
};

extern const float BreachTacticsCellMeters, BreachTacticsLevelMeters;

typedef GridCell BreachTacticsCell;
typedef enum {
    BreachTacticsFloor, BreachTacticsWall, BreachTacticsCover, BreachTacticsExit,
    BreachTacticsVoid, BreachTacticsLift, BreachTacticsGap,
} BreachTacticsTile;
typedef enum { BreachTacticsPlaying, BreachTacticsWon, BreachTacticsLost } BreachTacticsStatus;

typedef struct {
    BreachTacticsCell cell;
    int hp, ap;
    bool enemy;
} BreachTacticsUnit;

typedef struct { BreachTacticsCell from, to; } BreachTacticsDoorEdge;

// Level-major cells. originX/Z are the world coordinates of the center of (0,0).
// Arrays contain width * height * levels entries. Tiles: " .#CEL~". A gap (~) permits sight only.
// Edge bits block north (-z), east (+x), south (+z), west (-x), respectively.
// Either endpoint can block an edge. A null sightMask reuses the movement mask.
typedef struct {
    int width, height, levels;
    float originX, originZ;
    const char *tiles;
    const uint8_t *edgeMask, *sightMask;
    BreachTacticsUnit starts[BreachTacticsMaxUnits];
    int unitCount;
    int corporal; // Friendly spawn that must survive, independent of selection.
    BreachTacticsCell exit;
    // Optional ordered squad waypoints; the last cell must be the exit.
    BreachTacticsCell destinations[BreachTacticsMaxDestinations];
    int destinationCount;
    bool requireExtraction;
    // Optional single door spanning adjacent walkable cells on the same deck.
    const BreachTacticsDoorEdge *doorEdges;
    int doorEdgeCount;
} BreachTacticsMap;

typedef struct {
    const BreachTacticsMap *map;
    BreachTacticsUnit units[BreachTacticsMaxUnits];
    int unitCount, turn, destinationIndex;
    uint32_t shotSeed; // Copied with the game so previews and playback never reroll shots.
    BreachTacticsStatus status;
    BreachTacticsCell exit;
    bool doorOpen;
    uint8_t edgeMask[BreachTacticsMaxPath], sightMask[BreachTacticsMaxPath];
} BreachTactics;

// The caller retains the immutable map and its arrays for the lifetime of the game.
bool BreachTacticsInit(BreachTactics *game, const BreachTacticsMap *map);
// The next required waypoint, or the exit if omitted or completed.
BreachTacticsCell BreachTacticsDestination(const BreachTactics *game);
BreachTacticsTile BreachTacticsTileAt(const BreachTacticsMap *map, BreachTacticsCell cell); // Outside is void.
int BreachTacticsUnitAt(const BreachTactics *game, BreachTacticsCell cell); // -1 when empty.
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
bool BreachTacticsMove(BreachTactics *game, int unitIndex, BreachTacticsCell destination);
bool BreachTacticsCanOpenDoor(const BreachTactics *game, int unitIndex);
bool BreachTacticsOpenDoor(BreachTactics *game, int unitIndex);
const uint8_t *BreachTacticsMovementEdges(const BreachTactics *game);
const uint8_t *BreachTacticsSightEdges(const BreachTactics *game);
bool BreachTacticsGameHasSight(const BreachTactics *game, BreachTacticsCell from, BreachTacticsCell to);
bool BreachTacticsHasSight(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to);

// MARK: - Squad visibility

enum { BreachUnseen, BreachExplored, BreachVisible, BreachFogSamples = 4 };
typedef struct { uint8_t cells[BreachTacticsMaxPath]; } BreachTacticsFog;

// Start with an empty fog on retry. Only living marines contribute sight.
void BreachTacticsUpdateFog(BreachTacticsFog *fog, const BreachTactics *game);
int BreachTacticsVisibility(const BreachTacticsFog *fog, const BreachTacticsMap *map, BreachTacticsCell cell);
// One byte per sample, in deck row order, with soft edges between tiles.
void BreachTacticsFogMask(const BreachTacticsFog *fog, const BreachTacticsMap *map, int level, uint8_t *pixels);

// MARK: - Combat

// Directional cover and sight only, independent of AP, occupancy and hit roll.
int BreachTacticsShotDamage(const BreachTactics *game, BreachTacticsCell from, BreachTacticsCell to);
bool BreachTacticsCanAttack(const BreachTactics *game, int unitIndex, int targetIndex);
// For a legal shot, preview its accuracy in percent and damage on a hit.
int BreachTacticsHitChance(BreachTacticsCell from, BreachTacticsCell to);
int BreachTacticsAttackDamage(const BreachTactics *game, int unitIndex, int targetIndex);
// A miss still fires and spends AP. Only an illegal order returns false.
bool BreachTacticsAttack(BreachTactics *game, int unitIndex, int targetIndex);
typedef struct {
    int unit, target, damage, pathCount; // target -1 means no shot. Zero damage with a target means a miss.
    BreachTacticsCell path[BreachTacticsEnemyAP];
} BreachTacticsEnemyAction;

// Reports the same ordered cell steps and shots applied by the rules.
int BreachTacticsResolveTurn(BreachTactics *game, BreachTacticsEnemyAction out[BreachTacticsMaxUnits]);
void BreachTacticsEndTurn(BreachTactics *game);

#endif
