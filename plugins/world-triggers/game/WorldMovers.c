#include "../WorldTriggers.h"
#include <limits.h>
static void get3(WTPoint p,int32_t a[3]) { a[0]=p.x; a[1]=p.y; a[2]=p.z; }
bool WTMoverValid(const WTMover *m) {
    if(!m||!m->duration||!(m->travel.x||m->travel.y||m->travel.z))return false;
    int32_t lo[3],hi[3],d[3]; get3(m->closed.min,lo); get3(m->closed.max,hi); get3(m->travel,d);
    for(int i=0;i<3;i++)
        if(lo[i]>=hi[i]||(int64_t)lo[i]+d[i]<INT32_MIN||(int64_t)hi[i]+d[i]>INT32_MAX)return false;
    return true;
}
bool WTMoverBounds(const WTMover *m,WTMoverState s,WTBox *out) {
    if(!out||!WTMoverValid(m)||s.phase>m->duration||s.direction < -1||s.direction>1)return false;
    WTBox b=m->closed;
#define MOVE(k) do { int32_t v=(int32_t)(((int64_t)m->travel.k*s.phase)/m->duration); b.min.k+=v; b.max.k+=v; } while(0)
    MOVE(x); MOVE(y); MOVE(z);
#undef MOVE
    *out=b; return true;
}
bool WTMoverSetGoal(const WTMover *m,WTMoverState *s,bool open) {
    WTBox check;
    if(!s||!WTMoverBounds(m,*s,&check))return false;
    s->direction=open ? (s->phase<m->duration ? 1:0) : (s->phase?-1:0);
    return true;
}
bool WTMoverStep(const WTMover *m,WTMoverState *s,WTObstructed blocked,void *ctx) {
    WTBox old,next;
    if(!s||!WTMoverBounds(m,*s,&old)||!s->direction)return false;
    int phase=s->phase+s->direction; if(phase<0||phase>m->duration)return false;
    WTMoverState state={(uint16_t)phase,(phase==0||phase==m->duration)?0:s->direction};
    if(!WTMoverBounds(m,state,&next)||(blocked&&blocked(ctx,old,next)))return false;
    *s=state; return true;
}
bool WTMoverHit(WTBox b,WTPoint from,WTPoint to,WTPoint hmin,WTPoint hmax,WTHit *out) {
    int32_t lo[3],hi[3],a[3],z[3],l[3],h[3];
    get3(b.min,lo); get3(b.max,hi); get3(from,a); get3(to,z); get3(hmin,l); get3(hmax,h);
    double enter=0,exit=1; bool startSolid=true; WTPoint normal={0};
    for(int i=0;i<3;i++) {
        if(l[i]>h[i]||lo[i]>=hi[i])return false;
        double min=(double)lo[i]-h[i],max=(double)hi[i]-l[i],v=(double)z[i]-a[i];
        if(a[i]<=min||a[i]>=max)startSolid=false;
        if(!v) { if(a[i]<=min||a[i]>=max)return false; continue; }
        double x=(min-a[i])/v,y=(max-a[i])/v;
        if(x>y) { double t=x; x=y; y=t; }
        if(x>=enter) {
            enter=x; int sign=v>0?-1:1;
            normal=(WTPoint){i==0?sign:0,i==1?sign:0,i==2?sign:0};
        }
        if(y<exit)exit=y;
        if(enter>=exit)return false;
    }
    if(out)*out=(WTHit){enter,normal,startSolid};
    return true;
}
bool WTMoverTrace(WTBox b,WTPoint from,WTPoint to,WTPoint hmin,WTPoint hmax,double *frac) {
    WTHit hit;
    if(!WTMoverHit(b,from,to,hmin,hmax,&hit))return false;
    if(frac)*frac=hit.fraction;
    return true;
}
