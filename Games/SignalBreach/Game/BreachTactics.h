#ifndef BREACH_TACTICS_H
#define BREACH_TACTICS_H

#include <stdbool.h>

enum {
    BreachTacticsWidth = 10, BreachTacticsHeight = 10, BreachTacticsLevels = 2,
    BreachTacticsMaxPath = BreachTacticsWidth * BreachTacticsHeight * BreachTacticsLevels,
    BreachTacticsMaxUnits = 8, BreachTacticsMaxAP = 6, BreachTacticsAttackCost = 2,
    BreachTacticsMaxHP = 5, BreachTacticsRange = 5, BreachTacticsEnemyAP = 4,
};

extern const float BreachTacticsCellMeters, BreachTacticsLevelMeters;

typedef struct { int x, z, level; } BreachTacticsCell;
typedef enum {
    BreachTacticsFloor, BreachTacticsWall, BreachTacticsCover, BreachTacticsExit,
    BreachTacticsVoid, BreachTacticsLift,
} BreachTacticsTile;
typedef enum { BreachTacticsPlaying, BreachTacticsWon, BreachTacticsLost } BreachTacticsStatus;

typedef struct {
    BreachTacticsCell cell;
    int hp, ap;
    bool enemy;
} BreachTacticsUnit;

typedef struct {
    BreachTacticsUnit units[BreachTacticsMaxUnits];
    int unitCount, turn;
    BreachTacticsStatus status;
    BreachTacticsCell exit;
} BreachTactics;

void BreachTacticsInit(BreachTactics *game);
BreachTacticsTile BreachTacticsTileAt(BreachTacticsCell cell); // Outside is void.
int BreachTacticsUnitAt(const BreachTactics *game, BreachTacticsCell cell); // -1 when empty.
// The preview excludes the origin, honors AP and occupancy, and returns -1 if invalid.
// Deck changes occur only between the two matching lift cells and cost one AP.
// Pass NULL for out to obtain only the cost. The selected unit's cell costs 0.
int BreachTacticsPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination,
                     BreachTacticsCell out[BreachTacticsMaxPath]);
bool BreachTacticsMove(BreachTactics *game, int unitIndex, BreachTacticsCell destination);
bool BreachTacticsHasSight(BreachTacticsCell from, BreachTacticsCell to);
bool BreachTacticsCanAttack(const BreachTactics *game, int unitIndex, int targetIndex);
int BreachTacticsAttackDamage(const BreachTactics *game, int unitIndex, int targetIndex);
bool BreachTacticsAttack(BreachTactics *game, int unitIndex, int targetIndex);
typedef struct {
    int unit, target, damage, pathCount; // No shot when target is -1.
    BreachTacticsCell path[BreachTacticsEnemyAP];
} BreachTacticsEnemyAction;

// Reports the same ordered cell steps and shots applied by the rules.
int BreachTacticsResolveTurn(BreachTactics *game, BreachTacticsEnemyAction out[BreachTacticsMaxUnits]);
void BreachTacticsEndTurn(BreachTactics *game);

#endif
