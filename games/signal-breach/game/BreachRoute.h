#pragma once

// Depot dimensions and sector landmarks shared by the bake and the tactical board.
enum { BreachSectorCount = 4, BreachSectorSpawnCount = 2, BreachObstacleCount = 27 };
#define BreachGridMeters .25f
enum { BreachRouteHalfCells = 52 };
#define BreachRouteHalfX (BreachRouteHalfCells * BreachGridMeters)
#define BreachRouteNearZ 14.0f
#define BreachRouteFarZ (-77.0f)
#define BreachStartX 0.0f
#define BreachStartZ 10.0f

typedef struct { float x, z; } BreachPoint;
typedef enum {
    BreachCoverObstacle, BreachGateFlank, BreachBankWall, BreachBridgeRail, BreachReactorBase,
} BreachObstacleKind;
typedef struct { float x, z, w, d, height; BreachObstacleKind kind; } BreachObstacle;
typedef struct { float northZ, southZ, halfWidth; } BreachCrossing;
typedef struct {
    float entryZ, exitZ, gateX, gateHalfWidth;
    BreachPoint spawns[BreachSectorSpawnCount];
} BreachSector;
extern const BreachObstacle BreachObstacles[BreachObstacleCount];
extern const BreachCrossing BreachSpillwayCrossing;
extern const BreachSector BreachSectors[BreachSectorCount];
