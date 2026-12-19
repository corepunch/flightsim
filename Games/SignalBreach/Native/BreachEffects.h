#pragma once
#import <SceneKit/SceneKit.h>
#import "../Game/BreachRules.h"

@class Effects;
@class BreachCollision;

#import "BreachEffectLight.h"

// Arena-scale shot sprites, impacts, and robot explosions with mechanical debris.
@interface BreachEffects : NSObject
@property(nonatomic) BOOL worldLighting;
- (NSUInteger)readLightsForGame:(const BreachGame *)game near:(simd_float3)focus
                            out:(BreachEffectLight *)lights;
- (instancetype)initWithParent:(SCNNode *)parent effects:(Effects *)effects collision:(BreachCollision *)collision;
- (void)reset;
- (void)fire:(const BreachEvent *)shot fromMuzzle:(simd_float3)muzzle;
- (void)enemyFlashAt:(simd_float3)point direction:(simd_float3)direction;
- (void)impactAt:(simd_float3)point weapon:(BreachWeapon)weapon;
- (void)enemyImpactAt:(simd_float3)point;
- (void)burstAt:(simd_float3)point enemy:(BreachEnemyKind)kind;
- (SCNNode *)makeEnemyPulse;
- (void)poseEnemyPulse:(SCNNode *)node position:(simd_float3)point
               velocity:(simd_float3)velocity camera:(simd_float3)camera;
- (void)advance:(float)dt camera:(simd_float3)camera;
@end
