#include "../Game/BreachTactics.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static int Manhattan(BreachTacticsCell a, BreachTacticsCell b) {
    return abs(a.x-b.x)+abs(a.z-b.z)+abs(a.level-b.level);
}

static void PathAndAP(void) {
    BreachTactics game;
    BreachTacticsInit(&game);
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
    BreachTacticsCell prev=game.units[0].cell;
    for (int i=0;i<steps;++i) {
        assert(Manhattan(prev,path[i])==1);
        assert(BreachTacticsUnitAt(&game,path[i])==-1);
        prev=path[i];
    }
    assert(Manhattan(prev,destination)==0);
    assert(BreachTacticsMove(&game,0,destination));
    assert(game.units[0].ap==2 && game.units[1].ap==BreachTacticsMaxAP);
    assert(!BreachTacticsMove(&game,0,(BreachTacticsCell){4,7,0}));
    assert(Manhattan(game.units[0].cell,destination)==0 && game.units[0].ap==2);
}

static void SightAndCover(void) {
    const BreachTacticsCell blockedA={4,4,1}, blockedB={4,2,1}, openA={2,4,1}, openB={2,2,1};
    assert(!BreachTacticsHasSight(blockedA,blockedB));
    assert(BreachTacticsHasSight(openA,openB));
    for (int level=0;level<BreachTacticsLevels;++level)
    for (int z=0;z<BreachTacticsHeight;++z) for (int x=0;x<BreachTacticsWidth;++x)
        for (int Z=0;Z<BreachTacticsHeight;++Z) for (int X=0;X<BreachTacticsWidth;++X)
            assert(BreachTacticsHasSight((BreachTacticsCell){x,z,level},(BreachTacticsCell){X,Z,level})==
                   BreachTacticsHasSight((BreachTacticsCell){X,Z,level},(BreachTacticsCell){x,z,level}));
    BreachTactics game;
    BreachTacticsInit(&game);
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
    BreachTacticsInit(&game);
    game.units[0].ap=0;
    const BreachTacticsCell point=game.units[4].cell;
    BreachTacticsEndTurn(&game);
    assert(game.turn==2 && game.units[0].ap==BreachTacticsMaxAP);
    assert(Manhattan(game.units[4].cell,point)>0);

    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){4,1,1};
    assert(BreachTacticsMove(&game,0,game.exit) && game.status==BreachTacticsWon);
    assert(!BreachTacticsMove(&game,0,(BreachTacticsCell){4,1,1}));
    BreachTacticsEndTurn(&game);
    assert(game.turn==1 && game.status==BreachTacticsWon);

    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){4,7,0};
    game.units[3].hp=2; game.units[4].hp=game.units[5].hp=0;
    assert(BreachTacticsAttack(&game,0,3) && game.status==BreachTacticsWon);

    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){4,7,0};
    game.units[0].hp=1; game.units[1].hp=game.units[2].hp=0;
    BreachTacticsEndTurn(&game);
    assert(game.status==BreachTacticsLost && game.units[0].hp==0);
}

static void FloorsAndElevator(void) {
    BreachTactics game;
    BreachTacticsInit(&game);
    const BreachTacticsCell lower={4,5,0}, upper={4,5,1}, arrival={4,4,1};
    assert(BreachTacticsTileAt(lower)==BreachTacticsLift && BreachTacticsTileAt(upper)==BreachTacticsLift);
    assert(BreachTacticsTileAt((BreachTacticsCell){4,4,0})==BreachTacticsVoid);
    assert(BreachTacticsTileAt((BreachTacticsCell){4,5,2})==BreachTacticsVoid);
    assert(BreachTacticsTileAt((BreachTacticsCell){-1,5,0})==BreachTacticsVoid);
    assert(BreachTacticsTileAt((BreachTacticsCell){4,6,1})==BreachTacticsVoid);
    assert(BreachTacticsTileAt((BreachTacticsCell){2,5,0})==BreachTacticsWall);
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){4,4,0},NULL)==-1);
    assert(BreachTacticsPath(&game,0,game.exit,NULL)==-1); // Not within this turn.
    BreachTacticsCell path[BreachTacticsMaxPath];
    assert(BreachTacticsPath(&game,0,arrival,path)==5);
    assert(Manhattan(path[2],lower)==0 && Manhattan(path[3],upper)==0 && Manhattan(path[4],arrival)==0);
    assert(BreachTacticsMove(&game,0,arrival) && game.units[0].ap==1);
    assert(game.units[0].cell.level==1 && game.status==BreachTacticsPlaying);
    assert(BreachTacticsMove(&game,0,upper) && game.units[0].ap==0);
    assert(!BreachTacticsMove(&game,0,lower));
    assert(!BreachTacticsHasSight(upper,lower));
    assert(!BreachTacticsHasSight(arrival,(BreachTacticsCell){4,6,0}));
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

static void EnemyPresentationEvents(void) {
    BreachTactics game;
    BreachTacticsInit(&game);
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
            assert(Manhattan(here,e.path[j])==1);
            const BreachTacticsTile tile=BreachTacticsTileAt(e.path[j]);
            assert(tile==BreachTacticsFloor || tile==BreachTacticsLift || tile==BreachTacticsExit);
            if (here.level!=e.path[j].level)
                assert(tile==BreachTacticsLift && BreachTacticsTileAt(here)==BreachTacticsLift);
            assert(BreachTacticsUnitAt(&before,e.path[j])==-1);
            before.units[e.unit].cell=here=e.path[j];
        }
        if (e.target>=0) {
            assert(e.damage>0 && !before.units[e.target].enemy);
            assert(BreachTacticsHasSight(here,before.units[e.target].cell));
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
    BreachTacticsInit(&game);
    game.units[3].hp=game.units[5].hp=0;
    game.units[4].cell=upper;
    BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
    const int count=BreachTacticsResolveTurn(&game,actions);
    assert(count==1 && actions[0].unit==4);
    assert(actions[0].pathCount>=1 && Manhattan(actions[0].path[0],lower)==0);
    assert(game.units[4].cell.level==0 && actions[0].target>=0);
    assert(actions[0].pathCount+BreachTacticsAttackCost<=BreachTacticsEnemyAP);

    BreachTacticsInit(&game);
    game.units[3].hp=game.units[5].hp=0;
    game.units[4].cell=upper;
    game.units[0].cell=lower;
    assert(BreachTacticsResolveTurn(&game,actions)==0);
    assert(game.units[0].hp==BreachTacticsMaxHP && game.units[4].cell.level==1);
}

int main(void) {
    PathAndAP();
    SightAndCover();
    TurnsAndEndStates();
    FloorsAndElevator();
    EnemyPresentationEvents();
    EnemyElevatorPresentation();
    puts("BreachTactics: path/occupancy/AP, symmetric sight/cover, deck boundaries/lift, enemy turns and all end states passed");
    return 0;
}
