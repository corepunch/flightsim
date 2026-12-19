#pragma once
#import "BreachStudy.h"

#import "../../../Sources/World/World.h"

NSURL *BreachDepotBSPURL(void);
#if BREACH_STUDY_ENABLED
BOOL BreachDepotStudyRequested(void);
NSDictionary *BreachDepotStudyPlan(void);
#endif

// The scrolling industrial route renders the static surfaces from the depot BSP.
@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) simd_float3 keyLightDirection;
- (instancetype)initWithBSPFile:(NSData *)file;
#if BREACH_STUDY_ENABLED
- (instancetype)initWithStudyPlan:(NSDictionary *)plan;
#endif
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record;
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record
                             patches:(void (^)(NSString *material, NSArray *rows))patch;
- (void)updateSector:(int)sector;
@end
