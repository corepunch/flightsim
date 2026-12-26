#include "../game/BreachTactics.h"
#include "../game/BreachTacticsGesture.h"
#include "../game/BreachTacticsPan.h"
#include "../game/BreachTacticsShot.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

enum { FixtureWidth=10, FixtureHeight=10, FixtureLevels=2 };
static const BreachTacticsMap Fixture = {
    .width=FixtureWidth,.height=FixtureHeight,.levels=FixtureLevels,
    .tiles="          "
           "          "
           "          "
           "          "
           "          "
           "###.L#####"
           "###....###"
           "#.C......#"
           "#....C...#"
           "##########"
           "####E#####"
           "#..C.....#"
           "#........#"
           "##.###.###"
           "##....C.##"
           "    L     "
           "          "
           "          "
           "          "
           "          ",
    .starts={
        {{4,8,0},5,BreachTacticsMaxAP,false}, {{3,8,0},5,BreachTacticsMaxAP,false}, {{6,8,0},5,BreachTacticsMaxAP,false},
        {{6,6,0},3,0,true}, {{2,2,1},3,0,true}, {{7,2,1},3,0,true},
    },
    .unitCount=6,.exit={4,0,1},
};

static int Manhattan(BreachTacticsCell a, BreachTacticsCell b) {
    return abs(a.x-b.x)+abs(a.z-b.z)+abs(a.level-b.level);
}

static bool Adjacent(BreachTacticsCell a, BreachTacticsCell b) {
    if (a.level!=b.level) return Manhattan(a,b)==1;
    return abs(a.x-b.x)<=1 && abs(a.z-b.z)<=1 && Manhattan(a,b)>0;
}

static void PathAndAP(void) {
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    BreachTacticsCell path[BreachTacticsMaxPath];
    assert(game.turn==1 && game.status==BreachTacticsPlaying && game.unitCount==6);
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){3,8,0},path)==-1); // Ally.
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){2,6,0},path)==-1); // Wall.
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){5,8,0},path)==-1); // Cover.
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){10,8,0},path)==-1); // Outside.
    assert(BreachTacticsPath(&game,3,(BreachTacticsCell){4,7,0},path)==-1); // Enemy.
    assert(BreachTacticsPath(&game,0,game.units[0].cell,path)==0);
    const BreachTacticsCell destination={7,7,0};
    const int steps=BreachTacticsPath(&game,0,destination,path);
    assert(steps==4);
    enum { Cells=FixtureWidth*FixtureHeight*FixtureLevels };
    BreachTacticsCell reachable[Cells];
    int remaining[Cells], expected=0;
    bool seen[Cells]={0};
    int count=BreachTacticsReachable(&game,0,reachable,remaining,Cells);
    for (int i=0;i<count;++i) {
        BreachTacticsCell c=reachable[i];
        int index=(c.level*FixtureHeight+c.z)*FixtureWidth+c.x;
        assert(index>=0 && index<Cells && !seen[index]);
        seen[index]=true;
        assert(remaining[i]>=0 && BreachTacticsAPAfterMove(&game,0,c)==remaining[i]);
    }
    for (int i=0;i<Cells;i++) {
        BreachTacticsCell c={i%FixtureWidth,i/FixtureWidth%FixtureHeight,i/(FixtureWidth*FixtureHeight)};
        if (BreachTacticsAPAfterMove(&game,0,c)>=0) expected++;
    }
    assert(count==expected && count>1);
    assert(BreachTacticsReachable(&game,0,reachable,remaining,1)==1);
    assert(BreachTacticsReachable(&game,3,reachable,remaining,Cells)==0);
    assert(BreachTacticsAPAfterMove(&game,0,destination)==0);
    assert(game.units[0].ap==BreachTacticsMaxAP && Manhattan(game.units[0].cell,destination)>0);
    game.units[0].ap=steps-1;
    assert(BreachTacticsAPAfterMove(&game,0,destination)==-1);
    game.units[0].ap=BreachTacticsMaxAP;
    assert(BreachTacticsAPAfterMove(&game,0,game.units[0].cell)==-1);
    assert(BreachTacticsAPAfterMove(&game,0,(BreachTacticsCell){5,8,0})==-1);
    BreachTacticsCell prev=game.units[0].cell;
    for (int i=0;i<steps;++i) {
        assert(Adjacent(prev,path[i]));
        assert(BreachTacticsUnitAt(&game,path[i])==-1);
        prev=path[i];
    }
    assert(Manhattan(prev,destination)==0);
    assert(BreachTacticsMove(&game,0,destination));
    assert(game.units[0].ap==0 && game.units[1].ap==BreachTacticsMaxAP);
    assert(!BreachTacticsMove(&game,0,(BreachTacticsCell){4,7,0}));
    assert(Manhattan(game.units[0].cell,destination)==0 && game.units[0].ap==0);
}

static void DiagonalMovement(void) {
    enum { W=5, H=5 };
    const BreachTacticsCell start={0,0,0}, diagonal={1,1,0}, far={4,3,0};
    char tiles[]="....."
                 "....."
                 "....."
                 "....."
                 "....E";
    uint8_t edges[W*H]={0};
    BreachTacticsMap map={
        .width=W,.height=H,.levels=1,.tiles=tiles,.edgeMask=edges,.exit={4,4,0},
        .starts={{start,5,1,false},{far,3,0,true}},.unitCount=2,
    };
    BreachTactics game;
    BreachTacticsCell cells[W*H], path[BreachTacticsMaxAP];
    int remaining[W*H];
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsPath(&game,0,diagonal,path)==1 && Manhattan(path[0],diagonal)==0);
    int count=BreachTacticsReachable(&game,0,cells,remaining,W*H);
    assert(count==3 && Manhattan(cells[2],diagonal)==0 && remaining[2]==0);
    assert(BreachTacticsMove(&game,0,diagonal) && game.units[0].ap==0);

    // Every solid or missing side cell forces the two-step route around the corner.
    const char blockers[]={'#','C','~',' '};
    for (size_t i=0;i<sizeof(blockers);++i) {
        tiles[1]=blockers[i];
        assert(BreachTacticsInit(&game,&map));
        assert(!BreachTacticsMove(&game,0,diagonal));
        game.units[0].ap=2;
        assert(BreachTacticsPath(&game,0,diagonal,NULL)==2);
    }
    tiles[1]='.';
    map.starts[1].cell=(BreachTacticsCell){0,1,0};
    assert(BreachTacticsInit(&game,&map));
    assert(!BreachTacticsMove(&game,0,diagonal));
    map.starts[1].cell=far;

    // A one-sided edge on either leg of either route also blocks the shortcut.
    const int edgeCells[]={0,W,W+1,W+1};
    const GridDirection edgeDirections[]={GridEast,GridNorth,GridWest,GridNorth};
    for (size_t i=0;i<sizeof(edgeCells)/sizeof(edgeCells[0]);++i) {
        edges[edgeCells[i]]=1u<<edgeDirections[i];
        assert(BreachTacticsInit(&game,&map));
        assert(BreachTacticsHasSight(&map,start,diagonal));
        assert(!BreachTacticsMove(&game,0,diagonal));
        game.units[0].ap=2;
        assert(BreachTacticsPath(&game,0,diagonal,NULL)==2);
        edges[edgeCells[i]]=0;
    }

    // The robot gets the same shortcut when moving out from behind a screen.
    uint8_t sight[W*H]={[0]=15,[1]=15,[W]=15};
    map.sightMask=sight;
    map.starts[0].cell=far;
    map.starts[1].cell=start;
    BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsResolveTurn(&game,actions)==1);
    assert(actions[0].target==0 && actions[0].pathCount==1 && Manhattan(actions[0].path[0],diagonal)==0);
    edges[0]=1u<<GridEast;
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsResolveTurn(&game,actions)==1);
    assert(actions[0].target==0 && actions[0].pathCount==2 && Manhattan(start,actions[0].path[0])==1);
}

static void OpenGap(void) {
    const BreachTacticsMap map = {
        .width=4, .height=1, .levels=1, .tiles=".~.E", .exit={3,0,0},
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false}, {{2,0,0},3,0,true}}, .unitCount=2,
    };
    BreachTactics game;
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){1,0,0},NULL)==-1);
    assert(BreachTacticsAttackDamage(&game,0,1)==2);
}

static void SightAndCover(void) {
    const BreachTacticsCell blockedA={4,4,1}, blockedB={4,2,1}, openA={2,4,1}, openB={2,2,1};
    assert(!BreachTacticsHasSight(&Fixture,blockedA,blockedB));
    assert(BreachTacticsHasSight(&Fixture,openA,openB));
    for (int level=0;level<FixtureLevels;++level)
    for (int z=0;z<FixtureHeight;++z) for (int x=0;x<FixtureWidth;++x)
        for (int Z=0;Z<FixtureHeight;++Z) for (int X=0;X<FixtureWidth;++X)
            assert(BreachTacticsHasSight(&Fixture,(BreachTacticsCell){x,z,level},(BreachTacticsCell){X,Z,level})==
                   BreachTacticsHasSight(&Fixture,(BreachTacticsCell){X,Z,level},(BreachTacticsCell){x,z,level}));
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    game.units[2].cell=(BreachTacticsCell){6,7,0};
    game.units[3].cell=(BreachTacticsCell){6,8,0}; // Cover at {5,8,0}.
    assert(BreachTacticsCanAttack(&game,0,3));
    assert(!BreachTacticsCanAttack(&game,0,1));
    assert(BreachTacticsAttackDamage(&game,0,3)==1);
    assert(BreachTacticsAttack(&game,0,3));
    assert(game.units[0].ap==BreachTacticsMaxAP-BreachTacticsAttackCost && game.units[3].hp==2);
    game.units[0].cell=(BreachTacticsCell){7,8,0}; // Same target, now exposed.
    assert(BreachTacticsAttackDamage(&game,0,3)==2);
    assert(BreachTacticsAttack(&game,0,3));
    assert(BreachTacticsUnitAt(&game,(BreachTacticsCell){6,8,0})==-1 && game.units[3].hp==0);
}

static void TurnsAndEndStates(void) {
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    game.units[0].ap=0;
    const BreachTacticsCell point=game.units[4].cell;
    BreachTacticsEndTurn(&game);
    assert(game.turn==2 && game.units[0].ap==BreachTacticsMaxAP);
    assert(Manhattan(game.units[4].cell,point)>0);

    assert(BreachTacticsInit(&game,&Fixture));
    game.units[0].cell=(BreachTacticsCell){4,1,1};
    assert(BreachTacticsMove(&game,0,game.exit) && game.status==BreachTacticsWon);
    assert(!BreachTacticsMove(&game,0,(BreachTacticsCell){4,1,1}));
    BreachTacticsEndTurn(&game);
    assert(game.turn==1 && game.status==BreachTacticsWon);

    assert(BreachTacticsInit(&game,&Fixture));
    game.units[0].cell=(BreachTacticsCell){4,7,0};
    game.units[3].hp=2; game.units[4].hp=game.units[5].hp=0;
    assert(BreachTacticsAttack(&game,0,3) && game.status==BreachTacticsWon);

    assert(BreachTacticsInit(&game,&Fixture));
    game.units[0].cell=(BreachTacticsCell){4,7,0};
    game.units[0].hp=1; game.units[1].hp=game.units[2].hp=0;
    BreachTacticsEndTurn(&game);
    assert(game.status==BreachTacticsLost && game.units[0].hp==0);
}

static void ProtectCorporal(void) {
    BreachTacticsMap map={
        .width=6,.height=1,.levels=1,.tiles=".....E",
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{1,0,0},1,BreachTacticsMaxAP,false},
                 {{2,0,0},3,0,true},{{3,0,0},3,0,true}},
        .unitCount=4,.corporal=1,.exit={5,0,0},.requireExtraction=true,
    };
    BreachTactics game;
    BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsResolveTurn(&game,events)==1 && events[0].target==map.corporal);
    assert(game.status==BreachTacticsLost && game.units[0].hp==5 && game.turn==1);
    assert(!BreachTacticsAttack(&game,0,2) && !BreachTacticsMove(&game,0,map.starts[1].cell));
    assert(BreachTacticsResolveTurn(&game,events)==0);

    // The same casualty is survivable when the other marine commands the squad.
    map.corporal=0;
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsResolveTurn(&game,events)==2 && game.units[1].hp==0);
    assert(game.status==BreachTacticsPlaying && game.turn==2 && game.units[0].hp==3);
    map.corporal=2;
    assert(!BreachTacticsInit(&game,&map));
    map.corporal=map.unitCount;
    assert(!BreachTacticsInit(&game,&map));
}

static void DeckPicking(void) {
    BreachTacticsMap map=Fixture;
    map.originX=-10;
    map.originZ=3;
    float x=map.originX+4*BreachTacticsCellMeters, z=map.originZ+4*BreachTacticsCellMeters;
    assert(BreachTacticsTileAt(&map,BreachCellAtDeckPoint(&map,x,z,0))==BreachTacticsVoid);
    assert(BreachTacticsTileAt(&map,BreachCellAtDeckPoint(&map,x,z,1))==BreachTacticsFloor);
    assert(BreachCellAtDeckPoint(&map,x+.49f*BreachTacticsCellMeters,z,1).x==4);
    assert(BreachCellAtDeckPoint(&map,x+.51f*BreachTacticsCellMeters,z,1).x==5);
    assert(BreachCellAtDeckPoint(&map,map.originX-.51f*BreachTacticsCellMeters,z,0).x==-1);
}

static void FloorsAndElevator(void) {
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    const BreachTacticsCell lower={4,5,0}, upper={4,5,1}, arrival={4,4,1};
    assert(BreachTacticsTileAt(game.map,lower)==BreachTacticsLift && BreachTacticsTileAt(game.map,upper)==BreachTacticsLift);
    assert(BreachTacticsTileAt(game.map,(BreachTacticsCell){4,4,0})==BreachTacticsVoid);
    assert(BreachTacticsTileAt(game.map,(BreachTacticsCell){4,5,2})==BreachTacticsVoid);
    assert(BreachTacticsTileAt(game.map,(BreachTacticsCell){-1,5,0})==BreachTacticsVoid);
    assert(BreachTacticsTileAt(game.map,(BreachTacticsCell){4,6,1})==BreachTacticsVoid);
    assert(BreachTacticsTileAt(game.map,(BreachTacticsCell){2,5,0})==BreachTacticsWall);
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){4,4,0},NULL)==-1);
    assert(BreachTacticsPath(&game,0,game.exit,NULL)==-1); // Not within this turn.
    BreachTacticsCell path[BreachTacticsMaxPath];
    assert(BreachTacticsPath(&game,0,arrival,path)==-1); // Five steps exceed one turn.
    assert(BreachTacticsMove(&game,0,(BreachTacticsCell){4,6,0}));
    game.units[0].ap=BreachTacticsMaxAP;
    assert(BreachTacticsPath(&game,0,arrival,path)==3);
    assert(Manhattan(path[0],lower)==0 && Manhattan(path[1],upper)==0 && Manhattan(path[2],arrival)==0);
    assert(BreachTacticsMove(&game,0,arrival) && game.units[0].ap==1);
    assert(game.units[0].cell.level==1 && game.status==BreachTacticsPlaying);
    assert(BreachTacticsMove(&game,0,upper) && game.units[0].ap==0);
    assert(!BreachTacticsMove(&game,0,lower));
    assert(!BreachTacticsHasSight(game.map,upper,lower));
    assert(!BreachTacticsHasSight(game.map,arrival,(BreachTacticsCell){4,6,0}));
    // Adjacent decks are independent, but an occupied lift landing blocks only travel.
    game.units[1].cell=lower;
    game.units[0].ap=1;
    assert(BreachTacticsUnitAt(&game,lower)==1 && BreachTacticsUnitAt(&game,upper)==0);
    assert(!BreachTacticsMove(&game,0,lower) && game.units[0].ap==1);
    game.units[1].cell=(BreachTacticsCell){3,8,0};
    assert(BreachTacticsMove(&game,0,lower) && game.units[0].ap==0);
    game.units[3].cell=upper;
    game.units[0].ap=BreachTacticsMaxAP;
    assert(!BreachTacticsCanAttack(&game,0,3));
    assert(!BreachTacticsMove(&game,0,arrival));
    // With only the lift unblocked, a complete lower-to-exit preview has one vertical step.
    game.units[3].cell=(BreachTacticsCell){6,6,0};
    game.units[4].cell=(BreachTacticsCell){7,1,1};
    game.units[0].ap=BreachTacticsMaxPath; // Exhaustive connectivity, not a gameplay turn.
    const int steps=BreachTacticsPath(&game,0,game.exit,path);
    assert(steps>1 && Manhattan(path[0],upper)==0);
    int transitions=0;
    for (int i=1;i<steps;++i) transitions+=path[i].level!=path[i-1].level;
    assert(transitions==0);
    assert(BreachTacticsMove(&game,0,game.exit) && game.status==BreachTacticsWon);
}

static void SquadFog(void) {
    enum { W=12, N=BreachFogSamples, Stride=W*N };
    const BreachTacticsMap map={
        .width=W,.height=1,.levels=1,.tiles="...C....#..E",.exit={11,0,0},
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{1,0,0},5,BreachTacticsMaxAP,false},
                 {{7,0,0},3,0,true},{{10,0,0},3,0,true}},
        .unitCount=4,
    };
    BreachTactics game;
    BreachTacticsFog fog={0};
    assert(BreachTacticsInit(&game,&map));
    const GridCell near=game.units[2].cell, hidden=game.units[3].cell;
    BreachTacticsUpdateFog(&fog,&game);
    assert(BreachTacticsCanAttack(&game,0,2) && !BreachTacticsCanAttack(&game,0,3));
    assert(BreachTacticsVisibility(&fog,&map,near)==BreachVisible);
    assert(BreachTacticsVisibility(&fog,&map,(GridCell){8,0,0})==BreachVisible);
    assert(BreachTacticsVisibility(&fog,&map,hidden)==BreachUnseen);
    assert(BreachTacticsVisibility(&fog,&map,(GridCell){0,0,1})==BreachUnseen);
    uint8_t mask[Stride*N];
    BreachTacticsFogMask(&fog,&map,0,mask);
    assert(N==4 && mask[Stride+8*N+2]==255 && mask[Stride+9*N+1]==0);
    assert(mask[Stride+9*N-1]>mask[Stride+9*N] && mask[Stride+9*N]>0);

    // An escort can spot a robot for the squad without granting a shot through the wall.
    game.units[1].cell=(GridCell){9,0,0};
    game.units[1].ap=0;
    BreachTacticsUpdateFog(&fog,&game);
    assert(BreachTacticsVisibility(&fog,&map,hidden)==BreachVisible);
    assert(!BreachTacticsCanAttack(&game,0,3));
    game.units[1].hp=0;
    BreachTacticsUpdateFog(&fog,&game);
    assert(BreachTacticsVisibility(&fog,&map,hidden)==BreachExplored);
    BreachTacticsFogMask(&fog,&map,0,mask);
    assert(mask[Stride+10*N+1]>0 && mask[Stride+10*N+1]<255);
    fog=(BreachTacticsFog){0};
    BreachTacticsUpdateFog(&fog,&game);
    assert(BreachTacticsVisibility(&fog,&map,hidden)==BreachUnseen);
}

static void EnemyApproach(void) {
    // The first clear shot is one step beyond two turns of movement.
    uint8_t sight[16]={[5]=1u<<GridEast};
    BreachTacticsMap map={
        .width=16,.height=1,.levels=1,.tiles="...............E",.sightMask=sight,
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{14,0,0},3,0,true}},
        .unitCount=2,.exit={15,0,0},.requireExtraction=true,
    };
    BreachTactics game;
    BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsResolveTurn(&game,events)==0 && game.units[1].cell.x==14);
    sight[5]=0;
    sight[6]=1u<<GridEast;
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].pathCount==BreachTacticsEnemyAP && events[0].target==-1);
}

static void EnemyReposition(void) {
    uint8_t edges[7]={0}, sight[7]={0};
    BreachTacticsMap map={
        .width=7,.height=1,.levels=1,.tiles="......E",.exit={6,0,0},
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{5,0,0},3,0,true}},.unitCount=2,
        .edgeMask=edges,.sightMask=sight,
    };
    BreachTactics game;
    BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
    assert(BreachTacticsInit(&game,&map));
    game.shotSeed=1500; // 81 rolls above the initial 70% chance but below 90% after moving.
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].target==0 && events[0].damage==2 && events[0].pathCount==2);
    assert(events[0].path[0].x==4 && events[0].path[1].x==3 && game.units[1].cell.x==3);
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].pathCount==1 && game.units[1].cell.x==2 && events[0].damage==2);
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].pathCount==0 && events[0].target==0); // Already guaranteed to hit.

    // A movement barrier does not block this shot. Stay put and fire.
    edges[5]=1u<<GridWest;
    assert(BreachTacticsInit(&game,&map));
    game.shotSeed=1500;
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].pathCount==0 && events[0].target==0 && events[0].damage==0);

    // Sidestep the marine's low cover to deal full damage.
    map=(BreachTacticsMap){
        .width=4,.height=2,.levels=1,.tiles=".C.E....",.exit={3,0,0},
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{2,1,0},3,0,true}},.unitCount=2,
    };
    assert(BreachTacticsInit(&game,&map));
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].pathCount==2 && game.units[1].cell.x==0 && events[0].damage==2);
}

static void EnemyPresentationEvents(void) {
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    BreachTactics before=game, withoutEvents=game;
    BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
    const int count=BreachTacticsResolveTurn(&game,actions);
    BreachTacticsEndTurn(&withoutEvents);
    assert(count>1 && count<=BreachTacticsMaxUnits);
    for (int i=0; i<count; ++i) {
        BreachTacticsEnemyAction e=actions[i];
        BreachTacticsCell here=before.units[e.unit].cell;
        assert(e.pathCount<=BreachTacticsEnemyAP && before.units[e.unit].enemy);
        for (int j=0; j<e.pathCount; ++j) {
            assert(Adjacent(here,e.path[j]));
            const BreachTacticsTile tile=BreachTacticsTileAt(game.map,e.path[j]);
            assert(tile==BreachTacticsFloor || tile==BreachTacticsLift || tile==BreachTacticsExit);
            if (here.level!=e.path[j].level)
                assert(tile==BreachTacticsLift && BreachTacticsTileAt(game.map,here)==BreachTacticsLift);
            assert(BreachTacticsUnitAt(&before,e.path[j])==-1);
            before.units[e.unit].cell=here=e.path[j];
        }
        if (e.target>=0) {
            assert(e.damage>0 && !before.units[e.target].enemy);
            assert(BreachTacticsHasSight(game.map,here,before.units[e.target].cell));
            before.units[e.target].hp-=e.damage;
            if (before.units[e.target].hp<0) before.units[e.target].hp=0;
        }
    }
    for (int i=0; i<game.unitCount; ++i) {
        assert(Manhattan(game.units[i].cell,before.units[i].cell)==0);
        assert(game.units[i].hp==before.units[i].hp);
        assert(Manhattan(game.units[i].cell,withoutEvents.units[i].cell)==0);
        assert(game.units[i].hp==withoutEvents.units[i].hp);
    }
}

static void EnemyElevatorPresentation(void) {
    BreachTactics game;
    const BreachTacticsCell lower={4,5,0}, upper={4,5,1};
    assert(BreachTacticsInit(&game,&Fixture));
    game.units[3].hp=game.units[5].hp=0;
    game.units[4].cell=upper;
    BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
    const int count=BreachTacticsResolveTurn(&game,actions);
    assert(count==1 && actions[0].unit==4);
    assert(actions[0].pathCount>=1 && Manhattan(actions[0].path[0],lower)==0);
    assert(game.units[4].cell.level==0 && actions[0].target>=0);
    assert(actions[0].pathCount+BreachTacticsAttackCost<=BreachTacticsEnemyAP);

    assert(BreachTacticsInit(&game,&Fixture));
    game.units[3].hp=game.units[5].hp=0;
    game.units[4].cell=upper;
    game.units[0].cell=lower;
    assert(BreachTacticsResolveTurn(&game,actions)==0);
    assert(game.units[0].hp==BreachTacticsMaxHP && game.units[4].cell.level==1);
}

static void ImportedEdgeContracts(void) {
    enum { W=4, H=3 };
    uint8_t move[W*H]={0}, shot[W*H]={0};
    BreachTacticsMap map={
        .width=W,.height=H,.levels=1,.originX=-14.5f,.originZ=12,
        .tiles="    "
               "...E"
               "....",
        .edgeMask=move,.sightMask=shot,
        .starts={{{0,1,0},5,BreachTacticsMaxAP,false},{{2,1,0},2,0,true}},
        .unitCount=2,.exit={3,1,0},.requireExtraction=true,
    };
    BreachTactics game;
    const BreachTacticsCell from={0,1,0}, next={1,1,0}, diagonal={1,2,0};
    move[W] = 1u<<1; // One-sided east; path detours through the second row.
    assert(BreachTacticsInit(&game,&map));
    assert(game.map==&map && BreachTacticsPath(&game,0,next,NULL)==3);
    assert(BreachTacticsHasSight(&map,from,next) && BreachTacticsHasSight(&map,next,from));
    assert(BreachTacticsCanAttack(&game,0,1));
    shot[W+1] = 1u<<3; // One-sided west on the other endpoint blocks both directions.
    assert(!BreachTacticsHasSight(&map,from,next) && !BreachTacticsHasSight(&map,next,from));
    assert(BreachTacticsHasSight(&map,from,diagonal) && BreachTacticsHasSight(&map,diagonal,from));
    shot[W] = 1u<<2;
    assert(!BreachTacticsHasSight(&map,from,diagonal) && !BreachTacticsHasSight(&map,diagonal,from));
    assert(!BreachTacticsCanAttack(&game,0,1));
    map.sightMask=NULL;
    assert(!BreachTacticsHasSight(&map,from,next));
    move[W]=0;
    assert(BreachTacticsAttack(&game,0,1) && game.status==BreachTacticsPlaying); // Must reach exit.
    assert(!BreachTacticsMove(&game,0,game.exit));
    BreachTacticsResolveTurn(&game,NULL);
    assert(BreachTacticsMove(&game,0,game.exit) && game.status==BreachTacticsWon);

    map.width=BreachTacticsMaxWidth+1;
    assert(!BreachTacticsInit(&game,&map) && game.status==BreachTacticsLost && game.map==NULL);
    map.width=W; map.exit=from;
    assert(!BreachTacticsInit(&game,&map));
    map.exit=(BreachTacticsCell){3,1,0};
    map.starts[1].cell=from;
    assert(!BreachTacticsInit(&game,&map));
    map.starts[1].cell=(BreachTacticsCell){2,1,0};
    map.tiles="    ...E...L";
    assert(!BreachTacticsInit(&game,&map)); // No invented vertical connection.
}

static void PressureDoor(void) {
    const BreachTacticsCell near={0,1,0}, far={0,2,0}, farOther={1,2,0};
    const BreachTacticsDoorEdge edges[]={{near,far},{{1,1,0},farOther}};
    const uint8_t moveMask[8]={[5]=1u<<GridWest}, sightMask[8]={[7]=1u<<GridWest};
    BreachTacticsMap map={
        .width=2,.height=4,.levels=1,.tiles="......E.",
        .edgeMask=moveMask,.sightMask=sightMask,
        .starts={{near,5,4,false},{farOther,5,0,true}},
        .unitCount=2,.exit={0,3,0},.doorEdges=edges,.doorEdgeCount=2,
    };
    BreachTactics game;
    BreachTacticsFog fog={0};
    assert(BreachTacticsInit(&game,&map));
    assert(!game.doorOpen);
    assert(BreachTacticsHasSight(&map,near,far));
    assert(!BreachTacticsGameHasSight(&game,near,far));
    assert(!BreachTacticsGameHasSight(&game,far,near));
    assert(!BreachTacticsGameHasSight(&game,near,farOther));
    assert(BreachTacticsPath(&game,0,far,NULL)==-1);
    assert(!BreachTacticsCanAttack(&game,0,1));
    BreachTacticsUpdateFog(&fog,&game);
    assert(BreachTacticsVisibility(&fog,&map,far)==BreachUnseen);

    BreachTactics preview=game;
    assert(!BreachTacticsOpenDoor(&preview,1));
    preview.units[0].ap=0;
    assert(!BreachTacticsOpenDoor(&preview,0));
    preview.units[0].ap=4;
    preview.units[0].cell=(BreachTacticsCell){0,0,0};
    assert(!BreachTacticsOpenDoor(&preview,0));
    preview.units[0].cell=far;
    assert(BreachTacticsOpenDoor(&preview,0));
    assert(BreachTacticsPath(&preview,0,near,NULL)==1);
    assert(!BreachTacticsGameHasSight(&game,near,far));

    assert(BreachTacticsOpenDoor(&game,0));
    assert(!BreachTacticsOpenDoor(&game,0) && game.units[0].ap==3);
    assert(BreachTacticsPath(&game,0,far,NULL)==1);
    assert(BreachTacticsGameHasSight(&game,(BreachTacticsCell){1,1,0},farOther));
    assert(BreachTacticsCanAttack(&game,0,1));
    assert(BreachTacticsAttack(&game,0,1) && game.units[0].ap==1 && game.units[1].hp==3);
    BreachTacticsUpdateFog(&fog,&game);
    assert(BreachTacticsVisibility(&fog,&map,far)==BreachVisible);
    assert(!BreachTacticsGameHasSight(&game,(BreachTacticsCell){0,3,0},(BreachTacticsCell){1,3,0}));
    assert(BreachTacticsMovementEdges(&game)[5]==moveMask[5]);
    assert(BreachTacticsSightEdges(&game)[5]==sightMask[5]);

    BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
    assert(BreachTacticsMove(&game,0,(BreachTacticsCell){0,0,0}));
    assert(BreachTacticsResolveTurn(&game,actions)==1);
    assert(actions[0].pathCount==1 && actions[0].path[0].z==1 && actions[0].target==0);
    assert(game.doorOpen);

    map.sightMask=NULL;
    assert(BreachTacticsInit(&game,&map));
    assert(!game.doorOpen && BreachTacticsPath(&game,0,far,NULL)==-1);
    assert(!BreachTacticsGameHasSight(&game,near,far));
    assert(BreachTacticsResolveTurn(&game,actions)==0);
    assert(BreachTacticsOpenDoor(&game,0));
    assert(!BreachTacticsGameHasSight(&game,far,farOther));
    const BreachTacticsDoorEdge diagonal={near,farOther};
    map.doorEdges=&diagonal;
    map.doorEdgeCount=1;
    assert(!BreachTacticsInit(&game,&map));
}

static void OrderedDestinations(void) {
    BreachTacticsMap map={
        .width=8,.height=2,.levels=1,.tiles="        "
                                            "..E.....",
        .starts={{{0,1,0},5,BreachTacticsMaxAP,false},{{7,1,0},2,0,true}},
        .unitCount=2,.exit={2,1,0},
        .destinations={{5,1,0},{4,1,0},{2,1,0}},.destinationCount=3,
    };
    BreachTactics game;
    const BreachTacticsCell beforeExit={1,1,0}, beyond={6,1,0};
    assert(BreachTacticsInit(&game,&map));
    assert(Manhattan(BreachTacticsDestination(&game),map.destinations[0])==0);
    assert(BreachTacticsMove(&game,0,game.exit));
    assert(game.destinationIndex==0 && game.status==BreachTacticsPlaying); // Premature extraction.
    game.units[0].ap=BreachTacticsMaxAP;
    assert(BreachTacticsMove(&game,0,map.destinations[0]));
    assert(game.destinationIndex==1 && game.status==BreachTacticsPlaying); // x=4 crossed out of order.
    assert(Manhattan(BreachTacticsDestination(&game),map.destinations[1])==0);
    game.units[0].ap=BreachTacticsMaxAP;
    assert(BreachTacticsMove(&game,0,beforeExit)); // Cross x=4 and the exit; do not extract until landing.
    assert(game.destinationIndex==2 && game.status==BreachTacticsPlaying);
    game.units[0].ap=BreachTacticsMaxAP;
    assert(BreachTacticsMove(&game,0,game.exit));
    assert(game.destinationIndex==3 && game.status==BreachTacticsWon);

    uint8_t sight[16]={[8+5]=1u<<GridEast};
    map.sightMask=sight;
    assert(BreachTacticsInit(&game,&map));
    BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
    assert(BreachTacticsResolveTurn(&game,events)==1);
    assert(events[0].pathCount==2 && Manhattan(events[0].path[1],map.destinations[0])==0);
    assert(game.destinationIndex==0); // Enemy crossing isn't squad progress.
    assert(BreachTacticsAttack(&game,0,1)); // Last enemy defeated without touching any waypoint.
    assert(game.status==BreachTacticsPlaying && game.destinationIndex==0);

    // One move can complete multiple intermediate waypoints when passed in order.
    map.destinations[0]=(BreachTacticsCell){3,1,0};
    assert(BreachTacticsInit(&game,&map));
    game.units[0].cell=game.exit;
    assert(BreachTacticsMove(&game,0,beyond));
    assert(game.destinationIndex==2 && game.status==BreachTacticsPlaying);

    map.destinationCount=2; // Must terminate in the exact exit cell.
    assert(!BreachTacticsInit(&game,&map));
    map.destinationCount=3;
    map.destinations[0]=map.destinations[1]; // A later step must be distinct.
    assert(!BreachTacticsInit(&game,&map));
    map.destinations[0]=(BreachTacticsCell){3,0,0}; // Void can't be a destination.
    assert(!BreachTacticsInit(&game,&map));
    map.destinationCount=BreachTacticsMaxDestinations+1;
    assert(!BreachTacticsInit(&game,&map));
}

static void Gestures(void) {
    // Follow the current action through movement, firing and projectile flight.
    const int selected=2;
    BreachTacticsEnemyAction enemy={.unit=4,.target=0,.pathCount=2};
    BreachCameraFollow follow=BreachCameraSubject(selected,&enemy,true,12);
    assert(follow.unit==4 && follow.wait);
    follow=BreachCameraSubject(selected,&enemy,true,1);
    assert(follow.unit==4 && !follow.wait);
    enemy.target=-1;
    follow=BreachCameraSubject(selected,&enemy,true,0);
    assert(follow.unit==4 && !follow.wait);
    enemy=(BreachTacticsEnemyAction){.unit=5,.target=selected};
    follow=BreachCameraSubject(selected,&enemy,false,12);
    assert(follow.unit==-1 && !follow.wait);
    follow=BreachCameraSubject(selected,&enemy,true,12);
    assert(follow.unit==5 && follow.wait);
    follow=BreachCameraSubject(selected,NULL,false,12);
    assert(follow.unit==selected && !follow.wait);

    // A follow update after the portrait tap must not pull the camera off the marine.
    for (int z=-12;z<=12;z+=6) {
        assert(BreachCameraFollowZ(z,true)==z);
        assert(fabsf(BreachCameraFollowZ(z,false)-z+2.8f)<1e-5f);
    }
    assert(BreachCameraFollowBlend(0)==0);
    assert(BreachCameraFollowBlend(-.01f)==0);
    assert(BreachCameraFollowBlend(NAN)==0);
    const float frame=BreachCameraFollowBlend(1.f/60.f);
    assert(frame>0 && frame<1);
    // Two 60 Hz updates from the same start equal one 30 Hz update.
    assert(fabsf(frame+(1-frame)*frame-BreachCameraFollowBlend(1.f/30.f))<1e-6f);

    // A foreshortened, rotated +X/+Z basis as seen from the overhead camera.
    const float xx=38, xy=5, zx=-12, zy=-24;
    const int dx[]={0,1,1,1,0,-1,-1,-1}, dz[]={1,1,0,-1,-1,-1,0,1};
    assert(BreachFacingCount==8);
    for (int i=0;i<BreachFacingCount;i++) {
        const float x=dx[i]*xx+dz[i]*zx, y=dx[i]*xy+dz[i]*zy;
        assert(BreachFacingFromDrag(x,y,xx,xy,zx,zy,BreachFacingNone)==i);
        // A camera quarter-turn preserves both the preview and arrival heading.
        assert(BreachFacingFromDrag(y,-x,xy,-xx,zy,-zx,BreachFacingNone)==i);
        const float yaw=BreachFacingYaw(i), length=hypotf(dx[i],dz[i]);
        assert(BreachFacingForYaw(yaw-2*3.14159265f)==i);
        assert(fabsf(sinf(yaw)*length-dx[i])<1e-5f && fabsf(cosf(yaw)*length-dz[i])<1e-5f);
    }
    assert(BreachFacingFromDrag(.6f*xx+zx,.6f*xy+zy,xx,xy,zx,zy,BreachFacingNone)==BreachFacingSouthEast);
    // Small reversals just past a boundary do not switch sectors or repeat a tick.
    assert(BreachFacingFromDrag(44,100,100,0,0,100,BreachFacingSouth)==BreachFacingSouth);
    assert(BreachFacingFromDrag(55,100,100,0,0,100,BreachFacingSouth)==BreachFacingSouthEast);
    assert(BreachFacingFromDrag(-40,100,100,0,0,100,BreachFacingSouthWest)==BreachFacingSouthWest);
    assert(BreachFacingFromDrag(5,-3,xx,xy,zx,zy,BreachFacingEast)==BreachFacingNone);
    assert(BreachFacingFromDrag(27,-20,xx,xy,2*xx,2*xy,BreachFacingNone)==BreachFacingNone);
    assert(fabsf(BreachZoomDefault-1.36125f)<.00001f);
    float closer=BreachZoomDistanceScale(BreachZoomDefault,logf(1.25f));
    assert(fabsf(closer-1.089f)<.00001f);
    assert(fabsf(BreachZoomDistanceScale(closer,-logf(1.25f))-BreachZoomDefault)<.00001f);
    float nearest=BreachZoomDistanceScale(BreachZoomDefault,.9f);
    float farthest=BreachZoomDistanceScale(BreachZoomDefault,-.9f);
    assert(fabsf(nearest-.9075f)<.00001f);
    assert(farthest==1.815f);
    assert(BreachZoomDistanceScale(nearest,.1f)==nearest);
    assert(BreachZoomDistanceScale(farthest,-.1f)==farthest);
    assert(BreachZoomDistanceScale(BreachZoomDefault,NAN)==BreachZoomDefault);
    const float quarter=1.570796327f;
    float yaw=BreachOrbitYaw(0,quarter);
    assert(fabsf(yaw-quarter)<.00001f);
    assert(fabsf(BreachOrbitYaw(yaw,-quarter))<.00001f);
    assert(fabsf(BreachOrbitYaw(yaw,4*quarter)-yaw)<.00001f);
    assert(BreachOrbitYaw(yaw,NAN)==yaw);

}

static void Footsteps(void) {
    float phase=0;
    assert(!BreachFootstepAdvance(&phase,.12f,.25f));
    assert(!BreachFootstepAdvance(&phase,0,.25f)); // Lift travel adds no walking time.
    assert(BreachFootstepAdvance(&phase,.15f,.25f));
    assert(fabsf(phase-.02f)<1e-5f);
    assert(BreachFootstepAdvance(&phase,.55f,.25f));
    assert(fabsf(phase-.07f)<1e-5f);
    assert(!BreachFootstepAdvance(&phase,.1f,0));
    assert(!BreachFootstepAdvance(&phase,NAN,.25f));
}

static void ShotOutcomes(void) {
    const BreachTacticsMap map={
        .width=6,.height=2,.levels=1,.tiles="......E.....",.exit={0,1,0},
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{5,0,0},3,0,true}},.unitCount=2,
    };
    BreachTactics initial;
    assert(BreachTacticsInit(&initial,&map));
    for (int distance=1; distance<=7; ++distance) {
        const int expected[]={0,100,100,90,80,70,60,50};
        BreachTacticsCell a=map.starts[0].cell, b={distance,0,0};
        assert(BreachTacticsHitChance(a,b)==expected[distance]);
        assert(BreachTacticsHitChance(b,a)==expected[distance]);
    }
    // The beetle closes two cells before firing. These rolls hit or miss at both ranges.
    for (int miss=0; miss<=1; ++miss) {
        BreachTactics marine=initial, robot=initial;
        const uint32_t seed=miss ? 1800 : 0;
        marine.shotSeed=robot.shotSeed=seed;
        const int damage=miss ? 0 : 2;
        assert(BreachTacticsAttackDamage(&marine,0,1)==2);
        assert(!BreachTacticsAttack(&marine,0,0) && marine.shotSeed==seed);
        assert(BreachTacticsAttack(&marine,0,1));
        assert(marine.units[0].ap==BreachTacticsMaxAP-BreachTacticsAttackCost && marine.units[1].hp==3-damage);
        BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
        assert(BreachTacticsResolveTurn(&robot,events)==1);
        assert(events[0].pathCount==2 && events[0].target==0 && events[0].damage==damage);
        assert(robot.units[0].hp==5-damage && robot.shotSeed==marine.shotSeed);
    }
}

static void LongShots(void) {
    BreachTacticsMap map={
        .width=16,.height=1,.levels=1,.tiles="..............CE",.exit={15,0,0},
        .starts={{{0,0,0},5,BreachTacticsMaxAP,false},{{13,0,0},3,0,true}},.unitCount=2,
    };
    BreachTactics game;
    BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
    const BreachTacticsCell start=map.starts[0].cell, target=map.starts[1].cell;
    const BreachTacticsCell corner={BreachTacticsMaxWidth-1,BreachTacticsMaxHeight-1,0};
    assert(BreachTacticsHitChance(start,corner)>0);
    assert(BreachTacticsHitChance(start,corner)<BreachTacticsHitChance(start,target));
    assert(BreachTacticsHitChance(start,target)<BreachTacticsHitChance(start,(BreachTacticsCell){7,0,0}));
    for (int miss=0; miss<=1; ++miss) {
        assert(BreachTacticsInit(&game,&map));
        const uint32_t seed=miss ? 1800 : 2000;
        game.shotSeed=seed;
        assert(BreachTacticsCanAttack(&game,0,1) && BreachTacticsAttack(&game,0,1));
        assert(game.units[0].ap==BreachTacticsMaxAP-BreachTacticsAttackCost && game.units[1].hp==(miss ? 3 : 1));
        game.shotSeed=seed;
        assert(BreachTacticsResolveTurn(&game,events)==1);
        assert(events[0].target==0 && events[0].pathCount==2 && events[0].damage==(miss ? 0 : 2));
        assert(events[0].path[0].x==12 && events[0].path[1].x==11 && game.units[1].cell.x==11);
    }
    map.tiles="......#.......CE";
    assert(BreachTacticsInit(&game,&map));
    assert(!BreachTacticsAttack(&game,0,1) && game.units[0].ap==BreachTacticsMaxAP && game.shotSeed==0);
}

static void BulletFlight(void) {
    const simd_float3 origin={2,1.4f,3}, target={2,.5f,9};
    simd_float3 position;
    // Short, medium and long shots cover the same distance in one frame.
    for (int metres=1;metres<=100;metres*=10) {
        BreachBullet test=BreachBulletLaunch(origin,origin+(simd_float3){metres,0,0},0);
        assert(!BreachBulletAdvance(&test,.02f,&position));
        assert(fabsf(simd_distance(position,origin)-.52f)<.001f);
    }
    BreachBullet hit=BreachBulletLaunch(origin,target,0);
    assert(!BreachBulletAdvance(&hit,0,&position) && simd_distance(position,origin)<.001f);
    assert(!BreachBulletAdvance(&hit,hit.duration*.5f,&position));
    assert(simd_distance(position,(origin+target)*.5f)<.001f);
    assert(BreachBulletAdvance(&hit,1,&position) && simd_distance(position,target)<.001f);
    assert(!BreachBulletAdvance(&hit,1,&position));
    for (int side=-1; side<=1; side+=2) {
        BreachBullet miss=BreachBulletLaunch(origin,target,side*.9f);
        assert(fabsf(simd_length(miss.travel)-32.f)<.001f);
        assert(fabsf(miss.duration-32.f/26.f)<.001f);
        const float pass=(target.z-origin.z)/miss.travel.z;
        assert(!BreachBulletAdvance(&miss,pass*miss.duration,&position));
        assert(fabsf(position.z-target.z)<.001f && (target.x-position.x)*side>.85f);
        assert(!BreachBulletAdvance(&miss,.2f,&position) && position.z>target.z+5);
        assert(BreachBulletAdvance(&miss,2,&position) && !miss.wallImpact);
        assert(fabsf(simd_distance(position,origin)-32.f)<.001f);
        BreachBullet distant=BreachBulletLaunch(origin,origin+(simd_float3){0,0,40},side*.9f);
        assert(distant.travel.z>51.f);

        BreachBullet wallMiss=BreachBulletLaunch(origin,target,side*.9f);
        const simd_float3 wall=origin+simd_normalize(wallMiss.travel)*5;
        const simd_float3 normal={0,0,-1};
        BreachBulletWallImpact(&wallMiss,wall,normal);
        assert(wallMiss.wallImpact && simd_distance(wallMiss.wallNormal,normal)<.001f);
        assert(fabsf(wallMiss.duration-5.f/26)<.001f);
        assert(!BreachBulletAdvance(&wallMiss,wallMiss.duration*.5f,&position));
        assert(simd_distance(position,(origin+wall)*.5f)<.001f);
        assert(BreachBulletAdvance(&wallMiss,1,&position) && simd_distance(position,wall)<.001f);
    }
}

static void ShotTiming(void) {
    BreachShotClock shot={.phase=BreachShotAim,.hold=.6f};
    assert(!BreachShotAdvance(&shot,.49f) && shot.phase==BreachShotAim);
    assert(BreachShotAdvance(&shot,.01f) && shot.phase==BreachShotBurst && shot.fired==1);
    assert(!BreachShotAdvance(&shot,.08f));
    assert(BreachShotAdvance(&shot,.03f) && shot.fired==2);
    assert(!BreachShotAdvance(&shot,.08f));
    assert(BreachShotAdvance(&shot,.02f) && shot.phase==BreachShotHold && shot.fired==3);
    assert(!BreachShotAdvance(&shot,.30f) && shot.phase==BreachShotHold);
    assert(!BreachShotAdvance(&shot,.31f) && shot.phase==BreachShotIdle);
    shot=(BreachShotClock){.phase=BreachShotAim,.hold=.6f};
    assert(BreachShotAdvance(&shot,2) && shot.fired==1 && shot.elapsed==0);
    assert(!BreachShotAdvance(&shot,NAN) && !BreachShotAdvance(&shot,0));
    assert(BreachShotAdvance(&shot,2) && shot.fired==2);
    assert(BreachShotAdvance(&shot,2) && shot.fired==3 && shot.phase==BreachShotHold && shot.elapsed==0);
    assert(!BreachShotAdvance(&shot,2) && shot.phase==BreachShotIdle);
    assert(!BreachShotAdvance(&shot,2));
}

static void InertialMapPan(void) {
    const float lower=0,upper=30,reach=3,dt=1.f/60.f;
    assert(BreachPanRubber(15,lower,upper,reach)==15);
    const float low=BreachPanRubber(-4,lower,upper,reach);
    const float high=BreachPanRubber(34,lower,upper,reach);
    assert(low<0 && low>-reach && high>30 && high<30+reach);
    assert(fabsf(BreachPanUnrubber(low,lower,upper,reach)+4)<1e-5f);
    assert(fabsf(BreachPanUnrubber(high,lower,upper,reach)-34)<1e-5f);
    assert(BreachPanRubber(100,lower,upper,reach)-high < high-upper);

    BreachPanAxis release={12,18};
    BreachPanAxis one=BreachPanAdvance(release,lower,upper,reach,dt);
    assert(one.position>release.position && one.velocity<release.velocity);
    BreachPanAxis two=BreachPanAdvance(one,lower,upper,reach,dt);
    BreachPanAxis doubleStep=BreachPanAdvance(release,lower,upper,reach,2*dt);
    assert(fabsf(two.position-doubleStep.position)<1e-5f);
    assert(fabsf(two.velocity-doubleStep.velocity)<1e-5f);
    for (int i=0;i<180;i++) one=BreachPanAdvance(one,lower,upper,reach,dt);
    assert(one.position>release.position && one.position<16 && one.velocity==0);

    // In-bounds flick may pass the rim, but the spring returns to the edge.
    BreachPanAxis rim={29.96f,20};
    rim=BreachPanAdvance(rim,lower,upper,reach,dt);
    assert(rim.position>upper && rim.position<upper+reach);
    for (int i=0;i<180;i++) {
        rim=BreachPanAdvance(rim,lower,upper,reach,dt);
        assert(rim.position>=upper && rim.position<upper+reach);
    }
    assert(rim.position==upper && rim.velocity==0);
    BreachPanAxis cancelled={low,0};
    for (int i=0;i<180;i++) {
        BreachPanAxis next=BreachPanAdvance(cancelled,lower,upper,reach,dt);
        assert(next.position>=cancelled.position && next.position<=lower);
        cancelled=next;
    }
    assert(cancelled.position==lower && cancelled.velocity==0);
}

static void HoldToMove(void) {
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    BreachBoardHold hold=BreachHoldBegin(&game,0,(BreachTacticsCell){7,7,0});
    assert(hold.arrival==BreachFacingEast);
    const BreachTacticsCell turn[]={{4,7,0},{3,7,0},{3,7,1}};
    assert(BreachRouteFacing(game.units[0].cell,turn,1)==BreachFacingNorth);
    assert(BreachRouteFacing(game.units[0].cell,turn,3)==BreachFacingWest);
    assert(BreachRouteFacing(turn[1],turn+2,1)==BreachFacingNone);
    assert(hold.phase==BreachHoldWaiting && hold.target<0 && BreachHoldProgress(hold)==0);
    assert(!BreachHoldCommits(hold,true));
    assert(!BreachHoldAdvance(&hold,.15f));
    assert(BreachHoldProgress(hold)>0 && BreachHoldProgress(hold)<1);
    BreachHoldDrag(&hold,7.f);
    assert(hold.phase==BreachHoldWaiting);
    assert(BreachHoldAdvance(&hold,.20f));
    assert(BreachHoldProgress(hold)==1);
    assert(BreachHoldCommits(hold,true) && !BreachHoldCommits(hold,false));
    assert(!BreachHoldAdvance(&hold,.5f));
    BreachHoldDrag(&hold,36.f);
    assert(BreachHoldCommits(hold,true)); // After the ring appears, dragging aims.

    hold=BreachHoldBegin(&game,0,(BreachTacticsCell){4,7,0});
    BreachHoldDrag(&hold,9);
    assert(!BreachHoldAdvance(&hold,1) && hold.phase==BreachHoldPan);
    assert(!BreachHoldCommits(hold,true)); // A quick swipe pans, even if it then stops.
    assert(BreachHoldProgress(hold)==0);
    hold=(BreachBoardHold){0};
    assert(!BreachHoldAdvance(&hold,1) && !BreachHoldCommits(hold,true)); // Cancellation / pinch.
}

static void HoldToShoot(void) {
    BreachTactics game;
    assert(BreachTacticsInit(&game,&Fixture));
    const BreachTacticsCell enemy=game.units[3].cell;
    assert(BreachHoldBegin(&game,2,game.units[0].cell).phase==BreachHoldPan);
    assert(BreachHoldBegin(&game,2,game.units[4].cell).phase==BreachHoldPan);
    assert(BreachHoldBegin(&game,2,(BreachTacticsCell){5,8,0}).phase==BreachHoldPan);
    BreachBoardHold hold=BreachHoldBegin(&game,2,enemy);
    assert(hold.unit==2 && hold.target==3);
    assert(!BreachHoldAdvance(&hold,.17f) && BreachHoldProgress(hold)==.5f);
    assert(!BreachHoldCommits(hold,true));
    assert(BreachHoldAdvance(&hold,.17f) && BreachHoldProgress(hold)==1);
    assert(BreachHoldCommits(hold,true) && !BreachHoldCommits(hold,false));
    BreachHoldDrag(&hold,8);
    assert(!BreachHoldCommits(hold,true) && BreachHoldProgress(hold)==0);
    assert(game.units[2].ap==BreachTacticsMaxAP && game.units[3].hp==3);
    game.units[2].ap=BreachTacticsAttackCost-1;
    assert(BreachHoldBegin(&game,2,enemy).phase==BreachHoldPan);
}

int main(void) {
    PathAndAP();
    DiagonalMovement();
    SightAndCover();
    OpenGap();
    TurnsAndEndStates();
    ProtectCorporal();
    DeckPicking();
    FloorsAndElevator();
    SquadFog();
    EnemyApproach();
    EnemyReposition();
    EnemyPresentationEvents();
    EnemyElevatorPresentation();
    ImportedEdgeContracts();
    PressureDoor();
    OrderedDestinations();
    Gestures();
    Footsteps();
    InertialMapPan();
    HoldToMove();
    HoldToShoot();
    ShotOutcomes();
    LongShots();
    BulletFlight();
    ShotTiming();
    puts("BreachTactics: path/diagonals/occupancy/AP, symmetric sight/cover, deck boundaries/lift, enemy turns, imported edge masks, pressure door, ordered destinations, gestures, inertial pan, move and shot holds, shot timing and all end states passed");
    return 0;
}
