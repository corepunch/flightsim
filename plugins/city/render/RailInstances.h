#pragma once
#ifdef __METAL_VERSION__
typedef float4 RailVector;
typedef ushort4 RailGrid;
#else
#import <Metal/Metal.h>
#import <simd/simd.h>
typedef simd_float4 RailVector;
typedef simd_ushort4 RailGrid;
#endif

typedef struct {
    RailVector center, x, y, z;  // axis.w spans metres
    RailVector across;           // XZ at either end of the mitred strip
    RailGrid grid;               // divisions X/Y/Z, deformation or UV rule
    unsigned first, count;       // survey order, including optional caps
} RailInstance;
enum { RailStraight, RailCurve, RailTileUV, RailWallUV };

// Open strips have two vertical sides and two horizontal faces. Use
// their grid coordinates directly. Projecting a world position back onto
// a narrow girder loses precision, especially far from the map origin.
static inline float RailCurveWeight(bool vertical, bool reverse, unsigned col, unsigned row,
                                    unsigned columns, unsigned rows) {
    if(vertical)return (float)row/rows;
    return (float)(reverse ? columns-col : col)/columns;
}
static inline float RailCurveOffset(bool vertical, bool reverse, float b, float width) {
    if(vertical)return (reverse ? -.5f : .5f)*width;
    return b-.5f*width;
}

#ifndef __METAL_VERSION__
_Static_assert(sizeof(RailInstance)==96,"Rail instance ABI");
id<MTLLibrary> LCRailInstanceLibrary(id<MTLDevice> device);

#import "CityRender.h"
typedef struct {
    simd_float3 center,size,startAcross,endAcross;
    simd_float3x3 axes;
    simd_int3 divisions;
    LCRailFinish slot;
    BOOL capped,mitred;
} RailMember;

BOOL LCRailDrawCovers(id<MTLTexture> target,NSData *covers,simd_float2 origin);

@interface LCRailInstances : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
// Publish the entire set only once all GPU writes are complete.
- (NSArray<NSData *> *)surfaces:(NSArray<NSData *> *)sections;
@end
#endif
