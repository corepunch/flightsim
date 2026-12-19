#pragma once
#import <Foundation/Foundation.h>
#import "LCFacade.h"

/// Triangulated survey with optional gable peaks on its boundary edges.
typedef struct {
    uint32_t start, end, ridge;
} LCWall;

typedef struct {
    NSData *points, *walls, *roofTriangles;
    NSUInteger outlineCount;
    NSInteger front, tint;
    float height, rise, halfSpan;
    simd_float2 ridgeCenter, ridgeNormal;
} LCFootprint;

typedef struct {
    simd_float3 position, normal;
    simd_float2 uv, detailUV;
} LCSurfaceVertex;

typedef struct {
    NSMutableData *vertices, *indices;
} LCSurface;

typedef NS_ENUM(NSUInteger, LCFinish) {
    LCFront, LCSide, LCEntrance, LCFinishCount
};

typedef float (^LCGround)(simd_float2 position);
/// Append to shared material batches. The roof photo spans the full map.
void LCBuildFootprint(LCFootprint plan, float mapWidth, LCGround ground,
                      LCSurface *roofs, LCSurface walls[LCFinishCount]);
