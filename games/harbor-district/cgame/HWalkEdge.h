#pragma once
#include <stdint.h>

// In-memory only. Nodes are bounded at 200,000 and all four lane bits
// are retained; crossing and path cost stay full precision. Never serialize
// this implementation-defined bit-field layout or take its member address.
typedef struct { uint32_t to:28, lanes:4; int32_t crossing; float cost; } HWalkEdge;
_Static_assert(sizeof(HWalkEdge)==12,"Packed immutable pedestrian adjacency edge");
