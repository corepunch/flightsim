#pragma once

#import "../../../sources/world/World.h"

NSURL *BreachDepotMapURL(void);

// The scrolling industrial route renders the static surfaces from the depot BSP.
@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) simd_float3 keyLightDirection;
- (instancetype)initWithWorld:(id<WorldAssetV1>)world;
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record;
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record
                             patches:(void (^)(NSString *material, NSArray *rows))patch;
- (void)updateSector:(int)sector;
@end
