#pragma once
#import "BreachBoard.h"
#import "BreachEffectLight.h"

#import "../../../sources/world/World.h"

NSURL *BreachDepotMapURL(void);
BOOL BreachDepotStudyRequested(void);

// The selected level owns the scenery and the lighting for the tactical board.
@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) simd_float3 keyLightDirection;
@property(nonatomic, readonly) BOOL usesStudyLighting;
@property(nonatomic, readonly) BOOL sentriesOnly;
- (void)updateEffectLight:(BreachEffectLight)light
                     camera:(simd_float3)camera orientation:(simd_quatf)orientation;
- (instancetype)initWithWorld:(id<WorldAssetV1>)world;
@property(nonatomic, readonly, copy) NSArray<NSString *> *escortArmor;
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record;
- (instancetype)initRecordingSolids:(void (^)(NSString *material, NSArray *faces))record
                             patches:(void (^)(NSString *material, NSArray *rows))patch;
- (void)updateSector:(int)sector;
@end
