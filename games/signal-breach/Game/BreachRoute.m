#include "BreachRoute.h"

// Footprint edges are quarter-metre grid coordinates. Midpoints can fall on half a cell.
#define Grid(cells) ((cells) * BreachGridMeters)
#define Gate0Left (-34)
#define Gate0Right (-10)
#define Gate1Left 10
#define Gate1Right 34
#define Gate2Left (-32)
#define Gate2Right (-8)
#define Gate3Left (-13)
#define Gate3Right 13
#define Gap(left, right) Grid((left) + (right)) * .5f, Grid((right) - (left)) * .5f

enum { SpillwayExit = -32, PumpExit = -128, FoundryExit = -204, LiftExit = -296 };

const BreachSector BreachSectors[BreachSectorCount] = {
    {14, Grid(SpillwayExit), Gap(Gate0Left, Gate0Right), {{-8, -3}, {9.8f, -2}}},
    {Grid(SpillwayExit), Grid(PumpExit), Gap(Gate1Left, Gate1Right), {{-9.2f, -24}, {9.4f, -27}}},
    {Grid(PumpExit), Grid(FoundryExit), Gap(Gate2Left, Gate2Right), {{-8.8f, -46}, {8.5f,-47}}},
    {Grid(FoundryExit), Grid(LiftExit), Gap(Gate3Left, Gate3Right), {{-8.5f, -68}, {8.5f,-68}}},
};

enum { NorthBank = 25, SouthBank = -1, BridgeEdge = 20, RouteEdge = BreachRouteHalfCells };
const BreachCrossing BreachSpillwayCrossing = { Grid(NorthBank), Grid(SouthBank), Grid(BridgeEdge) };

#define Footprint(x0,z0,x1,z1,h,kind) {Grid((x0)+(x1))*.5f, Grid((z0)+(z1))*.5f, \
                                      Grid((x1)-(x0)), Grid((z1)-(z0)), h, kind}
#define GateFlanks(left,right,z,approach,departure) \
    Footprint(-RouteEdge,z-1,left,(z)+(approach),1.375f,BreachGateFlank), \
    Footprint(right,(z)-(departure),RouteEdge,z+1,1.375f,BreachGateFlank)
#define Bank(z) Footprint(-RouteEdge,z-1,-BridgeEdge,z+1,1,BreachBankWall), \
                Footprint(BridgeEdge,z-1,RouteEdge,z+1,1,BreachBankWall)

const BreachObstacle BreachObstacles[BreachObstacleCount] = {
    Footprint(-43,31,-26,43,1.25f,BreachCoverObstacle),
    Footprint(11,-17,22,-5,1,BreachCoverObstacle),
    Footprint(34,-26,46,-16,1.25f,BreachCoverObstacle),
    GateFlanks(Gate0Left, Gate0Right, SpillwayExit, 5, 12),
    Footprint(-37,-77,-14,-58,.625f,BreachReactorBase),
    Footprint(-2,-92,14,-71,1.125f,BreachCoverObstacle),
    Footprint(34,-94,44,-74,1.5f,BreachCoverObstacle),
    GateFlanks(Gate1Left, Gate1Right, PumpExit, 12, 8),
    Footprint(20,-154,44,-145,1.125f,BreachCoverObstacle),
    Footprint(-36,-163,-15,-151,1.375f,BreachCoverObstacle),
    Footprint(1,-182,13,-162,1,BreachCoverObstacle),
    Footprint(35,-182,44,-172,1,BreachCoverObstacle),
    GateFlanks(Gate2Left, Gate2Right, FoundryExit, 5, 10),
    Footprint(-43,-250,-28,-234,1.625f,BreachCoverObstacle),
    Footprint(-6,-258,13,-245,1.5f,BreachCoverObstacle),
    Footprint(28,-237,42,-225,1,BreachCoverObstacle),
    GateFlanks(Gate3Left, Gate3Right, LiftExit, 2, 4),
    Bank(NorthBank), Bank(SouthBank),
    Footprint(-BridgeEdge-1,SouthBank,-BridgeEdge+1,NorthBank,1.125f,BreachBridgeRail),
    Footprint(BridgeEdge-1,SouthBank,BridgeEdge+1,NorthBank,1.125f,BreachBridgeRail),
};
