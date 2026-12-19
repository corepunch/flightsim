#pragma once
#import <SceneKit/SceneKit.h>
#import <math.h>
#import <stdint.h>

enum { BreachEffectLightLimit = 6, BreachEffectBlastLimit = 2 };

typedef struct {
    simd_float3 position, color;
    float radius, energy;
} BreachEffectLight;

NS_INLINE simd_float3 BreachLightRGB(uint32_t color) {
    simd_float3 rgb={color>>16&255,color>>8&255,color&255};
    rgb/=255.f;
    return (simd_float3){powf(rgb.x,2.2f),powf(rgb.y,2.2f),powf(rgb.z,2.2f)};
}

// Positive score only for sources whose spheres can touch the visible deck.
NS_INLINE float BreachLightRelevance(BreachEffectLight light, simd_float3 focus) {
    const float r=light.radius+14.f, d=simd_distance_squared(light.position,focus);
    return light.energy>0 && light.radius>0 && d<r*r ? light.energy/(1+d/(light.radius*light.radius+2)) : 0;
}

NSString *BreachBakedSurfaceShader(BOOL grille);
NSString *BreachEffectLightPositionKey(NSUInteger slot);
NSString *BreachEffectLightColorKey(NSUInteger slot);
