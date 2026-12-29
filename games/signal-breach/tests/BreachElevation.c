#include "../game/BreachTactics.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#define C(x,z) ((GridCell){(x),(z),0})
enum { W=12,H=10,N=W*H };
static char tiles[2*N];static uint8_t heights[2*N],edges[2*N],sight[2*N];
static int ix(GridCell p){return (p.level*H+p.z)*W+p.x;}
static bool same(GridCell a,GridCell b){return a.x==b.x&&a.z==b.z&&a.level==b.level;}
static void h(GridCell p,int n){heights[ix(p)]=n;}
static BreachTacticsMap board(int role,GridCell marine,GridCell enemy){
 memset(tiles,'.',sizeof tiles);memset(heights,0,sizeof heights);memset(edges,0,sizeof edges);memset(sight,0,sizeof sight);
 tiles[N-1]='E';
 return (BreachTacticsMap){.width=W,.height=H,.levels=1,.elevation=heights,.tiles=tiles,.edgeMask=edges,.sightMask=sight,
   .starts={{marine,5,4,false,0},{enemy,BreachRoles[role].hp,0,true,(uint8_t)role}},
   .unitCount=2,.exit={W-1,H-1,0},.corporal=0,.requireExtraction=true};
}
static void movement(void){
 BreachTacticsMap m=board(BreachCrawlerRole,C(2,2),C(10,8));BreachTactics g;assert(BreachTacticsInit(&g,&m));
 h(C(3,2),3);h(C(4,2),6);h(C(5,2),8);h(C(6,2),4);
 assert(fabsf(BreachGroundHeight(&m,C(5,2))-1.2f)<1e-5f);
 assert(BreachTacticsCanStep(&g,0,C(2,2),C(3,2)));
 assert(BreachTacticsCanStep(&g,0,C(3,2),C(2,2)));
 assert(BreachTacticsCanStep(&g,0,C(3,2),C(4,2)));
 assert(!BreachTacticsCanStep(&g,0,C(5,2),C(6,2)));
 assert(!BreachTacticsCanStep(&g,0,C(2,2),C(3,3))); // shoulder rises, despite equal endpoints
 GridCell path[BreachTacticsMaxAP],origin;
 assert(BreachTacticsPath(&g,0,C(5,2),path)==3);
 assert(same(path[0],C(3,2))&&same(path[1],C(4,2))&&same(path[2],C(5,2)));
 assert(BreachTacticsCommitMove(&g,0,C(5,2),&origin,path)==3&&g.units[0].ap==1);
 assert(BreachTacticsPath(&g,0,C(6,2),NULL)<0);
 h(C(6,2),5);assert(BreachTacticsPath(&g,0,C(6,2),NULL)==1);
 h(C(1,1),BreachElevationMax+1);assert(!BreachTacticsInit(&g,&m));h(C(1,1),0);
 m.levels=2;assert(!BreachTacticsInit(&g,&m));m.elevation=NULL;assert(BreachTacticsInit(&g,&m));
 assert(fabsf(BreachGroundHeight(&m,(GridCell){1,1,1})-BreachTacticsLevelMeters)<1e-5f);
}
static void square(int n,int role){
 BreachTacticsMap m=board(role,C(0,0),C(4,4));BreachTactics g;GridCell a=C(4,4),b=C(5,4);
 for(int z=3;z<=7;z++)for(int x=3;x<=8;x++)h(C(x,z),8);
 assert(BreachTacticsInit(&g,&m)&&BreachTacticsCanStep(&g,1,a,b));
 // One corner of a wide destination lies on the stair or lower platform.
 h(C(4+n,4+n-1),5);assert(!BreachTacticsCanStep(&g,1,a,b));h(C(4+n,4+n-1),8);
 // Init and held-wave admission both fail closed if any occupied tile differs.
 h(C(4+n-1,4+n-1),5);assert(!BreachTacticsInit(&g,&m));h(C(4+n-1,4+n-1),8);
 m.heldUnits=2;assert(BreachTacticsInit(&g,&m));h(C(4+n-1,4+n-1),5);
 assert(!BreachTacticsSpawnHeld(&g,2)&&g.heldUnits==2&&g.units[1].hp==0);
 h(C(4+n-1,4+n-1),8);assert(BreachTacticsSpawnHeld(&g,2)&&!g.heldUnits&&g.units[1].hp>0);
 for(int dz=0;dz<n;dz++)for(int dx=0;dx<n;dx++)assert(BreachTacticsUnitAt(&g,C(4+dx,4+dz))==1);
}
static void contact_and_sight(void){
 BreachTacticsMap m=board(BreachCrawlerRole,C(5,4),C(4,4));BreachTactics g;assert(BreachTacticsInit(&g,&m));
 h(C(5,4),4);assert(!BreachTacticsAttackLine(&g,1,C(4,4),0).damage);
 h(C(5,4),3);assert(BreachTacticsAttackLine(&g,1,C(4,4),0).damage==1);
 g.units[0].cell=C(5,5);h(C(5,5),0);
 assert(!BreachTacticsAttackLine(&g,1,C(4,4),0).damage);h(C(5,4),0);
 assert(BreachTacticsAttackLine(&g,1,C(4,4),0).damage==1);
 GridCell a=C(2,6),b=C(8,6),c=C(5,6);
 tiles[ix(c)]='C';h(c,8);assert(!BreachTacticsHasSight(&m,a,b)&&!BreachTacticsHasSight(&m,b,a));
 h(c,0);assert(BreachTacticsHasSight(&m,a,b)&&BreachTacticsHasSight(&m,b,a));
 h(a,8);h(b,8);h(c,8);assert(BreachTacticsHasSight(&m,a,b)&&BreachTacticsHasSight(&m,b,a));
 // Real low-to-high cover clip is entered before its projected center:
 // cover top1.44m, entry ray1.385m; center-only approximation says clear.
 a=C(1,1);b=C(6,1);c=C(2,1);h(b,8);h(c,4);tiles[ix(c)]='C';
 assert(!BreachTacticsHasSight(&m,a,b)&&!BreachTacticsHasSight(&m,b,a));
}
static void interaction(void){
 BreachTacticsMap m=board(BreachCrawlerRole,C(4,4),C(10,8));BreachTactics g;
 m.destinationCount=2;m.destinations[0]=C(5,4);m.destinations[1]=m.exit;m.objectives[0].kind=BreachUse;
 h(C(5,4),8);assert(BreachTacticsInit(&g,&m));assert(!BreachTacticsCanUse(&g,0));
 h(C(5,4),3);assert(BreachTacticsCanUse(&g,0));assert(BreachTacticsUse(&g,0)&&g.units[0].ap==3);
 // Unit standing on the same x/z neighborhood but different terrace must not join rally.
 m.objectives[0].kind=BreachRally;m.unitCount=3;m.starts[2]=(BreachTacticsUnit){C(6,4),5,4,false,0};
 h(C(4,4),4);h(C(5,4),8);h(C(6,4),4);h(C(6,5),4);
 assert(BreachTacticsInit(&g,&m));
 // On the destination, another marine's height differs by >.45.
 g.units[0].cell=C(5,4);assert(BreachTacticsMove(&g,2,C(6,5)));assert(g.destinationIndex==0);
}
int main(void){
 movement();square(2,BreachTitanRole);square(3,BreachRegentRole);contact_and_sight();interaction();
 puts("Elevation rules: bounded map, .45/.60 steps, axial route/AP, diagonal shoulders, 2/3-cell mixed heights and held wave, contact/rally/console/LOS, old deck fallback passed");
 return 0;
}
