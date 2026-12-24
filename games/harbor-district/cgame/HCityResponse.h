#pragma once
#include <stdbool.h>
#include <stdint.h>

// Original Harbor fictional city response policy. It contains no scene,
// route, collision, player controller or persistent data; the authoritative
// simulation supplies already verified in-game incident and sight events.
typedef enum { HCityQuiet=0,HCityNotice,HCityResponse,HCityReturn } HCityResponsePhase;
typedef enum { HIncidentDamage=1,HIncidentPedestrian=2 } HCityIncidentKind;
typedef struct { float x,z,elevation; } HResponsePoint;
typedef struct {
    uint64_t eventID,subjectID;
    HCityIncidentKind kind;
    unsigned severity; // 1..3 from a distinct actual game event; zero is incidental.
    bool playerResponsible,observed,sameLayer,storyAuthorized;
    HResponsePoint place;
} HCityIncident;
typedef struct { uint64_t eventID,subjectID; HCityIncidentKind kind; unsigned severity; double time; } HResponseRecord;
typedef struct {
    double time,lastSeen,nextDecay;
    unsigned level,nextRecord;
    uint64_t latestEventID; // strictly monotonic sequence allocated by HWorld
    bool targetValid;
    HResponsePoint target;
    HCityResponsePhase phase;
    HResponseRecord records[24];
} HCityResponseState;

void HCityResponseReset(HCityResponseState *state);
bool HCityResponseReport(HCityResponseState *state,HCityIncident incident);
void HCityResponseTick(HCityResponseState *state,double dt,bool patrolObservedSameLayer,HResponsePoint visiblePlayer);
unsigned HCityResponseBudget(const HCityResponseState *state);
