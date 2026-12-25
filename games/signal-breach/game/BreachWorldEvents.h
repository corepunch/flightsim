#pragma once
#import <Foundation/Foundation.h>
#include "BreachTactics.h"
#include "../../../plugins/world-triggers/WorldTriggers.h"

// Owned by one tactical session. Source masks stay immutable; active masks and
// actors are independent per session. No rendering, camera or timer callbacks.
@interface BreachWorldEvents : NSObject
- (instancetype)initWithDocument:(NSDictionary *)document battlefield:(NSDictionary *)field
                             map:(BreachTacticsMap *)map;
- (void)reset;
// Property-list-compatible world component of a simulation save. Restore
// alongside the game's own unit/AP checkpoint, never create or resurrect units.
- (NSDictionary *)checkpointFor:(const BreachTactics *)game;
- (BOOL)restoreCheckpoint:(NSDictionary *)checkpoint game:(const BreachTactics *)game;
- (void)commitFrom:(BreachTacticsCell)origin steps:(const BreachTacticsCell *)steps count:(int)count
             actor:(int)actor game:(BreachTactics *)game;
- (void)advanceIn:(BreachTactics *)game;
@property(nonatomic,readonly) NSUInteger doorCount;
- (WTBox)boundsForDoor:(NSUInteger)i;
- (NSString *)surfaceForDoor:(NSUInteger)i;
@end
