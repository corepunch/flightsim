#import "../metal/CityMetal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static void Check(BOOL ok, NSString *message) {
    if (!ok) [NSException raise:@"MetalVertexReview" format:@"%@", message];
}

static RCPackChannel Channel(const void *base, NSUInteger stride, NSUInteger width, NSUInteger count, BOOL floating) {
    return (RCPackChannel){base,stride,width,count,floating};
}

static void CheckCase(NSString *name, NSUInteger count, NSMutableData *colorData, RCPackChannel color,
                      BOOL wideUV, BOOL shouldIndex, NSUInteger colorWidth, NSUInteger expectedUnique) {
    Check(colorData.bytes==color.base && colorData.length>=count*color.stride,@"Invalid color fixture");
    NSMutableData *positions=[NSMutableData dataWithLength:count*3*sizeof(float)];
    NSMutableData *normals=[NSMutableData dataWithLength:count*3*sizeof(int8_t)];
    NSMutableData *uvs=[NSMutableData dataWithLength:count*2*sizeof(float)];
    float *p=positions.mutableBytes,*uv=uvs.mutableBytes;
    int8_t *normal=normals.mutableBytes;
    for (NSUInteger i=0;i<count;i++) {
        p[i*3]=(float)(i%31)*.25f; p[i*3+1]=(float)(i%7)*.5f; p[i*3+2]=(float)(i%13)*.125f;
        normal[i*3]=0; normal[i*3+1]=127; normal[i*3+2]=-64;
        uv[i*2]=(float)(i%5)*.25f; uv[i*2+1]=(float)(i%3)*.125f;
    }
    if (wideUV && count>1) uv[(count-1)*2]=80.25f;
    RCPackChannel position=Channel(positions.bytes,12,4,3,YES);
    RCPackChannel n=Channel(normals.bytes,3,1,3,NO);
    RCPackChannel texcoord=Channel(uvs.bytes,8,4,2,YES);
    RCPMeshHeader header=RCVertexLayout(position,n,texcoord,color,(uint32_t)count,(simd_float3){0},(simd_float3){0});
    Check(!!(header.flags&RCPWideUV)==wideUV,[name stringByAppendingString:@" wide-UV layout mismatch"]);
    RCPMeshHeader inlineHeader=header;
    NSMutableData *inlineRows=[NSMutableData dataWithLength:count*inlineHeader.stride];
    RCWriteVertices(inlineRows.mutableBytes,&inlineHeader,position,n,texcoord,color,NULL);

    RCVertexPalette palette=RCIndexColors(&header,color);
    if (!shouldIndex) {
        Check(palette.codes==NULL && palette.colors==NULL && palette.bytes==0,
              [name stringByAppendingString:@" unexpectedly indexed colors"]);
        Check(header.flags==inlineHeader.flags && header.stride==inlineHeader.stride,
              [name stringByAppendingString:@" changed layout after index refusal"]);
        NSMutableData *rows=[NSMutableData dataWithLength:count*header.stride];
        RCWriteVertices(rows.mutableBytes,&header,position,n,texcoord,color,NULL);
        Check([rows isEqualToData:inlineRows],[name stringByAppendingString:@" changed scalar/gray inline bytes"]);
        return;
    }

    Check(palette.codes && palette.colors && colorWidth && palette.bytes%colorWidth==0,
          [name stringByAppendingString:@" did not return a valid palette"]);
    Check((header.flags&RCPIndexedColor) && header.stride==(wideUV?20:16),
          [name stringByAppendingString:@" indexed stride or flag mismatch"]);
    Check(count*header.stride+palette.bytes<inlineRows.length,@"Indexed layout must reduce allocated bytes");
    NSUInteger unique=palette.bytes/colorWidth;
    Check(unique==expectedUnique,[name stringByAppendingString:@" palette unique-count mismatch"]);
    NSMutableData *rows=[NSMutableData dataWithLength:count*header.stride];
    RCWriteVertices(rows.mutableBytes,&header,position,n,texcoord,color,palette.codes);
    const uint8_t *before=inlineRows.bytes,*after=rows.bytes;
    NSUInteger codeOffset=wideUV?10:14,uvOffset=wideUV?12:10;
    for (NSUInteger i=0;i<count;i++) {
        const uint8_t *a=before+i*inlineHeader.stride,*b=after+i*header.stride;
        Check(!memcmp(a,b,10),[name stringByAppendingString:@" changed position/normal/scalar bytes"]);
        Check(!memcmp(a+uvOffset,b+uvOffset,wideUV?8:4),
              [name stringByAppendingString:@" changed UV bytes"]);
        uint16_t code=UINT16_MAX; memcpy(&code,b+codeOffset,sizeof(code));
        Check(code==palette.codes[i] && code<unique,[name stringByAppendingString:@" wrote an invalid color code"]);
        const uint8_t *originalColor=a+inlineHeader.stride-colorWidth;
        const uint8_t *restoredColor=palette.colors+(NSUInteger)code*colorWidth;
        Check(!memcmp(originalColor,restoredColor,colorWidth),
              [name stringByAppendingString:@" failed exact encoded-color reconstruction"]);
    }
    free(palette.codes);
}

static NSMutableData *FloatColors(NSUInteger count, NSUInteger unique) {
    NSMutableData *data=[NSMutableData dataWithLength:count*4*sizeof(float)];
    float *values=data.mutableBytes;
    for (NSUInteger i=0;i<count;i++) {
        NSUInteger k=i%unique;
        values[i*4]=2.f+(float)k*.0137f;
        values[i*4+1]=4.123f;
        values[i*4+2]=-1.375f;
        values[i*4+3]=.3125f;
    }
    return data;
}

static void CheckRanges(void) {
    // All masks, including empty, full, alternating and a short last range.
    uint64_t results[RCRangeBits];
    for (unsigned width=2;width<=4;width+=2) {
        RCPPart part={7,32,RCRangeBits*RCRangeIndices-3,width,1};
        for (unsigned bits=0;bits<=UINT16_MAX;bits++) {
            for (unsigned i=0;i<RCRangeBits;i++) results[i]=bits&(1u<<i);
            const uint64_t *cursor=results;
            uint16_t mask=RCVisibleRanges(part,&cursor);
            Check(cursor==results+RCRangeBits && mask==bits,@"Inconsistent range query slots");
            for (unsigned i=0;i<RCRangeBits;) {
                if (!results[i]) { i++; continue; }
                unsigned start=i;
                while (i<RCRangeBits && results[i]) i++;
                Check(mask!=0,@"Missing visible range");
                RCPPart span=RCNextRun(part,&mask);
                Check(span.material==part.material && span.width==width && span.noShadow &&
                      span.offset==part.offset+start*RCRangeIndices*width &&
                      span.count==MIN(i*RCRangeIndices,part.count)-start*RCRangeIndices,
                      @"Changed index order, extent or material");
            }
            Check(!mask,@"Unexpected visible range");
        }
    }
    const uint64_t *cursor=results;
    RCPPart edge={.count=2*RCRangeIndices-3};
    Check(RCVisibleRanges(edge,&cursor)==UINT16_MAX && cursor==results,@"Queried a small draw");
    edge.count+=3;
    Check(RCRangeCount(edge)==2,@"Missed the first eligible draw");
    edge.count=RCRangeBits*RCRangeIndices+3;
    Check(RCVisibleRanges(edge,&cursor)==UINT16_MAX && cursor==results,@"Truncated a large draw");
    cursor=NULL;
    edge.count=2*RCRangeIndices;
    Check(RCVisibleRanges(edge,&cursor)==UINT16_MAX && !cursor,@"Missing visibility must keep all triangles");
}

static void CheckPlanPalettes(void) {
    RCPMaterial materials[3]={{.flags=RCPWritesDepth},{.flags=RCPDisplaced},{.flags=RCPBlend}};
    uint32_t ids[]={0,UINT32_MAX,2};
    Check(RCPlanPaletteCanDefer([NSData dataWithBytes:ids length:sizeof(ids)],materials,3),@"A separate model must not disable plan deferral");
    ids[2]=1;
    Check(!RCPlanPaletteCanDefer([NSData dataWithBytes:ids length:sizeof(ids)],materials,3),@"A displaced plan part needs full generation");
    ids[2]=3;
    Check(!RCPlanPaletteCanDefer([NSData dataWithBytes:ids length:sizeof(ids)],materials,3),@"Out-of-range material ID");
    Check(!RCPlanPaletteCanDefer([NSData dataWithBytes:ids length:3],materials,3),@"Partial plan slot");
}

int main(void) {@autoreleasepool {
    CheckPlanPalettes();
    CheckRanges();
    NSMutableData *wideFloat=FloatColors(8,2);
    CheckCase(@"wide float",8,wideFloat,Channel(wideFloat.bytes,16,4,4,YES),YES,YES,16,2);

    NSUInteger halfCount=8;
    NSMutableData *half=[NSMutableData dataWithLength:halfCount*4*sizeof(__fp16)];
    __fp16 halfValue[4]={2.f,3.f,4.f,5.f};
    for (NSUInteger i=0;i<halfCount;i++) memcpy((uint8_t *)half.mutableBytes+i*8,halfValue,8);
    CheckCase(@"half",halfCount,half,Channel(half.bytes,8,2,4,YES),NO,YES,8,1);

    NSUInteger byteCount=8;
    NSMutableData *rgba=[NSMutableData dataWithLength:byteCount*4];
    const uint8_t byteValues[2][4]={{128,64,32,255},{201,101,81,127}};
    for (NSUInteger i=0;i<byteCount;i++) memcpy((uint8_t *)rgba.mutableBytes+i*4,byteValues[i%2],4);
    CheckCase(@"rgba8",byteCount,rgba,Channel(rgba.bytes,4,1,4,NO),NO,YES,4,2);

    const NSUInteger manyCount=600,manyUnique=300;
    NSMutableData *many=FloatColors(manyCount,manyUnique);
    CheckCase(@"more than 256 unique repeated",manyCount,many,Channel(many.bytes,16,4,4,YES),NO,YES,16,manyUnique);

    NSMutableData *poor=FloatColors(manyCount,manyCount);
    CheckCase(@"poor compression refusal",manyCount,poor,Channel(poor.bytes,16,4,4,YES),NO,NO,16,0);

    NSMutableData *scalar=[NSMutableData dataWithLength:4*sizeof(float)];
    float scalarValues[4]={.25f,.5f,.75f,1.f}; memcpy(scalar.mutableBytes,scalarValues,sizeof(scalarValues));
    CheckCase(@"scalar",4,scalar,Channel(scalar.bytes,4,4,1,YES),NO,NO,0,0);

    NSMutableData *gray=[NSMutableData dataWithLength:4*4];
    const uint8_t grayValues[4][4]={{81,81,81,255},{144,144,144,255},{81,81,81,255},{144,144,144,255}};
    memcpy(gray.mutableBytes,grayValues,sizeof(grayValues));
    CheckCase(@"gray",4,gray,Channel(gray.bytes,4,1,4,NO),NO,NO,0,0);
    puts("PASS all 16-bit visibility masks and 16/32-bit index ranges.");
    puts("PASS RCIndexColors and RCWriteVertices exact wide/narrow, float/half/RGBA8, 300-color, refusal, scalar and gray cases.");
    return 0;
}}
