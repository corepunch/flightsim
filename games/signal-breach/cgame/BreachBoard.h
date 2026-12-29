#pragma once
#import <simd/simd.h>
#import "../game/BreachTactics.h"

// The map borrows its tile and edge arrays from this storage for the whole mission.
typedef struct {
    char tiles[BreachTacticsMaxPath];
    uint8_t movement[BreachTacticsMaxPath], sight[BreachTacticsMaxPath];
    uint8_t elevation[BreachTacticsMaxWidth*BreachTacticsMaxHeight];
} BreachBoardStorage;

static inline simd_float3 BreachBoardCenter(const BreachTacticsMap *map, BreachTacticsCell cell, float height) {
    return (simd_float3){map->originX + cell.x * BreachTacticsCellMeters,
                         BreachGroundHeight(map,cell) + height,
                         map->originZ + cell.z * BreachTacticsCellMeters};
}

static inline simd_float3 BreachActorCenter(const BreachTacticsMap *map,GridCell anchor,int side,float height) {
    float offset=BreachFootprintOffset(side);
    return BreachBoardCenter(map,anchor,height)+(simd_float3){offset,0,offset};
}
