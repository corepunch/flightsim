#import "CityMetal.h"
#include <math.h>
#include <string.h>

static float RCVertexValue(RCPackChannel channel, NSUInteger vertex, NSUInteger component, BOOL signedByte) {
    if (!channel.base || component >= channel.count) return component == 3 ? 1.f : 0.f;
    const uint8_t *p = channel.base + vertex * channel.stride + component * channel.width;
    if (channel.width == 4) { float value; memcpy(&value, p, sizeof(value)); return value; }
    if (channel.width == 2) { __fp16 value; memcpy(&value, p, sizeof(value)); return value; }
    return signedByte ? MAX(-1.f, ((const int8_t *)p)[0] / 127.f) : p[0] / 255.f;
}

static uint16_t RCVertexU16(float value) {
    return (uint16_t)lrintf(fminf(1.f, fmaxf(0.f, value)) * 65535.f);
}

RCPMeshHeader RCVertexLayout(RCPackChannel position, RCPackChannel normal, RCPackChannel uv,
                             RCPackChannel color, uint32_t count, simd_float3 low, simd_float3 high) {
    RCPMeshHeader header = {0};
    header.vertices = count;
    for (int axis=0; axis<3; ++axis) {
        header.low[axis] = low[axis];
        float upper=high[axis];
        for (uint32_t i=0;i<count;i++) {
            float value=RCVertexValue(position,i,axis,NO);
            if (!isfinite(value)) [NSException raise:@"RCVertex" format:@"Non-finite position"];
            header.low[axis]=fminf(header.low[axis],value);
            upper=fmaxf(upper,value);
        }
        header.extent[axis] = upper - header.low[axis];
    }
    header.uvLow[0] = header.uvLow[1] = INFINITY;
    float uvHigh[2] = {-INFINITY,-INFINITY};
    for (uint32_t i=0; i<count; ++i) for (int axis=0; axis<2; ++axis) {
        float value=RCVertexValue(uv,i,axis,NO);
        if (!isfinite(value)) [NSException raise:@"RCVertex" format:@"Non-finite UV"];
        header.uvLow[axis]=fminf(header.uvLow[axis],value);
        uvHigh[axis]=fmaxf(uvHigh[axis],value);
    }
    for (int axis=0; axis<2; ++axis) header.uvExtent[axis]=uvHigh[axis]-header.uvLow[axis];
    if (header.uvExtent[0]>64.f || header.uvExtent[1]>64.f) header.flags|=RCPWideUV;
    BOOL white=YES,gray=YES,byteColor=YES,half=YES;
    for (uint32_t i=0;color.base && i<count;i++) {
        float c[4];
        for (int k=0;k<4;k++) {
            float v=c[k]=RCVertexValue(color,i,k,NO);
            if (!isfinite(v)) [NSException raise:@"RCVertex" format:@"Non-finite color"];
            if (v!=1) white=NO;
            if (v<0 || v>1) byteColor=NO;
            if (fabsf(v)>65504 || fabsf((float)(__fp16)v-v)>.0005f) half=NO;
        }
        if (c[0]!=c[1] || c[1]!=c[2] || c[3]!=1) gray=NO;
    }
    for (uint32_t i=0;normal.base && i<count;i++) for (int axis=0;axis<3;axis++) {
        float value=RCVertexValue(normal,i,axis,YES);
        if (!isfinite(value) || fabsf(value)>1.00001f) [NSException raise:@"RCVertex" format:@"Invalid normal"];
    }
    if (white) header.flags|=RCPWhite;
    else if (byteColor && color.count==1) { /* visibility is in byte 9 */ }
    else if (byteColor && gray) header.flags|=RCPGray;
    else if (byteColor) header.flags|=RCPByteColor;
    else header.flags|=half ? RCPHalfColor : RCPFloatColor;
    NSUInteger uvOffset=(header.flags&RCPWideUV)?12:10;
    NSUInteger stride=uvOffset+((header.flags&RCPWideUV)?8:4);
    if (header.flags&RCPFloatColor) stride=((stride+3)&~(NSUInteger)3)+16;
    else if (header.flags&RCPHalfColor) stride+=8;
    else if (header.flags&RCPByteColor) stride+=4;
    header.stride=(uint8_t)stride;
    return header;
}

static unsigned ColorWidth(uint8_t flags) {
    return flags&RCPFloatColor ? 16 : flags&RCPHalfColor ? 8 : flags&RCPByteColor ? 4 : 0;
}

static void WriteColor(uint8_t *dst,uint8_t flags,RCPackChannel color,uint32_t i) {
    if ((flags&RCPFloatColor) && color.width==4 && color.count==4) {
        memcpy(dst,color.base+i*color.stride,16);
        return;
    }
    for (unsigned k=0;k<4;k++) {
        float value=RCVertexValue(color,i,k,NO);
        if (flags&RCPByteColor) dst[k]=(uint8_t)lrintf(255.f*value);
        else if (flags&RCPFloatColor) memcpy(dst+4*k,&value,4);
        else { __fp16 half=(__fp16)value; memcpy(dst+2*k,&half,2); }
    }
}

// Intern the already encoded bytes. Terrain uses all four floats for lighting,
// material codes and edge distances. Never reinterpret them as unorm colors.
// Storage is transient, shared by codes, unique colors and the lookup table.
RCVertexPalette RCIndexColors(RCPMeshHeader *h,RCPackChannel color) {
    unsigned width=ColorWidth(h->flags),stride=(h->flags&RCPWideUV) ? 20 : 16;
    uint32_t count=h->vertices;
    if (!width || count<2 || count>UINT16_MAX || h->stride<=stride) return (RCVertexPalette){0};
    unsigned limit=((h->stride-stride)*count-1)/width;
    if (!limit) return (RCVertexPalette){0};
    unsigned capacity=2;
    while (capacity<limit*2) capacity*=2;
    size_t entries=(count*2+3)&~3u;
    uint16_t *codes=calloc(1,entries+limit*width+capacity*sizeof(uint16_t));
    if (!codes) return (RCVertexPalette){0};
    uint8_t *colors=(uint8_t *)codes+entries;
    uint16_t *slots=(uint16_t *)(colors+limit*width);
    unsigned used=0;
    for (uint32_t i=0;i<count;i++) {
        uint32_t value[4]={0};
        WriteColor((uint8_t *)value,h->flags,color,i);
        uint32_t hash=value[0]*0x9e3779b1u + value[1]*0x85ebca77u +
                      value[2]*0xc2b2ae3du + value[3]*0x27d4eb2fu;
        unsigned slot=(hash^(hash>>16))&(capacity-1);
        while (slots[slot] && memcmp(colors+(slots[slot]-1)*width,value,width))
            slot=(slot+1)&(capacity-1);
        if (!slots[slot]) {
            if (used==limit) { free(codes); return (RCVertexPalette){0}; }
            memcpy(colors+used*width,value,width);
            slots[slot]=(uint16_t)++used;
        }
        codes[i]=slots[slot]-1;
    }
    h->flags|=RCPIndexedColor;
    h->stride=(uint8_t)stride;
    return (RCVertexPalette){codes,colors,used*width};
}

void RCWriteVertices(uint8_t *rows, const RCPMeshHeader *header, RCPackChannel position,
                     RCPackChannel normal, RCPackChannel uv, RCPackChannel color, const uint16_t *codes) {
    NSUInteger uvOffset=(header->flags&RCPWideUV)?12:10;
    NSUInteger stride=header->stride;
    for (uint32_t i=0;i<header->vertices;i++) {
        uint8_t *row=rows+(NSUInteger)i*stride;
        for (int axis=0;axis<3;axis++) {
            float span=header->extent[axis];
            uint16_t packed=span>0?RCVertexU16((RCVertexValue(position,i,axis,NO)-header->low[axis])/span):0;
            memcpy(row+axis*2,&packed,sizeof(packed));
        }
        for (int axis=0;axis<3;axis++) {
            float n=normal.base?RCVertexValue(normal,i,axis,YES):(axis==1?1.f:0.f);
            int8_t packed=(int8_t)lrintf(fminf(1.f,fmaxf(-1.f,n))*127.f);
            row[6+axis]=(uint8_t)packed;
        }
        float scalar=color.base?RCVertexValue(color,i,0,NO):1.f;
        row[9]=(uint8_t)lrintf(fminf(1.f,fmaxf(0.f,scalar))*255.f);
        if (header->flags&RCPWideUV)
            memcpy(row+uvOffset,(float[]){RCVertexValue(uv,i,0,NO),RCVertexValue(uv,i,1,NO)},8);
        else for(int axis=0;axis<2;axis++) {
            float extent=header->uvExtent[axis];
            uint16_t packed=extent>0?RCVertexU16((RCVertexValue(uv,i,axis,NO)-header->uvLow[axis])/extent):0;
            memcpy(row+uvOffset+axis*2,&packed,sizeof(packed));
        }
        if (header->flags&RCPIndexedColor) {
            unsigned offset=(header->flags&RCPWideUV) ? 10 : 14;
            memcpy(row+offset,codes+i,2);
        } else {
            unsigned bytes=ColorWidth(header->flags);
            if (bytes) WriteColor(row+stride-bytes,header->flags,color,i);
        }
    }
}
