#pragma once
#import <Foundation/Foundation.h>
#import <simd/simd.h>

// Quake III content flags accepted by collision queries.
enum { BSPContentsSolid = 1, BSPContentsPlayerClip = 0x10000 };
typedef struct {
    float fraction;
    BOOL hit, startSolid;
    simd_float3 normal;
} BSPCollisionTrace;

// Static world brushes in an IBSP v46 file. Coordinates and box offsets are
// SceneKit coordinates in metres; scale is the number of BSP units per metre.
@interface BSPQuake3Collision : NSObject
- (instancetype)initWithFile:(NSData *)file scale:(float)scale;
- (BSPCollisionTrace)traceFrom:(simd_float3)start to:(simd_float3)end
                         mins:(simd_float3)mins maxs:(simd_float3)maxs contents:(uint32_t)contents;
@end
