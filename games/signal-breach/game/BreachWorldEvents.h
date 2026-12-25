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
@property(nonatomic,readonly) NSUInteger doorCount;
- (WTBox)boundsForDoor:(NSUInteger)i;
- (NSString *)surfaceForDoor:(NSUInteger)i;
@end

// Authoritative order entrypoints: UI, headless rules tests, and future
// server hosts use exactly these. A map with no event layer pays no update.
int BreachSessionMove(BreachWorldEvents *events,BreachTactics *game,int unit,GridCell destination,GridCell *origin,GridCell *steps);
int BreachSessionEndTurn(BreachWorldEvents *events,BreachTactics *game,BreachTacticsEnemyAction out[BreachTacticsMaxUnits]);
