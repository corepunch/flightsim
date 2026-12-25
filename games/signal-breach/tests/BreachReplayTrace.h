// QA only. Wrap the public calls in the stock player policy; emit accepted routes,
// shot outcomes and all authoritative unit/AP/HP/RNG state with no structure padding.
#include "BreachTactics.h"
#include <stdio.h>
static void Cell(GridCell a){printf("%d,%d,%d;",a.x,a.z,a.level);}
static void Snap(BreachTactics*g){printf("%d,%d,%d,%u,%u,%u,%u|",g->turn,g->destinationIndex,g->status,g->heldUnits,g->freshArrivals,g->pinned,g->shotSeed);for(int i=0;i<g->unitCount;i++){Cell(g->units[i].cell);printf("%d,%d;",g->units[i].hp,g->units[i].ap);if(g->units[i].enemy&&g->units[i].role==BreachPrismRole)printf("charge=%u;",g->chargeCell[i]);}putchar('\n');}
static int Move(BreachTactics*g,int u,GridCell b,GridCell*a,GridCell*p){GridCell first={0},steps[BreachTacticsMaxAP];if(!a)a=&first;if(!p)p=steps;int n=BreachTacticsCommitMove(g,u,b,a,p);if(n<=0)return n;printf("MOVE %d %d ",u,n);Cell(*a);for(int i=0;i<n;i++)Cell(p[i]);Snap(g);return n;}
static bool SimpleMove(BreachTactics*g,int a,GridCell b){return Move(g,a,b,NULL,NULL)>0;}
static bool Attack(BreachTactics*g,int a,int b){bool done=BreachTacticsAttack(g,a,b);if(done){printf("SHOT %d %d ",a,b);Snap(g);}return done;}
static bool Use(BreachTactics*g,int a){bool done=BreachTacticsUse(g,a);if(done){printf("USE %d ",a);Snap(g);}return done;}
static int Turn(BreachTactics*g,BreachTacticsEnemyAction*out,BreachTacticsMoveObserver cb,void*c){BreachTacticsEnemyAction copy[BreachTacticsMaxUnits];if(!out)out=copy;int n=BreachTacticsResolveTurnObserving(g,out,cb,c);for(int i=0;i<n;i++){printf("ENEMY %d %d %d ",out[i].unit,out[i].target,out[i].damage);if(g->units[out[i].unit].role==BreachPrismRole)printf("kind=%u ",out[i].attackKind);for(int j=0;j<out[i].pathCount;j++)Cell(out[i].path[j]);}printf("TURN ");Snap(g);return n;}
static void End(BreachTactics*g){Turn(g,NULL,NULL,NULL);}
#define BreachTacticsCommitMove Move
#define BreachTacticsMove SimpleMove
#define BreachTacticsAttack Attack
#define BreachTacticsUse Use
#define BreachTacticsResolveTurnObserving Turn
#define BreachTacticsEndTurn End
