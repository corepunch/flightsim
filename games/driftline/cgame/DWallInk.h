#import <SceneKit/SceneKit.h>
#import <simd/simd.h>

// Attach diffuse-only paint to the exact receiving BSP surfaces. Clipping also
// transports each triangle's baked irradiance coordinates and its PVS parent.
FOUNDATION_EXPORT NSUInteger DPaintWall(SCNNode *bsp, id diffuseImage, NSString *label,
                                        simd_float3 center, float yaw, simd_float2 extent);
