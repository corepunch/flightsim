// Test subjects only: the shipped Freight roster, the BSP and its tile data
// are untouched. Quantised collision boxes are the original IBSP axial planes.
#include "../game/BreachTactics.h"
#include "WorldTriggers.h"
#include "CampaignFixture.h"
#include "SolidFixture.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
static WTPoint center(const BreachTacticsMap *m,GridCell a,int n) {
    int d=lroundf(1000*BreachFootprintOffset(n));
    return (WTPoint){lroundf((m->originX+a.x*BreachTacticsCellMeters)*1000)+d,0,
                     lroundf((m->originZ+a.z*BreachTacticsCellMeters)*1000)+d};
}
static bool blocked(const BreachTacticsMap *m,int n,GridCell a,GridCell b) {
    int h=n*750;WTPoint p=center(m,a,n),q=center(m,b,n);
    for(size_t j=0;j<sizeof solids/sizeof *solids;j++)
        if(WTMoverTrace(solids[j],p,q,(WTPoint){-h,20,-h},(WTPoint){h,1820,h},NULL))return true;
    return false;
}
int main(void) {
    for(int n=2;n<=3;n++){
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
