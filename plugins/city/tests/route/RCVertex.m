#import "Route.h"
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

void RCWriteVertices(uint8_t *rows, const RCPMeshHeader *header, RCPackChannel position,
                     RCPackChannel normal, RCPackChannel uv, RCPackChannel color) {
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
        if(header->flags&RCPByteColor) {
            for(int k=0;k<4;k++) row[stride-4+k]=(uint8_t)lrintf(255.f*RCVertexValue(color,i,k,NO));
        } else if(header->flags&(RCPFloatColor|RCPHalfColor)) {
            NSUInteger offset=(header->flags&RCPFloatColor)?stride-16:stride-8;
            for(int k=0;k<4;k++) {
                float value=RCVertexValue(color,i,k,NO);
                if(header->flags&RCPFloatColor) memcpy(row+offset+k*4,&value,sizeof(value));
                else { __fp16 half=(__fp16)value; memcpy(row+offset+k*2,&half,sizeof(half)); }
            }
        }
    }
}
