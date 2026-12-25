#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>
// One intentionally small KTX1 profile. Bound the exact contents before handing
// the immutable, mapped file to MetalKit; reject unknown transfer functions.
typedef enum {RenderColorSurface=0,RenderColorCalibratedPlate=1} RenderColorRole;
typedef struct { uint32_t width,height,mips; RenderColorRole role; size_t blocks; char source[65],equivalentPixels[65]; } RenderColorKTX;
static inline uint32_t RCKU32(const uint8_t *p) {
    return p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static inline int RCKV(const uint8_t *p,size_t n,const char *k,const char *v) {
    size_t a=strlen(k)+1,b=strlen(v)+1;
    return n==a+b && !memcmp(p,k,a) && !memcmp(p+a,v,b);
}
static inline int RenderReadColorKTX(const void *buf,size_t n,RenderColorKTX *out) {
    static const uint8_t magic[]={0xab,'K','T','X',' ','1','1',0xbb,13,10,26,10};
    if (!buf || !out || n<64) return 0;
    const uint8_t *p=buf;
    if (memcmp(p,magic,12) || RCKU32(p+12)!=0x04030201 || RCKU32(p+16) ||
        RCKU32(p+20)!=1 || RCKU32(p+24) || RCKU32(p+28)!=0x93d0 || RCKU32(p+32)!=0x1908 ||
        RCKU32(p+44)||RCKU32(p+48)||RCKU32(p+52)!=1) return 0;
    RenderColorKTX r={.width=RCKU32(p+36),.height=RCKU32(p+40),.mips=RCKU32(p+56)};
    if (!r.width || !r.height || r.width>512 || r.height>512) return 0;
    unsigned required=0; for (unsigned m=r.width>r.height?r.width:r.height;m;m>>=1) required++;
    if (r.mips!=required) return 0;
    size_t kbytes=RCKU32(p+60),off=64;
    if (kbytes>n-off || kbytes>4096) return 0;
    size_t end=off+kbytes; unsigned flags=0;
    while (off<end) {
        if(end-off<4) return 0;
        size_t z=RCKU32(p+off);off+=4;
        if(!z || z>end-off || ((z+3)&~(size_t)3)>end-off) return 0;
        unsigned bit=0;
        if(RCKV(p+off,z,"KTXorientation","S=r,T=d")) bit=1;
        if(RCKV(p+off,z,"CorePunch.recipe","opaque-srgb-astc4x4-v1")) bit=2;
        if(RCKV(p+off,z,"CorePunch.recipe","calibrated-plate-nobackdrop-astc4x4-v1")){bit=2;r.role=RenderColorCalibratedPlate;}
        const char *key="CorePunch.source";size_t keylen=strlen(key)+1;unsigned keybit=4;
        const char *proof="CorePunch.equivalentPixels";
        if(z==strlen(proof)+1+65 && !memcmp(p+off,proof,strlen(proof)+1)){key=proof;keylen=strlen(key)+1;keybit=8;}
        if(z==keylen+65 && !memcmp(p+off,key,keylen)){
            const uint8_t *s=p+off+keylen;
            for(unsigned i=0;i<64;i++)
                if(!((s[i]>='a'&&s[i]<='f')||(s[i]>='0'&&s[i]<='9'))) return 0;
            if(s[64]) return 0;
            memcpy(keybit==4?r.source:r.equivalentPixels,s,65);bit=keybit;
        }
        if(!bit || (flags&bit)) return 0;
        flags|=bit;off+=(z+3)&~(size_t)3;
    }
    if(flags!=(r.role==RenderColorCalibratedPlate?15U:7U)) return 0;
    uint32_t w=r.width,h=r.height;
    for (unsigned l=0;l<required;l++){
        size_t bytes=((w+3)/4)*((h+3)/4)*16;
        if(n-off<4 || RCKU32(p+off)!=bytes) return 0;
        off+=4;
        if(n-off<bytes) return 0;
        off+=bytes;r.blocks+=bytes;
        w=w>1?w>>1:1; h=h>1?h>>1:1;
    }
    if(off!=n) return 0;
    *out=r;return 1;
}

