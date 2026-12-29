#pragma once
#import "Driftline.h"
#import "World.h"

// A small, interior-local duty graph. It admits only locations and graph edges
// actually supported by the loaded hull. No procedural teleport/re-spawn.
@interface DCrewDuty : NSObject
@property (nonatomic, readonly) NSArray<DPerson *> *people;
@property (nonatomic, readonly) NSUInteger rejectedNodes, rejectedAssignments;
- (instancetype)initWithInterior:(NSString *)interior specification:(NSDictionary *)spec collision:(id<WorldCollisionV1>)collision;
- (void)step:(float)dt player:(DPerson *)player;
@end
