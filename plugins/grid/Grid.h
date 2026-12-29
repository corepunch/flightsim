#ifndef GRID_H
#define GRID_H

#include <stdbool.h>
#include <stdint.h>

typedef struct { int x, z, level; } GridCell;
typedef struct { int width, height, levels; } GridSize;

// MARK: - Coordinates and edges

typedef enum {
    GridNorth, GridEast, GridSouth, GridWest, GridUp, GridDown,
    GridNorthEast, GridSouthEast, GridSouthWest, GridNorthWest,
} GridDirection;

extern const GridCell GridSteps[10];

static inline bool GridContains(GridSize size, GridCell cell) {
    return cell.x >= 0 && cell.x < size.width && cell.z >= 0 && cell.z < size.height &&
           cell.level >= 0 && cell.level < size.levels;
}

static inline int GridCellCount(GridSize size) {
    return size.width * size.height * size.levels;
}

static inline int GridIndex(GridSize size, GridCell cell) {
    return (cell.level * size.height + cell.z) * size.width + cell.x;
}

static inline GridCell GridCellAt(GridSize size, int index) {
    const int deck = size.width * size.height;
    return (GridCell){index % size.width, (index % deck) / size.width, index / deck};
}

typedef bool (*GridTrace)(const void *context, GridCell from, GridCell to);

// Sample the shared edges to the north and west of a cell. Each pair is stored once.
uint8_t GridSampleEdges(GridCell cell, GridTrace blocked, const void *context);

// MARK: - Movement and sight

typedef bool (*GridPassage)(const void *context, GridCell from, GridCell to, GridDirection direction);
typedef bool (*GridOpacity)(const void *context, GridCell cell);

// Exact single neighboring transition, with the same orthogonal corner rule as GridSearch.
bool GridCanStep(GridSize size,const uint8_t *edgeMask,GridCell from,GridCell to,
                 GridPassage passage,const void *context);

// The grid dimensions must be positive. The three arrays each hold GridCellCount entries.
// Search visits the six orthogonal directions first. If enabled, a diagonal costs one step
// and requires both orthogonal routes around its corner to satisfy passage and edge checks.
// Passage receives only orthogonal directions. Unreached distances and predecessors are -1.
void GridSearch(GridSize size, const uint8_t *edgeMask, GridCell origin, int limit, bool diagonals,
                GridPassage passage, const void *context, int *distance, int *preceding, int *queue);

// Optional solid-hull rejection on the actual segment (including a diagonal),
// after the usual passage and corner checks. A NULL trace is exactly GridSearch.
void GridSearchSwept(GridSize size, const uint8_t *edgeMask, GridCell origin, int limit, bool diagonals,
                     GridPassage passage, GridTrace blocked, const void *context,
                     int *distance, int *preceding, int *queue);

// Copy the path after the origin, indexed by step. The output holds distance[endpoint] cells.
void GridPath(GridSize size, int endpoint, int steps, const int *preceding, GridCell *out);

// Copy reachable cells and their costs in grid index order, excluding the origin.
int GridReachable(GridSize size, const int *distance, GridCell *cells, int *costs, int capacity);

bool GridHasSight(GridSize size, const uint8_t *edgeMask, GridCell from, GridCell to,
                  GridOpacity opaque, const void *context);

#endif
