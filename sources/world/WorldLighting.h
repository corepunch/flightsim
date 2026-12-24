#pragma once
#import <Foundation/Foundation.h>
#import <simd/simd.h>

// Optional world-asset capability. Samples are in the same native metres and
// axes as collision, linear normalized irradiance, and direction TO the light.
// A false result means no valid authored probe; it does not mean black light.
typedef struct { simd_float3 ambient, directed, direction; } WorldLightSample;
@protocol WorldIlluminationV1 <NSObject>
- (BOOL)sampleLightAt:(simd_float3)point result:(WorldLightSample *)result;
@end
