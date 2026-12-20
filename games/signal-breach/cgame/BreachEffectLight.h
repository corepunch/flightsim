#pragma once
#import <SceneKit/SceneKit.h>
#import <math.h>
#import <stdint.h>

typedef struct {
    simd_float3 position, color;
    float radius, energy;
} BreachEffectLight;

NS_INLINE simd_float3 BreachLightRGB(uint32_t color) {
    simd_float3 rgb={color>>16&255,color>>8&255,color&255};
    rgb/=255.f;
    return (simd_float3){powf(rgb.x,2.2f),powf(rgb.y,2.2f),powf(rgb.z,2.2f)};
}

NSString *BreachBakedSurfaceShader(BOOL grille, float lightmapRange);
extern NSString *const BreachEffectLightPositionKey;
extern NSString *const BreachEffectLightColorKey;

// MARK: - Impact particles

@interface BreachImpact : SCNNode
- (instancetype)initWithNormal:(simd_float3)normal explosion:(BOOL)explosion;
- (BOOL)advance:(float)dt;
@end
