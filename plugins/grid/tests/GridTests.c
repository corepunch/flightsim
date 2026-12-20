#include "../Grid.h"
#include <assert.h>
#include <stddef.h>

static bool Passage(const void *context, GridCell from, GridCell to, GridDirection direction) {
    (void)context;
    (void)to;
    return direction < GridUp || (from.x == 1 && from.z == 1);
}

static bool Opaque(const void *context, GridCell cell) {
    const GridCell *wall = context;
    return wall && cell.x == wall->x && cell.z == wall->z;
}

static bool BlockWest(const void *context, GridCell from, GridCell to) {
    (void)context;
    return from.x != to.x;
}

int main(void) {
    const GridSize size = {2, 2, 2};
    const GridCell start = {0, 0, 0}, east = {1, 0, 0}, corner = {1, 1, 0}, upstairs = {1, 1, 1};
    int distance[8], preceding[8], queue[8], costs[8];
    GridCell result[8];
    GridSearch(size, NULL, start, 3, false, Passage, NULL, distance, preceding, queue);
    assert(GridReachable(size, distance, result, costs, 8) == 4);
    assert(costs[0] == 1 && costs[1] == 1 && costs[2] == 2 && costs[3] == 3);
    assert(GridIndex(size, result[3]) == GridIndex(size, upstairs));
    GridPath(size, GridIndex(size, upstairs), 3, preceding, result);
    assert(result[0].x == 1 && result[0].z == 0); // East wins the tie with south.
    assert(result[1].level == 0 && result[2].level == 1);

    uint8_t edges[8] = {0};
    edges[3] = GridSampleEdges(corner, BlockWest, NULL);
    assert(edges[3] == (1 << GridWest));
    assert(GridHasSight(size, edges, start, corner, Opaque, NULL));
    assert(!GridHasSight(size, edges, start, corner, Opaque, &east));
    assert(!GridHasSight(size, edges, corner, start, Opaque, &east));
    assert(!GridHasSight(size, edges, corner, upstairs, Opaque, NULL));
    GridSearch(size, edges, start, 1, false, Passage, NULL, distance, preceding, queue);
    assert(distance[3] == -1 && GridReachable(size, distance, result, costs, 1) == 1);
    return 0;
}
