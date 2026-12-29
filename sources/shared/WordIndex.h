#ifndef ENGINE_WORD_INDEX_H
#define ENGINE_WORD_INDEX_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
// Short-lived exact lookup for fixed-width word tuples. The first hash
// is only a probe accelerator: equality always compares the complete key.
// Insertion order decides the stored vertex index, never hash-table order.
// No individual key or value is allocated. The caller sets value once
// for a newly inserted key; the returned slot expires on the next insertion.
typedef struct { uint32_t *slots;size_t count,capacity;uint8_t keyWords;} WordIndex;
typedef union {uint32_t u;int32_t i;} WordIndexValue;
static inline void WordIndexRelease(WordIndex *m){free(m->slots);m->slots=NULL;m->capacity=m->count=0;}
static inline uint32_t WordIndexHash(const void *key,unsigned words){
    const uint8_t *b=(const uint8_t*)key;uint32_t h=0x9e3779b9u;
    for(unsigned i=0;i<words;i++){uint32_t w;memcpy(&w,b+4*i,4);h=(h^(w+0x9e3779b9u+(h<<6)+(h>>2)))*0x85ebca6bu;}
    h^=h>>16;return h?h:1;
}
static inline uint32_t *WordIndexProbe(uint32_t *slots,size_t cap,size_t stride,uint32_t h,const void *key){
    size_t i=h&(cap-1);
    for(;;i=(i+1)&(cap-1)){
        uint32_t *p=slots+i*stride;
        if(!p[0]||(p[0]==h&&!memcmp(p+2,key,(stride-2)*4)))return p;
    }
}
// Query without allocating or inserting a missing key. A stored zero is a hit.
static inline const uint32_t *WordIndexFind(const WordIndex *m,const void *key){
    if(!m || !m->capacity || !key)return NULL;
    uint32_t *p=WordIndexProbe(m->slots,m->capacity,(size_t)m->keyWords+2,WordIndexHash(key,m->keyWords),key);
    return p[0]?p+1:NULL;
}
static inline bool WordIndexResize(WordIndex*m){
    size_t stride=(size_t)m->keyWords+2,cap=m->capacity?m->capacity*2:32;
    if(cap<m->capacity || cap>SIZE_MAX/(sizeof(uint32_t)*stride))return false;
    uint32_t *b=(uint32_t*)calloc(cap*stride,sizeof(uint32_t));if(!b)return false;
    for(size_t i=0;i<m->capacity;i++){
        uint32_t *p=m->slots+i*stride;if(!*p)continue;
        memcpy(WordIndexProbe(b,cap,stride,*p,p+2),p,stride*4);
    }
    free(m->slots);m->slots=b;m->capacity=cap;return true;
}
static inline uint32_t *WordIndexSlot(WordIndex*m,const void *key,bool *existing){
    if(!m||!m->keyWords||!key||!existing)return NULL;
    if(!m->capacity&&!WordIndexResize(m))return NULL;
    size_t stride=(size_t)m->keyWords+2;uint32_t h=WordIndexHash(key,m->keyWords);
    uint32_t *p=WordIndexProbe(m->slots,m->capacity,stride,h,key);
    if(p[0]){*existing=true;return p+1;}
    if(m->count>=m->capacity-(m->capacity>>2)){
        if(!WordIndexResize(m))return NULL;
        p=WordIndexProbe(m->slots,m->capacity,stride,h,key);
    }
    p[0]=h;memcpy(p+2,key,m->keyWords*4);m->count++;*existing=false;return p+1;
}
#endif
