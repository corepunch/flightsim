#pragma once
#import "BreachActors.h"

// Mission-scoped cache: one immutable mesh/material and bind pose per active
// role. Every actor owns independent joints, contacts and reaction clocks.
@interface BreachEnemyArt : NSObject
- (BOOL)prepareRole:(NSString *)role;
- (id<BreachActorView>)actorForRole:(NSString *)role;
@end
