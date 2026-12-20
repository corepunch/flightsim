#pragma once
#import <SceneKit/SceneKit.h>

// The carrier places the actor and its projected silhouette on the same deck.
@interface BreachActorShadow : SCNNode
- (instancetype)initWithActor:(SCNNode *)actor excluding:(SCNNode *)marker enemy:(BOOL)enemy;
- (void)setDeckHeight:(float)height;
@end
