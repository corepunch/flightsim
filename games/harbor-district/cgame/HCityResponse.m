#include "HCityResponse.h"
#include <math.h>
#include <string.h>

// Values are game-time tuning only; one incident should read as a single
// authored gameplay beat, not generate a new report at every physics step.
static const double contactDebounce=1.5, unseenInterval=12.0;
static bool finitePoint(HResponsePoint p) {
    return isfinite(p.x)&&isfinite(p.z)&&isfinite(p.elevation);
}
void HCityResponseReset(HCityResponseState *s) { memset(s,0,sizeof(*s)); }
unsigned HCityResponseBudget(const HCityResponseState *s) {
    return s->level==0 ? 0 : s->level==3 ? 2 : 1;
}
bool HCityResponseReport(HCityResponseState *s,HCityIncident incident) {
    if (!incident.eventID || incident.eventID<=s->latestEventID || !incident.subjectID || !incident.playerResponsible || !incident.observed ||
        !incident.sameLayer || incident.storyAuthorized || incident.severity<1 || incident.severity>3 ||
        (incident.kind!=HIncidentDamage&&incident.kind!=HIncidentPedestrian) || !finitePoint(incident.place)) return false;
    for (unsigned i=0;i<sizeof(s->records)/sizeof(*s->records);++i) {
        HResponseRecord r=s->records[i];
        if(r.eventID==incident.eventID)return false;
        if(r.subjectID==incident.subjectID&&r.kind==incident.kind&&s->time-r.time<contactDebounce&&incident.severity<=r.severity)return false;
    }
    s->latestEventID=incident.eventID;
    s->records[s->nextRecord]=(HResponseRecord){incident.eventID,incident.subjectID,incident.kind,incident.severity,s->time};
    s->nextRecord=(s->nextRecord+1)%(sizeof(s->records)/sizeof(*s->records));
    unsigned newLevel=s->level+incident.severity;
    s->level=newLevel>3?3:newLevel;
    s->target=incident.place;s->targetValid=true;
    s->lastSeen=s->time;s->nextDecay=s->time+unseenInterval;
    s->phase=s->level==1?HCityNotice:HCityResponse;
    return true;
}
void HCityResponseTick(HCityResponseState *s,double dt,bool observed,HResponsePoint player) {
    // The host calls this only from fixed simulated ticks. Bad input is
    // discarded rather than expiring an in-progress alert early.
    if(!isfinite(dt)||dt<0||dt>.25)return;
    s->time+=dt;
    if(!s->level){s->phase=HCityQuiet;return;}
    if(observed&&finitePoint(player)) {
        s->target=player;s->targetValid=true;
        s->lastSeen=s->time;s->nextDecay=s->time+unseenInterval;
        s->phase=s->level==1?HCityNotice:HCityResponse;
        return;
    }
    if(s->time-s->lastSeen>=2.0) s->phase=HCityReturn;
    while(s->level&&s->time+1e-8>=s->nextDecay) {
        --s->level;s->nextDecay+=unseenInterval;
    }
    if(!s->level){s->targetValid=false;s->phase=HCityQuiet;}
}
