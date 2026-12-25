#ifndef MESH_WORLD_SURFACE_H
#define MESH_WORLD_SURFACE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
// One vertex ABI for tiled, lit static surfaces carrying sky visibility (not
// paint or arbitrary terrain metadata). Metal consumes ushort4, char3 SNORM,
// uchar UNORM and ushort2. One origin-table entry can serve many vertices.
// Two UV page coordinates preserve negative/long repeats, not a clamp to [0,1].
typedef struct { uint16_t pos[3], originID; int8_t normal[3]; uint8_t visibility; uint16_t uv[2]; } MeshWorldSurfaceVertex;
typedef struct { int16_t cell[5], zero; } MeshWorldSurfaceOrigin;
_Static_assert(sizeof(MeshWorldSurfaceVertex)==16 && offsetof(MeshWorldSurfaceVertex,normal)==8 && offsetof(MeshWorldSurfaceVertex,visibility)==11 && offsetof(MeshWorldSurfaceVertex,uv)==12,"world surface layout");
_Static_assert(sizeof(MeshWorldSurfaceOrigin)==12,"6 shorts per origin, Metal short[]");
typedef struct { size_t stride,position,normal,uv,visibility; } MeshWorldSourceLayout;
typedef struct {
    uint32_t count,originCount; uint8_t positionFractionBits;
    MeshWorldSurfaceVertex *vertices; MeshWorldSurfaceOrigin *origins;
} MeshWorldSurface;
// Choose ONE position precision for the entire connected world, not per mesh,
// so equal source vertices at neighboring draw boundaries decode identically.
// 12 = 1/4096 metre, 16 = 1/65536 metre. UV always has 16 fraction bits.
bool MeshWorldSurfaceCreate(const void *src, MeshWorldSourceLayout layout, uint32_t n,
                            unsigned positionFractionBits, MeshWorldSurface *out);
bool MeshWorldSurfaceRead(const MeshWorldSurface *,uint32_t i,float pos[3], float normal[3],float uv[2],float *visibility);
void MeshWorldSurfaceDestroy(MeshWorldSurface *);
#endif
