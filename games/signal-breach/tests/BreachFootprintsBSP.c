// Test subjects only: the shipped Freight roster, the BSP and its tile data
// are untouched. Quantised collision boxes are the original IBSP axial planes.
#include "../game/BreachTactics.h"
#include "WorldTriggers.h"
#include "CampaignFixture.h"
#include "SolidFixture.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "PerihelionPlayPolicy.h"
static WTPoint center(const BreachTacticsMap *m,GridCell a,int n) {
    int d=lroundf(1000*BreachFootprintOffset(n));
    return (WTPoint){lroundf((m->originX+a.x*BreachTacticsCellMeters)*1000)+d,0,
                     lroundf((m->originZ+a.z*BreachTacticsCellMeters)*1000)+d};
}
// The actual BSP tracer clips closed half-spaces, unlike the mover's
// positive-volume overlap test. Touching a wall counts as a blocked hull.
static bool blocked(const BreachTacticsMap *m,int n,GridCell a,GridCell b) {
    int h=n*750;WTPoint p=center(m,a,n),q=center(m,b,n);
    for(size_t j=0;j<sizeof solids/sizeof *solids;j++){
        WTBox solid=solids[j];
        if(solid.max.y<20||solid.min.y>1820)continue;
        int from[]={p.x,p.z},to[]={q.x,q.z},lo[]={solid.min.x-h,solid.min.z-h},hi[]={solid.max.x+h,solid.max.z+h};
        double enter=0,leave=1;
        for(int k=0;k<2;k++){
            int v=to[k]-from[k];
            if(!v){if(from[k]<lo[k]||from[k]>hi[k]){enter=2;break;}continue;}
            double t1=(double)(lo[k]-from[k])/v,t2=(double)(hi[k]-from[k])/v;
            enter=fmax(enter,fmin(t1,t2));leave=fmin(leave,fmax(t1,t2));
        }
        if(enter<=leave)return true;
    }
    return false;
}
// Same QA-only placement and real policy as the native app witness.
// The entrance corridor is too narrow for the large contact creature; a
// marine advances into its actual broad chamber to demonstrate an engagement.
static void chamberPlay(BreachTacticsMap staged,int n) {
    staged.starts[0].cell=(GridCell){15,5,0};
    BreachTactics g;assert(BreachTacticsInit(&g,&staged));
    bool moved=false,aimed=false;
    for(int k=0;k<160 && !(moved&&aimed);k++){
        assert(g.status==BreachTacticsPlaying);GridCell before=g.units[4].cell;
        ReviewOrder o=ReviewChoose(&g);
        if(o.kind==ReviewShot&&o.target==4&&!moved)o.kind=ReviewEndTurn;
        int use=-1;for(int u=0;u<g.unitCount;u++)if(BreachTacticsCanUse(&g,u)){use=u;break;}
        if(use>=0)assert(BreachTacticsUse(&g,use));
        else if(o.kind==ReviewMove)assert(BreachTacticsMove(&g,o.unit,o.cell));
        else if(o.kind==ReviewShot){
            if(o.target==4){BreachTacticsFog f={0};BreachTacticsUpdateFog(&f,&g);bool found=false;
                for(int z=0;z<n;z++)for(int x=0;x<n;x++)if(x||z)
                    found|=BreachTacticsVisibility(&f,&staged,(GridCell){before.x+x,before.z+z,before.level})==BreachVisible;
                assert(found);aimed=true;
            }
            assert(BreachTacticsAttack(&g,o.unit,o.target));
        }else BreachTacticsEndTurn(&g);
        moved|=g.units[4].cell.x!=before.x||g.units[4].cell.z!=before.z;
    }
    assert(moved&&aimed);printf("Actual closed chamber %dx%d: genuine moved hostile and visible non-anchor lane at turn %d\n",n,n,g.turn);
}
int main(void) {
    for(int n=2;n<=3;n++){
        // Full authored starts (including held arrivals), not a bare board.
        // Old 1x1 Skitter at [18,3] touches the north wall when enlarged.
        // A one-cell shift to the same chamber has genuine clearance.
        BreachTacticsMap staged=map;BreachTactics loaded;
        staged.starts[4].role=n==2?BreachTitanRole:BreachRegentRole;
        staged.starts[4].hp=5;staged.hullBlocked=blocked;
        assert(!BreachTacticsInit(&loaded,&staged));
        staged.starts[4].cell.z++;
        assert(BreachTacticsInit(&loaded,&staged));
        assert(BreachTacticsCanStep(&loaded,4,staged.starts[4].cell,(GridCell){17,4,0}));
        chamberPlay(staged,n);
        BreachTacticsMap m=map;m.heldUnits=0;m.destinationCount=0;m.unitCount=2;m.corporal=0;
        m.starts[1]=(BreachTacticsUnit){.hp=5,.enemy=true,.role=n==2?BreachTitanRole:BreachRegentRole};
        int legal=0,rejected=0,steps=0,narrow=0,smallOnly=0,clipsSolid=0;
        for(int z=0;z<m.height;z++)for(int x=0;x<m.width;x++){
            GridCell a={x,z,0};m.starts[1].cell=a;
            BreachTactics s;
            m.hullBlocked=NULL;if(!BreachTacticsInit(&s,&m)){
                if(BreachTacticsTileAt(&m,a)==BreachTacticsFloor){
                    smallOnly++;clipsSolid+=blocked(&m,n,a,a);
                }
                continue;
            }
            m.hullBlocked=blocked;bool fit=BreachTacticsInit(&s,&m);
            assert(fit==!blocked(&m,n,a,a));
            if(!fit){rejected++;continue;}legal++;
            for(int j=GridNorth;j<=GridNorthWest;j++)if(j!=GridUp&&j!=GridDown){
                GridCell d=GridSteps[j],b={x+d.x,z+d.z,0};
                m.hullBlocked=NULL;if(!BreachTacticsCanStep(&s,1,a,b))continue;
                m.hullBlocked=blocked;bool clear=BreachTacticsCanStep(&s,1,a,b);
                assert(clear==!blocked(&m,n,a,b));
                if(clear)steps++;else narrow++;
            }
        }
        printf("Dead Freight IBSP %dx%d: clear anchors %d, hull rejections %d, clear directed sweeps %d, restricted sweeps %d; rejected floor anchors %d (%d overlap a compiled solid)\n",
            n,n,legal,rejected,steps,narrow,smallOnly,clipsSolid);
        assert(legal>0&&steps>0&&smallOnly>0&&clipsSolid>0);
    }
}
