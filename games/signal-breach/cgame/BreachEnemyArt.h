#pragma once
#import "BreachActors.h"

// Mission-scoped cache: one immutable mesh/material and bind pose per active
// role. Every actor owns independent joints, contacts and reaction clocks.
@interface BreachEnemyArt : NSObject
- (BOOL)prepareRole:(NSString *)role;
// Single-cell convenience fails closed for multi-cell roles. The rules must have
// admitted the full square footprint before creating its larger presentation.
- (id<BreachActorView>)actorForRole:(NSString *)role;
- (id<BreachActorView>)actorForRole:(NSString *)role footprintSide:(NSUInteger)side;
@end
