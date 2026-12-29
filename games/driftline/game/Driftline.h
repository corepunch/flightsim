#pragma once

#import <Foundation/Foundation.h>
#include "Shared.h"
#import "Shared.h"

// MARK: - Catalog

typedef NS_ENUM(NSInteger, DLegality) { DLegal, DRestricted, DIllegal };

typedef struct {
    float speed, damage, interval, life, spread;
    int pellets;
} DWeapon;

@interface DCommodity : NSObject
@property (nonatomic, copy) NSString *identifier, *name, *legalityName;
@property (nonatomic) int basePrice, baseStock, mass;
@property (nonatomic) float volatility;
@property (nonatomic) DLegality legality;
@end

@interface DStationDef : NSObject
@property (nonatomic, copy) NSString *identifier, *name, *economy, *asset, *style, *faction;
@property (nonatomic) int seed;
@property (nonatomic) BOOL hangar;
@property (nonatomic) simd_float3 position;
@end

@interface DShipFit : NSObject
@property (nonatomic, copy) NSString *identifier, *role, *weaponName;
@property (nonatomic) int cargo, price;
@property (nonatomic) float speed, turn;
@property (nonatomic) DWeapon weapon;
@property (nonatomic) BOOL hasBay;
@property (nonatomic) simd_float3 bay, hullMin, hullMax;
@end

@interface DUpgrade : NSObject
@property (nonatomic, copy) NSString *identifier, *name;
@property (nonatomic) int price, cargo;
@property (nonatomic) float speed, turn, grip;
@end

// MARK: - Market

@interface DQuote : NSObject
@property (nonatomic, copy) NSString *commodity;
@property (nonatomic) int price, stock;
@end

@interface DMarket : NSObject
@property (nonatomic, copy) NSString *station;
@property (nonatomic, strong) NSMutableArray<DQuote *> *quotes;
- (DQuote *)quoteFor:(NSString *)commodity;
@end

// MARK: - Ledger

@interface DLedger : NSObject
@property (nonatomic) int credits;
@property (nonatomic, copy) NSString *ship;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSNumber *> *> *holds;
@property (nonatomic, strong) NSMutableSet<NSString *> *owned;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *upgrades;
- (NSMutableDictionary<NSString *, NSNumber *> *)holdForShip:(NSString *)ship;
- (int)tonnageOnShip:(NSString *)ship;
- (int)quantityOf:(NSString *)commodity onShip:(NSString *)ship;
@end

// MARK: - Trade

@interface DTrade : NSObject
@property (nonatomic, readonly) NSArray<DCommodity *> *commodities;
@property (nonatomic, readonly) NSArray<DStationDef *> *stations;
@property (nonatomic, readonly) NSArray<DShipFit *> *fleet;
@property (nonatomic, readonly) NSArray<DUpgrade *> *upgrades;
@property (nonatomic, readonly) DLedger *ledger;
@property (nonatomic, readonly) NSDictionary<NSString *, DMarket *> *markets;
@property (nonatomic) int startingCredits;

+ (instancetype)loadDefault:(NSError **)error;
- (DCommodity *)commodityNamed:(NSString *)identifier;
- (DStationDef *)stationNamed:(NSString *)identifier;
- (DShipFit *)fitNamed:(NSString *)identifier;
- (DMarket *)marketAt:(NSString *)station;
- (BOOL)buy:(NSString *)commodity tonnes:(int)tonnes at:(NSString *)station error:(NSString **)error;
- (BOOL)sell:(NSString *)commodity tonnes:(int)tonnes at:(NSString *)station error:(NSString **)error;
- (int)maxBuyUnits:(NSString *)commodity at:(NSString *)station;
- (int)maxSellUnits:(NSString *)commodity at:(NSString *)station;
- (BOOL)selectShip:(NSString *)ship error:(NSString **)error;
- (BOOL)buyShip:(NSString *)ship error:(NSString **)error;
- (BOOL)claimShip:(NSString *)ship error:(NSString **)error;
- (BOOL)buyUpgrade:(NSString *)upgrade onShip:(NSString *)ship error:(NSString **)error;
- (BOOL)ownsShip:(NSString *)ship;
- (BOOL)hasUpgrade:(NSString *)upgrade onShip:(NSString *)ship;
- (int)cargoCapacityForShip:(NSString *)ship;
- (int)referencePrice:(NSString *)commodity;
- (int)averagePrice:(NSString *)commodity;
- (int)cargoSlotsForTonnage:(int)tonnage capacity:(int)capacity slots:(int)slots;
- (NSDictionary *)bestRouteFrom:(NSString *)station;
- (int)reputationForFaction:(NSString *)faction;
- (void)changeReputation:(int)delta forFaction:(NSString *)faction;
- (int)contractBonusPercentAt:(NSString *)station;
- (NSDictionary *)spreadHintAt:(NSString *)station;
- (float)speedScaleForShip:(NSString *)ship;
- (float)turnScaleForShip:(NSString *)ship;
- (float)maxSpeedForShip:(NSString *)ship;
- (float)turnRateForShip:(NSString *)ship;
- (BOOL)lawfulStation:(NSString *)station;
- (BOOL)contraband:(NSString *)commodity at:(NSString *)station;
- (NSString *)legalityBadge:(NSString *)commodity at:(NSString *)station;
- (int)contrabandTonnes;
- (BOOL)jettisonContraband;
- (BOOL)payCredits:(int)amount error:(NSString **)error;
- (int)scanFine;
- (int)scanBribe;
- (int)dockingFine;
- (int)clearanceCostAt:(NSString *)station;
- (BOOL)clearHeatAt:(NSString *)station error:(NSString **)error;
- (NSArray<NSDictionary *> *)boardAt:(NSString *)station;
- (BOOL)acceptContract:(NSDictionary *)job error:(NSString **)error;
- (BOOL)cancelContract;
// The sector calls this only after a real player-attributed bounty encounter.
- (BOOL)claimBountyContract:(NSString *)identifier error:(NSString **)error;
- (BOOL)contractCompletableAt:(NSString *)station waypointReady:(BOOL)waypointReady;
- (BOOL)completeContractAt:(NSString *)station waypointReady:(BOOL)waypointReady error:(NSString **)error;
- (void)tickContract:(float)dt;
- (NSDictionary *)saveState;
- (BOOL)loadState:(NSDictionary *)state;
- (void)resetCareer;
- (void)noteTradeProfit:(int)profit;
- (float)baseHullForShip:(NSString *)ship;
- (float)maxHullForShip:(NSString *)ship;
- (float)hullForShip:(NSString *)ship;
- (void)setHull:(float)hull onShip:(NSString *)ship;
- (BOOL)damageHull:(float)amount onShip:(NSString *)ship;
- (int)repairCostForShip:(NSString *)ship;
- (BOOL)repairHullOnShip:(NSString *)ship error:(NSString **)error;
- (BOOL)addCargo:(NSString *)commodity tonnes:(int)tonnes error:(NSString **)error;
// Per-unit FIFO acquisition prices; NSNull is an unknown legacy price.
- (NSArray *)cargoAcquisitionCosts:(NSString *)commodity onShip:(NSString *)ship;
- (BOOL)addCargo:(NSString *)commodity tonnes:(int)tonnes acquisitionCosts:(NSArray *)costs error:(NSString **)error;
- (void)clearHoldOnShip:(NSString *)ship;
- (int)rescueFee;
- (NSArray<NSDictionary *> *)liveries;
- (NSDictionary *)liveryNamed:(NSString *)identifier;
- (NSString *)liveryForShip:(NSString *)ship;
- (int)paintCost;
- (BOOL)paintShip:(NSString *)ship livery:(NSString *)livery atStation:(NSString *)station error:(NSString **)error;
- (NSDictionary *)activeEvent;
- (NSString *)eventRumor;
- (void)tickEvents:(float)dt;
- (NSDictionary *)brokerIntelAt:(NSString *)station;
- (NSString *)crewRemark;
- (int)ratingPoints;
- (NSInteger)ratingTier;
- (NSString *)ratingKey;
- (BOOL)addRating:(int)points;
@property (nonatomic) int heat;
@property (nonatomic) int bounty;
@property (nonatomic) float heatCool;
@property (nonatomic) int contractEpoch;
@property (nonatomic, copy) NSDictionary *activeContract;
@property (nonatomic) float contractLeft;
@property (nonatomic) BOOL contractReady;
@property (nonatomic) int trades;
@property (nonatomic) int profit;
@property (nonatomic) int contractsDone;
@property (nonatomic) int piratesDestroyed;
@property (nonatomic) int bountiesClaimed;
@property (nonatomic) int eventEpoch;
@property (nonatomic) float eventLeft;
@end

FOUNDATION_EXPORT NSString *DCargoCommodityForSlot(DLedger *ledger, NSString *ship, int slot, int visibleSlots);

uint32_t DTradeHash(uint32_t seed, NSString *station, NSString *commodity);
