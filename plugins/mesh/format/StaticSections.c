#include "StaticSections.h"
#include <float.h>
#include <limits.h>
#include <string.h>
#include <zlib.h>

_Static_assert(CHAR_BIT==8 && sizeof(float)==4 && FLT_RADIX==2 && FLT_MANT_DIG==24 && FLT_MAX_EXP==128, "binary32 required");
// These scalar arrays witness the ABI, never platform SIMD3 or CGFloat.
// Disk headers are decoded by offset; native struct padding is not serialized.
typedef struct { float pos[3], normal[3], uv[2]; } MSLayout1;
typedef struct { float channels[4]; } MSColor1;
_Static_assert(sizeof(uint16_t)==2 && sizeof(uint32_t)==4 && sizeof(uint64_t)==8,"fixed integer widths");
_Static_assert(offsetof(MSLayout1,pos)==MSPositionOffset && offsetof(MSLayout1,normal)==MSNormalOffset &&
               offsetof(MSLayout1,uv)==MSUVOffset && sizeof(MSLayout1)==MSVertexStride &&
               sizeof(MSColor1)==MSColorStride && sizeof(float)==MSFloatBytes, "layout 1 ABI");
static uint32_t le32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static bool take(MSSpan *c, uint64_t len, MSSpan *v) {
    if (len>c->n) return false;
    *v=(MSSpan){c->p,(size_t)len}; c->p+=v->n; c->n-=v->n; return true;
}
bool MSNextSection(MSSpan *cursor, MSSection *out) {
    MSSpan c=*cursor,h,a,b,rest;
    if (!take(&c,MSSectionBytes,&h)) return false;
    const uint32_t len=le32(h.p+8),nv=le32(h.p+12),ng=le32(h.p+16);
    if (!nv || !ng || ng>65536 || le32(h.p+20)!=0 || len<MSSectionBytes || (len&3) ||
        !take(&c,len-MSSectionBytes,&rest) || !take(&rest,(uint64_t)nv*MSVertexStride,&a) ||
        !take(&rest,(uint64_t)nv*MSColorStride,&b) || ng>rest.n/12) return false;
    *out=(MSSection){(uint64_t)le32(h.p+4)<<32 | le32(h.p),nv,ng,nv<=65536?2u:4u,a,b,rest};
    *cursor=c; return true;
}
bool MSNextGroup(MSSpan *cursor, uint32_t width, MSGroup *out) {
    MSSpan c=*cursor,h,indices,pad;
    if ((width!=2 && width!=4) || !take(&c,8,&h)) return false;
    uint32_t count=le32(h.p+4);
    if (!count || count%3 || !take(&c,(uint64_t)count*width,&indices) ||
        !take(&c,(4-(indices.n&3))&3,&pad)) return false;
    for (size_t i=0;i<pad.n;++i) if(pad.p[i]!=0) return false;
    *out=(MSGroup){le32(h.p),count,indices}; *cursor=c; return true;
}
bool MSValidate(const void *bytes, size_t length, const uint8_t source[32], MSBudget b, MSFile *out) {
    if (!out) return false;
    *out=(MSFile){0};
    const uint32_t host=1;
    const uint8_t *p=bytes;
    if (!p || ((uintptr_t)p & 3) || !source || !b.materialSlots || length<MSHeaderBytes || length>b.fileBytes ||
        *(const uint8_t*)&host!=1 || memcmp(p,"FSS1",4) || le32(p+4)!=0x01020304 ||
        le32(p+8)!=length || memcmp(p+16,source,32) || le32(p+52)!=1 || le32(p+56) || le32(p+60)) return false;
    MSSpan body={p+MSHeaderBytes,length-MSHeaderBytes}, c=body;
    const uint32_t count=le32(p+12);
    if (!count || count>b.sections || count>body.n/MSSectionBytes || crc32(0,body.p,(uInt)body.n)!=le32(p+48)) return false;
    uint64_t last=0; uint32_t vertices=0,triangles=0;
    for (uint32_t i=0;i<count;++i) {
        MSSection s;
        if (!MSNextSection(&c,&s) || (i && s.key<=last) || s.groups>b.materialSlots || s.groups>b.groupsPerSection ||
            s.vertices>b.verticesPerSection || s.vertices>b.totalVertices-vertices) return false;
        vertices+=s.vertices;
        last=s.key;
        // Finite binary32 values, without clamping the authored UV/colour range.
        MSSpan spans[]={s.attributes,s.colors};
        for(size_t j=0;j<2;++j) for(size_t k=0;k<spans[j].n;k+=4)
            if ((le32(spans[j].p+k)&0x7f800000u)==0x7f800000u) return false;
        uint32_t prevSlot=0; bool needsWide=false; MSSpan e=s.elements;
        for(uint32_t j=0;j<s.groups;++j) {
            MSGroup g;
            if(!MSNextGroup(&e,s.width,&g) || g.slot>=b.materialSlots || (j && g.slot<=prevSlot) ||
               g.count>b.indicesPerGroup || g.count/3>b.totalTriangles-triangles) return false;
            triangles+=g.count/3;
            prevSlot=g.slot;
            for(size_t k=0;k<g.indices.n;k+=s.width) {
                const uint8_t *v=g.indices.p+k;
                uint32_t index=s.width==2 ? (uint32_t)v[0] | (uint32_t)v[1]<<8 : le32(v);
                if(index>=s.vertices) return false;
                needsWide |= index>UINT16_MAX;
            }
        }
        if(e.n || (s.width==4 && !needsWide)) return false;
    }
    if(c.n) return false;
    *out=(MSFile){body,count}; return true;
}
