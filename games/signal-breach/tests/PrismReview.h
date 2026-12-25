#pragma once
// QA-only ordinary response to a *visible* charged cell. No hidden target
// data, forced turn, changed health, reroll or position override.
#include "PerihelionPlayPolicy.h"
typedef struct { int attacker,victim;GridCell locked,escape; } PrismReviewDodge;
static bool ReviewVisiblePrismDodge(const BreachTactics *s,PrismReviewDodge *out) {
    BreachTacticsFog fog={0};BreachTacticsUpdateFog(&fog,s);
    for(int e=0;e<s->unitCount;e++) {
        GridCell cell;
        if(s->units[e].role!=BreachPrismRole||!BreachTacticsChargeCell(s,e,&cell)||
           BreachTacticsVisibility(&fog,s->map,cell)!=BreachVisible||
           BreachTacticsFootprintVisibility(&fog,s->map,s->units[e],NULL)!=BreachVisible)continue;
        int u=BreachTacticsUnitAt(s,cell);
        if(u<0||s->units[u].enemy||s->units[u].hp<=0||s->units[u].ap<=0)continue;
        GridCell candidates[100];int ap[100],n=BreachTacticsReachable(s,u,candidates,ap,100),chosen=-1;
        GridCell goal=BreachTacticsDestination(s);float best=-1e9f;
        for(int j=0;j<n;j++){
            GridCell p=candidates[j];if(p.x==cell.x&&p.z==cell.z&&p.level==cell.level)continue;
            // Prefer a protected direction, a short real step and progress.
            float score=(!BreachTacticsHasSight(s->map,s->units[e].cell,p)?3.f:0.f)
                -.25f*ReviewDistance(p,goal)-.40f*(s->units[u].ap-ap[j]);
            if(chosen<0||score>best){chosen=j;best=score;}
        }
        if(chosen>=0){*out=(PrismReviewDodge){e,u,cell,candidates[chosen]};return true;}
    }
    return false;
}
static bool ReviewPrismLockVacated(const BreachTactics *s,PrismReviewDodge d) {
    GridCell mark;
    return s->units[d.attacker].hp>0&&BreachTacticsChargeCell(s,d.attacker,&mark)&&
       mark.x==d.locked.x&&mark.z==d.locked.z&&mark.level==d.locked.level&&
       BreachTacticsUnitAt(s,d.locked)<0;
}
static bool ReviewPrismNoRetarget(const BreachTacticsEnemyAction *actions,int count,int attacker) {
    for(int j=0;j<count;j++)if(actions[j].unit==attacker&&actions[j].target>=0)return false;
    return true;
}
