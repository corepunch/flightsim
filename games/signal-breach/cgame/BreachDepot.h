#pragma once
#import "BreachBoard.h"
#import "BreachEffectLight.h"

#import "../../../sources/world/World.h"

@interface BreachDepot : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
- (void)updateEffectLight:(BreachEffectLight)light
                     camera:(simd_float3)camera orientation:(simd_quatf)orientation;
@property(nonatomic, readonly, copy) NSArray<NSString *> *escortArmor;
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
+ (NSArray<NSString *> *)missionNames;
- (instancetype)initWithMission:(NSInteger)number map:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
@property(nonatomic, readonly, copy) NSString *briefing;
- (void)updateSector:(int)sector;
- (void)setDoorTravel:(float)fraction;
@end

// MARK: - Fog of war

@interface BreachDepotFog : NSObject
- (instancetype)initWithDepot:(BreachDepot *)depot map:(const BreachTacticsMap *)map;
- (void)update:(const BreachTacticsFog *)fog map:(const BreachTacticsMap *)map;
@end
