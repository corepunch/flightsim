#pragma once
#import "BreachBoard.h"
#import "BreachEffectLight.h"

#import "../../../sources/world/World.h"

@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) id<WorldCollisionV1> collision;
- (void)updateEffectLight:(BreachEffectLight)light
                     camera:(simd_float3)camera orientation:(simd_quatf)orientation;
@property(nonatomic, readonly, copy) NSArray<NSString *> *escortArmor;
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
- (void)updateSector:(int)sector;
@end

// MARK: - Fog of war

@interface BreachDepotFog : NSObject
- (instancetype)initWithDepot:(BreachDepot *)depot map:(const BreachTacticsMap *)map;
- (void)update:(const BreachTacticsFog *)fog map:(const BreachTacticsMap *)map;
@end
