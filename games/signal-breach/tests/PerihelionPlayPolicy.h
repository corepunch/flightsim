#pragma once
// QA-only tactical player, not a game AI or a modified rule path. Choose
// among genuine reachable moves and legal shots; never consult the random
// shot seed or the locations of currently unseen enemy actors.
#include "../game/BreachTactics.h"
#include <math.h>
#include <stdlib.h>

typedef enum { ReviewEndTurn,ReviewMove,ReviewShot } ReviewOrderKind;
typedef struct { ReviewOrderKind kind;int unit,target;BreachTacticsCell cell; } ReviewOrder;
static int ReviewDistance(BreachTacticsCell a,BreachTacticsCell b){return abs(a.x-b.x)+abs(a.z-b.z);}
static bool ReviewPassage(const void *m,GridCell f,GridCell t,GridDirection d){
    (void)f;
    BreachTacticsTile tile=BreachTacticsTileAt(m,t);
    return d<=GridWest&&(tile==BreachTacticsFloor||tile==BreachTacticsExit)&&
        abs((int)BreachElevationAt(m,f)-(int)BreachElevationAt(m,t))<=BreachElevationMaxStep;
}
static float ReviewRisk(const BreachTactics *s,const bool *known,int i,BreachTacticsCell c){
    float risk=0;
    for(int e=0;e<s->unitCount;e++)if(known[e]){
        BreachTacticsCell p=s->units[e].cell;
        if(BreachTacticsHasSight(s->map,p,c))risk+=.01f*BreachTacticsHitChance(p,c)*(ReviewDistance(p,c)>5?1.6f:2.f);
        else if(ReviewDistance(p,c)<5)risk+=.65f;
    }
    return risk*(i==s->map->corporal?1.4f:1.f)*(s->units[i].hp<=2?1.6f:1.f);
}
static float ReviewShotValue(const BreachTactics *s,int i,int e){
    int damage=BreachTacticsAttackDamage(s,i,e);if(!damage)return 0;
    int hp=s->units[e].hp;float chance=.01f*BreachTacticsHitChance(s->units[i].cell,s->units[e].cell);
    return chance*(fminf(damage,hp)+(damage>=hp?3.f:0.f));
}
static ReviewOrder ReviewChooseGoal(const BreachTactics *s,BreachTacticsCell goal){
    ReviewOrder chosen={.kind=ReviewEndTurn,.unit=-1,.target=-1};
    if(!s->map||s->status!=BreachTacticsPlaying)return chosen;
    bool known[BreachTacticsMaxUnits]={0};
    for(int e=0;e<s->unitCount;e++)if(s->units[e].enemy&&s->units[e].hp>0){
        for(int i=0;i<s->unitCount;i++)if(!s->units[i].enemy&&s->units[i].hp>0&&BreachTacticsHasSight(s->map,s->units[i].cell,s->units[e].cell)){
            known[e]=true;break;
        }
    }
    const BreachTacticsMap *map=s->map;
    GridSize gs={map->width,map->height,map->levels};
    int reach[BreachTacticsMaxPath],preceding[BreachTacticsMaxPath],queue[BreachTacticsMaxPath];
    GridSearch(gs,map->edgeMask,goal,BreachTacticsMaxPath,true,ReviewPassage,map,reach,preceding,queue);
    int front=BreachTacticsMaxPath;
    for(int i=0;i<s->unitCount;i++)if(!s->units[i].enemy&&s->units[i].hp>0){
        int distance=reach[GridIndex(gs,s->units[i].cell)];if(distance>=0&&distance<front)front=distance;
    }
    const float safety=1.1f,progress=.3f;float best=0;
    for(int i=0;i<s->unitCount;i++){
        BreachTacticsUnit u=s->units[i];if(u.enemy||u.hp<=0||u.ap<=0)continue;
        float oldRisk=ReviewRisk(s,known,i,u.cell),bestShot=0;
        int oldDist=reach[GridIndex(gs,u.cell)];if(oldDist<0)continue;
        for(int e=0;e<s->unitCount;e++)if(known[e]){
            float value=ReviewShotValue(s,i,e);bestShot=fmaxf(bestShot,value);
            if(value>best){best=value;chosen=(ReviewOrder){.kind=ReviewShot,.unit=i,.target=e};}
        }
        // Four AP on one actual single deck means <=80 non-origin cells.
        BreachTacticsCell cells[100];int ap[100],n=BreachTacticsReachable(s,i,cells,ap,100);
        for(int k=0;k<n;k++){
            BreachTacticsCell p=cells[k];float risk=ReviewRisk(s,known,i,p),afterScore=0;
            int distance=reach[GridIndex(gs,p)];if(distance<0)continue;
            if(ap[k]>=BreachTacticsAttackCost){
                // Evaluate the known target from a candidate position, never a
                // random combat result or a mutation of the actual game state.
                BreachTactics preview=*s;preview.units[i].cell=p;preview.units[i].ap=ap[k];
                for(int e=0;e<s->unitCount;e++)if(known[e])afterScore=fmaxf(afterScore,ReviewShotValue(&preview,i,e));
            }
            float group=fmaxf(0,front-distance-3)*.65f;
            float value=(afterScore-bestShot)*.9f+(oldRisk-risk)*safety+(oldDist-distance)*progress-group+.06f*(u.ap-ap[k]);
            if(distance==0)value+=99; // an actual ordered waypoint is the mission objective
            if(bestShot>0&&afterScore<bestShot*.8f)value-=bestShot*.75f;
            if(value>best){best=value;chosen=(ReviewOrder){.kind=ReviewMove,.unit=i,.target=-1,.cell=p};}
        }
    }
    return chosen;
}

static ReviewOrder ReviewChoose(const BreachTactics *s){
    return ReviewChooseGoal(s,BreachTacticsDestination(s));
}
