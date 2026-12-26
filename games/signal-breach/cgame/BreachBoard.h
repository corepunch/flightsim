#pragma once
#import <simd/simd.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif
#import "../game/BreachTactics.h"

// The map borrows its tile and edge arrays from this storage for the whole mission.
typedef struct {
    char tiles[BreachTacticsMaxPath];
    uint8_t movement[BreachTacticsMaxPath], sight[BreachTacticsMaxPath];
    BreachTacticsDoorEdge doorEdges[BreachTacticsMaxWidth];
} BreachBoardStorage;

#ifdef __OBJC__
BOOL BreachLoadGrid(id object, BreachTacticsMap *map, BreachBoardStorage *storage);
#endif

static inline simd_float3 BreachBoardCenter(const BreachTacticsMap *map, BreachTacticsCell cell, float height) {
    return (simd_float3){map->originX + cell.x * BreachTacticsCellMeters,
                         cell.level * BreachTacticsLevelMeters + height,
                         map->originZ + cell.z * BreachTacticsCellMeters};
}
