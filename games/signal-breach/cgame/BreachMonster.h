#pragma once
#import "BreachActors.h"

// Common world placement for native enemy rigs.
@interface BreachMonster : NSObject <BreachActorView>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) SCNNode *body;
@property(nonatomic, readonly) float radius;
- (instancetype)initWithName:(NSString *)name radius:(float)radius;
- (void)attachRig:(SCNNode *)templateNode bodyNamed:(NSString *)name;
@end
