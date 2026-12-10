#pragma once
#import <SceneKit/SceneKit.h>
#import "../Game/BreachRules.h"

@class BreachCollision;

// Rigid robot fragments use the depot's static collision for their bounces.
@interface BreachDebris : NSObject
- (instancetype)initWithParent:(SCNNode *)parent collision:(BreachCollision *)collision;
- (void)burstAt:(simd_float3)point enemy:(BreachEnemyKind)kind;
- (void)advance:(float)dt;
- (void)reset;
@end
