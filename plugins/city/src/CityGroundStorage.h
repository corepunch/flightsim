#pragma once
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>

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

// Bin and exclusion entries address faces local to one cell. The number
// of references may exceed the number of faces, so offsets stay size_t.
static inline uint8_t LCGroundIndexWidth(size_t faces) {
    return faces <= UINT8_MAX + 1U ? 1 : faces <= UINT16_MAX + 1U ? 2 : 4;
}
static inline void LCGroundStoreIndex(void *data,uint8_t width,size_t position,uint32_t face) {
    if (width==1) ((uint8_t *)data)[position]=(uint8_t)face;
    else if (width==2) ((uint16_t *)data)[position]=(uint16_t)face;
    else ((uint32_t *)data)[position]=face;
}
static inline uint32_t LCGroundLoadIndex(const void *data,uint8_t width,size_t position) {
    if (width==1) return ((const uint8_t *)data)[position];
    if (width==2) return ((const uint16_t *)data)[position];
    return ((const uint32_t *)data)[position];
}

enum { LCGroundBinCount = 20*20 };
typedef struct {
    size_t offsets[LCGroundBinCount+1], count;
    void *entries;
    uint8_t width;
} LCGroundIndex;

typedef struct { int x0,z0,x1,z1; } LCGroundSpan;
static inline LCGroundSpan LCGroundFaceSpan(const LCGroundCellFace *face) {
    uint16_t lx=face->p[0].x,hx=lx,lz=face->p[0].z,hz=lz;
    for (int i=1;i<3;i++) {
        uint16_t x=face->p[i].x,z=face->p[i].z;
        if (x<lx) lx=x;
        if (x>hx) hx=x;
        if (z<lz) lz=z;
        if (z>hz) hz=z;
    }
    int x0=LCGroundCellLowerBin(lx),z0=LCGroundCellLowerBin(lz);
    int x1=LCGroundCellUpperBin(hx),z1=LCGroundCellUpperBin(hz);
    return (LCGroundSpan){x0,z0,x1<x0?x0:x1,z1<z0?z0:z1};
}

// Preserve the encounter order in each bin. All water and cut faces also
// appear after the last bin for inclusive tests on their outer edges.
// The caller owns the single entries allocation on success.
static inline bool LCGroundBuildIndex(LCGroundIndex *out,const LCGroundCellFace *faces,
                                      size_t count,uint8_t water,uint8_t cut) {
    if (count>UINT32_MAX || (count && !faces)) return false;
    size_t next[LCGroundBinCount]={0},excluded=0;
    for (size_t i=0;i<count;++i) {
        if (faces[i].slot==water || faces[i].slot==cut) ++excluded;
        LCGroundSpan span=LCGroundFaceSpan(faces+i);
        for (int z=span.z0;z<=span.z1;++z) for (int x=span.x0;x<=span.x1;++x) ++next[z*20+x];
    }
    out->offsets[0]=0;
    for (int i=0;i<LCGroundBinCount;++i) {
        if (next[i]>SIZE_MAX-out->offsets[i]) return false;
        out->offsets[i+1]=out->offsets[i]+next[i];
        next[i]=out->offsets[i];
    }
    size_t tail=out->offsets[LCGroundBinCount];
    out->width=LCGroundIndexWidth(count);
    if (excluded>SIZE_MAX-tail || tail+excluded>SIZE_MAX/out->width) return false;
    out->count=tail+excluded;
    out->entries=out->count?malloc(out->count*out->width):NULL;
    if (out->count && !out->entries) return false;
    for (size_t i=0;i<count;++i) {
        if (faces[i].slot==water || faces[i].slot==cut)
            LCGroundStoreIndex(out->entries,out->width,tail++,(uint32_t)i);
        LCGroundSpan span=LCGroundFaceSpan(faces+i);
        for (int z=span.z0;z<=span.z1;++z) for (int x=span.x0;x<=span.x1;++x)
            LCGroundStoreIndex(out->entries,out->width,next[z*20+x]++,(uint32_t)i);
    }
    return true;
}
