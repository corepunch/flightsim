#include "BreachTactics.h"
#include <stddef.h>

const float BreachTacticsCellMeters = 1.5f, BreachTacticsLevelMeters = 2.4f;

// Rows increase along world +Z. The decks meet at one lift column.
static const char Board[BreachTacticsLevels][BreachTacticsHeight][BreachTacticsWidth + 1] = {
    {
        "          ",
        "          ",
        "          ",
        "          ",
        "          ",
        "###.L#####",
        "###....###",
        "#.C......#",
        "#....C...#",
        "##########",
    },
    {
        "####E#####",
        "#..C.....#",
        "#........#",
        "##.###.###",
        "##....C.##",
        "    L     ",
        "          ",
        "          ",
        "          ",
        "          ",
    },
};

static const BreachTacticsUnit Squad[] = {
    {{4,8,0},5,6,false}, {{3,8,0},5,6,false}, {{6,8,0},5,6,false},
    {{6,6,0},3,0,true}, {{2,2,1},3,0,true}, {{7,2,1},3,0,true},
};

static const BreachTacticsCell Neighbors[] = {{0,-1,0},{1,0,0},{0,1,0},{-1,0,0}};
static const int DeckCells = BreachTacticsWidth * BreachTacticsHeight;

static bool Inside(BreachTacticsCell c) {
    return c.x >= 0 && c.x < BreachTacticsWidth && c.z >= 0 && c.z < BreachTacticsHeight &&
           c.level >= 0 && c.level < BreachTacticsLevels;
}

static bool Same(BreachTacticsCell a, BreachTacticsCell b) {
    return a.x == b.x && a.z == b.z && a.level == b.level;
}

static int Index(BreachTacticsCell c) { return c.level * DeckCells + c.z * BreachTacticsWidth + c.x; }
static BreachTacticsCell Cell(int i) {
    return (BreachTacticsCell){i % BreachTacticsWidth, (i % DeckCells) / BreachTacticsWidth, i / DeckCells};
}

BreachTacticsTile BreachTacticsTileAt(BreachTacticsCell cell) {
    if (!Inside(cell)) return BreachTacticsVoid;
    switch (Board[cell.level][cell.z][cell.x]) {
        case '#': return BreachTacticsWall;
        case 'C': return BreachTacticsCover;
        case 'E': return BreachTacticsExit;
        case 'L': return BreachTacticsLift;
        case ' ': return BreachTacticsVoid;
        default: return BreachTacticsFloor;
    }
}

void BreachTacticsInit(BreachTactics *game) {
    *game = (BreachTactics){.turn=1,.unitCount=sizeof(Squad)/sizeof(*Squad)};
    for (int i=0; i<game->unitCount; ++i) game->units[i] = Squad[i];
    for (int i=0; i<BreachTacticsMaxPath; ++i)
        if (BreachTacticsTileAt(Cell(i)) == BreachTacticsExit) game->exit = Cell(i);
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

static Paths Search(const BreachTactics *game, BreachTacticsCell origin, int limit) {
    Paths paths;
    int queue[BreachTacticsMaxPath], count=0;
    for (int i=0; i<BreachTacticsMaxPath; ++i) paths.distance[i]=paths.preceding[i]=-1;
    const int first=Index(origin);
    paths.distance[first]=0;
    queue[count++]=first;
    for (int j=0; j<count; ++j) {
        const int from=queue[j], distance=paths.distance[from]+1;
        if (distance>limit) break; // The queue is ordered by distance.
        const BreachTacticsCell at=Cell(from);
        const bool atLift=BreachTacticsTileAt(at)==BreachTacticsLift;
        for (int k=0; k<(atLift?6:4); ++k) {
            const BreachTacticsCell next=k<4
                ? (BreachTacticsCell){at.x+Neighbors[k].x,at.z+Neighbors[k].z,at.level}
                : (BreachTacticsCell){at.x,at.z,at.level+(k==4?1:-1)};
            const BreachTacticsTile tile=BreachTacticsTileAt(next);
            if (k>=4 && tile!=BreachTacticsLift) continue;
            if (tile!=BreachTacticsFloor && tile!=BreachTacticsExit && tile!=BreachTacticsLift) continue;
            const int to=Index(next);
            if (paths.distance[to]>=0 || BreachTacticsUnitAt(game,next)>=0) continue;
            paths.distance[to]=distance;
            paths.preceding[to]=from;
            queue[count++]=to;
        }
    }
    return paths;
}

int BreachTacticsPath(const BreachTactics *game, int unitIndex, BreachTacticsCell destination,
                     BreachTacticsCell out[BreachTacticsMaxPath]) {
    if (game->status!=BreachTacticsPlaying || !Live(game,unitIndex) ||
        game->units[unitIndex].enemy || !Inside(destination)) return -1;
    const BreachTacticsUnit unit=game->units[unitIndex];
    const Paths p=Search(game,unit.cell,unit.ap);
    int end=Index(destination), steps=p.distance[end];
    if (out) for (int i=steps-1; i>=0; --i) {
        out[i]=Cell(end);
        end=p.preceding[end];
    }
    return steps;
}

static void Evaluate(BreachTactics *game) {
    bool someone=false, opposition=false;
    for (int i=0; i<game->unitCount; ++i)
        if (Live(game,i)) {
            const BreachTacticsUnit unit=game->units[i];
            if (unit.enemy) opposition=true;
            else if (Same(unit.cell,game->exit)) { game->status=BreachTacticsWon; return; }
            else someone=true;
        }
    if (!someone) game->status=BreachTacticsLost;
    else if (!opposition) game->status=BreachTacticsWon;
}

bool BreachTacticsMove(BreachTactics *game, int unitIndex, BreachTacticsCell destination) {
    const int steps=BreachTacticsPath(game,unitIndex,destination,NULL);
    if (steps<=0) return false;
    game->units[unitIndex].cell=destination;
    game->units[unitIndex].ap-=steps;
    Evaluate(game);
    return true;
}

static int Absolute(int x) { return x < 0 ? -x : x; }

static bool Opaque(BreachTacticsCell cell) {
    const BreachTacticsTile tile=BreachTacticsTileAt(cell);
    return tile==BreachTacticsWall || tile==BreachTacticsVoid;
}

bool BreachTacticsHasSight(BreachTacticsCell from, BreachTacticsCell to) {
    if (from.level!=to.level || Opaque(from) || Opaque(to)) return false;
    const int dx=Absolute(to.x-from.x), dz=Absolute(to.z-from.z);
    const int sx=to.x>from.x?1:-1, sz=to.z>from.z?1:-1;
    for (int crossedX=0,crossedZ=0; crossedX<dx || crossedZ<dz;) {
        const int x=(1+2*crossedX)*dz, z=(1+2*crossedZ)*dx;
        if (x==z) {
            // A diagonal can graze one wall corner but cannot see between two touching walls.
            if (Opaque((BreachTacticsCell){from.x+sx,from.z,from.level}) &&
                Opaque((BreachTacticsCell){from.x,from.z+sz,from.level})) return false;
            from.x+=sx; from.z+=sz; ++crossedX; ++crossedZ;
        } else if (x<z) { from.x+=sx; ++crossedX; }
        else { from.z+=sz; ++crossedZ; }
        if (Opaque(from)) return false;
    }
    return true;
}

static int Distance(BreachTacticsCell a, BreachTacticsCell b) {
    return Absolute(a.x-b.x)+Absolute(a.z-b.z);
}

static bool InRange(BreachTacticsCell from, BreachTacticsCell to) {
    return Distance(from,to)<=BreachTacticsRange && BreachTacticsHasSight(from,to);
}

static int AttackDamage(const BreachTactics *game, int unitIndex, int targetIndex) {
    if (game->status!=BreachTacticsPlaying || !Live(game,unitIndex) || !Live(game,targetIndex)) return 0;
    const BreachTacticsUnit from=game->units[unitIndex], to=game->units[targetIndex];
    if (from.enemy==to.enemy || from.ap<BreachTacticsAttackCost || !InRange(from.cell,to.cell)) return 0;
    // Low cover protects only the neighbor immediately between the two cells.
    const int dx=from.cell.x-to.cell.x, dz=from.cell.z-to.cell.z;
    for (int k=0; k<4; ++k) {
        const BreachTacticsCell step=Neighbors[k];
        if (step.x*dx+step.z*dz>0 &&
            BreachTacticsTileAt((BreachTacticsCell){to.cell.x+step.x,to.cell.z+step.z,to.cell.level})==BreachTacticsCover)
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
    const int origin=Index(unit->cell);
    const Paths p=Search(game,unit->cell,BreachTacticsMaxPath);
    int goal=-1;
    // Find the closest reachable attack position, including those beyond this turn.
    for (int i=0; i<BreachTacticsMaxPath; ++i) {
        if (p.distance[i]<=0 || (goal>=0 && p.distance[i]>=p.distance[goal])) continue;
        for (int j=0; j<game->unitCount; ++j)
            if (Live(game,j) && !game->units[j].enemy && InRange(Cell(i),game->units[j].cell)) {
                goal=i;
                break;
            }
    }
    if (goal<0) return;
    const int aimBudget=unit->ap-BreachTacticsAttackCost;
    const int budget=p.distance[goal]<=aimBudget?aimBudget:unit->ap;
    while (p.distance[goal]>budget) goal=p.preceding[goal];
    if (goal!=origin) {
        unit->cell=Cell(goal);
        unit->ap-=p.distance[goal];
        action->pathCount=p.distance[goal];
        for (int i=action->pathCount-1; i>=0; --i) {
            action->path[i]=Cell(goal);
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
