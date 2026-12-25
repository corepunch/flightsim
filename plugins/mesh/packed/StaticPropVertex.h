#ifndef FLIGHT_MESH_STATIC_PROP_VERTEX_H
#define FLIGHT_MESH_STATIC_PROP_VERTEX_H
#include <math.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>

// Small, static model-space draws. This ABI is not for city-sized terrain,
// character palettes or arbitrary COLOR data. HPR5 source is eight f32s and
// one independent ambient-visibility byte. Never clamp a mesh into the ABI.
enum { MeshPropUVTicks=512 };
static inline bool MeshPropPositionScale(float extent,unsigned *out) {
    if(!out||!isfinite(extent)||extent<0||extent>32767.f)return false;
    unsigned t=65536;
    while(t>1 && extent*t>32767.f)t>>=1;
    *out=t;return true;
}
// Use the full signed coordinate range on BOTH sides of the model centre.
// One metric grid for every axis and both LODs preserves shading normals and
// identical seams. Anchor at an integer tick so shared physical points have
// one encoding. Most authored lengths are decimal metres, so prefer an even
// 100-tick/cm grid when within 2% of the maximum usable resolution.
typedef struct {unsigned ticks;int32_t center[3];} MeshPropFrame;
static inline bool MeshPropFrameForBounds(const float lo[3],const float hi[3],MeshPropFrame *out) {
    double largest=0;
    for(unsigned c=0;c<3;c++){
        if(!isfinite(lo[c])||!isfinite(hi[c])||hi[c]<lo[c])return false;
        largest=fmax(largest,(double)hi[c]-lo[c]);
    }
    if(!out||largest>65532.)return false;
    unsigned t=(unsigned)fmin(1048576.,largest>0?floor(65532./largest):1048576.);
    if(!t)return false;
    const unsigned decimals=t/100*100;
    if(decimals && decimals>=.98*t)t=decimals;
    MeshPropFrame f={.ticks=t};
    for(unsigned c=0;c<3;c++){
        const double center=round(((double)lo[c]+hi[c])*.5*t);
        // Keep the pivot translation integral and exactly representable in float.
        if(fabs(center)>16777215.)return false;
        f.center[c]=(int32_t)center;
    }
    *out=f;return true;
}
typedef struct {
    int16_t position[3];
    int8_t normal[3];
    uint8_t ambientVisibility;
    int16_t uv[2];
    uint16_t reserved;
} MeshPropVertex;
_Static_assert(sizeof(MeshPropVertex)==16 && offsetof(MeshPropVertex,normal)==6 &&
               offsetof(MeshPropVertex,ambientVisibility)==9 && offsetof(MeshPropVertex,uv)==10,
               "static prop Metal attribute ABI");

static inline bool MeshPropSigned(float x,unsigned scale,int16_t *out) {
    if(!isfinite(x))return false;
    float q=roundf(x*(float)scale);
    if(!(q>=INT16_MIN && q<=INT16_MAX))return false;
    *out=(int16_t)q; return true;
}
static inline bool MeshPropEncode(const float src[8],uint8_t visibility,MeshPropFrame frame,MeshPropVertex *dst) {
    if(!src||!dst||!frame.ticks||frame.ticks>1048576)return false;
    MeshPropVertex v={0};v.ambientVisibility=visibility;
    for(unsigned i=0;i<3;i++) {
        double q=round((double)src[i]*frame.ticks)-frame.center[i];
        if(!(q>=INT16_MIN&&q<=INT16_MAX))return false;
        v.position[i]=(int16_t)q;
        float n=src[i+3];
        // A non-unit component is invalid; never silently saturate it.
        if(!isfinite(n)||n < -1.f || n > 1.f)return false;
        v.normal[i]=(int8_t)roundf(n*127.f);
    }
    for(unsigned i=0;i<2;i++)if(!MeshPropSigned(src[i+6],MeshPropUVTicks,v.uv+i))return false;
    *dst=v;return true;
}
#endif
