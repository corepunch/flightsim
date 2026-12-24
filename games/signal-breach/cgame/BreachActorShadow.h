#pragma once
#import <SceneKit/SceneKit.h>

// The carrier places the actor and its shadow on the same deck.
@interface BreachActorShadow : SCNNode
+ (SCNTechnique *)deckTechnique;
+ (NSDictionary *)deckTechniqueDescription;
- (instancetype)initWithActor:(SCNNode *)actor excluding:(SCNNode *)marker;
- (void)setDeckHeight:(float)height;
@end
