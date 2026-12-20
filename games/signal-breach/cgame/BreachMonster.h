#pragma once
#import "BreachActors.h"

// Common world placement for native enemy rigs.
@interface BreachMonster : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) float radius;
- (instancetype)initWithName:(NSString *)name radius:(float)radius;
- (SCNNode *)attachRig:(SCNNode *)templateNode;
@end
