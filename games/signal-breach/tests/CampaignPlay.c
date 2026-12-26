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
#include <string.h>
#define COUNT(a) (sizeof(a)/sizeof((a)[0]))
typedef struct { WTWorld *w;uint64_t tick;uint16_t pending;
#ifdef CAMPAIGN_HABITAT
    unsigned sun,water,releases,visibleReleases;
#ifdef HABITAT_DOOR_TARGET
    WTMoverState door;
    bool opened,crossed;
#endif
#endif
} Context;
static WTPoint point(GridCell c){return (WTPoint){lroundf(1000*(map.originX+c.x*1.5f)),lroundf(1000*(1+BreachGroundHeight(&map,c))),lroundf(1000*(map.originZ+c.z*1.5f))};}
#ifdef HABITAT_DOOR_TARGET
static uint8_t moveMask[COUNT(edges)],sightMask[COUNT(edges)];
static void doorMasks(Context *c){
    WTBox bounds;assert(WTMoverBounds(&shelterDoor,c->door,&bounds));
    memcpy(moveMask,edges,sizeof(moveMask));memset(sightMask,0,sizeof(sightMask));
    for(int z=0;z<map.height;z++)for(int x=0;x<map.width;x++){
        GridCell cell={x,z,0};WTPoint from=point(cell);
        for(int k=0;k<2;k++){
            GridCell to={x+!k,z+k,0};if(to.x>=map.width||to.z>=map.height)continue;
            int edge=1u<<(k?GridSouth:GridEast),i=z*map.width+x;
            if(WTMoverTrace(bounds,from,point(to),(WTPoint){-325,-1000,-325},(WTPoint){325,820,325},NULL))moveMask[i]|=edge;
            if(WTMoverTrace(bounds,from,point(to),(WTPoint){0},(WTPoint){0},NULL))sightMask[i]|=edge;
        }
    }
    map.edgeMask=moveMask;map.sightMask=sightMask;
}
#endif
static void emit(void *ctx,WTEvent e){
    Context *c=ctx;c->pending|=plan[e.target];
#ifdef HABITAT_DOOR_TARGET
    if(e.target==HABITAT_DOOR_TARGET)WTMoverSetGoal(&shelterDoor,&c->door,true);
#endif
}
static void apply(Context *c,BreachTactics *s){
#ifdef HABITAT_DOOR_TARGET
    if(WTMoverStep(&shelterDoor,&c->door,NULL,NULL)){doorMasks(c);c->opened=true;}
#endif
    for(size_t i=0;i<COUNT(waves);i++){
#ifdef CAMPAIGN_HABITAT
        uint16_t arrivals=s->heldUnits&waves[i];
#endif
        if((c->pending&waves[i])!=waves[i]||!BreachTacticsSpawnHeld(s,waves[i]))continue;
        c->pending&=~waves[i];
#ifdef CAMPAIGN_HABITAT
        BreachTacticsFog fog={0};BreachTacticsUpdateFog(&fog,s);
        for(int e=0;e<s->unitCount;e++)if(arrivals&(1u<<e)){
            assert((s->freshArrivals&(1u<<e))&&s->units[e].hp>0&&BreachTacticsUnitAt(s,map.starts[e].cell)==e);
            c->releases++;
            c->visibleReleases+=BreachTacticsFootprintVisibility(&fog,&map,s->units[e],NULL)==BreachVisible;
        }
#endif
    }
}
static void moved(void *ctx,BreachTactics *s,int a,GridCell from,const GridCell *p,int n){
    Context *c=ctx;c->tick++;
    for(int i=0;i<n;i++){
#ifdef CAMPAIGN_HABITAT
        if(!s->units[a].enemy&&s->destinationIndex==1){
            if(p[i].x>=25&&p[i].x<=36&&BreachElevationAt(&map,p[i])==8)c->sun++;
            if(p[i].x>=24&&p[i].x<=39&&p[i].z>=39)c->water++;
        }
#endif
#ifdef HABITAT_DOOR_TARGET
        if(!s->units[a].enemy&&point(from).x>shelterDoor.closed.max.x&&point(p[i]).x<shelterDoor.closed.min.x&&
           point(p[i]).z>shelterDoor.closed.min.z&&point(p[i]).z<shelterDoor.closed.max.z){
            assert(c->opened);c->crossed=true;
        }
#endif
        assert(WTWorldMove(c->w,a+1,s->units[a].enemy?2:1,point(from),point(p[i]),c->tick,emit,c));from=p[i];}
    apply(c,s);
}
int main(int argc,char **argv){
    int seeds=argc==2?atoi(argv[1]):3,wins=0,stalls=0;
    for(int i=0;i<map.unitCount;i++)if(map.starts[i].enemy)map.starts[i].hp=BreachRoles[map.starts[i].role].hp;
#ifdef CAMPAIGN_PHYSICAL_HULL
    map.hullBlocked=blocked;
#endif
#ifdef CAMPAIGN_VECTOR
    int specialistShots=0, leastCrew=map.unitCount;
#endif
#ifdef CAMPAIGN_HABITAT
    BreachTactics admission;assert(BreachTacticsInit(&admission,&map));
    for(int e=0;e<map.unitCount;e++)if(admission.heldUnits&(1u<<e)){
        BreachTactics occupied=admission;
        occupied.units[0].cell=map.starts[e].cell;
        assert(!BreachTacticsSpawnHeld(&occupied,1u<<e)&&occupied.heldUnits==admission.heldUnits);
        occupied.units[0].cell=admission.units[0].cell;
        assert(BreachTacticsSpawnHeld(&occupied,1u<<e)&&occupied.freshArrivals==(1u<<e));
    }
#endif
    for(int n=0;n<seeds;n++){
        Context c={.w=WTWorldCreate(vols,COUNT(vols),ids,COUNT(ids))};assert(c.w);
#ifdef HABITAT_DOOR_TARGET
        doorMasks(&c);
#endif
        BreachTactics s;assert(BreachTacticsInit(&s,&map));s.shotSeed=987654321u+2654435761u*n;
        int uses=0,moves=0,shots=0,stale=0,prev=-1,phase=-1,quiet=0;
#ifdef CAMPAIGN_ARCHIVE_COLD
        bool coldVisited=false;const GridCell coldGoal={43,9,0};
        assert(BreachElevationAt(&map,coldGoal)==4);
#endif
#ifdef CAMPAIGN_VECTOR_SERVICE
        bool serviceVisited=false;
        const GridCell serviceGoal={29,35,0};
        assert(BreachTacticsTileAt(&map,serviceGoal)==BreachTacticsFloor);
#endif
#ifdef CAMPAIGN_HABITAT_WATER
        bool waterVisited=false;
        const GridCell waterGoal={30,43,0};
        assert(BreachTacticsTileAt(&map,waterGoal)==BreachTacticsFloor);
#endif
        int prism=-1,charges=0,visibleCharges=0,dodges=0;bool pendingDodge=false;PrismReviewDodge response={0};
        for(int u=0;u<s.unitCount;u++)if(s.units[u].enemy&&s.units[u].role==BreachPrismRole){assert(prism<0);prism=u;}
#ifdef CAMPAIGN_PHYSICAL_HULL
        int wideMoves=0,wideContacts=0,wideShots=0,contactAttacks=0;
#endif
        while(s.status==BreachTacticsPlaying && s.turn<=200 && stale<=8){
            int at=moves+shots,shotsBefore=shots;
            while(s.status==BreachTacticsPlaying){
                bool used=false,dodge=prism>=0&&!dodges&&ReviewVisiblePrismDodge(&s,&response);
                bool routeDetour=false;
#ifdef CAMPAIGN_ARCHIVE_COLD
                if(s.destinationIndex==2&&!coldVisited){
                    for(int u=0;u<s.unitCount;u++)if(!s.units[u].enemy&&s.units[u].hp>0&&(s.units[u].cell.x==coldGoal.x&&s.units[u].cell.z==coldGoal.z&&s.units[u].cell.level==coldGoal.level))coldVisited=true;
                    routeDetour=!coldVisited;
                }
#endif
#ifdef CAMPAIGN_VECTOR_SERVICE
                bool serviceExploring=false;
                if(s.destinationIndex==4&&!serviceVisited){
                    for(int u=0;u<s.unitCount;u++)
                        if(!s.units[u].enemy&&s.units[u].hp>0&&s.units[u].cell.x==serviceGoal.x&&
                           s.units[u].cell.z==serviceGoal.z&&s.units[u].cell.level==serviceGoal.level)serviceVisited=true;
                    serviceExploring=!serviceVisited;
                }
#endif
#ifdef CAMPAIGN_HABITAT_WATER
                if(s.destinationIndex==1&&!waterVisited){
                    for(int u=0;u<s.unitCount;u++)
                        if(!s.units[u].enemy&&s.units[u].hp>0&&s.units[u].cell.x==waterGoal.x&&
                           s.units[u].cell.z==waterGoal.z&&s.units[u].cell.level==waterGoal.level)waterVisited=true;
                    routeDetour=!waterVisited;
                }
#endif
                if(!dodge&&!routeDetour)for(int u=0;u<s.unitCount;u++)if(BreachTacticsUse(&s,u)){uses++;used=true;break;}
                if(used)continue;
                ReviewOrder o=dodge?(ReviewOrder){.kind=ReviewMove,.unit=response.victim,.cell=response.escape}:
#ifdef CAMPAIGN_ARCHIVE_COLD
                    routeDetour?ReviewChooseGoal(&s,coldGoal):
#endif
#ifdef CAMPAIGN_HABITAT_WATER
                    routeDetour?ReviewChooseGoal(&s,waterGoal):
#endif
#ifdef CAMPAIGN_VECTOR_SERVICE
                    serviceExploring?ReviewChooseGoal(&s,serviceGoal):
#endif
                    ReviewChoose(&s);
                if(o.kind==ReviewEndTurn)break;
                if(o.kind==ReviewShot){assert(BreachTacticsAttack(&s,o.unit,o.target));shots++;}
                else {GridCell start,path[BreachTacticsMaxAP];int steps=BreachTacticsCommitMove(&s,o.unit,o.cell,&start,path);
                    assert(steps);moved(&c,&s,o.unit,start,path,steps);moves++;
                    if(dodge){assert(ReviewPrismLockVacated(&s,response));pendingDodge=true;break;}}
            }
            if(s.status==BreachTacticsPlaying){
                assert(WTWorldAdvance(c.w,++c.tick,emit,&c));apply(&c,&s);
                // Both wide contact and locked-cell ranged roles may coexist.
                // Resolve once using the same actual authoritative enemy turn.
                bool before=prism>=0&&BreachTacticsChargeCell(&s,prism,NULL);
                BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
#ifdef CAMPAIGN_PHYSICAL_HULL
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
#ifdef CAMPAIGN_VECTOR
                int count=BreachTacticsResolveTurnObserving(&s,actions,moved,&c);
                for(int k=0;k<count;k++){
                    BreachTacticsEnemyAction a=actions[k];
                    if(s.units[a.unit].role==BreachLanternRole&&a.target>=0&&a.attackKind==BreachProjectile)
                        specialistShots++;
                }
#else
                int count=BreachTacticsResolveTurnObserving(&s,prism>=0?actions:NULL,moved,&c);
#endif
#endif
                if(prism>=0){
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
                }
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
        #ifdef CAMPAIGN_ARCHIVE_COLD
        assert(coldVisited&&s.status==BreachTacticsWon);printf("archive cold seed=%d actualLowerAisle=1 completeWin=1\n",n);
#endif
#ifdef CAMPAIGN_VECTOR
        assert(s.status==BreachTacticsWon && s.destinationIndex==6 && uses==3 && !s.heldUnits);
        int survivors=0;
        for(int u=0;u<s.unitCount;u++)if(!s.units[u].enemy&&s.units[u].hp>0)survivors++;
        if(survivors<leastCrew)leastCrew=survivors;
        printf("vector crew seed=%d livingMarines=%d\n",n,survivors);

#endif
#ifdef CAMPAIGN_VECTOR_SERVICE
        assert(serviceVisited);
        printf("vector service seed=%d actualSpineVisit=1 completeWin=1\n",n);
#endif
#ifdef CAMPAIGN_HABITAT
        assert(s.status==BreachTacticsWon && s.destinationIndex==6 && uses==3 && !s.heldUnits);
        int survivors=0;
        for(int u=0;u<s.unitCount;u++)if(!s.units[u].enemy&&s.units[u].hp>0)survivors++;
#ifdef CAMPAIGN_HABITAT_WATER
        assert(waterVisited&&c.water);
#else
        assert(c.sun);
#endif
#ifdef HABITAT_DOOR_TARGET
        assert(c.opened&&c.crossed);
#endif
        assert(c.releases==COUNT(waves)&&c.visibleReleases);
        printf("habitat seed=%d sunDeckSteps=%u waterServiceSteps=%u livingMarines=%d releases=%u visibleReleases=%u\n",
               n,c.sun,c.water,survivors,c.releases,c.visibleReleases);
#endif
        WTWorldDestroy(c.w);
    }
#ifdef CAMPAIGN_VECTOR
    assert(specialistShots>0);
    printf("Lantern specialist: %d actual projectile attacks across %d seeds; minimum living crew %d\n",specialistShots,seeds,leastCrew);
#endif
    return wins&&!stalls?0:1;
}
