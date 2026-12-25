#include "../Grid.h"
#include <stdlib.h>

// MARK: - Coordinates and edges

const GridCell GridSteps[] = {
    [GridNorth] = {0, -1, 0}, [GridEast] = {1, 0, 0},
    [GridSouth] = {0, 1, 0}, [GridWest] = {-1, 0, 0},
    [GridUp] = {0, 0, 1}, [GridDown] = {0, 0, -1},
    [GridNorthEast] = {1, -1, 0}, [GridSouthEast] = {1, 1, 0},
    [GridSouthWest] = {-1, 1, 0}, [GridNorthWest] = {-1, -1, 0},
};

static bool EdgeBlocked(GridSize size, const uint8_t *mask, GridCell from, GridCell to, GridDirection direction) {
    return mask && ((mask[GridIndex(size, from)] & (1u << direction)) ||
                    (mask[GridIndex(size, to)] & (1u << ((direction + 2) % 4))));
}

uint8_t GridSampleEdges(GridCell cell, GridTrace blocked, const void *context) {
    uint8_t mask = 0;
    if (cell.x > 0 && blocked(context, cell, (GridCell){cell.x - 1, cell.z, cell.level}))
        mask |= 1u << GridWest;
    if (cell.z > 0 && blocked(context, cell, (GridCell){cell.x, cell.z - 1, cell.level}))
        mask |= 1u << GridNorth;
    return mask;
}

// MARK: - Movement

static bool MovementStep(GridSize size, const uint8_t *edgeMask, GridCell from, GridCell to,
                         GridDirection direction, GridPassage passage, const void *context) {
    return (direction >= GridUp || !EdgeBlocked(size, edgeMask, from, to, direction)) &&
           passage(context, from, to, direction);
}

static bool MovementPasses(GridSize size, const uint8_t *edgeMask, GridCell from, GridCell to,
                           GridDirection direction, GridPassage passage, const void *context) {
    if (direction <= GridDown) return MovementStep(size, edgeMask, from, to, direction, passage, context);

    const GridDirection horizontal = to.x > from.x ? GridEast : GridWest;
    const GridDirection vertical = to.z > from.z ? GridSouth : GridNorth;
    const GridCell xSide = {to.x, from.z, from.level}, zSide = {from.x, to.z, from.level};
    return MovementStep(size, edgeMask, from, xSide, horizontal, passage, context) &&
           MovementStep(size, edgeMask, from, zSide, vertical, passage, context) &&
           MovementStep(size, edgeMask, xSide, to, vertical, passage, context) &&
           MovementStep(size, edgeMask, zSide, to, horizontal, passage, context);
}

bool GridCanStep(GridSize size,const uint8_t *edgeMask,GridCell from,GridCell to,
                 GridPassage passage,const void *context) {
    if(!GridContains(size,from)||!GridContains(size,to))return false;
    for(GridDirection d=GridNorth;d<=GridNorthWest;d++) {
        GridCell s=GridSteps[d];
        if(to.x-from.x==s.x && to.z-from.z==s.z && to.level-from.level==s.level)
            return MovementPasses(size,edgeMask,from,to,d,passage,context);
    }
    return false;
}

void GridSearch(GridSize size, const uint8_t *edgeMask, GridCell origin, int limit, bool diagonals,
                GridPassage passage, const void *context, int *distance, int *preceding, int *queue) {
    GridSearchSwept(size,edgeMask,origin,limit,diagonals,passage,NULL,context,distance,preceding,queue);
}

void GridSearchSwept(GridSize size, const uint8_t *edgeMask, GridCell origin, int limit, bool diagonals,
                     GridPassage passage, GridTrace blocked, const void *context,
                     int *distance, int *preceding, int *queue) {
    const int cells = GridCellCount(size);
    for (int i = 0; i < cells; ++i) distance[i] = preceding[i] = -1;
    if (!GridContains(size, origin)) return;
    const int first = GridIndex(size, origin);
    distance[first] = 0;
    const GridDirection last = diagonals ? GridNorthWest : GridDown;
    int count = 0;
    queue[count++] = first;
    for (int j = 0; j < count; ++j) {
        const int from = queue[j], cost = distance[from] + 1;
        if (cost > limit) break;
        const GridCell at = GridCellAt(size, from);
        for (GridDirection direction = GridNorth; direction <= last; ++direction) {
            const GridCell step = GridSteps[direction];
            const GridCell next = {at.x + step.x, at.z + step.z, at.level + step.level};
            if (!GridContains(size, next)) continue;
            const int to = GridIndex(size, next);
            if (distance[to] >= 0 || !MovementPasses(size, edgeMask, at, next, direction, passage, context) ||
                (blocked && blocked(context,at,next))) continue;
            distance[to] = cost;
            preceding[to] = from;
            queue[count++] = to;
        }
    }
}

void GridPath(GridSize size, int endpoint, int steps, const int *preceding, GridCell *out) {
    for (int i = steps - 1; i >= 0; --i) {
        out[i] = GridCellAt(size, endpoint);
        endpoint = preceding[endpoint];
    }
}

int GridReachable(GridSize size, const int *distance, GridCell *cells, int *costs, int capacity) {
    int count = 0;
    for (int i = 0; i < GridCellCount(size) && count < capacity; ++i) {
        if (distance[i] <= 0) continue;
        cells[count] = GridCellAt(size, i);
        costs[count] = distance[i];
        ++count;
    }
    return count;
}

// MARK: - Sight

static bool SightStep(GridSize size, const uint8_t *edgeMask, GridCell from, GridCell to,
                      GridDirection direction, GridOpacity opaque, const void *context) {
    return !opaque(context, to) && !EdgeBlocked(size, edgeMask, from, to, direction);
}

bool GridHasSight(GridSize size, const uint8_t *edgeMask, GridCell from, GridCell to,
                  GridOpacity opaque, const void *context) {
    if (from.level != to.level || !GridContains(size, from) || !GridContains(size, to) ||
        opaque(context, from) || opaque(context, to)) return false;
    const int dx = abs(to.x - from.x), dz = abs(to.z - from.z);
    const int sx = to.x > from.x ? 1 : -1, sz = to.z > from.z ? 1 : -1;
    const GridDirection horizontal = sx > 0 ? GridEast : GridWest, vertical = sz > 0 ? GridSouth : GridNorth;
    for (int crossedX = 0, crossedZ = 0; crossedX < dx || crossedZ < dz;) {
        const int64_t x = (1 + 2 * (int64_t)crossedX) * dz, z = (1 + 2 * (int64_t)crossedZ) * dx;
        const GridCell side = {from.x + sx, from.z, from.level}, end = {from.x, from.z + sz, from.level};
        if (x == z) {
            // Grazing a corner is legal if either route around it is open.
            const GridCell diagonal = {side.x, end.z, from.level};
            if (!(SightStep(size, edgeMask, from, side, horizontal, opaque, context) &&
                  SightStep(size, edgeMask, side, diagonal, vertical, opaque, context)) &&
                !(SightStep(size, edgeMask, from, end, vertical, opaque, context) &&
                  SightStep(size, edgeMask, end, diagonal, horizontal, opaque, context))) return false;
            from = diagonal;
            ++crossedX;
            ++crossedZ;
        } else if (x < z) {
            if (!SightStep(size, edgeMask, from, side, horizontal, opaque, context)) return false;
            from = side;
            ++crossedX;
        } else {
            if (!SightStep(size, edgeMask, from, end, vertical, opaque, context)) return false;
            from = end;
            ++crossedZ;
        }
    }
    return true;
}
