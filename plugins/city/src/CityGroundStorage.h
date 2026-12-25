#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>

// VTP terrain: X/Z are author-provided coordinates on a 1/256 m grid in
// one 100 m survey cell. Do not apply this encoding to arbitrary meshes.
// Y is the original computed float (including the water/cut convention).
typedef struct { uint16_t x,z; float y; } LCGroundCellPoint;
typedef struct { LCGroundCellPoint p[3]; uint8_t slot,reserved[3]; } LCGroundCellFace;
_Static_assert(sizeof(LCGroundCellPoint)==8 && sizeof(LCGroundCellFace)==28,"Canonical CPU terrain record");

static inline float LCGroundCellAxis(uint16_t x,float origin) {
    return origin+(float)x*(1.f/256.f);
}
// Integer form of the existing 5 m bin membership: lower end inclusive,
// upper end exclusive unless a zero-area extent is kept in its lower bin.
static inline int LCGroundCellLowerBin(uint16_t q) { int i=q/1280;return i<20?i:19; }
static inline int LCGroundCellUpperBin(uint16_t q) { return LCGroundCellLowerBin(q?q-1:0); }
static inline bool LCGroundCellEncode(float x,float y,float z,float ox,float oz,LCGroundCellPoint *out) {
    float qx=(x-ox)*256.f,qz=(z-oz)*256.f;
    if (!(qx>=0 && qx<=25600 && qz>=0 && qz<=25600 && isfinite(y))) return false;
    uint16_t ix=(uint16_t)qx,iz=(uint16_t)qz;
    // Lossless or fail. Never round an off-grid point into a different
    // contact, even if a future terrain format changes coordinate units.
    if (LCGroundCellAxis(ix,ox)!=x || LCGroundCellAxis(iz,oz)!=z) return false;
    *out=(LCGroundCellPoint){ix,iz,y}; return true;
}
