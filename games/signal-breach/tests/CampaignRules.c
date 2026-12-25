#include "../game/BreachTactics.h"
#include <assert.h>
// A console is not a movement checkpoint. A rally cannot be solved by leaving
// one marine behind, and a telegraphed duct may not deal damage on arrival.
static void FreightMissionRules(void) {
    BreachTacticsMap m={.width=8,.height=3,.levels=1,.tiles="........" ".......E" "........",
      .starts={{{1,1,0},5,4,false},{{0,2,0},5,4,false},{{6,2,0},2,0,true,BreachSkitterRole}},
      .unitCount=3,.exit={7,1,0},.corporal=0,.destinationCount=3,.requireExtraction=true,
      .destinations={{2,1,0},{4,1,0},{7,1,0}},.objectives={{BreachUse,0},{BreachRally,0},{BreachVisit,0}},
      .heldUnits=(1u<<2),.telegraphArrivals=true};
    BreachTactics g;assert(BreachTacticsInit(&g,&m));
    assert(!BreachTacticsCanUse(&g,1));assert(!BreachTacticsCanUse(&g,2));
    assert(BreachTacticsMove(&g,0,(GridCell){2,1,0}) && g.destinationIndex==0);
    int ap=g.units[0].ap;assert(BreachTacticsUse(&g,0) && g.units[0].ap==ap-1 && g.destinationIndex==1);
    assert(!BreachTacticsUse(&g,0));assert(BreachTacticsMove(&g,0,(GridCell){4,1,0}) && g.destinationIndex==1);
    assert(BreachTacticsMove(&g,1,(GridCell){3,2,0}) && g.destinationIndex==2);
    assert(BreachTacticsSpawnHeld(&g,(1u<<2))&&g.freshArrivals==(1u<<2));
    BreachTacticsEnemyAction a[BreachTacticsMaxUnits];assert(BreachTacticsResolveTurn(&g,a)==0 && g.freshArrivals==0);
    assert(BreachTacticsSpawnHeld(&g,(1u<<2)) && !g.freshArrivals);
    assert(BreachTacticsMove(&g,0,m.exit)&&g.status==BreachTacticsWon);
}

int main(void) { FreightMissionRules();return 0; }
