#include "BreachTactics.h"
#include <stddef.h>
#include <math.h>
#include <stdlib.h>

_Static_assert(BreachTacticsMaxUnits<=INT8_MAX && BreachTacticsMaxHP<=UINT8_MAX &&
               BreachTacticsEnemyAP<=UINT8_MAX, "Tactical action fields must represent every legal order");
const float BreachTacticsCellMeters = 1.5f, BreachTacticsLevelMeters = 2.4f, BreachElevationMeters=.15f;

// Exact same role catalog is consumed by spawn validation, AI, combat and native art.
#define BREACH_ROLE_DATA(name,k,art,hp,steps,range,damage,side,kind,ap) \
    [Breach##name##Role]={k,art,hp,steps,range,damage,side,kind,ap},
const BreachRoleDef BreachRoles[BreachRoleCount]={ BREACH_ENEMY_ROWS(BREACH_ROLE_DATA) };
#undef BREACH_ROLE_DATA
static int Range(GridCell a,GridCell b) { return abs(a.x-b.x)>abs(a.z-b.z)?abs(a.x-b.x):abs(a.z-b.z); }

static GridSize TacticsGridSize(const BreachTacticsMap *map) {
    return (GridSize){map->width, map->height, map->levels};
}

static bool Same(BreachTacticsCell a, BreachTacticsCell b) {
    return a.x == b.x && a.z == b.z && a.level == b.level;
}

BreachTacticsTile BreachTacticsTileAt(const BreachTacticsMap *map, BreachTacticsCell cell) {
    if (!map || !GridContains(TacticsGridSize(map),cell) || !map->tiles) return BreachTacticsVoid;
    switch (map->tiles[GridIndex(TacticsGridSize(map),cell)]) {
        case '#': return BreachTacticsWall;
        case 'C': return BreachTacticsCover;
        case 'E': return BreachTacticsExit;
        case 'L': return BreachTacticsLift;
        case '~': return BreachTacticsGap;
        case '.': return BreachTacticsFloor;
        default: return BreachTacticsVoid;
    }
}

static bool Walkable(BreachTacticsTile tile) {
    return tile==BreachTacticsFloor || tile==BreachTacticsExit || tile==BreachTacticsLift;
}

static GridCell Offset(GridCell a,int dx,int dz) { return (GridCell){a.x+dx,a.z+dz,a.level}; }
static bool Inside(GridCell a,int side,GridCell p) {
    return a.level==p.level && p.x>=a.x && p.x-a.x<side && p.z>=a.z && p.z-a.z<side;
}
static bool Overlap(GridCell a,int n,GridCell b,int m) {
    return a.level==b.level && a.x<b.x+m && b.x<a.x+n && a.z<b.z+m && b.z<a.z+n;
}
static bool OpenEdge(const BreachTacticsMap *m,GridCell a,GridCell b,GridDirection dir) {
    if(!m->edgeMask)return true;
    GridSize sz=TacticsGridSize(m);
    return !(m->edgeMask[GridIndex(sz,a)]&(1u<<dir)) && !(m->edgeMask[GridIndex(sz,b)]&(1u<<((dir+2)%4)));
}
// Includes seams inside the bounding square, not merely its outermost corners.
static bool TerrainRise(const BreachTacticsMap *m,GridCell a,GridCell b) {
    if(!m->elevation)return true;
    return abs((int)BreachElevationAt(m,a)-(int)BreachElevationAt(m,b))<=BreachElevationMaxStep;
}
static bool TerrainDiagonal(const BreachTacticsMap *m,GridCell a,GridCell b) {
    if(!m->elevation||a.x==b.x||a.z==b.z)return true;
    // Stair corners are not slopes: route diagonally only on a level 2x2.
    uint8_t h=BreachElevationAt(m,a);
    return h==BreachElevationAt(m,b)&&h==BreachElevationAt(m,(GridCell){a.x,b.z,a.level})&&
           h==BreachElevationAt(m,(GridCell){b.x,a.z,a.level});
}
static bool Fits(const BreachTacticsMap *m,GridCell a,int n) {
    GridSize sz=TacticsGridSize(m);
    if(n<1||n>3||!GridContains(sz,a)||a.x>sz.width-n||a.z>sz.height-n)return false;
    for(int z=0;z<n;z++)for(int x=0;x<n;x++) {
        GridCell p=Offset(a,x,z);
        if(!Walkable(BreachTacticsTileAt(m,p)) || (n>1 && BreachElevationAt(m,p)!=BreachElevationAt(m,a)) ||
           (x && !OpenEdge(m,Offset(p,-1,0),p,GridEast)) ||
           (z && !OpenEdge(m,Offset(p,0,-1),p,GridSouth)))return false;
    }
    return true;
}
static bool HullOpen(const BreachTacticsMap *map,int n,GridCell a,GridCell b) {
    return n==1 || !map->hullBlocked || !map->hullBlocked(map,n,a,b);
}

bool BreachTacticsInit(BreachTactics *game, const BreachTacticsMap *map) {
    if (!game) return false;
    *game=(BreachTactics){.status=BreachTacticsLost};
    if (!map || !map->tiles || map->width<1 || map->width>BreachTacticsMaxWidth ||
        map->height<1 || map->height>BreachTacticsMaxHeight ||
        map->levels<1 || map->levels>BreachTacticsMaxLevels || (map->elevation&&map->levels!=1) ||
        map->unitCount<1 || map->unitCount>BreachTacticsMaxUnits ||
        !isfinite(map->originX) || !isfinite(map->originZ) ||
        BreachTacticsTileAt(map,map->exit)!=BreachTacticsExit) return false;
    for (int i=0; i<GridCellCount(TacticsGridSize(map)); ++i) {
        const BreachTacticsCell cell=GridCellAt(TacticsGridSize(map),i);
        switch (map->tiles[i]) {
            case ' ': case '.': case '#': case 'C': case '~': break;
            case 'E': if (!Same(cell,map->exit)) return false; break;
            case 'L':
                if (BreachTacticsTileAt(map,(BreachTacticsCell){cell.x,cell.z,cell.level+1})!=BreachTacticsLift &&
                    BreachTacticsTileAt(map,(BreachTacticsCell){cell.x,cell.z,cell.level-1})!=BreachTacticsLift) return false;
                break;
            default: return false;
        }
        if(map->elevation&&map->elevation[i]>BreachElevationMax)return false;
        if ((map->edgeMask && map->edgeMask[i]>15) || (map->sightMask && map->sightMask[i]>15)) return false;
    }
    if (map->destinationCount<0 || map->destinationCount>BreachTacticsMaxDestinations ||
        (map->destinationCount && !Same(map->destinations[map->destinationCount-1],map->exit))) return false;
    for (int i=0; i<map->destinationCount; ++i) {
        const BreachTacticsCell waypoint=map->destinations[i];
        if (!Walkable(BreachTacticsTileAt(map,waypoint))) return false;
        BreachObjective obj=map->objectives[i];
        if(obj.kind>BreachUse || (obj.kind==BreachSecure &&
           (obj.subject>=map->unitCount || !map->starts[obj.subject].enemy)))return false;
        for (int j=0; j<i; ++j) if (Same(waypoint,map->destinations[j])) return false;
    }
    if (map->corporal<0 || map->corporal>=map->unitCount || map->starts[map->corporal].enemy) return false;
    for (int i=0; i<map->unitCount; ++i) {
        const BreachTacticsUnit unit=map->starts[i];
        int n=BreachFootprintSide(unit);
        if (!Fits(map,unit.cell,n) || !HullOpen(map,n,unit.cell,unit.cell) || Inside(unit.cell,n,map->exit) ||
            unit.role>=BreachRoleCount || unit.hp<=0 || unit.hp>BreachTacticsMaxHP || unit.ap<0 || unit.ap>BreachTacticsMaxAP) return false;
        for (int j=0; j<i; ++j) if (Overlap(unit.cell,n,map->starts[j].cell,BreachFootprintSide(map->starts[j]))) return false;
    }
    if((uint32_t)map->heldUnits>>map->unitCount)return false;
    for(int i=0;i<map->unitCount;i++)
        if((map->heldUnits&(1u<<i))&&!map->starts[i].enemy)return false;
    *game=(BreachTactics){.heldUnits=map->heldUnits,.map=map,.exit=map->exit,.turn=1,.unitCount=map->unitCount};
    for (int i=0; i<map->unitCount; ++i) {
        game->units[i]=map->starts[i];
        if(game->heldUnits&(1u<<i))game->units[i].hp=0;
    }
    return true;
}

static bool Live(const BreachTactics *game, int index) {
    return index >= 0 && index < game->unitCount && game->units[index].hp > 0;
}

int BreachTacticsUnitAt(const BreachTactics *game, BreachTacticsCell cell) {
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i) && Inside(game->units[i].cell,BreachFootprintSide(game->units[i]),cell)) return i;
    return -1;
}

typedef struct {
    int distance[BreachTacticsMaxPath], preceding[BreachTacticsMaxPath];
} Paths;

typedef struct {
    const BreachTactics *game;
    int mover;
} Movement;

static bool Unoccupied(const BreachTactics *g,int except,GridCell a,int side) {
    for(int i=0;i<g->unitCount;i++)if(i!=except && Live(g,i) &&
        Overlap(a,side,g->units[i].cell,BreachFootprintSide(g->units[i])))return false;
    return true;
}
static bool Passage(const void *context,GridCell from,GridCell to,GridDirection dir) {
    const Movement *v=context;const BreachTactics *g=v->game;const BreachTacticsMap *m=g->map;
    int n=BreachFootprintSide(g->units[v->mover]);
    if(!Fits(m,to,n) || !Unoccupied(g,v->mover,to,n))return false;
    // GridSearch supplies each orthogonal limb of a diagonal. Every offset
    // must clear its seam; vertical motion needs a full matching cabin.
    for(int z=0;z<n;z++)for(int x=0;x<n;x++) {
        GridCell a=Offset(from,x,z),b=Offset(to,x,z);
        if(dir==GridUp || dir==GridDown) {
            if(BreachTacticsTileAt(m,a)!=BreachTacticsLift || BreachTacticsTileAt(m,b)!=BreachTacticsLift)return false;
        } else if(!OpenEdge(m,a,b,dir)||!TerrainRise(m,a,b)||(n>1&&BreachElevationAt(m,a)!=BreachElevationAt(m,b)))return false;
    }
    return true;
}
static bool HullSegmentBlocked(const void *context,GridCell from,GridCell to) {
    const Movement *v=context;
    return !TerrainDiagonal(v->game->map,from,to)||!HullOpen(v->game->map,BreachFootprintSide(v->game->units[v->mover]),from,to);
}

bool BreachTacticsCanStep(const BreachTactics *game,int actor,GridCell a,GridCell b) {
    if(!game || !game->map || !Live(game,actor))return false;
    int side=BreachFootprintSide(game->units[actor]);const Movement v={game,actor};
    return Fits(game->map,a,side) && Unoccupied(game,actor,a,side) &&
           GridCanStep(TacticsGridSize(game->map),NULL,a,b,Passage,&v) && !HullSegmentBlocked(&v,a,b);
}

static void Search(const BreachTactics *game, int unitIndex, int limit, Paths *paths) {
    int queue[BreachTacticsMaxPath];
    const Movement movement = {game, unitIndex};
    GridSearchSwept(TacticsGridSize(game->map), NULL, game->units[unitIndex].cell,limit,true,Passage,
               (game->map->elevation||(BreachFootprintSide(game->units[unitIndex])>1 && game->map->hullBlocked)) ? HullSegmentBlocked : NULL,&movement,
               paths->distance, paths->preceding, queue);
}

static int FindPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination, Paths *paths) {
    const BreachTacticsMap *map=game->map;
    if (!map || game->status!=BreachTacticsPlaying || !Live(game,unitIndex) ||
        game->units[unitIndex].enemy || !GridContains(TacticsGridSize(map),destination)) return -1;
    const BreachTacticsUnit unit=game->units[unitIndex];
    Search(game,unitIndex,unit.ap,paths);
    return paths->distance[GridIndex(TacticsGridSize(map),destination)];
}

int BreachTacticsPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination,
                     BreachTacticsCell *out) {
    Paths paths;
    const int steps=FindPath(game,unitIndex,destination,&paths);
    if (out && steps>0) {
        const GridSize size = TacticsGridSize(game->map);
        GridPath(size, GridIndex(size, destination), steps, paths.preceding, out);
    }
    return steps;
}

int BreachTacticsReachable(const BreachTactics *game, int unitIndex, BreachTacticsCell *cells, int *apRemaining, int capacity) {
    if (!game || !game->map || game->status!=BreachTacticsPlaying || !Live(game,unitIndex) ||
        game->units[unitIndex].enemy || capacity<=0 || !cells || !apRemaining) return 0;
    Paths paths;
    const BreachTacticsUnit unit=game->units[unitIndex];
    Search(game,unitIndex,unit.ap,&paths);
    const int total = GridReachable(TacticsGridSize(game->map), paths.distance, cells, apRemaining, capacity);
    for (int i = 0; i < total; ++i) apRemaining[i] = unit.ap - apRemaining[i];
    return total;
}

BreachTacticsCell BreachTacticsDestination(const BreachTactics *game) {
    return game->map && game->destinationIndex<game->map->destinationCount
        ? game->map->destinations[game->destinationIndex] : game->exit;
}

static bool RallyPassage(const void *context,GridCell from,GridCell to,GridDirection direction) {
    (void)direction;
    const BreachTacticsMap *map=context;
    return Walkable(BreachTacticsTileAt(map,to)) && TerrainRise(map,from,to);
}

static bool WithinRallyReach(const BreachTacticsMap *map,GridCell from,GridCell station) {
    if(from.level!=station.level || Range(from,station)>2 || !TerrainRise(map,from,station))return false;
    if(Same(from,station))return true;
    const GridSize size=TacticsGridSize(map);
    if(TerrainDiagonal(map,from,station) &&
       GridCanStep(size,map->edgeMask,from,station,RallyPassage,map))return true;
    // Ignore actors while checking the room geometry. Another marine must
    // occupy the station itself, so movement occupancy would reject a rally.
    for(int z=-1;z<=1;z++)for(int x=-1;x<=1;x++){
        GridCell middle=Offset(from,x,z);
        if(!GridContains(size,middle) || Range(middle,station)!=1)continue;
        if(TerrainDiagonal(map,from,middle) && TerrainDiagonal(map,middle,station) &&
           GridCanStep(size,map->edgeMask,from,middle,RallyPassage,map) &&
           GridCanStep(size,map->edgeMask,middle,station,RallyPassage,map))return true;
    }
    return false;
}

static void Evaluate(BreachTactics *game) {
    if (!Live(game,game->map->corporal)) { game->status=BreachTacticsLost; return; }
    const int checkpoints=game->map->destinationCount;
    int alive=0;
    for(int u=0;u<game->unitCount;u++)if(!game->units[u].enemy&&Live(game,u))alive++;
    for(int j=game->destinationIndex;j<checkpoints;j++)if(game->map->objectives[j].kind==BreachRally && alive<2) {
        game->status=BreachTacticsLost;return;
    }
    // A named defender (including a still-held vent slot) must actually be gone;
    // a rendezvous requires two living marines at the station at the same time.
    if(game->destinationIndex<checkpoints) {
        int j=game->destinationIndex;BreachObjective obj=game->map->objectives[j];
        GridCell cell=game->map->destinations[j];int near=0;bool occupied=false;
        for(int u=0;u<game->unitCount;u++)if(!game->units[u].enemy&&Live(game,u)){
            GridCell p=game->units[u].cell;
            if(obj.kind==BreachRally && WithinRallyReach(game->map,p,cell))near++;
            if(Same(p,cell))occupied=true;
        }
        if(occupied&&((obj.kind==BreachRally&&near>=2) || (obj.kind==BreachSecure&&
            !(game->heldUnits&(1u<<obj.subject))&&!Live(game,obj.subject))))game->destinationIndex++;
    }
    if (checkpoints && game->destinationIndex==checkpoints) { game->status=BreachTacticsWon; return; }
    bool opposition=game->heldUnits!=0;
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i)) {
            const BreachTacticsUnit unit=game->units[i];
            if (unit.enemy) opposition=true;
            else if (!checkpoints && Same(unit.cell,game->exit)) { game->status=BreachTacticsWon; return; }
        }
    if (!opposition && !checkpoints && !game->map->requireExtraction) game->status=BreachTacticsWon;
}

bool BreachTacticsCanUse(const BreachTactics *g,int u) {
    if(!g||!g->map||g->status!=BreachTacticsPlaying||!Live(g,u)||g->units[u].enemy||g->units[u].ap<1||
       g->destinationIndex>=g->map->destinationCount||g->map->objectives[g->destinationIndex].kind!=BreachUse)return false;
    GridCell a=g->units[u].cell,b=BreachTacticsDestination(g);
    return a.level==b.level && Range(a,b)<=1 && TerrainRise(g->map,a,b) && BreachTacticsHasSight(g->map,a,b);
}
bool BreachTacticsUse(BreachTactics *g,int u){
    if(!BreachTacticsCanUse(g,u))return false;
    g->units[u].ap--;g->destinationIndex++;Evaluate(g);return true;
}

static void AdvanceDestinations(BreachTactics *game, const Paths *paths, BreachTacticsCell destination) {
    const BreachTacticsMap *map=game->map;
    if (!map->destinationCount) return;
    int crossed[BreachTacticsMaxDestinations]={0};
    const int endpoint=GridIndex(TacticsGridSize(map),destination);
    for (int i=endpoint; paths->distance[i]>0; i=paths->preceding[i]) {
        const BreachTacticsCell at=GridCellAt(TacticsGridSize(map),i);
        for (int checkpoint=game->destinationIndex; checkpoint<map->destinationCount; ++checkpoint) {
            if (map->objectives[checkpoint].kind==BreachVisit && Same(at,map->destinations[checkpoint])) {
                // Extraction ends the movement; ordinary waypoints can be passed along the path.
                if (checkpoint<map->destinationCount-1 || i==endpoint)
                    crossed[checkpoint]=paths->distance[i];
                break;
            }
        }
    }
    int previous=0;
    while (game->destinationIndex<map->destinationCount && crossed[game->destinationIndex]>previous)
        previous=crossed[game->destinationIndex++];
}

int BreachTacticsCommitMove(BreachTactics *game,int unitIndex,BreachTacticsCell destination,
                            BreachTacticsCell *origin,BreachTacticsCell *out) {
    if(!game)return 0;
    Paths paths;
    const int steps=FindPath(game,unitIndex,destination,&paths);
    if (steps<=0) return 0;
    if(origin)*origin=game->units[unitIndex].cell;
    if(out) {
        GridSize size=TacticsGridSize(game->map);
        GridPath(size,GridIndex(size,destination),steps,paths.preceding,out);
    }
    AdvanceDestinations(game,&paths,destination);
    game->units[unitIndex].cell=destination;
    game->units[unitIndex].ap-=steps;
    Evaluate(game);
    return steps;
}
bool BreachTacticsMove(BreachTactics *game,int index,BreachTacticsCell destination) {
    return BreachTacticsCommitMove(game,index,destination,NULL,NULL)>0;
}
bool BreachTacticsSpawnHeld(BreachTactics *game,uint16_t slots) {
    if(!game||!game->map||!slots||(slots&~game->map->heldUnits))return false;
    uint16_t pending=slots&game->heldUnits;
    for(int i=0;i<game->unitCount;i++)if(pending&(1u<<i))
        {
            BreachTacticsUnit u=game->map->starts[i];int n=BreachFootprintSide(u);
            if(!Fits(game->map,u.cell,n)||!HullOpen(game->map,n,u.cell,u.cell)||!Unoccupied(game,i,u.cell,n))return false;
        }
    for(int i=0;i<game->unitCount;i++)if(pending&(1u<<i))
        game->units[i]=game->map->starts[i];
    game->heldUnits&=~pending;
    if(game->map->telegraphArrivals)game->freshArrivals|=pending;
    return true;
}

static bool Opaque(const void *context, GridCell cell) {
    const BreachTacticsTile tile = BreachTacticsTileAt(context, cell);
    return tile == BreachTacticsWall || tile == BreachTacticsVoid;
}

typedef struct { const BreachTacticsMap *map; GridCell from,to; } RaisedSight;
static bool RaisedOpaque(const void *opaque,GridCell p) {
    const RaisedSight *v=opaque;const BreachTacticsMap *m=v->map;
    if(Opaque(m,p))return true;
    if(BreachTacticsTileAt(m,p)!=BreachTacticsCover || Same(p,v->from)||Same(p,v->to))return false;
    // Compare the entire physical cover slab, not just its centre. On an
    // uphill sight line the entry face may block even when the centre clears.
    // The cooker uses .72m half-width in a 1.5m cell. Clip symmetrically so
    // reversing a lane cannot disagree about visibility.
    const float start[2]={v->from.x,v->from.z};
    const float delta[2]={v->to.x-v->from.x,v->to.z-v->from.z};
    const float mid[2]={p.x,p.z};
    float entry=0,exit=1;
    for(int axis=0;axis<2;++axis) {
        float a=mid[axis]-.48f-start[axis],b=mid[axis]+.48f-start[axis];
        if(!delta[axis]){if(a>0||b<0)return false;continue;}
        float u=a/delta[axis],w=b/delta[axis];
        entry=fmaxf(entry,fminf(u,w));exit=fminf(exit,fmaxf(u,w));
        if(entry>exit)return false;
    }
    const float from=BreachGroundHeight(m,v->from),to=BreachGroundHeight(m,v->to);
    const float lowest=1.26f+from+(to-from)*(to>=from?entry:exit);
    return BreachGroundHeight(m,p)+.84f > lowest;
}
bool BreachTacticsHasSight(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to) {
    if(!map)return false;
    const uint8_t *edges=map->sightMask?map->sightMask:map->edgeMask;
    if(!map->elevation)return GridHasSight(TacticsGridSize(map),edges,from,to,Opaque,map);
    const RaisedSight sight={map,from,to};
    return GridHasSight(TacticsGridSize(map),edges,from,to,RaisedOpaque,&sight);
}

// MARK: - Squad visibility

int BreachTacticsVisibility(const BreachTacticsFog *fog, const BreachTacticsMap *map, BreachTacticsCell cell) {
    const GridSize size=TacticsGridSize(map);
    return GridContains(size,cell) ? fog->cells[GridIndex(size,cell)] : BreachUnseen;
}

int BreachTacticsFootprintVisibility(const BreachTacticsFog *fog,const BreachTacticsMap *map,
                                      BreachTacticsUnit unit,GridCell *visibleCell) {
    int best=BreachUnseen,n=BreachFootprintSide(unit);
    if(visibleCell)*visibleCell=unit.cell;
    for(int z=0;z<n;z++)for(int x=0;x<n;x++) {
        GridCell p=Offset(unit.cell,x,z);int v=BreachTacticsVisibility(fog,map,p);
        if(v>best) { best=v;if(visibleCell)*visibleCell=p;if(v==BreachVisible)return v; }
    }
    return best;
}
void BreachTacticsUpdateFog(BreachTacticsFog *fog, const BreachTactics *game) {
    const BreachTacticsMap *map=game->map;
    const GridSize size=TacticsGridSize(map);
    const int count=GridCellCount(size);
    for (int i=0;i<count;i++)
        if (fog->cells[i]==BreachVisible) fog->cells[i]=BreachExplored;
    for (int u=0;u<game->unitCount;u++) {
        const BreachTacticsUnit unit=game->units[u];
        if (unit.enemy || unit.hp<=0) continue;
        for (int i=0;i<count;i++) {
            if (fog->cells[i]==BreachVisible) continue;
            const GridCell cell=GridCellAt(size,i);
            if (!BreachTacticsHasSight(map,unit.cell,cell)) continue;
            fog->cells[i]=BreachVisible;
            // Show the obstruction at the end of a sight line without seeing through it.
            for (int k=GridNorth;k<=GridWest;k++) {
                const GridCell side={cell.x+GridSteps[k].x,cell.z+GridSteps[k].z,cell.level};
                if (BreachTacticsTileAt(map,side)==BreachTacticsWall)
                    fog->cells[GridIndex(size,side)]=BreachVisible;
            }
        }
    }
}

void BreachTacticsFogMask(const BreachTacticsFog *fog, const BreachTacticsMap *map, int level, uint8_t *pixels) {
    const int n=BreachFogSamples, stride=map->width*n;
    for (int z=0;z<map->height;z++) for (int x=0;x<map->width;x++) {
        // Keep the central samples exact. Feather only the outer quarter of each tile.
        int shade[3][3];
        for (int j=0;j<3;j++) for (int i=0;i<3;i++) {
            const GridCell cell={x+i-1,z+j-1,level};
            const int state=BreachTacticsVisibility(fog,map,cell);
            shade[j][i]=state==BreachVisible ? 255 : state==BreachExplored ? 85 : 0;
        }
        for (int j=0;j<n;j++) for (int i=0;i<n;i++) {
            const int a=i==0 ? 0 : i==n-1 ? 2 : 1, b=j==0 ? 0 : j==n-1 ? 2 : 1;
            pixels[(z*n+j)*stride+x*n+i]=(9*shade[1][1]+3*(shade[b][1]+shade[1][a])+shade[b][a]+8)/16;
        }
    }
}

// MARK: - Combat

static int ProjectileDamage(const BreachTacticsMap *map,GridCell from,GridCell to,int openDamage,int coverCap) {
    if (!BreachTacticsHasSight(map,from,to)) return 0;
    // Low cover protects only the neighbor immediately between the two cells.
    const int dx=from.x-to.x, dz=from.z-to.z;
    for (GridDirection k=GridNorth; k<=GridWest; ++k) {
        const BreachTacticsCell step=GridSteps[k];
        if (step.x*dx+step.z*dz>0 &&
            BreachTacticsTileAt(map,(BreachTacticsCell){to.x+step.x,to.z+step.z,to.level})==BreachTacticsCover)
            return openDamage<coverCap?openDamage:coverCap;
    }
    return openDamage;
}

typedef struct { const BreachTactics *game;int attacker,target; } ContactLane;
static bool ContactPasses(const void *ctx,GridCell a,GridCell b,GridDirection direction) {
    (void)direction;const ContactLane *l=ctx;
    if(!TerrainRise(l->game->map,a,b))return false;
    const int actor=BreachTacticsUnitAt(l->game,b);
    return (actor<0 || actor==l->attacker || actor==l->target) && Walkable(BreachTacticsTileAt(l->game->map,b));
}
static int EnemyImpact(const ContactLane *l,int role,GridCell from,GridCell to) {
    const BreachTacticsMap *map=l->game->map;const BreachRoleDef def=BreachRoles[role];
    if(Range(from,to)>def.range)return 0;
    if(def.attackKind==BreachContact) {
        // A glass wall may pass sight but not a claw. Diagonal contact must
        // clear both orthogonal shoulders, exactly like a one-tile crossing.
        return TerrainDiagonal(map,from,to) && BreachTacticsHasSight(map,from,to) &&
               GridCanStep(TacticsGridSize(map),map->edgeMask,from,to,ContactPasses,l) ? def.damage : 0;
    }
    return ProjectileDamage(map,from,to,def.damage,BreachEnemyCoverCap);
}
// Do not aim through another tile of the same creature. Otherwise selecting
// an interior tile would bypass a whole, genuinely covered facing.
static bool Exposed(GridCell anchor,int side,GridCell end,GridCell toward) {
    if(side==1)return true;
    int x=toward.x-end.x,z=toward.z-end.z,dx=abs(x),dz=abs(z);
    return (dx>=dz && dx && !Inside(anchor,side,Offset(end,x>0?1:-1,0))) ||
           (dz>=dx && dz && !Inside(anchor,side,Offset(end,0,z>0?1:-1)));
}
// Evaluate real exposed lanes. Resolve ties in fixed local row order so previews,
// recorded events and native playback all use the same shot without advancing RNG.
BreachAttackLine BreachTacticsAttackLine(const BreachTactics *game,int attacker,GridCell origin,int victim) {
    if(!game || !game->map || !Live(game,attacker) || !Live(game,victim))return (BreachAttackLine){0};
    BreachTacticsUnit shooter=game->units[attacker],target=game->units[victim];shooter.cell=origin;
    const BreachTacticsMap *map=game->map;const ContactLane contact={game,attacker,victim};
    BreachAttackLine best={.from=shooter.cell,.to=target.cell};
    int a=BreachFootprintSide(shooter),b=BreachFootprintSide(target);
    if(!a||!b || shooter.cell.level!=target.cell.level || shooter.enemy==target.enemy)return best;
    for(int z=0;z<a;z++)for(int x=0;x<a;x++)for(int t=0;t<b;t++)for(int j=0;j<b;j++) {
        GridCell from=Offset(shooter.cell,x,z),to=Offset(target.cell,j,t);
        if(!Exposed(shooter.cell,a,from,to)||!Exposed(target.cell,b,to,from))continue;
        int d=shooter.enemy?EnemyImpact(&contact,shooter.role,from,to):ProjectileDamage(map,from,to,BreachPulseDamage,BreachPulseCoverDamage);
        if(!d)continue;
        int c=shooter.enemy && BreachRoles[shooter.role].attackKind==BreachContact ? 100:BreachTacticsHitChance(from,to);
        if(d*c>best.damage*best.chance)best=(BreachAttackLine){from,to,d,c};
    }
    return best;
}
uint8_t BreachTacticsAttackLane(BreachAttackLine line,BreachTacticsUnit from,BreachTacticsUnit to) {
    int a=(line.from.z-from.cell.z)*BreachFootprintSide(from)+line.from.x-from.cell.x;
    int b=(line.to.z-to.cell.z)*BreachFootprintSide(to)+line.to.x-to.cell.x;
    return (uint8_t)((a<<4)|b);
}
static BreachAttackLine AttackLine(const BreachTactics *game,int u,int t) {
    if(!game || game->status!=BreachTacticsPlaying || !Live(game,u) || !Live(game,t) ||
       game->units[u].ap<(game->units[u].enemy?BreachHostileAttackCost:BreachTacticsAttackCost))return (BreachAttackLine){0};
    return BreachTacticsAttackLine(game,u,game->units[u].cell,t);
}
int BreachTacticsAttackDamage(const BreachTactics *game,int u,int t) {
    if(!game || !Live(game,u) || game->units[u].enemy)return 0;
    return AttackLine(game,u,t).damage;
}

bool BreachTacticsCanAttack(const BreachTactics *game, int unitIndex, int targetIndex) {
    return BreachTacticsAttackDamage(game,unitIndex,targetIndex)>0;
}

static int BeyondGuaranteedRange(BreachTacticsCell from, BreachTacticsCell to) {
    const int beyond=abs(from.x-to.x)+abs(from.z-to.z)-BreachGuaranteedManhattan;
    return beyond>0 ? beyond : 0;
}

int BreachTacticsHitChance(BreachTacticsCell from, BreachTacticsCell to) {
    const int beyond=BeyondGuaranteedRange(from,to);
    if (beyond<=0) return 100;
    if (beyond<=BreachLinearCells) return 100-BreachLossPerCell*beyond;
    // Match the linear endpoint, then taper with inverse distance.
    const int chance=(100-BreachLossPerCell*BreachLinearCells)*BreachLinearCells/beyond;
    return chance>BreachMinimumHitPct ? chance : BreachMinimumHitPct;
}

static int CommitAttack(BreachTactics *game, int unitIndex, int targetIndex, BreachAttackLine line) {
    BreachTacticsUnit *shooter=&game->units[unitIndex];
    BreachTacticsUnit *target=&game->units[targetIndex];
    shooter->ap-=shooter->enemy?BreachHostileAttackCost:BreachTacticsAttackCost;
    const int damage=line.damage;
    if(!shooter->enemy || BreachRoles[shooter->role].attackKind!=BreachContact) {
        // Draw once per committed shot, independent of animation and AI previews.
        game->shotSeed=game->shotSeed*1664525u+1013904223u;
        const int roll=(int)(((uint64_t)game->shotSeed*100)>>32);
        int chance=line.chance;
        // A Lantern tags for another nearby ally, never itself. One spotter bonus
        // per shot, with actual sight required by both units; no extra target scan in HUD.
        if(shooter->enemy && chance<100)for(int k=0;k<game->unitCount;k++){
            BreachTacticsUnit eye=game->units[k];
            if(k!=unitIndex&&eye.enemy&&eye.role==BreachLanternRole&&eye.hp>0&&eye.cell.level==line.from.level && Range(eye.cell,line.from)<=BreachLanternSupportRange&&
                BreachTacticsHasSight(game->map,eye.cell,line.to)){chance+=BreachLanternBonus;break;}
        }
        if (roll>=chance) return 0;
    }
    if(shooter->enemy&&shooter->role==BreachClampRole)game->pinned|=(uint16_t)(1u<<targetIndex);
    target->hp=target->hp>damage?target->hp-damage:0;
    if (!target->hp) { target->ap=0;game->chargeCell[targetIndex]=0; }
    Evaluate(game);
    return damage;
}

bool BreachTacticsAttack(BreachTactics *game, int unitIndex, int targetIndex) {
    BreachAttackLine line=AttackLine(game,unitIndex,targetIndex);
    if (!line.damage || game->units[unitIndex].enemy) return false;
    CommitAttack(game,unitIndex,targetIndex,line);
    return true;
}

static int EnemyTarget(const BreachTactics *game, int enemy) {
    int best=-1;
    for (int k=0; k<game->unitCount; ++k)
        if (AttackLine(game,enemy,k).damage>0 && (best<0 || game->units[k].hp<game->units[best].hp)) best=k;
    return best;
}

// Keep a clear shot, but spend spare AP to improve accuracy or flank cover.
static int BetterShot(const BreachTactics *game,int shooter,const Paths *paths,int origin,int target) {
    const GridSize size=TacticsGridSize(game->map);
    int best=origin;
    BreachAttackLine bestLine=BreachTacticsAttackLine(game,shooter,game->units[shooter].cell,target);
    int score=bestLine.damage*bestLine.chance;
    for (int i=0;i<GridCellCount(size);++i) {
        if (paths->distance[i]<=0) continue;
        const BreachTacticsCell cell=GridCellAt(size,i);
        BreachAttackLine line=BreachTacticsAttackLine(game,shooter,cell,target);
        int value=line.damage*line.chance;
        if (value<score) continue;
        if (value==score) {
            // Close the distance even where long-range accuracy rounds to the same percent.
            const int range=BeyondGuaranteedRange(line.from,line.to), previous=BeyondGuaranteedRange(bestLine.from,bestLine.to);
            if (range>previous || (range==previous && paths->distance[i]>=paths->distance[best])) continue;
        }
        best=i;
        bestLine=line;
        score=value;
    }
    return best;
}

static int FirstSight(const BreachTactics *game,int shooter,const Paths *paths) {
    const BreachTacticsMap *map=game->map;
    int goal=-1;
    // Find the closest reachable attack position, including those beyond this turn.
    for (int i=0; i<GridCellCount(TacticsGridSize(map)); ++i) {
        if (paths->distance[i]<=0 || (goal>=0 && paths->distance[i]>=paths->distance[goal])) continue;
        GridCell cell=GridCellAt(TacticsGridSize(map),i);
        for (int j=0; j<game->unitCount; ++j)
            if (Live(game,j) && !game->units[j].enemy &&
                BreachTacticsAttackLine(game,shooter,cell,j).damage>0) {
                goal=i;
                break;
            }
    }
    return goal;
}

static void EnemyMove(BreachTactics *game, int enemy, int target, BreachTacticsEnemyAction *action) {
    BreachTacticsUnit *unit=&game->units[enemy];
    const BreachTacticsMap *map=game->map;
    const int origin=GridIndex(TacticsGridSize(map),unit->cell);
    int stride=BreachRoles[unit->role].stride;
    if(!stride)return;
    const bool contact=BreachRoles[unit->role].attackKind==BreachContact;
    if(target>=0 && contact)return; // a legal exposed edge is already in reach
    const int spare=unit->ap-BreachHostileAttackCost;
    const int aimBudget=spare<stride?spare:stride;
    Paths p;
    // Ranged defenders keep their original engagement horizon. A melee
    // creature must find an actual contact point, not stall outside shot range.
    int limit=contact?GridCellCount(TacticsGridSize(map)):2*BreachTacticsEnemyAP;
    Search(game,enemy,target>=0 ? aimBudget : limit,&p);
    int goal=target>=0 ? BetterShot(game,enemy,&p,origin,target) : FirstSight(game,enemy,&p);
    if (goal<0) return;
    const int budget=p.distance[goal]<=aimBudget?aimBudget:stride;
    while (p.distance[goal]>budget) goal=p.preceding[goal];
    if (goal!=origin) {
        unit->cell=GridCellAt(TacticsGridSize(map),goal);
        unit->ap-=p.distance[goal];
        action->pathCount=p.distance[goal];
        GridPath(TacticsGridSize(map), goal, action->pathCount, p.preceding, action->path);
    }
}

bool BreachTacticsChargeCell(const BreachTactics *game,int actor,GridCell *cell) {
    if(!game || !game->map || !Live(game,actor) || !game->chargeCell[actor])return false;
    int index=game->chargeCell[actor]-1;GridSize size=TacticsGridSize(game->map);
    if(index>=GridCellCount(size))return false;
    if(cell)*cell=GridCellAt(size,index);
    return true;
}

int BreachTacticsResolveTurnObserving(BreachTactics *game,BreachTacticsEnemyAction out[BreachTacticsMaxUnits], BreachTacticsMoveObserver observer,void *ctx) {
    if (game->status!=BreachTacticsPlaying) return 0;
    int count=0; const uint16_t heldAtStart=game->heldUnits|game->freshArrivals; game->freshArrivals=0;
    for (int i=0; i<game->unitCount && game->status==BreachTacticsPlaying; ++i) {
        if ((heldAtStart&(1u<<i)) || !Live(game,i) || !game->units[i].enemy) continue;
        const BreachRoleDef def=BreachRoles[game->units[i].role];
        game->units[i].ap=def.ap;
        BreachTacticsEnemyAction action={.unit=i,.target=-1};
        int target=EnemyTarget(game,i);
        BreachTacticsCell origin=game->units[i].cell;
        EnemyMove(game,i,target,&action);
        if(observer&&action.pathCount) {
            observer(ctx,game,i,origin,action.path,action.pathCount);
            // Do not reroll target selection just because the map observes
            // movement. Only reconsider a previously valid but now occluded shot.
            if(target>=0&&!AttackLine(game,i,target).damage)target=-1;
        }
        if (target<0) target=EnemyTarget(game,i);
        bool priming=false;
        if(def.attackKind==BreachCharged) {
            GridCell locked;
            if(BreachTacticsChargeCell(game,i,&locked)) {
                game->chargeCell[i]=0;target=BreachTacticsUnitAt(game,locked);
                // Losing the exact square/line cancels. No invisible retarget
                // onto another marine, and no refund shot at a different tile.
                if(target>=0 && !AttackLine(game,i,target).damage)target=-1;
            } else if(target>=0) {
                BreachAttackLine line=AttackLine(game,i,target);
                game->chargeCell[i]=(uint16_t)(1+GridIndex(TacticsGridSize(game->map),line.to));
                game->units[i].ap-=BreachHostileAttackCost;
                action.target=target;action.attackKind=BreachCharged;
                action.attackLane=BreachTacticsAttackLane(line,game->units[i],game->units[target]);
                priming=true;
            }
        }
        if (target>=0 && !priming) {
            action.target=target;
            action.attackKind=def.attackKind==BreachContact?BreachContact:BreachProjectile;
            BreachAttackLine line=BreachTacticsAttackLine(game,i,game->units[i].cell,target);
            action.attackLane=BreachTacticsAttackLane(line,game->units[i],game->units[target]);
            action.damage=CommitAttack(game,i,target,line);
        }
        if (action.pathCount || action.target>=0) {
            if (out) out[count]=action;
            ++count;
        }
        game->units[i].ap=0;
    }
    if (game->status!=BreachTacticsPlaying) return count;
    ++game->turn;
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i) && !game->units[i].enemy) game->units[i].ap=BreachTacticsMaxAP-((game->pinned>>i)&1)*BreachClampNextTurnAPLoss;
    game->pinned=0;
    return count;
}

int BreachTacticsResolveTurn(BreachTactics *g,BreachTacticsEnemyAction out[BreachTacticsMaxUnits]) {
    return BreachTacticsResolveTurnObserving(g,out,NULL,NULL);
}

void BreachTacticsEndTurn(BreachTactics *game) {
    BreachTacticsResolveTurn(game,NULL);
}
