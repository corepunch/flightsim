#import "BreachBoard.h"
#import "../game/BreachRoute.h"

static BOOL Blocked(id<WorldCollisionV1> collision, simd_float3 from, simd_float3 to, WorldTracePurpose purpose) {
    // Movement clears floor trim and reserves the full footprint. A shot can pass over low cover.
    const BOOL moving = purpose == WorldTraceMovement;
    const simd_float3 extent = moving ? (simd_float3){.48f, 0, .48f} : (simd_float3){0};
    const simd_float3 height = {0, moving ? .18f : 1.26f, 0};
    return [collision traceFrom:from + height to:to + height mins:-extent maxs:extent purpose:purpose].hit;
}

typedef struct {
    const BreachTacticsMap *map;
    __unsafe_unretained id<WorldCollisionV1> collision;
    WorldTracePurpose purpose;
} BoardTrace;

static bool BlockedEdge(const void *context, GridCell from, GridCell to) {
    const BoardTrace *trace = context;
    return Blocked(trace->collision, BreachBoardCenter(trace->map, from, 0),
                   BreachBoardCenter(trace->map, to, 0), trace->purpose);
}

static void SampleBoard(BreachTacticsMap *map, BreachBoardStorage *storage, id<WorldCollisionV1> collision) {
    const BoardTrace movement = {map, collision, WorldTraceMovement};
    const BoardTrace sight = {map, collision, WorldTraceSolid};
    for (int z = 0; z < map->height; z++) for (int x = 0; x < map->width; x++) {
        const int i = z * map->width + x;
        const GridCell cell = {x, z, 0};
        const simd_float3 p = BreachBoardCenter(map, cell, 0);
        // A player clip over open water stops a move without granting cover.
        if (!Blocked(collision, p, p, WorldTraceMovement)) storage->tiles[i] = '.';
        else if (Blocked(collision, p, p, WorldTraceSolid)) storage->tiles[i] = '#';
        else {
            const simd_float3 foot = p + (simd_float3){0,.18f,0};
            storage->tiles[i] = [collision traceFrom:foot to:foot mins:0 maxs:0 purpose:WorldTraceSolid].hit ? 'C' : '~';
        }
        storage->movement[i] = GridSampleEdges(cell, BlockedEdge, &movement);
        storage->sight[i] = GridSampleEdges(cell, BlockedEdge, &sight);
    }
}

static BOOL Nearest(const BreachTacticsMap *map, BreachPoint point, BreachTacticsCell *result) {
    float best = INFINITY;
    for (int z = 0; z < map->height; z++) for (int x = 0; x < map->width; x++) {
        if (map->tiles[z * map->width + x] != '.') continue;
        BreachTacticsCell cell = {x,z,0};
        float d = simd_distance_squared(BreachBoardCenter(map, cell, 0), (simd_float3){point.x,0,point.z});
        if (d >= best) continue;
        BOOL taken = NO;
        for (int i = 0; i < map->unitCount; i++) {
            BreachTacticsCell other = map->starts[i].cell;
            if (x == other.x && z == other.z) taken = YES;
        }
        if (!taken) { best = d; *result = cell; }
    }
    return isfinite(best);
}

static BOOL Spawn(BreachTacticsMap *map, BreachPoint point, bool enemy) {
    BreachTacticsCell cell;
    if (map->unitCount >= BreachTacticsMaxUnits || !Nearest(map, point, &cell)) return NO;
    map->starts[map->unitCount++] = (BreachTacticsUnit){
        .cell = cell, .hp = enemy ? 3 : BreachTacticsMaxHP,
        .ap = enemy ? 0 : BreachTacticsMaxAP, .enemy = enemy,
    };
    return YES;
}

BOOL BreachBoardMake(BreachTacticsMap *map, BreachBoardStorage *storage, id<WorldCollisionV1> collision) {
    if (!collision || BreachSectorCount > BreachTacticsMaxDestinations) return NO;
    const float step = BreachTacticsCellMeters;
    const int half = floorf(BreachRouteHalfX / step);
    const int ahead = floorf((BreachStartZ - BreachRouteFarZ) / step);
    *map = (BreachTacticsMap){
        .width = half * 2 + 1, .height = ahead + 1 + (int)floorf((BreachRouteNearZ - BreachStartZ) / step),
        .levels = 1, .originX = -half * step, .originZ = BreachStartZ - ahead * step,
        .tiles = storage->tiles, .edgeMask = storage->movement, .sightMask = storage->sight,
        .requireExtraction = true, .corporal = 0,
    };
    if (map->width > BreachTacticsMaxWidth || map->height > BreachTacticsMaxHeight) return NO;
    SampleBoard(map, storage, collision);
    // The corporal leads a staggered formation with a clear step ahead of each marine.
    const BreachPoint formation[] = {{0,0}, {-2,0}, {2,0}, {-3,1}, {-1,1}, {1,1}, {3,1}};
    for (size_t i = 0; i < sizeof formation / sizeof *formation; i++) {
        BreachPoint start = {BreachStartX + formation[i].x * step, BreachStartZ + formation[i].z * step};
        if (!Spawn(map, start, false)) return NO;
    }
    for (int i = 0; i < BreachSectorCount; i++) {
        BreachSector sector = BreachSectors[i];
        BreachPoint gate = {sector.gateX, sector.exitZ};
        if (!Nearest(map, gate, &map->destinations[i])) return NO;
        map->destinationCount++;
        for (int j = 0; j < BreachSectorSpawnCount; j++)
            if (!Spawn(map, sector.spawns[j], true)) return NO;
    }
    map->exit = map->destinations[map->destinationCount-1];
    storage->tiles[map->exit.z * map->width + map->exit.x] = 'E';
    return YES;
}
