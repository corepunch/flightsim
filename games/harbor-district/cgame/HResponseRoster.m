#include "HResponseRoster.h"
#include <math.h>
#include <string.h>

size_t HServiceRoles(const HServiceRoleCandidate *cars,size_t count,float half,uint64_t roles[HServiceRoleLimit]) {
    if(!roles)return 0;
    memset(roles,0,HServiceRoleLimit*sizeof(*roles));
    if(!cars||!isfinite(half)||half<=0)return 0;
    float best[HServiceRoleLimit];for(int i=0;i<HServiceRoleLimit;i++)best[i]=INFINITY;
    const float span=2*half/3;
    for(size_t i=0;i<count;i++){
        HServiceRoleCandidate c=cars[i];
        if(!c.eligible||!c.identity||!isfinite(c.x)||!isfinite(c.z)||fabsf(c.x)>=half||fabsf(c.z)>=half)continue;
        bool duplicate=false;for(size_t j=0;j<count;j++)if(i!=j&&cars[j].identity==c.identity){duplicate=true;break;}
        if(duplicate)continue; // broken host roster must not double-book a logical actor
        int col=(int)((c.x+half)/span),row=(int)((c.z+half)/span);if(col>2||row>2)continue;
        int sector=row*3+col;float dx=c.x-(-half+(col+.5f)*span),dz=c.z-(-half+(row+.5f)*span),score=dx*dx+dz*dz;
        if(score<best[sector]||(score==best[sector]&&c.identity<roles[sector])){best[sector]=score;roles[sector]=c.identity;}
    }
    size_t n=0;for(int i=0;i<HServiceRoleLimit;i++)if(roles[i])roles[n++]=roles[i];
    memset(roles+n,0,(HServiceRoleLimit-n)*sizeof(*roles));return n;
}
HServicePassResult HServiceObservePass(HServicePass *p,uint64_t actor,bool eligible,size_t flow,size_t next,float fraction,bool valid) {
    if(!p||!p->identity||!p->event)return HServiceReleased;
    if(!p->next||!isfinite(p->fraction)||p->fraction<0||p->fraction>1||actor!=p->identity||!eligible||!valid||flow!=p->flow||!next||!isfinite(fraction)||fraction<0||fraction>1){memset(p,0,sizeof(*p));return HServiceReleased;}
    if(next>p->next||(next==p->next&&fraction>=p->fraction)){memset(p,0,sizeof(*p));return HServicePassed;}
    return HServicePending;
}
