#include "Packed.h"
#include <float.h>
#include <limits.h>
#include <math.h>
#include <string.h>

// Declare all wire offsets and prove their natural scalar alignments. These
// witness types are never cast over a blob or serialized through memcpy.
typedef struct { uint16_t pos[3], uv[2]; uint8_t data[4], pad[2]; } Baked;
typedef struct { uint16_t pos[3]; int8_t normal[3]; uint8_t pad0;
    uint16_t uv[2]; uint8_t data[4], pad1[2]; } Lit;
typedef struct { uint16_t pos[3]; uint8_t pad[2]; float uv[2];
    uint8_t data[4]; } BakedWide;
typedef struct { uint16_t pos[3]; int8_t normal[3]; uint8_t pad[3]; float uv[2];
    uint8_t data[4]; } LitWide;
_Static_assert(CHAR_BIT == 8 && sizeof(float) == 4 && FLT_RADIX == 2 && FLT_MANT_DIG == 24 &&
               sizeof(uint16_t) == 2 && sizeof(uint32_t) == 4, "binary32 and integer widths");
_Static_assert(sizeof(Baked)==MPBakedBytes && offsetof(Baked,uv)==6 && offsetof(Baked,data)==10, "16-byte baked");
_Static_assert(sizeof(Lit)==MPLitBytes && offsetof(Lit,normal)==6 && offsetof(Lit,uv)==10 && offsetof(Lit,data)==14, "20-byte lit");
_Static_assert(sizeof(BakedWide)==MPBakedWideBytes && offsetof(BakedWide,uv)==8 && offsetof(BakedWide,data)==16, "20-byte wide baked");
_Static_assert(sizeof(LitWide)==MPLitWideBytes && offsetof(LitWide,normal)==6 && offsetof(LitWide,uv)==12 && offsetof(LitWide,data)==20, "24-byte wide lit");

// Coordinates +/- 2^23 ticks are exactly representable in binary32, with room
// for the decode arithmetic. Decode via global tick addition then one scaling.
enum { GlobalTicks = 1<<23, NoNormal = 255 };
static bool window(int64_t start) {
    return start >= -GlobalTicks && start + UINT16_MAX <= GlobalTicks;
}
bool MPDescribe(const MPDescriptor *d, MPLayout *layout) {
    if(!d || !layout || d->uv<MPUVUnit || d->uv>MPUVWide ||
       d->payload<MPRGBA || d->payload>MPMetadataU32) return false;
    for(unsigned i=0;i<3;i++) if(!window(d->origin[i])) return false;
    for(unsigned i=0;i<2;i++) {
        if(d->uv==MPUVRepeat ? !window((int64_t)d->tile[i]*MPTiledUVScale) : d->tile[i]!=0) return false;
    }
    // Both integer U32 semantic and float2 attributes require natural alignment
    // when read directly by GPU; reserve the compact layout's last 2 padding
    // bytes and use offset 12/16 instead for raw U32 (not UIColor).
    const bool wide=d->uv==MPUVWide, lit=d->lit;
    *layout = wide ? (MPLayout){lit?MPLitWideBytes:MPBakedWideBytes,lit?12:8,lit?20:16,lit?6:NoNormal}
                   : (MPLayout){lit?MPLitBytes:MPBakedBytes,lit?10:6,
                        d->payload==MPMetadataU32?(lit?16:12):(lit?14:10),lit?6:NoNormal};
    return true;
}
static uint32_t rd(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static uint16_t rd16(const uint8_t *p) {return (uint16_t)((uint16_t)p[0]|(uint16_t)p[1]<<8);}
static void wr(uint8_t *p,uint32_t v) {for(unsigned i=0;i<4;i++) p[i]=(uint8_t)(v>>(i*8));}
static void wr16(uint8_t *p,uint16_t v) {p[0]=(uint8_t)v;p[1]=(uint8_t)(v>>8);}
static int32_t signedWord(uint32_t v) {return (int32_t)(v>INT32_MAX?(int64_t)v-INT64_C(0x100000000):v);}
static int signedByte(uint8_t x) {return x<128?x:(int)x-256;}
static void wf(uint8_t *p,float f) {uint32_t u; memcpy(&u,&f,4);wr(p,u);}
static float rf(const uint8_t *p) {uint32_t u=rd(p);float f;memcpy(&f,&u,4);return f;}

bool MPWriteDescriptor(const MPDescriptor *d,void *bytes,size_t n) {
    MPLayout l;if(!bytes||n!=MPDescriptorBytes||!MPDescribe(d,&l)) return false;
    uint8_t b[MPDescriptorBytes]={0};
    memcpy(b,"MPV1",4);b[4]=d->lit;b[5]=(uint8_t)d->uv;b[6]=(uint8_t)d->payload;b[7]=l.stride;
    for(unsigned i=0;i<3;i++)wr(b+8+4*i,(uint32_t)d->origin[i]);
    for(unsigned i=0;i<2;i++)wr(b+20+4*i,(uint32_t)d->tile[i]);
    memcpy(bytes,b,n);return true;
}
bool MPReadDescriptor(const void *bytes,size_t n,MPDescriptor *d) {
    if(!bytes||!d||n!=MPDescriptorBytes) return false;
    const uint8_t *b=bytes; if(memcmp(b,"MPV1",4)||b[4]>1||rd(b+28)) return false;
    MPDescriptor v={.lit=b[4]!=0,.uv=(MPUV)b[5],.payload=(MPPayload)b[6]};
    for(unsigned i=0;i<3;i++)v.origin[i]=signedWord(rd(b+8+4*i));
    for(unsigned i=0;i<2;i++)v.tile[i]=signedWord(rd(b+20+4*i));
    MPLayout l; if(!MPDescribe(&v,&l)||b[7]!=l.stride)return false;
    *d=v;return true;
}
static bool unit(float f) {return isfinite(f)&&f>=0&&f<=1;}
static bool wideUV(float f) {return isfinite(f)&&fabsf(f)<=1048576.0f;}
static bool local(float f,int32_t start,int scale,uint16_t *value) {
    double q=(double)f*scale;
    // Strict *source* window, not merely a clamped rounded result.
    if(!isfinite(q)||q<start||q>start+UINT16_MAX) return false;
    int64_t tick=(int64_t)round(q); // global ties are away from zero
    *value=(uint16_t)(tick-start);return true;
}
bool MPEncodeVertex(const MPDescriptor *d,const MPVertex *v,void *bytes,size_t n) {
    MPLayout l;if(!bytes||!v||!MPDescribe(d,&l)||n!=l.stride)return false;
    uint8_t b[MPLitWideBytes]={0};
    for(unsigned i=0;i<3;i++){
        uint16_t q;if(!local(v->position[i],d->origin[i],MPPositionScale,&q))return false;
        wr16(b+2*i,q);
    }
    if(d->lit) {
        double len=0;
        for(unsigned i=0;i<3;i++){
            // Permit binary32 noise at exactly unit axes; canonical overshoot
            // rejected instead of clamping. The cooker must normalize first.
            float f=v->normal[i];if(!isfinite(f)||f<-1||f>1)return false;
            len+=(double)f*f;b[l.normal+i]=(uint8_t)(int)round((double)f*127);
        }
        if(fabs(len-1)>0.001)return false;
    }
    for(unsigned i=0;i<2;i++){
        float f=v->uv[i];uint8_t *p=b+l.uv+2*i;uint16_t q;
        switch(d->uv) {
            case MPUVUnit: if(!unit(f))return false;wr16(p,(uint16_t)round((double)f*65535));break;
            case MPUVRepeat: if(!local(f,d->tile[i]*MPTiledUVScale,MPTiledUVScale,&q))return false;wr16(p,q);break;
            case MPUVWide: if(!wideUV(f))return false;wf(b+l.uv+4*i,f);break;
        }
    }
    uint8_t *p=b+l.payload;
    switch(d->payload) {
        case MPRGBA: for(unsigned i=0;i<4;i++){if(!unit(v->rgba[i]))return false;p[i]=(uint8_t)round((double)v->rgba[i]*255);}break;
        case MPAO: if(!unit(v->rgba[0])||v->rgba[0]!=v->rgba[1]||v->rgba[0]!=v->rgba[2]||v->rgba[3]!=1)return false;
            *p=(uint8_t)round((double)v->rgba[0]*255);break;
        case MPMetadataU32: wr(p,v->metadata);break;
    }
    memcpy(bytes,b,n);return true;
}
bool MPDecodeVertex(const MPDescriptor *d,const void *bytes,size_t n,MPVertex *v) {
    MPLayout l;if(!bytes||!v||!MPDescribe(d,&l)||n!=l.stride)return false;
    const uint8_t *b=bytes;MPVertex r={0};
    for(unsigned i=0;i<3;i++)r.position[i]=(float)(d->origin[i]+rd16(b+2*i))/MPPositionScale;
    unsigned end=6;
    if(d->lit){
        float len=0;
        for(unsigned i=0;i<3;i++){int q=signedByte(b[l.normal+i]);if(q==-128)return false;r.normal[i]=(float)q/127;len+=r.normal[i]*r.normal[i];}
        // A genuine quantized unit normal can drift, but zero or arbitrary
        // direction magnitudes do not describe an encoded vertex.
        if(fabsf(len-1)>0.025f)return false;
        end=9;
    }
    for(unsigned i=end;i<l.uv;i++)if(b[i])return false;
    for(unsigned i=0;i<2;i++){
        uint16_t q=rd16(b+l.uv+2*i);
        switch(d->uv){
            case MPUVUnit: r.uv[i]=(float)q/65535;break;
            case MPUVRepeat: r.uv[i]=(float)(d->tile[i]*MPTiledUVScale+q)/MPTiledUVScale;break;
            case MPUVWide: r.uv[i]=rf(b+l.uv+4*i);if(!wideUV(r.uv[i]))return false;break;
        }
    }
    end=l.uv+(d->uv==MPUVWide?8:4);for(unsigned i=end;i<l.payload;i++)if(b[i])return false;
    const uint8_t *p=b+l.payload;
    switch(d->payload) {
        case MPRGBA: for(unsigned i=0;i<4;i++)r.rgba[i]=(float)p[i]/255;break;
        case MPAO: if(p[1]||p[2]||p[3])return false;r.rgba[0]=r.rgba[1]=r.rgba[2]=(float)p[0]/255;r.rgba[3]=1;break;
        case MPMetadataU32:r.metadata=rd(p);break;
    }
    for(unsigned i=l.payload+4;i<l.stride;i++)if(b[i])return false;
    *v=r;return true;
}
bool MPValidateVertices(const MPDescriptor *d,const void *bytes,size_t n,uint32_t count,uint32_t maxVertices) {
    MPLayout l;if(!bytes||!MPDescribe(d,&l)||!count||count>maxVertices||(uint64_t)count*l.stride!=n)return false;
    MPVertex scratch;const uint8_t *p=bytes;
    for(uint32_t i=0;i<count;i++,p+=l.stride)if(!MPDecodeVertex(d,p,l.stride,&scratch))return false;
    return true;
}
