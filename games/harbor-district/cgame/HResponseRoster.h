#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Original fictional Harbor city service appearance roles. At ordinary world
 * startup the host passes actual live, suitable, unowned through vehicles.
 * No event, objective, traffic route or physical position is modified. */
enum { HServiceRoleLimit=9 };
typedef struct { uint64_t identity; float x,z; bool eligible; } HServiceRoleCandidate;
size_t HServiceRoles(const HServiceRoleCandidate *cars,size_t count,float halfExtent,uint64_t roles[HServiceRoleLimit]);

typedef struct { uint64_t identity,event; size_t flow,next; float fraction; } HServicePass;
typedef enum { HServicePending,HServicePassed,HServiceReleased } HServicePassResult;
/* Actor stays in ordinary traffic. A missing/retired/changed owner releases
 * the optional gameplay beat; it never blocks the normal lifecycle or moves
 * the vehicle. The host supplies real measured progress, not a guessed pose. */
HServicePassResult HServiceObservePass(HServicePass *pass,uint64_t actor,bool activeEligible,size_t flow,size_t next,float fraction,bool eventStillValid);
