// Fixed-width, renderer-neutral static-vertex records. No heap ownership, graphics
// API, native struct padding or inference from material names.
#ifndef FLIGHT_MESH_PACKED_H
#define FLIGHT_MESH_PACKED_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { MPDescriptorBytes = 32, MPBakedBytes = 16, MPLitBytes = 20,
       MPBakedWideBytes = 20, MPLitWideBytes = 24,
       MPPositionScale = 512, MPTiledUVScale = 2048 };
typedef enum { MPUVUnit = 1, MPUVRepeat = 2, MPUVWide = 3 } MPUV;
typedef enum { MPRGBA = 1, MPAO = 2, MPMetadataU32 = 3 } MPPayload;
// The origin is a signed global lattice coordinate, never independently rounded
// cell minima. UV bias is in whole tiles (only for Repeat). Host structure only.
typedef struct {
    bool lit;
    MPUV uv;
    MPPayload payload;
    int32_t origin[3], tile[2];
} MPDescriptor;
typedef struct { uint8_t stride, uv, payload, normal; } MPLayout;
// Host values. Normals ignored only if explicitly baked. For metadata, uint32
// field consumed instead of rgba. No coercion of arbitrary material parameters.
typedef struct { float position[3], normal[3], uv[2], rgba[4]; uint32_t metadata; } MPVertex;

bool MPDescribe(const MPDescriptor *, MPLayout *);
bool MPWriteDescriptor(const MPDescriptor *, void *, size_t);
bool MPReadDescriptor(const void *, size_t, MPDescriptor *);
// Transactional output: unchanged on failure. Caller provides exactly one
// record and its length. Input/outputs must not be overlapping.
bool MPEncodeVertex(const MPDescriptor *, const MPVertex *, void *, size_t);
bool MPDecodeVertex(const MPDescriptor *, const void *, size_t, MPVertex *);
// Shared vertices across section origins decode to one global quantized point.
bool MPValidateVertices(const MPDescriptor *, const void *, size_t, uint32_t count,
                        uint32_t maxVertices);
#endif
