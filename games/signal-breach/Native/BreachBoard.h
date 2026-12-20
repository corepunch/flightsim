#pragma once
#import "../../../sources/world/World.h"
#import "../Game/BreachTactics.h"

// The map borrows its tile and edge arrays from this storage for the whole mission.
typedef struct {
    char tiles[BreachTacticsMaxPath];
    uint8_t movement[BreachTacticsMaxPath], sight[BreachTacticsMaxPath];
} BreachBoardStorage;

BOOL BreachBoardMake(BreachTacticsMap *map, BreachBoardStorage *storage, id<WorldCollisionV1> collision);

// Collision samples, actor placement and pointer hit testing share one lattice.
static inline simd_float3 BreachBoardCenter(const BreachTacticsMap *map, BreachTacticsCell cell, float height) {
    return (simd_float3){map->originX + cell.x * BreachTacticsCellMeters,
                         cell.level * BreachTacticsLevelMeters + height,
                         map->originZ + cell.z * BreachTacticsCellMeters};
}
