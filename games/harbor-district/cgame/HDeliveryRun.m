#include "HDeliveryRun.h"
#include <math.h>

bool HDeliveryPlanValid(HDeliveryPlan p) {
    return p.sourceBegin>0 && p.sourceRejoin>p.sourceBegin &&
           isfinite(p.entryHold)&&isfinite(p.entryFirst)&&isfinite(p.entryLast)&&
           isfinite(p.apronStop)&&isfinite(p.exitHold)&&isfinite(p.exitFirst)&&
           isfinite(p.exitLast)&&isfinite(p.rejoin)&&isfinite(p.privateSpeed)&&
           isfinite(p.dwellSeconds)&&p.entryHold>0&&p.entryFirst-p.entryHold>1&&
           p.entryLast>p.entryFirst&&p.apronStop>p.entryLast&&
           p.exitHold>p.apronStop&&p.exitFirst-p.exitHold>1&&
           p.exitLast>p.exitFirst&&p.rejoin>p.exitLast&&
           p.privateSpeed>0&&p.privateSpeed<=2&&p.dwellSeconds>0&&p.dwellSeconds<=30;
}

bool HDeliveryBegin(HDeliveryRun *r,HDeliveryPlan p,HDeliveryCandidate c) {
    if(!r||r->phase!=HDeliveryIdle||r->owner||!HDeliveryPlanValid(p)||!c.owner||
       !c.eligible||!c.groundLevel||c.flow!=p.sourceFlow||
       !isfinite(c.sourceOffset)||fabsf(c.sourceOffset)>.45f||
       !isfinite(c.lateralError)||fabsf(c.lateralError)>.5f||
       !isfinite(c.headingDot)||c.headingDot<.995f||c.headingDot>1.001f)return false;
    *r=(HDeliveryRun){c.owner,HDeliveryApproach,fmaxf(0,c.sourceOffset),0};
    return true;
}

static float brake(float remaining,float limit) {
    return fminf(limit,sqrtf(2*2.25f*fmaxf(0,remaining-.04f)));
}
static bool stopped(HDeliveryObservation o,float station) {
    return fabsf(o.progress-station)<=.18f&&o.speed<=.12f&&
           o.poseError<=.22f&&o.bodyAtCheckpoint;
}

float HDeliveryStep(HDeliveryRun *r,HDeliveryPlan p,HDeliveryObservation o,float dt) {
    if(!r||!r->owner||r->phase==HDeliveryIdle||!HDeliveryPlanValid(p)||
       o.owner!=r->owner||!o.validPose||!o.sameLayer||
       !isfinite(o.progress)||!isfinite(o.speed)||!isfinite(o.poseError)||
       o.speed<0||o.poseError<0||o.progress<-.45f||o.progress>p.rejoin+.45f||
       !isfinite(dt)||dt<=0||dt>.25f||
       o.progress<r->progress-.35f)return 0;
    /* A jumped progress value may never skip a hold. Real host progress is
     * derived from consecutive rear-axle poses of this finite route. */
    if(o.progress-r->progress>fmaxf(.40f,o.speed*dt+.15f))return 0;
    r->progress=fmaxf(r->progress,o.progress);
    switch(r->phase) {
    case HDeliveryApproach:
        if(stopped(o,p.entryHold)) {r->phase=HDeliveryEntryWait;return 0;}
        // A genuine through driver may enter the straight approach at
        // normal lane speed. Use the ordinary comfortable 2.25m/s² brake
        // while it fits before the private turn; don't slam speed to 1.5.
        if(o.speed>p.privateSpeed && p.entryHold-o.progress>o.speed*o.speed/4.5f+10.f)
            return fmaxf(p.privateSpeed,o.speed-2.25f*dt);
        return brake(p.entryHold-o.progress,p.privateSpeed);
    case HDeliveryEntryWait:
        if(!stopped(o,p.entryHold)||!o.sidewalkClear||!o.downstreamClear)return 0;
        r->phase=HDeliveryInbound;
        return p.privateSpeed;
    case HDeliveryInbound:
        if(o.progress<=p.entryLast+.1f&&(!o.sidewalkClear||!o.downstreamClear))return 0;
        if(stopped(o,p.apronStop)) {r->phase=HDeliveryDwell;return 0;}
        return brake(p.apronStop-o.progress,p.privateSpeed);
    case HDeliveryDwell:
        if(!stopped(o,p.apronStop))return 0; /* elapsed only at real apron stop */
        r->dwellElapsed=fminf(p.dwellSeconds,r->dwellElapsed+dt);
        if(r->dwellElapsed>=p.dwellSeconds-.0001f)r->phase=HDeliveryOutbound;
        return 0;
    case HDeliveryOutbound:
        if(stopped(o,p.exitHold)) {r->phase=HDeliveryExitWait;return 0;}
        return brake(p.exitHold-o.progress,p.privateSpeed);
    case HDeliveryExitWait:
        if(!stopped(o,p.exitHold)||!o.sidewalkClear||!o.downstreamClear)return 0;
        r->phase=HDeliveryRejoining;
        return p.privateSpeed;
    case HDeliveryRejoining:
        if(o.progress<=p.exitLast+.1f&&(!o.sidewalkClear||!o.downstreamClear))return 0;
        if(!o.downstreamClear)return 0; /* still yield before actual lane merge */
        if(o.progress>=p.rejoin-.12f) {
            if(o.continuousRejoin&&o.poseError<=.22f&&o.speed>.1f)
                r->phase=HDeliveryReadyResume;
            else return 0;
        }
        return p.privateSpeed;
    case HDeliveryReadyResume:
        /* Host must atomically restore original flow before next tick.
         * Don't clear reservation or reset actor position here. */
        return 0;
    default: return 0;
    }
}

bool HDeliveryComplete(HDeliveryRun *r,uint64_t owner,bool routeRestored) {
    if(!r||!owner||r->owner!=owner||r->phase!=HDeliveryReadyResume||!routeRestored)return false;
    *r=(HDeliveryRun){0};
    return true;
}
