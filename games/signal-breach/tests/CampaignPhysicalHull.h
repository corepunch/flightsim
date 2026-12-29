// Portable check uses the exact axial planes emitted by q3map2. Native acceptance separately exercises the actual BSP trace.
#pragma once
#include "CampaignSolidFixture.h"
static WTPoint center(const BreachTacticsMap *m,GridCell a,int n) {
    int d=lroundf(1000*BreachFootprintOffset(n));
    return (WTPoint){lroundf((m->originX+a.x*BreachTacticsCellMeters)*1000)+d,lroundf(1000*BreachGroundHeight(m,a)),
                     lroundf((m->originZ+a.z*BreachTacticsCellMeters)*1000)+d};
}
// The actual BSP tracer clips closed half-spaces, unlike the mover's
// positive-volume overlap test. Touching a wall counts as a blocked hull.
static bool blocked(const BreachTacticsMap *m,int n,GridCell a,GridCell b) {
    int h=n*750;WTPoint p=center(m,a,n),q=center(m,b,n);
    for(size_t j=0;j<sizeof solids/sizeof *solids;j++){
        WTBox solid=solids[j];
        if(solid.max.y<p.y+20||solid.min.y>p.y+1820)continue;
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
