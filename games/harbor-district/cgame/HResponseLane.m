#include "HResponseLane.h"
#include <math.h>

enum { Under=1, Ground=2, Deck=3, Unknown=0 };

static bool finitePoint(HResponseLanePoint p) {
    return isfinite(p.point.x)&&isfinite(p.point.z)&&
           isfinite(p.point.elevation)&&isfinite(p.ground);
}

static int layer(HResponseLanePoint p) {
    if(!finitePoint(p)) return Unknown;
    float rise=p.point.elevation-p.ground;
    if(fabsf(rise)<=1.5f)return Ground;
    if(rise<=-2.25f)return Under;
    if(rise>=2.25f)return Deck;
    return Unknown; /* ambiguous transition: don't manufacture support */
}

static float distance(HResponsePoint a,HResponsePoint b) {
    return hypotf(a.x-b.x,a.z-b.z);
}
static HResponseLanePoint interpolate(HResponseLanePoint a,HResponseLanePoint b,float t) {
    return (HResponseLanePoint){{a.point.x+(b.point.x-a.point.x)*t,
                                a.point.z+(b.point.z-a.point.z)*t,
                                a.point.elevation+(b.point.elevation-a.point.elevation)*t},
                               a.ground+(b.ground-a.ground)*t};
}
static float projection(HResponsePoint a,HResponsePoint b,HResponsePoint p) {
    float x=b.x-a.x,z=b.z-a.z,span=x*x+z*z;
    return span>.000001f?((p.x-a.x)*x+(p.z-a.z)*z)/span:NAN;
}
static float clamp(float x,float low,float high){return fmaxf(low,fminf(high,x));}
static bool sameLayer(HResponseLanePoint a,HResponseLanePoint b) {
    int l=layer(a);
    return l!=Unknown && l==layer(b) && fabsf(a.point.elevation-b.point.elevation)<=1.5f;
}
bool HResponseLaneCheck(const HResponseLane *flows,size_t count,
                        HResponseLaneActor actor,HResponseLanePoint objective,
                        HResponseLanePolicy p,HResponseLaneMatch *out) {
    if(!out||!flows||!actor.eligible||!actor.identity||actor.flow>=count||
       !finitePoint(actor.position)||!finitePoint(objective)||
       !isfinite(p.localRadius)||!isfinite(p.forwardWindow)||!isfinite(p.objectiveRadius)||
       p.localRadius<=0||p.forwardWindow<=0||p.objectiveRadius<=0||
       distance(actor.position.point,objective.point)>p.localRadius||
       !layer(objective)||layer(actor.position)!=layer(objective))return false;
    HResponseLane f=flows[actor.flow];
    if(!f.points||actor.next<1||actor.next>=f.count)return false;
    HResponseLanePoint a=f.points[actor.next-1],b=f.points[actor.next];
    if(!finitePoint(a)||!finitePoint(b))return false;
    float len=distance(a.point,b.point);
    float t=projection(a.point,b.point,actor.position.point);
    /* Authoritative next controls route progress. Never search the entire
     * overlapping path for an apparently closer segment behind the actor.
     * Reject stale / off-route poses instead of moving a car to its lane. */
    if(!isfinite(t)||len<=.001f||t*len<-.60f||(t-1)*len>.60f)return false;
    t=clamp(t,0,1);
    HResponseLanePoint current=interpolate(a,b,t);
    if(distance(actor.position.point,current.point)>1.8f||
       !sameLayer(actor.position,current))return false;

    bool found=false;float run=0,nearest=p.objectiveRadius;
    HResponseLaneMatch best={0};
    for(size_t next=actor.next;next<f.count&&run<p.forwardWindow;next++) {
        a=f.points[next-1];b=f.points[next];
        if(!finitePoint(a)||!finitePoint(b))return false;
        len=distance(a.point,b.point);
        if(len<=.001f)return false;
        float start=next==actor.next?t:0;
        float end=fminf(1,start+(p.forwardWindow-run)/len);
        float proj=projection(a.point,b.point,objective.point);
        if(!isfinite(proj))return false;
        float along=clamp(proj,start,end);
        HResponseLanePoint q=interpolate(a,b,along);
        float gap=distance(q.point,objective.point);
        float metres=run+(along-start)*len;
        /* Cannot claim arrival at a projected point behind current progress;
         * a stationary actor already at that point can be handled explicitly
         * by its host. The segment may change elevation normally. */
        if(metres>.05f&&gap<=nearest&&sameLayer(q,objective)&&(!found||gap<nearest)) {
            nearest=gap;found=true;
            best=(HResponseLaneMatch){actor.identity,actor.flow,next,along,metres,q.point};
        }
        run+=(1-start)*len;
    }
    if(found)*out=best;
    return found;
}
bool HResponseLaneChoose(const HResponseLane *flows,size_t count,
                         const HResponseLaneActor *actors,size_t actorCount,
                         HResponseLanePoint objective,HResponseLanePolicy p,
                         HResponseLaneMatch *out) {
    if(!out||!actors)return false;
    bool found=false;HResponseLaneMatch best={0};
    for(size_t i=0;i<actorCount;i++) {
        /* Stable logical selection, not acceleration/time/pursuit planning.
         * The adapter must supply unique IDs and exclude reserved actors. */
        if(found&&actors[i].identity>=best.identity)continue;
        HResponseLaneMatch match;
        if(HResponseLaneCheck(flows,count,actors[i],objective,p,&match)) {
            best=match;found=true;
        }
    }
    if(found)*out=best;
    return found;
}
