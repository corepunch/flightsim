#pragma once

#import "../../../Sources/World/World.h"

NSURL *BreachDepotBSPURL(void);
#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
BOOL BreachDepotStudyRequested(void);
NSDictionary *BreachDepotStudyPlan(void);
#endif

// The scrolling industrial route renders the static surfaces from the depot BSP.
@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) simd_float3 keyLightDirection;
- (instancetype)initWithBSPFile:(NSData *)file;
#if TARGET_OS_SIMULATOR && TARGET_OS_IOS
- (instancetype)initWithStudyPlan:(NSDictionary *)plan;
#endif
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record;
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record
                             patches:(void (^)(NSString *material, NSArray *rows))patch;
- (void)updateSector:(int)sector;
@end
