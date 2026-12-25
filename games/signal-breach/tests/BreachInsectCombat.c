#include "../game/BreachTactics.h"
#include "../game/BreachContact.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#define C(x,z) ((GridCell){(x),(z),0})
enum { W=20,H=9,N=W*H };
static char tiles[N*2];static uint8_t edges[N*2],sight[N*2];
static bool same(GridCell a,GridCell b) {return a.x==b.x&&a.z==b.z&&a.level==b.level;}
static int ix(GridCell p){return (p.level*H+p.z)*W+p.x;}
static BreachTacticsMap map(int role,GridCell marine,GridCell insect) {
    memset(tiles,'.',sizeof tiles);memset(edges,0,sizeof edges);memset(sight,0,sizeof sight);tiles[N-1]='E';
    return (BreachTacticsMap){.width=W,.height=H,.levels=1,.tiles=tiles,.edgeMask=edges,.sightMask=sight,
      .starts={{marine,5,4,false,0},{insect,BreachRoles[role].hp,0,true,(uint8_t)role}},
      .unitCount=2,.exit={W-1,H-1,0},.corporal=0,.requireExtraction=true};
}
static void contact(int role) {
    BreachRoleDef r=BreachRoles[role];GridCell a=C(1,2),b=C(16,3);BreachTacticsMap m=map(role,b,a);BreachTactics g;
    assert(BreachTacticsInit(&g,&m));uint32_t seed=g.shotSeed;
    assert(!BreachTacticsAttackLine(&g,1,g.units[1].cell,0).damage);
    int turns=0,steps=0,hits=0;
    while(turns++<12&&!hits){
        BreachTacticsEnemyAction act[BreachTacticsMaxUnits];int old=g.units[0].hp;BreachTactics before=g;
        int n=BreachTacticsResolveTurn(&g,act);assert(n==1);assert(act[0].unit==1 && act[0].pathCount<=r.stride);
        GridCell p=before.units[1].cell;for(int i=0;i<act[0].pathCount;i++){assert(BreachTacticsCanStep(&before,1,p,act[0].path[i]));p=act[0].path[i];}
        steps+=act[0].pathCount;assert(same(p,g.units[1].cell));
        if(act[0].target>=0){
            assert(act[0].attackKind==BreachContact && act[0].target==0 && act[0].damage==r.damage);
            assert(old-g.units[0].hp==r.damage && act[0].pathCount+BreachHostileAttackCost<=r.ap);
            BreachAttackLine l=BreachTacticsAttackLine(&g,1,g.units[1].cell,0);
            assert(l.damage==r.damage && l.chance==100);if(r.side>1)assert(l.from.x==p.x+r.side-1);
            assert(act[0].attackLane==BreachTacticsAttackLane(l,g.units[1],g.units[0]));
            if(role==BreachClampRole)assert(g.units[0].ap==BreachTacticsMaxAP-1);
            hits++;
        }else assert(old==g.units[0].hp && act[0].pathCount);
        assert(g.shotSeed==seed); // no ballistic roll, even on a hit
    }
    assert(steps>0 && hits==1);
}
static void corners(void){
    BreachTacticsMap m=map(BreachCrawlerRole,C(4,4),C(3,3));BreachTactics g;assert(BreachTacticsInit(&g,&m));
    GridCell src=g.units[1].cell;BreachTacticsUnit *b=g.units;assert(BreachTacticsAttackLine(&g,1,src,0).damage==1);
    tiles[ix(C(4,3))]='C';assert(!BreachTacticsAttackLine(&g,1,src,0).damage);tiles[ix(C(4,3))]='.';
    tiles[ix(C(3,4))]='~';assert(!BreachTacticsAttackLine(&g,1,src,0).damage);tiles[ix(C(3,4))]='.';
    edges[ix(C(4,3))]=1u<<GridSouth;assert(!BreachTacticsAttackLine(&g,1,src,0).damage);edges[ix(C(4,3))]=0;
    // A real occupant on either diagonal shoulder is just as solid as the environment.
    g.unitCount=3;g.units[2]=(BreachTacticsUnit){C(4,3),3,0,true,BreachSentryRole};
    assert(!BreachTacticsAttackLine(&g,1,src,0).damage);g.units[2].cell=C(3,4);
    assert(!BreachTacticsAttackLine(&g,1,src,0).damage);g.units[2].hp=0;
    assert(BreachTacticsAttackLine(&g,1,src,0).damage==1);
    b->cell=C(4,3);edges[ix(b->cell)]=1u<<GridWest;assert(!BreachTacticsAttackLine(&g,1,src,0).damage);edges[ix(b->cell)]=0;
    sight[ix(b->cell)]=1u<<GridWest;assert(!BreachTacticsAttackLine(&g,1,src,0).damage);sight[ix(b->cell)]=0;
    b->cell.level=1;assert(!BreachTacticsAttackLine(&g,1,src,0).damage);
}
static void artillery(void){
    BreachTacticsMap m=map(BreachPrismRole,C(8,3),C(1,2));BreachTactics g;assert(BreachTacticsInit(&g,&m));
    BreachTacticsEnemyAction out[BreachTacticsMaxUnits];g.shotSeed=0;GridCell locked;
    assert(BreachTacticsResolveTurn(&g,out)==1 && out[0].attackKind==BreachCharged && !out[0].damage && !out[0].pathCount);
    assert(BreachTacticsChargeCell(&g,1,&locked) && same(locked,g.units[0].cell) && g.shotSeed==0 && g.units[0].hp==5);
    BreachTactics wait=g;assert(BreachTacticsResolveTurn(&wait,out)==1 && out[0].attackKind==BreachProjectile);
    assert(out[0].target==0 && out[0].damage==3 && wait.units[0].hp==2 && wait.shotSeed!=0 && !BreachTacticsChargeCell(&wait,1,NULL));
    BreachTactics cover=g;sight[ix(locked)]=15;assert(!BreachTacticsResolveTurn(&cover,out) && cover.units[0].hp==5 && cover.shotSeed==0);sight[ix(locked)]=0;
    assert(BreachTacticsMove(&g,0,C(9,3)));assert(!BreachTacticsResolveTurn(&g,out));
    assert(g.units[0].hp==5 && g.shotSeed==0 && !BreachTacticsChargeCell(&g,1,NULL) && same(g.units[1].cell,m.starts[1].cell));
    // Mobile Skitter releases a real projectile immediately; no charge and no closing to contact.
    m=map(BreachSkitterRole,C(4,3),C(1,2));assert(BreachTacticsInit(&g,&m));
    assert(BreachTacticsResolveTurn(&g,out)==1 && out[0].attackKind==BreachProjectile && out[0].target==0 && g.shotSeed!=0);
}
static void timing(void){
    BreachContactClock t={.phase=BreachContactWindup};
    assert(!BreachContactAdvance(&t,NAN) && !BreachContactAdvance(&t,-1) && !BreachContactAdvance(&t,.19f));
    assert(BreachContactAdvance(&t,.011f) && t.phase==BreachContactRecover);
    assert(!BreachContactAdvance(&t,.54f) && t.phase==BreachContactIdle && !BreachContactAdvance(&t,1));
    t=(BreachContactClock){.phase=BreachContactWindup};assert(BreachContactAdvance(&t,3) && t.phase==BreachContactIdle);
}
int main(void){
    for(int i=0;i<BreachRoleCount;i++)if(BreachRoles[i].attackKind==BreachContact)contact(i);
    corners();artillery();timing();puts("InsectCombat: seven contact families, real distant pursuit, strict corners, 2/3-cell impact, AP, no ballistic RNG, dodged/held/cancelled artillery, ranged control and one contact event passed.");return 0;
}
