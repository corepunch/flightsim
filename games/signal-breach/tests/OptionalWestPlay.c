// Separate QA route: choose to visit the western compressor, using the
// ordinary legal move/shot policy, then continue the normal mission. No
// teleports, scripted path, invulnerability or spawning from the test.
#include "PerihelionPlayPolicy.h"
#include "WorldTriggers.h"
#include "CampaignFixture.h"
#include "CampaignPhysicalHull.h"
#include <assert.h>
#include <stdio.h>
#define COUNT(a) (sizeof(a)/sizeof((a)[0]))
typedef struct { WTWorld *w;uint64_t tick;uint16_t pending; } Context;
static WTPoint point(GridCell c){return (WTPoint){lroundf(1000*(map.originX+c.x*1.5f)),lroundf(1000*(1+BreachGroundHeight(&map,c))),lroundf(1000*(map.originZ+c.z*1.5f))};}
static void emit(void *ctx,WTEvent e){Context *c=ctx;c->pending|=plan[e.target];}
static void apply(Context *c,BreachTactics *s){for(size_t i=0;i<COUNT(waves);i++)if((c->pending&waves[i])==waves[i]&&BreachTacticsSpawnHeld(s,waves[i]))c->pending&=~waves[i];}
static void moved(void *ctx,BreachTactics *s,int a,GridCell from,const GridCell *p,int n){
    Context *c=ctx;++c->tick;
    for(int i=0;i<n;i++){assert(WTWorldMove(c->w,a+1,s->units[a].enemy?2:1,point(from),point(p[i]),c->tick,emit,c));from=p[i];}
    apply(c,s);
}
static bool same(GridCell a,GridCell b){return a.x==b.x&&a.z==b.z&&a.level==b.level;}
int main(int argc,char **argv){
    const int seeds=argc==2?atoi(argv[1]):32;assert(seeds>0&&seeds<=128);
    map.hullBlocked=blocked;
    for(int i=0;i<map.unitCount;i++)if(map.starts[i].enemy)map.starts[i].hp=BreachRoles[map.starts[i].role].hp;
    const GridCell west=WEST_GOAL;const int slot=WEST_SLOT;const uint16_t bit=1u<<slot;
    int success=0;
    for(int seed=0;seed<seeds;seed++){
        Context ctx={.w=WTWorldCreate(vols,COUNT(vols),ids,COUNT(ids))};assert(ctx.w);
        BreachTactics g;assert(BreachTacticsInit(&g,&map)&&(g.heldUnits&bit));g.shotSeed=987654321u+2654435761u*seed;
        int moves=0,shots=0,uses=0,releaseTurn=0,grace=0,stale=0,previous=-1;
        bool visited=false,released=false,explore=true;
        while(g.status==BreachTacticsPlaying&&g.turn<=200&&stale<8){
            int activity=moves+shots+uses;
            while(g.status==BreachTacticsPlaying){
                for(int u=0;u<g.unitCount;u++)if(!g.units[u].enemy&&g.units[u].hp>0&&same(g.units[u].cell,west))visited=true;
                if(visited&&released)explore=false;
                bool used=false;
                if(!explore)for(int u=0;u<g.unitCount;u++)if(BreachTacticsUse(&g,u)){uses++;used=true;break;}
                if(used)continue;
                ReviewOrder o=explore?ReviewChooseGoal(&g,west):ReviewChoose(&g);
                if(o.kind==ReviewEndTurn)break;
                if(o.kind==ReviewShot){assert(BreachTacticsAttack(&g,o.unit,o.target));shots++;}
                else{
                    GridCell start,path[BreachTacticsMaxAP];int count=BreachTacticsCommitMove(&g,o.unit,o.cell,&start,path);
                    assert(count);uint16_t before=g.heldUnits;moved(&ctx,&g,o.unit,start,path,count);moves++;
                    if((before&bit)&&!(g.heldUnits&bit)){
                        assert(!released&&g.units[slot].hp>0&&same(g.units[slot].cell,map.starts[slot].cell)&&(g.freshArrivals&bit));
                        released=true;releaseTurn=g.turn;
                    }
                }
            }
            if(g.status==BreachTacticsPlaying){
                assert(WTWorldAdvance(ctx.w,++ctx.tick,emit,&ctx));apply(&ctx,&g);
                bool fresh=(g.freshArrivals&bit)!=0;GridCell p=g.units[slot].cell;int hp=g.units[slot].hp;
                BreachTacticsEnemyAction a[BreachTacticsMaxUnits];int n=BreachTacticsResolveTurnObserving(&g,a,moved,&ctx);
                if(fresh){
                    for(int i=0;i<n;i++)if(a[i].unit==slot)assert(!a[i].pathCount&&a[i].target<0);
                    assert(hp>0&&hp==g.units[slot].hp&&same(p,g.units[slot].cell)&&!(g.freshArrivals&bit));grace++;
                }
            }
            if(g.destinationIndex==previous&&activity==moves+shots+uses)stale++;else stale=0;previous=g.destinationIndex;
        }
        bool ok=g.status==BreachTacticsWon&&visited&&released&&grace==1;
        success+=ok;
        printf("seed=%d reached=%d realRelease=%d releaseTurn=%d responseTurn=%d outcome=%s turns=%d moves=%d shots=%d uses=%d\n",seed,visited,released,releaseTurn,grace,g.status==BreachTacticsWon?"win":g.status==BreachTacticsLost?"loss":"stalled",g.turn,moves,shots,uses);
        WTWorldDestroy(ctx.w);
    }
    printf("west routes with actual arrival and one response turn: %d/%d fully completed\n",success,seeds);
    return success==seeds?0:1;
}
