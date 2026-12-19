#include "../Game/BreachTactics.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static int Manhattan(BreachTacticsCell a, BreachTacticsCell b) {
    return abs(a.x-b.x)+abs(a.z-b.z);
}

static void PathAndAP(void) {
    BreachTactics game;
    BreachTacticsInit(&game);
    BreachTacticsCell path[BreachTacticsMaxPath];
    assert(game.turn==1 && game.status==BreachTacticsPlaying && game.unitCount==6);
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){3,8},path)==-1); // Ally.
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){4,6},path)==-1); // Wall.
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){5,8},path)==-1); // Cover.
    assert(BreachTacticsPath(&game,0,(BreachTacticsCell){10,8},path)==-1); // Outside.
    assert(BreachTacticsPath(&game,3,(BreachTacticsCell){2,5},path)==-1); // Enemy.
    assert(BreachTacticsPath(&game,0,game.units[0].cell,path)==0);
    const BreachTacticsCell destination={7,7};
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
    assert(!BreachTacticsMove(&game,0,(BreachTacticsCell){4,7}));
    assert(Manhattan(game.units[0].cell,destination)==0 && game.units[0].ap==2);
}

static void SightAndCover(void) {
    const BreachTacticsCell blockedA={4,4}, blockedB={4,2}, openA={2,4}, openB={2,2};
    assert(!BreachTacticsHasSight(blockedA,blockedB));
    assert(BreachTacticsHasSight(openA,openB));
    for (int z=0;z<BreachTacticsHeight;++z) for (int x=0;x<BreachTacticsWidth;++x)
        for (int Z=0;Z<BreachTacticsHeight;++Z) for (int X=0;X<BreachTacticsWidth;++X)
            assert(BreachTacticsHasSight((BreachTacticsCell){x,z},(BreachTacticsCell){X,Z})==
                   BreachTacticsHasSight((BreachTacticsCell){X,Z},(BreachTacticsCell){x,z}));
    BreachTactics game;
    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){2,4};
    game.units[3].cell=(BreachTacticsCell){5,4}; // Cover at {4,4}.
    assert(BreachTacticsCanAttack(&game,0,3));
    assert(!BreachTacticsCanAttack(&game,0,1));
    assert(BreachTacticsAttackDamage(&game,0,3)==1);
    assert(BreachTacticsAttack(&game,0,3));
    assert(game.units[0].ap==BreachTacticsMaxAP-BreachTacticsAttackCost && game.units[3].hp==2);
    game.units[0].cell=(BreachTacticsCell){6,4}; // Same target, now exposed.
    assert(BreachTacticsAttackDamage(&game,0,3)==2);
    assert(BreachTacticsAttack(&game,0,3));
    assert(BreachTacticsUnitAt(&game,(BreachTacticsCell){5,4})==-1 && game.units[3].hp==0);
}

static void TurnsAndEndStates(void) {
    BreachTactics game;
    BreachTacticsInit(&game);
    game.units[0].ap=0;
    const BreachTacticsCell point=game.units[3].cell;
    BreachTacticsEndTurn(&game);
    assert(game.turn==2 && game.units[0].ap==BreachTacticsMaxAP);
    assert(Manhattan(game.units[3].cell,point)>0);

    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){4,1};
    assert(BreachTacticsMove(&game,0,game.exit) && game.status==BreachTacticsWon);
    assert(!BreachTacticsMove(&game,0,(BreachTacticsCell){4,1}));
    BreachTacticsEndTurn(&game);
    assert(game.turn==1 && game.status==BreachTacticsWon);

    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){2,5};
    game.units[3].hp=2; game.units[4].hp=game.units[5].hp=0;
    assert(BreachTacticsAttack(&game,0,3) && game.status==BreachTacticsWon);

    BreachTacticsInit(&game);
    game.units[0].cell=(BreachTacticsCell){2,5};
    game.units[0].hp=1; game.units[1].hp=game.units[2].hp=0;
    BreachTacticsEndTurn(&game);
    assert(game.status==BreachTacticsLost && game.units[0].hp==0);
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
            assert(BreachTacticsTileAt(e.path[j])==BreachTacticsFloor);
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

int main(void) {
    PathAndAP();
    SightAndCover();
    TurnsAndEndStates();
    EnemyPresentationEvents();
    puts("BreachTactics: path/occupancy/AP, symmetric sight/cover, enemy turns and all end states passed");
    return 0;
}
