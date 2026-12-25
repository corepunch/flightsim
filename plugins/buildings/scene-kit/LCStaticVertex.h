#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <simd/simd.h>

// Renderer-only layout. The authoring/collision streams remain exact floats.
// A single common 1/512m grid is used throughout the city, not a separately
// normalized AABB per mesh (which would break adjoining surface seams).
#define LC_CITY_VERTEX_GRID 512.0
#define LC_CITY_VERTEX_METRES (65535.0 / LC_CITY_VERTEX_GRID)

typedef enum { LCVertexFloat, LCVertexUNorm16, LCVertexSNorm8, LCVertexUNorm8, LCVertexHalf, LCVertexAbsent } LCVertexEncoding;
typedef struct { LCVertexEncoding encoding; uint16_t offset; uint8_t components; } LCVertexField;
typedef struct {
    LCVertexField position, normal, color, uv;
    uint16_t stride;
    size_t count;
    int32_t origin[3]; // exact common grid ticks; translation = ticks/512
    simd_float3 low, high; // exact source bounds, in parent coordinate system
    float positionError, normalError, colorError, uvError;
    unsigned positionRangeRejected, positionTopologyRejected, normalRejected, colorExtended, colorByteRejected, uvExtended, uvHalfRejected;
    bool colorHasCode, uvHasCode;
} LCVertexLayout;

// Positions/normals/UV are the existing 8-float LCMesh interleave; color is
// 4-float RGBA. `needNormals` is provided from actual material/shader contract.
// `allowByteColor`/`allowShortUV` are explicit semantic gates. Coded shader
// channels that require exact floor/flags must not be blindly normalized.
bool LCVertexAnalyse(const float *vertices,const float *rgba,size_t count,
                     bool needNormals,bool allowByteColor,bool allowShortUV,
                     LCVertexLayout *layout);
// Validate the real source topology before committing to quantized positions.
// Can be called for each material index group. Does not read collision data.
bool LCVertexValidateTriangles(LCVertexLayout *layout,const float *vertices,
                               const uint32_t *indices,size_t indexCount);
// Recalculate offsets after topology validation may have forced float position.
void LCVertexFinalizeLayout(LCVertexLayout *layout);
// Native Metal supports unaligned row starts; fields are ordered by scalar alignment.
void LCVertexFinalizeTightLayout(LCVertexLayout *layout);
// Caller supplies a single buffer, potentially direct shared Metal contents.
// No intermediate NSData or expanded resident geometry copy is required.
bool LCVertexPack(const LCVertexLayout *layout,const float *vertices,const float *rgba,
                  void *destination,size_t length);
// Test/inspection helper decodes one packed record back to original parent
// coordinates (normal/color/UV as presented to shaders, absent normal is 0).
bool LCVertexDecode(const LCVertexLayout *layout,const void *bytes,size_t index,float vertex[8],float rgba[4]);
size_t LCVertexFieldSize(LCVertexField field);
