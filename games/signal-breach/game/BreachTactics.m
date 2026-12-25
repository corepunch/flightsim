#include "BreachTactics.h"
#include <stddef.h>
#include <math.h>
#include <stdlib.h>

_Static_assert(BreachTacticsMaxUnits<=INT8_MAX && BreachTacticsMaxHP<=UINT8_MAX &&
               BreachTacticsEnemyAP<=UINT8_MAX, "Tactical action fields must represent every legal order");
const float BreachTacticsCellMeters = 1.5f, BreachTacticsLevelMeters = 2.4f;

// Exact same role catalog is consumed by spawn validation, AI, combat and native art.
const BreachRoleDef BreachRoles[BreachRoleCount]={
    [BreachSentryRole]={"sentry",3,4,255,2,1}, [BreachSkitterRole]={"skitter",2,4,5,1,1},
    [BreachRollerRole]={"roller",3,4,1,2,1}, [BreachTitanRole]={"titan",5,2,4,3,2},
    [BreachLanternRole]={"lantern",2,3,7,1,1}, [BreachClampRole]={"clamp",4,3,2,2,2},
    [BreachPrismRole]={"prism",3,0,15,3,1}, [BreachBurrowerRole]={"burrower",3,4,2,2,2},
    [BreachHarrierRole]={"harrier",2,4,8,2,1}, [BreachRegentRole]={"regent",5,2,8,3,3},
};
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
static bool Fits(const BreachTacticsMap *m,GridCell a,int n) {
    GridSize sz=TacticsGridSize(m);
    if(n<1||n>3||!GridContains(sz,a)||a.x>sz.width-n||a.z>sz.height-n)return false;
    for(int z=0;z<n;z++)for(int x=0;x<n;x++) {
        GridCell p=Offset(a,x,z);
        if(!Walkable(BreachTacticsTileAt(m,p)) ||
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
        map->levels<1 || map->levels>BreachTacticsMaxLevels ||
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
        } else if(!OpenEdge(m,a,b,dir))return false;
    }
    return true;
}
static bool HullSegmentBlocked(const void *context,GridCell from,GridCell to) {
    const Movement *v=context;
    return !HullOpen(v->game->map,BreachFootprintSide(v->game->units[v->mover]),from,to);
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
               BreachFootprintSide(game->units[unitIndex])>1 && game->map->hullBlocked ? HullSegmentBlocked : NULL,&movement,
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
            GridCell p=game->units[u].cell;if(p.level==cell.level && Range(p,cell)<=2)near++;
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
    return a.level==b.level && Range(a,b)<=1 && BreachTacticsHasSight(g->map,a,b);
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

bool BreachTacticsHasSight(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to) {
    return map && GridHasSight(TacticsGridSize(map), map->sightMask ? map->sightMask : map->edgeMask, from, to, Opaque, map);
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

static int ShotDamage(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to) {
    if (!BreachTacticsHasSight(map,from,to)) return 0;
    // Low cover protects only the neighbor immediately between the two cells.
    const int dx=from.x-to.x, dz=from.z-to.z;
    for (GridDirection k=GridNorth; k<=GridWest; ++k) {
        const BreachTacticsCell step=GridSteps[k];
        if (step.x*dx+step.z*dz>0 &&
            BreachTacticsTileAt(map,(BreachTacticsCell){to.x+step.x,to.z+step.z,to.level})==BreachTacticsCover)
            return 1;
    }
    return 2;
}

static int EnemyImpact(const BreachTacticsMap *map,int role,GridCell from,GridCell to) {
    if(Range(from,to)>BreachRoles[role].range)return 0;
    int base=ShotDamage(map,from,to);
    return !base?0:base==1&&role!=BreachHarrierRole?1:BreachRoles[role].damage;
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
BreachShotLine BreachTacticsShotLine(const BreachTacticsMap *map,BreachTacticsUnit shooter,BreachTacticsUnit target) {
    BreachShotLine best={.from=shooter.cell,.to=target.cell};
    int a=BreachFootprintSide(shooter),b=BreachFootprintSide(target);
    if(!a||!b || shooter.cell.level!=target.cell.level || shooter.enemy==target.enemy)return best;
    for(int z=0;z<a;z++)for(int x=0;x<a;x++)for(int t=0;t<b;t++)for(int j=0;j<b;j++) {
        GridCell from=Offset(shooter.cell,x,z),to=Offset(target.cell,j,t);
        if(!Exposed(shooter.cell,a,from,to)||!Exposed(target.cell,b,to,from))continue;
        int d=shooter.enemy?EnemyImpact(map,shooter.role,from,to):ShotDamage(map,from,to);
        if(!d)continue;
        int c=BreachTacticsHitChance(from,to);
        if(d*c>best.damage*best.chance)best=(BreachShotLine){from,to,d,c};
    }
    return best;
}
uint8_t BreachTacticsShotLane(BreachShotLine line,BreachTacticsUnit from,BreachTacticsUnit to) {
    int a=(line.from.z-from.cell.z)*BreachFootprintSide(from)+line.from.x-from.cell.x;
    int b=(line.to.z-to.cell.z)*BreachFootprintSide(to)+line.to.x-to.cell.x;
    return (uint8_t)((a<<4)|b);
}
static BreachShotLine AttackLine(const BreachTactics *game,int u,int t) {
    if(!game || game->status!=BreachTacticsPlaying || !Live(game,u) || !Live(game,t) ||
       game->units[u].ap<BreachTacticsAttackCost)return (BreachShotLine){0};
    return BreachTacticsShotLine(game->map,game->units[u],game->units[t]);
}
int BreachTacticsAttackDamage(const BreachTactics *game,int u,int t) {
    if(!game || !Live(game,u) || game->units[u].enemy)return 0;
    return AttackLine(game,u,t).damage;
}

bool BreachTacticsCanAttack(const BreachTactics *game, int unitIndex, int targetIndex) {
    return BreachTacticsAttackDamage(game,unitIndex,targetIndex)>0;
}

static int BeyondGuaranteedRange(BreachTacticsCell from, BreachTacticsCell to) {
    const int beyond=abs(from.x-to.x)+abs(from.z-to.z)-2;
    return beyond>0 ? beyond : 0;
}

int BreachTacticsHitChance(BreachTacticsCell from, BreachTacticsCell to) {
    const int beyond=BeyondGuaranteedRange(from,to);
    if (beyond<=0) return 100;
    if (beyond<=5) return 100-10*beyond;
    // At 50% switch to inverse falloff so even a board-length shot can hit.
    const int chance=50*5/beyond;
    return chance>0 ? chance : 1;
}

static int Fire(BreachTactics *game, int unitIndex, int targetIndex, BreachShotLine line) {
    BreachTacticsUnit *shooter=&game->units[unitIndex];
    BreachTacticsUnit *target=&game->units[targetIndex];
    shooter->ap-=BreachTacticsAttackCost;
    // Draw once per committed shot, independent of animation and AI previews.
    game->shotSeed=game->shotSeed*1664525u+1013904223u;
    const int roll=(int)(((uint64_t)game->shotSeed*100)>>32);
    int chance=line.chance,damage=line.damage;
    // A Lantern tags for another nearby ally, never itself. One spotter bonus
    // per shot, with actual sight required by both units; no extra target scan in HUD.
    if(shooter->enemy && chance<100)for(int k=0;k<game->unitCount;k++){
        BreachTacticsUnit eye=game->units[k];
        if(k!=unitIndex&&eye.enemy&&eye.role==BreachLanternRole&&eye.hp>0&&eye.cell.level==line.from.level && Range(eye.cell,line.from)<=4&&
            BreachTacticsHasSight(game->map,eye.cell,line.to)){chance+=12;break;}
    }
    if (roll>=chance) return 0;
    if(shooter->enemy&&shooter->role==BreachClampRole)game->pinned|=(uint16_t)(1u<<targetIndex);
    target->hp=target->hp>damage?target->hp-damage:0;
    if (!target->hp) target->ap=0;
    Evaluate(game);
    return damage;
}

bool BreachTacticsAttack(BreachTactics *game, int unitIndex, int targetIndex) {
    BreachShotLine line=AttackLine(game,unitIndex,targetIndex);
    if (!line.damage || game->units[unitIndex].enemy) return false;
    Fire(game,unitIndex,targetIndex,line);
    return true;
}

static int EnemyTarget(const BreachTactics *game, int enemy) {
    int best=-1;
    for (int k=0; k<game->unitCount; ++k)
        if (AttackLine(game,enemy,k).damage>0 && (best<0 || game->units[k].hp<game->units[best].hp)) best=k;
    return best;
}

// Keep a clear shot, but spend spare AP to improve accuracy or flank cover.
static int BetterShot(const BreachTacticsMap *map,BreachTacticsUnit shooter,const Paths *paths,int origin,BreachTacticsUnit target) {
    const GridSize size=TacticsGridSize(map);
    int best=origin;
    BreachShotLine bestLine=BreachTacticsShotLine(map,shooter,target);
    int score=bestLine.damage*bestLine.chance;
    for (int i=0;i<GridCellCount(size);++i) {
        if (paths->distance[i]<=0) continue;
        const BreachTacticsCell cell=GridCellAt(size,i);
        shooter.cell=cell;
        BreachShotLine line=BreachTacticsShotLine(map,shooter,target);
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

static int FirstSight(const BreachTactics *game,BreachTacticsUnit shooter,const Paths *paths) {
    const BreachTacticsMap *map=game->map;
    int goal=-1;
    // Find the closest reachable attack position, including those beyond this turn.
    for (int i=0; i<GridCellCount(TacticsGridSize(map)); ++i) {
        if (paths->distance[i]<=0 || (goal>=0 && paths->distance[i]>=paths->distance[goal])) continue;
        shooter.cell=GridCellAt(TacticsGridSize(map),i);
        for (int j=0; j<game->unitCount; ++j)
            if (Live(game,j) && !game->units[j].enemy &&
                BreachTacticsShotLine(map,shooter,game->units[j]).damage>0) {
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
    const int spare=unit->ap-BreachTacticsAttackCost;
    const int aimBudget=spare<stride?spare:stride;
    Paths p;
    // Unengaged defenders only pursue firing positions within two turns.
    Search(game,enemy,target>=0 ? aimBudget : 2*BreachTacticsEnemyAP,&p);
    int goal=target>=0 ? BetterShot(map,*unit,&p,origin,game->units[target]) : FirstSight(game,*unit,&p);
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

int BreachTacticsResolveTurnObserving(BreachTactics *game,BreachTacticsEnemyAction out[BreachTacticsMaxUnits], BreachTacticsMoveObserver observer,void *ctx) {
    if (game->status!=BreachTacticsPlaying) return 0;
    int count=0; const uint16_t heldAtStart=game->heldUnits|game->freshArrivals; game->freshArrivals=0;
    for (int i=0; i<game->unitCount && game->status==BreachTacticsPlaying; ++i) {
        if ((heldAtStart&(1u<<i)) || !Live(game,i) || !game->units[i].enemy) continue;
        game->units[i].ap=BreachTacticsEnemyAP;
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
        if (target>=0) {
            action.target=target;
            BreachShotLine line=BreachTacticsShotLine(game->map,game->units[i],game->units[target]);
            action.shotLane=BreachTacticsShotLane(line,game->units[i],game->units[target]);
            action.damage=Fire(game,i,target,line);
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
        if (Live(game,i) && !game->units[i].enemy) game->units[i].ap=BreachTacticsMaxAP-((game->pinned>>i)&1);
    game->pinned=0;
    return count;
}

int BreachTacticsResolveTurn(BreachTactics *g,BreachTacticsEnemyAction out[BreachTacticsMaxUnits]) {
    return BreachTacticsResolveTurnObserving(g,out,NULL,NULL);
}

void BreachTacticsEndTurn(BreachTactics *game) {
    BreachTacticsResolveTurn(game,NULL);
}
