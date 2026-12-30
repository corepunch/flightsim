#include "../Locomotion.h"
#include <math.h>
#include <string.h>

// MARK: - Compact stream validation

typedef struct { const uint8_t *next, *end; } Reader;

static bool Take(Reader *r, size_t count, const uint8_t **out) {
    if (count > (size_t)(r->end-r->next)) return false;
    *out=r->next;
    r->next+=count;
    return true;
}

static uint16_t U16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1]<<8);
}

static float F32(const uint8_t *p) {
    uint32_t bits=(uint32_t)p[0] | ((uint32_t)p[1]<<8) |
                  ((uint32_t)p[2]<<16) | ((uint32_t)p[3]<<24);
    float result;
    memcpy(&result,&bits,sizeof(result));
    return result;
}

static bool Name(Reader *r, const uint8_t **name, uint8_t *length) {
    const uint8_t *p;
    if (!Take(r,1,&p) || !*p || *p>=128) return false;
    *length=*p;
    if (!Take(r,*length,name)) return false;
    for (unsigned i=0; i<*length; ++i)
        if ((*name)[i]<32 || (*name)[i]>126) return false;
    return true;
}

int LocomotionClipChannel(const LocomotionClip *clip, const char *joint) {
    if (!clip || !clip->names || !joint) return -1;
    size_t length=strlen(joint);
    const uint8_t *p=clip->names;
    for (unsigned i=0; i<clip->joints; ++i) {
        unsigned n=*p++;
        if (n==length && !memcmp(p,joint,n)) return p[n];
        p+=n+1;
    }
    return -1;
}

const LocomotionClip *LocomotionClipFind(const LocomotionClipBank *bank, const char *name) {
    if (!bank || !name) return NULL;
    size_t length=strlen(name);
    for (unsigned i=0; i<bank->count; ++i) {
        const LocomotionClip *clip=&bank->clips[i];
        if (clip->nameLength==length && !memcmp(clip->name,name,length)) return clip;
    }
    return NULL;
}

bool LocomotionClipBankRead(LocomotionClipBank *bank, const void *bytes, size_t length) {
    if (!bank || !bytes || length<5 || length>64*1024*1024) return false;
    Reader r={(const uint8_t *)bytes,(const uint8_t *)bytes+length};
    const uint8_t *p, *name;
    uint8_t count, width;
    if (!Take(&r,5,&p) || memcmp(p,"LCP2",4) ||
        !(count=p[4]) || count>LocomotionClipMaximum) return false;
    LocomotionClipBank result={.count=count};
    for (unsigned i=0; i<count; ++i) {
        LocomotionClip *clip=&result.clips[i];
        if (!Name(&r,&name,&width)) return false;
        clip->name=name;
        clip->nameLength=width;
        for (unsigned j=0; j<i; ++j)
            if (result.clips[j].nameLength==width && !memcmp(result.clips[j].name,name,width)) return false;
        if (!Take(&r,5,&p)) return false;
        clip->ticks=U16(p);
        clip->repeats=p[2];
        clip->joints=p[3];
        clip->channels=p[4];
        if (!clip->ticks || clip->ticks>3600 || !clip->repeats || clip->repeats>8 ||
            !clip->joints || clip->joints>LocomotionClipJoints ||
            !clip->channels || clip->channels>clip->joints) return false;
        clip->names=r.next;
        for (unsigned j=0; j<clip->joints; ++j) {
            if (!Name(&r,&name,&width) || !Take(&r,1,&p) || *p>=clip->channels) return false;
            // The named map can share channels, but names must be distinct.
            const uint8_t *q=clip->names;
            for (unsigned k=0; k<j; ++k) {
                unsigned n=*q++;
                if (n==width && !memcmp(q,name,n)) return false;
                q+=n+1;
            }
        }
        if (LocomotionClipChannel(clip,"Hips")<0 || !Take(&r,12,&p)) return false;
        clip->limits=(LocomotionPlantLimits){F32(p),F32(p+4),F32(p+8)};
        if (!(clip->limits.ankleHeight>0 && clip->limits.toeHeight>0 && clip->limits.speed>0) ||
            !isfinite(clip->limits.ankleHeight+clip->limits.toeHeight+clip->limits.speed)) return false;
        clip->stride=20+8*clip->channels+16;
        if (!Take(&r,(size_t)(clip->ticks+1)*clip->stride,&clip->frames)) return false;
        for (unsigned f=0; f<=clip->ticks; ++f) {
            p=clip->frames+(size_t)f*clip->stride;
            for (unsigned j=0; j<5; ++j)
                if (!isfinite(F32(p+4*j)) || fabsf(F32(p+4*j))>100) return false;
            p+=20;
            for (unsigned j=0; j<clip->channels; ++j,p+=8) {
                double norm=0;
                for (unsigned k=0; k<4; ++k) {
                    int16_t v=(int16_t)U16(p+2*k);
                    norm+=(double)v*v;
                }
                if (fabs(norm/(32767.*32767.)-1)>.0001) return false;
            }
        }
    }
    if (r.next!=r.end) return false;
    *bank=result;
    return true;
}

bool LocomotionClipFrame(const LocomotionClip *clip, uint16_t tick, float root[5],
                         simd_quatf *rotations, uint8_t capacity,
                         LocomotionPlantMarker markers[2][2]) {
    if (!clip || !clip->frames || !root || !rotations || !markers ||
        tick>clip->ticks || capacity<clip->channels) return false;
    const uint8_t *p=clip->frames+(size_t)tick*clip->stride;
    for (unsigned j=0; j<5; ++j) root[j]=F32(p+4*j);
    p+=20;
    for (unsigned j=0; j<clip->channels; ++j,p+=8) {
        simd_float4 q;
        for (unsigned k=0; k<4; ++k) q[k]=(int16_t)U16(p+2*k)/32767.f;
        rotations[j]=simd_normalize(simd_quaternion(q));
    }
    for (unsigned i=0; i<2; ++i) for (unsigned j=0; j<2; ++j,p+=4)
        markers[i][j]=(LocomotionPlantMarker){(int16_t)U16(p)/8192.f,U16(p+2)/1024.f};
    return true;
}
