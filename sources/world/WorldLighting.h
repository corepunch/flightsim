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

// Optional cooked direct irradiance separated from the total baked atlas.
// The fixture and samples are immutable map-local data, not a dynamic light
// added to the total baked lighting. A renderer without this feature returns
// NO; no scene-wide or actor-following substitute is implied.
@class SCNNode, SCNMaterialProperty;
typedef struct {
    simd_float3 origin, target;
    float coneDegrees, rangeMetres;
} WorldDirectFixture;
@protocol WorldBakedDirectLightingV1 <NSObject>
- (BOOL)directFixture:(WorldDirectFixture *)result;
- (NSArray<SCNNode *> *)directReceivers;
- (SCNMaterialProperty *)directIrradianceForReceiver:(SCNNode *)receiver;
@end
