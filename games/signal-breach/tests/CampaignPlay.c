// This QA agent issues ordinary legal orders. It cannot read future rolls or held units
// when picking a move. WorldTriggers is the same swept-entry kernel used by the app.
#include "PerihelionPlayPolicy.h"
#include "PrismReview.h"
#include "WorldTriggers.h"
#include "CampaignFixture.h"
#ifdef CAMPAIGN_PHYSICAL_HULL
#include "CampaignPhysicalHull.h"
#endif
#include <assert.h>
#include <stdio.h>
#define COUNT(a) (sizeof(a)/sizeof((a)[0]))
typedef struct { WTWorld *w;uint64_t tick;uint16_t pending; } Context;
static WTPoint point(GridCell c){return (WTPoint){lroundf(1000*(map.originX+c.x*1.5f)),lroundf(1000*(1+BreachGroundHeight(&map,c))),lroundf(1000*(map.originZ+c.z*1.5f))};}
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
#ifdef CAMPAIGN_PHYSICAL_HULL
    map.hullBlocked=blocked;
#endif
    for(int n=0;n<seeds;n++){
        Context c={.w=WTWorldCreate(vols,COUNT(vols),ids,COUNT(ids))};assert(c.w);
        BreachTactics s;assert(BreachTacticsInit(&s,&map));s.shotSeed=987654321u+2654435761u*n;
        int uses=0,moves=0,shots=0,stale=0,prev=-1,phase=-1,quiet=0;
        int prism=-1,charges=0,visibleCharges=0,dodges=0;bool pendingDodge=false;PrismReviewDodge response={0};
        for(int u=0;u<s.unitCount;u++)if(s.units[u].enemy&&s.units[u].role==BreachPrismRole){assert(prism<0);prism=u;}
#ifdef CAMPAIGN_PHYSICAL_HULL
        int wideMoves=0,wideContacts=0,wideShots=0,contactAttacks=0;
#endif
        while(s.status==BreachTacticsPlaying && s.turn<=200 && stale<=8){
            int at=moves+shots,shotsBefore=shots;
            while(s.status==BreachTacticsPlaying){
                bool used=false,dodge=prism>=0&&!dodges&&ReviewVisiblePrismDodge(&s,&response);
                if(!dodge)for(int u=0;u<s.unitCount;u++)if(BreachTacticsUse(&s,u)){uses++;used=true;break;}
                if(used)continue;
                ReviewOrder o=dodge?(ReviewOrder){.kind=ReviewMove,.unit=response.victim,.cell=response.escape}:ReviewChoose(&s);
                if(o.kind==ReviewEndTurn)break;
                if(o.kind==ReviewShot){assert(BreachTacticsAttack(&s,o.unit,o.target));shots++;}
                else {GridCell start,path[BreachTacticsMaxAP];int steps=BreachTacticsCommitMove(&s,o.unit,o.cell,&start,path);
                    assert(steps);moved(&c,&s,o.unit,start,path,steps);moves++;
                    if(dodge){assert(ReviewPrismLockVacated(&s,response));pendingDodge=true;break;}}
            }
            if(s.status==BreachTacticsPlaying){
                assert(WTWorldAdvance(c.w,++c.tick,emit,&c));apply(&c,&s);
#ifdef CAMPAIGN_PHYSICAL_HULL
                BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
                int count=BreachTacticsResolveTurnObserving(&s,actions,moved,&c);
                for(int k=0;k<count;k++){
                    BreachTacticsEnemyAction a=actions[k];BreachTacticsUnit unit=s.units[a.unit];
                    if(a.target>=0 && a.attackKind==BreachContact)contactAttacks++;
                    if(BreachFootprintSide(unit)>1){
                        wideMoves+=a.pathCount;
                        if(a.target>=0 && a.attackKind==BreachContact)wideContacts++;
                        if(a.target>=0 && a.attackKind==BreachProjectile)wideShots++;
                    }
                }
#else
                if(prism>=0){
                    bool before=BreachTacticsChargeCell(&s,prism,NULL);
                    BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
                    int count=BreachTacticsResolveTurnObserving(&s,actions,moved,&c);
                    GridCell mark;bool after=BreachTacticsChargeCell(&s,prism,&mark);
                    if(after&&!before){
                        charges++;BreachTacticsFog fog={0};BreachTacticsUpdateFog(&fog,&s);
                        visibleCharges+=BreachTacticsVisibility(&fog,&map,mark)==BreachVisible&&
                            BreachTacticsFootprintVisibility(&fog,&map,s.units[prism],NULL)==BreachVisible;
                    }
                    if(pendingDodge){
                        assert(before&&!after&&s.units[prism].hp>0&&ReviewPrismNoRetarget(actions,count,prism));
                        pendingDodge=false;dodges++;
                    }
                }else BreachTacticsResolveTurnObserving(&s,NULL,moved,&c);
#endif
            }
            if(prev==s.destinationIndex && phase==s.heldUnits && at==moves+shots)stale++;else stale=0;
            quiet+=shotsBefore==shots && moves+shots>at;prev=s.destinationIndex;phase=s.heldUnits;
        }
        wins+=s.status==BreachTacticsWon;stalls+=s.status==BreachTacticsPlaying;
        printf("seed=%d outcome=%s turns=%d objectives=%d/%d moves=%d shots=%d uses=%d moveTurnsWithoutPlayerShot=%d dormantSlots=0x%x\n",n,s.status==BreachTacticsWon?"win":s.status==BreachTacticsLost?"loss":"stalled",s.turn,s.destinationIndex,map.destinationCount,moves,shots,uses,quiet,s.heldUnits);fflush(stdout);
#ifdef CAMPAIGN_PHYSICAL_HULL
        printf("footprint seed=%d wideSteps=%d wideContacts=%d wideProjectiles=%d contactAttacks=%d\n",n,wideMoves,wideContacts,wideShots,contactAttacks);
        assert(wideShots==0);
#endif
        if(prism>=0){
            printf("prism seed=%d realCharges=%d visibleCharges=%d lawfulDodgeAndClearedWithoutRetarget=%d\n",n,charges,visibleCharges,dodges);
            assert(s.status==BreachTacticsWon&&visibleCharges>0&&dodges==1&&s.heldUnits==0);
        }
        WTWorldDestroy(c.w);
    }
    return wins&&!stalls?0:1;
}
