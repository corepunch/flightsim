#pragma once
#import "BreachBoard.h"
#import "../game/BreachWorldEvents.h"
#import "BreachEffectLight.h"

#import "../../../sources/world/World.h"

@interface BreachDepot : NSObject <WorldRenderer, WorldCollisionV1>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) id<WorldCollisionV1> collision;
@property(nonatomic, readonly) id<WorldCollisionV1> staticCollision; // Compiled solid only, e.g. for bake verification.
- (void)updateEffectLight:(BreachEffectLight)light;
@property(nonatomic, readonly) id<WorldMetalSurfaceRenderer> staticWorld;
@property(nonatomic, readonly) id<MTLDevice> metalDevice;
@property(nonatomic, readonly, copy) NSArray<NSString *> *escortArmor;
@property(nonatomic, readonly, copy) NSArray<NSString *> *objectiveLabels;
@property(nonatomic, readonly, copy) NSString *levelIdentifier;
@property(nonatomic, readonly, copy) NSString *levelTitle;
@property(nonatomic, readonly, copy) NSDictionary *orbitalBackdrop;
+ (NSString *)defaultLevelIdentifier;
+ (NSArray<NSDictionary *> *)availableLevels;
- (instancetype)initWithLevelIdentifier:(NSString *)identifier map:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
- (instancetype)initWithLevelIdentifier:(NSString *)identifier map:(BreachTacticsMap *)map
                                storage:(BreachBoardStorage *)storage device:(id<MTLDevice>)device;
- (instancetype)initWithColdReturnMap:(BreachTacticsMap *)map storage:(BreachBoardStorage *)storage;
@property(nonatomic,readonly) BreachWorldEvents *worldEvents;
- (void)syncMovers;
- (void)updateSector:(int)sector;
@end

// MARK: - Fog of war

@interface BreachDepotFog : NSObject
- (instancetype)initWithDepot:(BreachDepot *)depot map:(const BreachTacticsMap *)map;
- (void)update:(const BreachTacticsFog *)fog map:(const BreachTacticsMap *)map;
@end
