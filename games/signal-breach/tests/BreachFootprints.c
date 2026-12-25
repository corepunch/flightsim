#include "../game/BreachTactics.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#define C(x,z) ((GridCell){(x),(z),0})
enum { W=12,H=10,S=W*H };
static char tiles[2*S];
static uint8_t edges[2*S],sight[2*S];
static const uint8_t role[]={0,BreachSentryRole,BreachTitanRole,BreachRegentRole};
static bool same(GridCell a,GridCell b) { return a.x==b.x&&a.z==b.z&&a.level==b.level; }
static int indexOf(GridCell p) { return (p.level*H+p.z)*W+p.x; }
static BreachTacticsMap board(int n) {
    memset(tiles,'.',sizeof tiles);memset(edges,0,sizeof edges);memset(sight,0,sizeof sight);
    tiles[S-1]='E';
    return (BreachTacticsMap){.width=W,.height=H,.levels=1,.tiles=tiles,.edgeMask=edges,.sightMask=sight,
        .exit={W-1,H-1,0},.starts={{{0,0,0},5,4,false,0},{{2,2,0},5,0,true,role[n]}},
        .unitCount=2,.requireExtraction=true};
}
static void doorsAndCorners(int n) {
    BreachTacticsMap m=board(n);BreachTactics g;
    GridCell a=C(5-n,2),east=C(a.x+1,2),diag=C(a.x+1,3);
    m.starts[1].cell=a;
    for(int z=0;z<H;z++)if(z!=2)edges[z*W+5]|=1u<<GridWest;
    assert(BreachTacticsInit(&g,&m));
    assert(BreachTacticsCanStep(&g,1,a,east)==(n==1));
    for(int z=2;z<2+n;z++)edges[z*W+5]=0;
    assert(BreachTacticsCanStep(&g,1,a,east));
    memset(edges,0,sizeof edges);
    assert(BreachTacticsCanStep(&g,1,a,diag));
    // Far wing of the x-first diagonal swing, not its destination.
    tiles[indexOf(C(a.x+n,2))]='#';
    assert(!BreachTacticsCanStep(&g,1,a,diag));
    tiles[indexOf(C(a.x+n,2))]='.';
    assert(BreachTacticsCanStep(&g,1,a,diag));
    for(int z=0;z<n;z++)for(int x=0;x<n;x++)
        assert(BreachTacticsUnitAt(&g,C(a.x+x,2+z))==1);
    g.units[0].cell=C(a.x+n,2+n-1);
    assert(!BreachTacticsCanStep(&g,1,a,east));
    assert(BreachTacticsPath(&g,0,C(a.x+n-1,2+n-1),NULL)<0);
    if(n>1) {
        edges[indexOf(a)]=1u<<GridEast;assert(!BreachTacticsInit(&g,&m));
        edges[indexOf(a)]=0;
        m.starts[0].cell=C(a.x+n-1,2+n-1);assert(!BreachTacticsInit(&g,&m));
        m.starts[0].cell=C(0,0);
        m.starts[1].cell=C(W-1,2);assert(!BreachTacticsInit(&g,&m));
    }
}
static void lifts(int n) {
    BreachTacticsMap m=board(n);BreachTactics g; GridCell a=m.starts[1].cell,b=a;b.level=1;
    m.levels=2;tiles[indexOf(a)]=tiles[indexOf(b)]='L';
    assert(BreachTacticsInit(&g,&m));
    assert(BreachTacticsCanStep(&g,1,a,b)==(n==1));
    for(int l=0;l<=1;l++)for(int z=0;z<n;z++)for(int x=0;x<n;x++)
        tiles[indexOf((GridCell){a.x+x,a.z+z,l})]='L';
    assert(BreachTacticsInit(&g,&m) && BreachTacticsCanStep(&g,1,a,b));
    g.units[0].cell=(GridCell){b.x+n-1,b.z+n-1,1};
    assert(!BreachTacticsCanStep(&g,1,a,b));
}
static bool thinBrace(const BreachTacticsMap *map,int n,GridCell a,GridCell b) {
    (void)map;
    return n>1&&a.x!=b.x&&a.z!=b.z;
}
static void arrivalsAndSweep(int n) {
    BreachTacticsMap m=board(n);BreachTactics g;
    m.unitCount=3;m.starts[2]=(BreachTacticsUnit){C(8,3),3,0,true,BreachSkitterRole};
    m.heldUnits=6;m.telegraphArrivals=true;m.hullBlocked=thinBrace;
    assert(BreachTacticsInit(&g,&m));
    g.units[0].cell=C(2+n-1,2+n-1);
    assert(!BreachTacticsSpawnHeld(&g,6)&&g.heldUnits==6&&!g.units[2].hp&&!g.freshArrivals);
    g.units[0].cell=C(0,0);
    if(n>1) {
        edges[indexOf(C(2,2))]=1u<<GridEast;
        assert(!BreachTacticsSpawnHeld(&g,6)&&g.heldUnits==6&&!g.units[2].hp);
        edges[indexOf(C(2,2))]=0;
    }
    assert(BreachTacticsSpawnHeld(&g,6)&&g.freshArrivals==6&&!g.heldUnits);
    assert(BreachTacticsCanStep(&g,1,C(2,2),C(3,3))==(n==1));
    assert(BreachTacticsResolveTurn(&g,NULL)==0);
    g.units[1].hp=0;
    assert(BreachTacticsSpawnHeld(&g,6)&&!g.units[1].hp&&!g.freshArrivals);
}
static void aimAndPeriphery(int n) {
    BreachTacticsMap m=board(n);BreachTactics g;
    m.starts[0].cell=C(0,3);m.starts[1].cell=C(5,2);
    assert(BreachTacticsInit(&g,&m));
    BreachTacticsUnit a=g.units[0],b=g.units[1];
    if(n>1) {
        // Entire near face has genuine low cover. No shot into the interior bypasses it.
        for(int z=2;z<2+n;z++)tiles[indexOf(C(4,z))]='C';
        assert(BreachTacticsAttackDamage(&g,0,1)==1);
        tiles[indexOf(C(4,3))]='.';
        assert(BreachTacticsAttackDamage(&g,0,1)==2);
        // Keep anchor hidden, reveal its neighbor, select and fire exactly there.
        sight[indexOf(b.cell)]=15;
        assert(!BreachTacticsHasSight(&m,a.cell,b.cell));
        BreachAttackLine line=BreachTacticsAttackLine(&g,0,a.cell,1);
        assert(line.damage==2 && !same(line.to,b.cell));
        assert(line.chance==BreachTacticsHitChance(line.from,line.to));
        assert(BreachTacticsAttackLane(line,a,b)%16==(line.to.z-b.cell.z)*n+line.to.x-b.cell.x);
        BreachTacticsFog f={0};BreachTacticsUpdateFog(&f,&g);GridCell visible;
        assert(BreachTacticsVisibility(&f,&m,b.cell)!=BreachVisible);
        assert(BreachTacticsFootprintVisibility(&f,&m,b,&visible)==BreachVisible && !same(visible,b.cell));
    }
    uint32_t seed=g.shotSeed;
    assert(BreachTacticsAttack(&g,0,1)&&g.units[0].ap==2&&g.shotSeed==seed*1664525u+1013904223u);
}
static void aiRange(void) {
    BreachTacticsMap m=board(2);BreachTactics g;
    m.starts[1].role=BreachClampRole;m.starts[0].cell=C(5,3);
    assert(BreachTacticsInit(&g,&m));
    BreachAttackLine l=BreachTacticsAttackLine(&g,1,g.units[1].cell,0);
    assert(!l.damage); // The nearest occupied edge is still two cells away.
    BreachTactics before=g;BreachTacticsEnemyAction a[BreachTacticsMaxUnits];
    assert(BreachTacticsResolveTurn(&g,a)==1&&a[0].target==0);
    GridCell prev=before.units[1].cell;
    for(int i=0;i<a[0].pathCount;i++){assert(BreachTacticsCanStep(&before,1,prev,a[0].path[i]));prev=a[0].path[i];}
    assert(a[0].attackKind==BreachContact && a[0].pathCount>0);
    assert(same(prev,g.units[1].cell)&&a[0].pathCount+BreachTacticsAttackCost<=4);
}
int main(void) {
    const uint8_t sides[]={1,1,1,2,1,2,1,2,1,3,1};
    for(int i=0;i<BreachRoleCount;i++)assert(BreachRoles[i].side==sides[i]);
    for(int n=1;n<=3;n++){
        doorsAndCorners(n);lifts(n);arrivalsAndSweep(n);aimAndPeriphery(n);
        assert(BreachFootprintOffset(n)==(n-1)*.75f);
    }
    aiRange();puts("Footprints 1x1, 2x2, 3x3: blocked corners, door edges, lift cabins, atomic waves, silhouette, cover and range pass.");
}
