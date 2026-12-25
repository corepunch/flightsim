// This QA agent issues ordinary legal orders. It cannot read future rolls or held units
// when picking a move. WorldTriggers is the same swept-entry kernel used by the app.
#include "PerihelionPlayPolicy.h"
#include "WorldTriggers.h"
#include "CampaignFixture.h"
#include <assert.h>
#include <stdio.h>
#define COUNT(a) (sizeof(a)/sizeof((a)[0]))
typedef struct { WTWorld *w;uint64_t tick;uint16_t pending; } Context;
static WTPoint point(GridCell c){return (WTPoint){lroundf(1000*(map.originX+c.x*1.5f)),1000,lroundf(1000*(map.originZ+c.z*1.5f))};}
static void emit(void *ctx,WTEvent e){Context *c=ctx;c->pending|=plan[e.target];}
static void apply(Context *c,BreachTactics *s){for(size_t i=0;i<COUNT(waves);i++)if((c->pending&waves[i])==waves[i]&&BreachTacticsSpawnHeld(s,waves[i]))c->pending&=~waves[i];}
static void moved(void *ctx,BreachTactics *s,int a,GridCell from,const GridCell *p,int n){
    Context *c=ctx;c->tick++;
    for(int i=0;i<n;i++){assert(WTWorldMove(c->w,a+1,s->units[a].enemy?2:1,point(from),point(p[i]),c->tick,emit,c));from=p[i];}
    apply(c,s);
}
int main(int argc,char **argv){
    int seeds=argc==2?atoi(argv[1]):3,wins=0,stalls=0;
    for(int i=0;i<map.unitCount;i++)if(map.starts[i].enemy)map.starts[i].hp=BreachRoles[map.starts[i].role].hp;
    for(int n=0;n<seeds;n++){
        Context c={.w=WTWorldCreate(vols,COUNT(vols),ids,COUNT(ids))};assert(c.w);
        BreachTactics s;assert(BreachTacticsInit(&s,&map));s.shotSeed=987654321u+2654435761u*n;
        int uses=0,moves=0,shots=0,stale=0,prev=-1,phase=-1,quiet=0;
        while(s.status==BreachTacticsPlaying && s.turn<=200 && stale<=8){
            int at=moves+shots,shotsBefore=shots;
            while(s.status==BreachTacticsPlaying){
                bool used=false;
                for(int u=0;u<s.unitCount;u++)if(BreachTacticsUse(&s,u)){uses++;used=true;break;}
                if(used)continue;
                ReviewOrder o=ReviewChoose(&s);
                if(o.kind==ReviewEndTurn)break;
                if(o.kind==ReviewShot){assert(BreachTacticsAttack(&s,o.unit,o.target));shots++;}
                else {GridCell start,path[BreachTacticsMaxAP];int steps=BreachTacticsCommitMove(&s,o.unit,o.cell,&start,path);
                    assert(steps);moved(&c,&s,o.unit,start,path,steps);moves++;}
            }
            if(s.status==BreachTacticsPlaying){
                assert(WTWorldAdvance(c.w,++c.tick,emit,&c));apply(&c,&s);
                BreachTacticsResolveTurnObserving(&s,NULL,moved,&c);
            }
            if(prev==s.destinationIndex && phase==s.heldUnits && at==moves+shots)stale++;else stale=0;
            quiet+=shotsBefore==shots && moves+shots>at;prev=s.destinationIndex;phase=s.heldUnits;
        }
        wins+=s.status==BreachTacticsWon;stalls+=s.status==BreachTacticsPlaying;
        printf("seed=%d outcome=%s turns=%d objectives=%d/%d moves=%d shots=%d uses=%d moveTurnsWithoutPlayerShot=%d dormantSlots=0x%x\n",n,s.status==BreachTacticsWon?"win":s.status==BreachTacticsLost?"loss":"stalled",s.turn,s.destinationIndex,map.destinationCount,moves,shots,uses,quiet,s.heldUnits);fflush(stdout);
        WTWorldDestroy(c.w);
    }
    return wins&&!stalls?0:1;
}
