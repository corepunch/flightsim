#ifndef FS_SKELETAL_COMPACT_INFLUENCE_H
#define FS_SKELETAL_COMPACT_INFLUENCE_H
#include <float.h>
#include <math.h>
#include <stdint.h>

// Shared CPU and Metal skin-input layouts. Dynamic draw streams are separate.
typedef struct {
    uint32_t bone;
    float weight, x, y, z, nx, ny, nz;
} FSSkinInfluence32;
// Per-bone offsets, never one reconstructed bind point or one normal per vertex.
typedef struct {
    float weight;
    uint16_t bone, position[3];
    int8_t normal[3];
    uint8_t reserved;
} FSSkinInfluence16;
typedef struct { float minimum[3], maximum[3], normalRange; } FSSkinBoneRange;
_Static_assert(sizeof(FSSkinInfluence16)==16, "compact influence ABI");
_Static_assert(sizeof(FSSkinBoneRange)==28, "per-bone decode table ABI");

static inline FSSkinBoneRange FSSkinEmptyRange(void) {
    return (FSSkinBoneRange){{FLT_MAX,FLT_MAX,FLT_MAX},{-FLT_MAX,-FLT_MAX,-FLT_MAX},0};
}
static inline void FSSkinInclude(FSSkinBoneRange *b,const float p[3],const float n[3]) {
    for (unsigned c=0;c<3;c++) {
        b->minimum[c]=fminf(b->minimum[c],p[c]); b->maximum[c]=fmaxf(b->maximum[c],p[c]);
        b->normalRange=fmaxf(b->normalRange,fabsf(n[c]));
    }
}
static inline FSSkinInfluence16 FSSkinEncode(FSSkinBoneRange b,uint16_t joint,float weight,
                                               const float p[3],const float n[3]) {
    FSSkinInfluence16 r={.weight=weight,.bone=joint};
    for (unsigned c=0;c<3;c++) {
        const double span=(double)b.maximum[c]-b.minimum[c];
        r.position[c]=span>0?(uint16_t)lround(((double)p[c]-b.minimum[c])*65535./span):0;
        r.normal[c]=b.normalRange?(int8_t)lround((double)n[c]*127./b.normalRange):0;
    }
    return r;
}
#endif
