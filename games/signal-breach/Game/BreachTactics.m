#include "BreachTactics.h"
#include <stddef.h>
#include <math.h>

const float BreachTacticsCellMeters = 1.5f, BreachTacticsLevelMeters = 2.4f;

static const BreachTacticsCell Neighbors[] = {{0,-1,0},{1,0,0},{0,1,0},{-1,0,0}};

static bool Inside(const BreachTacticsMap *map, BreachTacticsCell c) {
    return map && c.x >= 0 && c.x < map->width && c.z >= 0 && c.z < map->height &&
           c.level >= 0 && c.level < map->levels;
}

static bool Same(BreachTacticsCell a, BreachTacticsCell b) {
    return a.x == b.x && a.z == b.z && a.level == b.level;
}

static int DeckCells(const BreachTacticsMap *map) { return map->width * map->height; }

static int Index(const BreachTacticsMap *map, BreachTacticsCell c) {
    return c.level * DeckCells(map) + c.z * map->width + c.x;
}

static BreachTacticsCell Cell(const BreachTacticsMap *map, int i) {
    return (BreachTacticsCell){i % map->width, (i % DeckCells(map)) / map->width, i / DeckCells(map)};
}

BreachTacticsTile BreachTacticsTileAt(const BreachTacticsMap *map, BreachTacticsCell cell) {
    if (!Inside(map,cell) || !map->tiles) return BreachTacticsVoid;
    switch (map->tiles[Index(map,cell)]) {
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

bool BreachTacticsInit(BreachTactics *game, const BreachTacticsMap *map) {
    if (!game) return false;
    *game=(BreachTactics){.status=BreachTacticsLost};
    if (!map || !map->tiles || map->width<1 || map->width>BreachTacticsMaxWidth ||
        map->height<1 || map->height>BreachTacticsMaxHeight ||
        map->levels<1 || map->levels>BreachTacticsMaxLevels ||
        map->unitCount<1 || map->unitCount>BreachTacticsMaxUnits ||
        !isfinite(map->originX) || !isfinite(map->originZ) ||
        BreachTacticsTileAt(map,map->exit)!=BreachTacticsExit) return false;
    for (int i=0; i<DeckCells(map)*map->levels; ++i) {
        const BreachTacticsCell cell=Cell(map,i);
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
        for (int j=0; j<i; ++j) if (Same(waypoint,map->destinations[j])) return false;
    }
    if (map->corporal<0 || map->corporal>=map->unitCount || map->starts[map->corporal].enemy) return false;
    for (int i=0; i<map->unitCount; ++i) {
        const BreachTacticsUnit unit=map->starts[i];
        if (!Walkable(BreachTacticsTileAt(map,unit.cell)) || Same(unit.cell,map->exit) ||
            unit.hp<=0 || unit.hp>BreachTacticsMaxHP || unit.ap<0 || unit.ap>BreachTacticsMaxAP) return false;
        for (int j=0; j<i; ++j) if (Same(unit.cell,map->starts[j].cell)) return false;
    }
    *game=(BreachTactics){.map=map,.exit=map->exit,.turn=1,.unitCount=map->unitCount};
    for (int i=0; i<map->unitCount; ++i) game->units[i]=map->starts[i];
    return true;
}

static bool EdgeBlocked(const BreachTacticsMap *map, const uint8_t *mask,
                        BreachTacticsCell from, BreachTacticsCell to, int direction) {
    if (!mask) return false;
    return (mask[Index(map,from)] & (1u<<direction)) || (mask[Index(map,to)] & (1u<<((direction+2)%4)));
}

static bool Live(const BreachTactics *game, int index) {
    return index >= 0 && index < game->unitCount && game->units[index].hp > 0;
}

int BreachTacticsUnitAt(const BreachTactics *game, BreachTacticsCell cell) {
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i) && Same(game->units[i].cell,cell)) return i;
    return -1;
}

typedef struct {
    int distance[BreachTacticsMaxPath], preceding[BreachTacticsMaxPath];
} Paths;

static void Search(const BreachTactics *game, BreachTacticsCell origin, int limit, Paths *paths) {
    const BreachTacticsMap *map=game->map;
    int queue[BreachTacticsMaxPath], count=0;
    for (int i=0; i<DeckCells(map)*map->levels; ++i) paths->distance[i]=paths->preceding[i]=-1;
    const int first=Index(map,origin);
    paths->distance[first]=0;
    queue[count++]=first;
    for (int j=0; j<count; ++j) {
        const int from=queue[j], distance=paths->distance[from]+1;
        if (distance>limit) break; // The queue is ordered by distance.
        const BreachTacticsCell at=Cell(map,from);
        const bool atLift=BreachTacticsTileAt(map,at)==BreachTacticsLift;
        for (int k=0; k<(atLift?6:4); ++k) {
            const BreachTacticsCell next=k<4
                ? (BreachTacticsCell){at.x+Neighbors[k].x,at.z+Neighbors[k].z,at.level}
                : (BreachTacticsCell){at.x,at.z,at.level+(k==4?1:-1)};
            const BreachTacticsTile tile=BreachTacticsTileAt(map,next);
            if (!Walkable(tile) || (k>=4 && tile!=BreachTacticsLift)) continue;
            if (k<4 && EdgeBlocked(map,map->edgeMask,at,next,k)) continue;
            const int to=Index(map,next);
            if (paths->distance[to]>=0 || BreachTacticsUnitAt(game,next)>=0) continue;
            paths->distance[to]=distance;
            paths->preceding[to]=from;
            queue[count++]=to;
        }
    }
}

static int FindPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination, Paths *paths) {
    const BreachTacticsMap *map=game->map;
    if (game->status!=BreachTacticsPlaying || !Live(game,unitIndex) ||
        game->units[unitIndex].enemy || !Inside(map,destination)) return -1;
    const BreachTacticsUnit unit=game->units[unitIndex];
    Search(game,unit.cell,unit.ap,paths);
    return paths->distance[Index(map,destination)];
}

int BreachTacticsPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination,
                     BreachTacticsCell *out) {
    Paths paths;
    const int steps=FindPath(game,unitIndex,destination,&paths);
    if (out && steps>0) {
        int end=Index(game->map,destination);
        for (int i=steps-1; i>=0; --i) {
            out[i]=Cell(game->map,end);
            end=paths.preceding[end];
        }
    }
    return steps;
}

BreachTacticsCell BreachTacticsDestination(const BreachTactics *game) {
    return game->map && game->destinationIndex<game->map->destinationCount
        ? game->map->destinations[game->destinationIndex] : game->exit;
}

static void Evaluate(BreachTactics *game) {
    if (!Live(game,game->map->corporal)) { game->status=BreachTacticsLost; return; }
    const int checkpoints=game->map->destinationCount;
    if (checkpoints && game->destinationIndex==checkpoints) { game->status=BreachTacticsWon; return; }
    bool opposition=false;
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i)) {
            const BreachTacticsUnit unit=game->units[i];
            if (unit.enemy) opposition=true;
            else if (!checkpoints && Same(unit.cell,game->exit)) { game->status=BreachTacticsWon; return; }
        }
    if (!opposition && !checkpoints && !game->map->requireExtraction) game->status=BreachTacticsWon;
}

static void AdvanceDestinations(BreachTactics *game, const Paths *paths, BreachTacticsCell destination) {
    const BreachTacticsMap *map=game->map;
    if (!map->destinationCount) return;
    int crossed[BreachTacticsMaxDestinations]={0};
    const int endpoint=Index(map,destination);
    for (int i=endpoint; paths->distance[i]>0; i=paths->preceding[i]) {
        const BreachTacticsCell at=Cell(map,i);
        for (int checkpoint=game->destinationIndex; checkpoint<map->destinationCount; ++checkpoint) {
            if (Same(at,map->destinations[checkpoint])) {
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

bool BreachTacticsMove(BreachTactics *game, int unitIndex, BreachTacticsCell destination) {
    Paths paths;
    const int steps=FindPath(game,unitIndex,destination,&paths);
    if (steps<=0) return false;
    AdvanceDestinations(game,&paths,destination);
    game->units[unitIndex].cell=destination;
    game->units[unitIndex].ap-=steps;
    Evaluate(game);
    return true;
}

static int Absolute(int x) { return x < 0 ? -x : x; }

static bool Opaque(const BreachTacticsMap *map, BreachTacticsCell cell) {
    const BreachTacticsTile tile=BreachTacticsTileAt(map,cell);
    return tile==BreachTacticsWall || tile==BreachTacticsVoid;
}

static bool SightStep(const BreachTacticsMap *map, BreachTacticsCell from,
                      BreachTacticsCell to, int direction) {
    const uint8_t *mask=map->sightMask?map->sightMask:map->edgeMask;
    return !Opaque(map,to) && !EdgeBlocked(map,mask,from,to,direction);
}

bool BreachTacticsHasSight(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to) {
    if (from.level!=to.level || Opaque(map,from) || Opaque(map,to)) return false;
    const int dx=Absolute(to.x-from.x), dz=Absolute(to.z-from.z);
    const int sx=to.x>from.x?1:-1, sz=to.z>from.z?1:-1;
    const int horizontal=sx>0?1:3, vertical=sz>0?2:0;
    for (int crossedX=0,crossedZ=0; crossedX<dx || crossedZ<dz;) {
        const int x=(1+2*crossedX)*dz, z=(1+2*crossedZ)*dx;
        const BreachTacticsCell side={from.x+sx,from.z,from.level}, end={from.x,from.z+sz,from.level};
        if (x==z) {
            // Grazing a corner is legal only if at least one pair of edges is open.
            const BreachTacticsCell diagonal={side.x,end.z,from.level};
            if (!(SightStep(map,from,side,horizontal) && SightStep(map,side,diagonal,vertical)) &&
                !(SightStep(map,from,end,vertical) && SightStep(map,end,diagonal,horizontal))) return false;
            from=diagonal; ++crossedX; ++crossedZ;
        } else if (x<z) {
            if (!SightStep(map,from,side,horizontal)) return false;
            from=side; ++crossedX;
        } else {
            if (!SightStep(map,from,end,vertical)) return false;
            from=end; ++crossedZ;
        }
    }
    return true;
}

static int Distance(BreachTacticsCell a, BreachTacticsCell b) {
    return Absolute(a.x-b.x)+Absolute(a.z-b.z);
}

static bool InRange(const BreachTacticsMap *map, BreachTacticsCell from, BreachTacticsCell to) {
    return Distance(from,to)<=BreachTacticsRange && BreachTacticsHasSight(map,from,to);
}

static int AttackDamage(const BreachTactics *game, int unitIndex, int targetIndex) {
    if (game->status!=BreachTacticsPlaying || !Live(game,unitIndex) || !Live(game,targetIndex)) return 0;
    const BreachTacticsUnit from=game->units[unitIndex], to=game->units[targetIndex];
    if (from.enemy==to.enemy || from.ap<BreachTacticsAttackCost || !InRange(game->map,from.cell,to.cell)) return 0;
    // Low cover protects only the neighbor immediately between the two cells.
    const int dx=from.cell.x-to.cell.x, dz=from.cell.z-to.cell.z;
    for (int k=0; k<4; ++k) {
        const BreachTacticsCell step=Neighbors[k];
        if (step.x*dx+step.z*dz>0 &&
            BreachTacticsTileAt(game->map,(BreachTacticsCell){to.cell.x+step.x,to.cell.z+step.z,to.cell.level})==BreachTacticsCover)
            return 1;
    }
    return 2;
}

int BreachTacticsAttackDamage(const BreachTactics *game, int unitIndex, int targetIndex) {
    if (!Live(game,unitIndex) || game->units[unitIndex].enemy) return 0;
    return AttackDamage(game,unitIndex,targetIndex);
}

bool BreachTacticsCanAttack(const BreachTactics *game, int unitIndex, int targetIndex) {
    return BreachTacticsAttackDamage(game,unitIndex,targetIndex)>0;
}

static bool Attack(BreachTactics *game, int unitIndex, int targetIndex) {
    const int damage=AttackDamage(game,unitIndex,targetIndex);
    if (!damage) return false;
    BreachTacticsUnit *target=&game->units[targetIndex];
    target->hp=target->hp>damage?target->hp-damage:0;
    if (!target->hp) target->ap=0;
    game->units[unitIndex].ap-=BreachTacticsAttackCost;
    Evaluate(game);
    return true;
}

bool BreachTacticsAttack(BreachTactics *game, int unitIndex, int targetIndex) {
    return BreachTacticsCanAttack(game,unitIndex,targetIndex) && Attack(game,unitIndex,targetIndex);
}

static int EnemyTarget(const BreachTactics *game, int enemy) {
    int best=-1;
    for (int k=0; k<game->unitCount; ++k)
        if (AttackDamage(game,enemy,k)>0 && (best<0 || game->units[k].hp<game->units[best].hp)) best=k;
    return best;
}

static void EnemyMove(BreachTactics *game, int enemy, BreachTacticsEnemyAction *action) {
    BreachTacticsUnit *unit=&game->units[enemy];
    const BreachTacticsMap *map=game->map;
    const int origin=Index(map,unit->cell);
    Paths p;
    Search(game,unit->cell,BreachTacticsMaxPath,&p);
    int goal=-1;
    // Find the closest reachable attack position, including those beyond this turn.
    for (int i=0; i<DeckCells(map)*map->levels; ++i) {
        if (p.distance[i]<=0 || (goal>=0 && p.distance[i]>=p.distance[goal])) continue;
        for (int j=0; j<game->unitCount; ++j)
            if (Live(game,j) && !game->units[j].enemy && InRange(map,Cell(map,i),game->units[j].cell)) {
                goal=i;
                break;
            }
    }
    if (goal<0) return;
    const int aimBudget=unit->ap-BreachTacticsAttackCost;
    const int budget=p.distance[goal]<=aimBudget?aimBudget:unit->ap;
    while (p.distance[goal]>budget) goal=p.preceding[goal];
    if (goal!=origin) {
        unit->cell=Cell(map,goal);
        unit->ap-=p.distance[goal];
        action->pathCount=p.distance[goal];
        for (int i=action->pathCount-1; i>=0; --i) {
            action->path[i]=Cell(map,goal);
            goal=p.preceding[goal];
        }
    }
}

int BreachTacticsResolveTurn(BreachTactics *game, BreachTacticsEnemyAction out[BreachTacticsMaxUnits]) {
    if (game->status!=BreachTacticsPlaying) return 0;
    int count=0;
    for (int i=0; i<game->unitCount && game->status==BreachTacticsPlaying; ++i) {
        if (!Live(game,i) || !game->units[i].enemy) continue;
        game->units[i].ap=BreachTacticsEnemyAP;
        BreachTacticsEnemyAction action={.unit=i,.target=-1};
        int target=EnemyTarget(game,i);
        if (target<0) { EnemyMove(game,i,&action); target=EnemyTarget(game,i); }
        if (target>=0) {
            action.target=target;
            action.damage=AttackDamage(game,i,target);
            Attack(game,i,target);
        }
        if (action.pathCount || action.damage) {
            if (out) out[count]=action;
            ++count;
        }
        game->units[i].ap=0;
    }
    if (game->status!=BreachTacticsPlaying) return count;
    ++game->turn;
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i) && !game->units[i].enemy) game->units[i].ap=BreachTacticsMaxAP;
    return count;
}

void BreachTacticsEndTurn(BreachTactics *game) {
    BreachTacticsResolveTurn(game,NULL);
}
