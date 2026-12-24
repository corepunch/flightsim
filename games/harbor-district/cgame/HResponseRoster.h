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
