#pragma once

#import <Foundation/Foundation.h>
#include "Shared.h"
#import "Shared.h"

// MARK: - Catalog

typedef NS_ENUM(NSInteger, DLegality) { DLegal, DRestricted, DIllegal };

@interface DCommodity : NSObject
@property (nonatomic, copy) NSString *identifier, *name, *legalityName;
@property (nonatomic) int basePrice, baseStock, mass;
@property (nonatomic) float volatility;
@property (nonatomic) DLegality legality;
@end

@interface DStationDef : NSObject
@property (nonatomic, copy) NSString *identifier, *name, *economy, *asset, *style;
@property (nonatomic) int seed;
@property (nonatomic) BOOL hangar;
@property (nonatomic) simd_float3 position;
@end

@interface DShipFit : NSObject
@property (nonatomic, copy) NSString *identifier, *role;
@property (nonatomic) int cargo;
@property (nonatomic) simd_float3 bay;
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
- (NSMutableDictionary<NSString *, NSNumber *> *)holdForShip:(NSString *)ship;
- (int)tonnageOnShip:(NSString *)ship;
- (int)quantityOf:(NSString *)commodity onShip:(NSString *)ship;
@end

// MARK: - Trade

@interface DTrade : NSObject
@property (nonatomic, readonly) NSArray<DCommodity *> *commodities;
@property (nonatomic, readonly) NSArray<DStationDef *> *stations;
@property (nonatomic, readonly) NSArray<DShipFit *> *fleet;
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
- (BOOL)selectShip:(NSString *)ship error:(NSString **)error;
- (int)referencePrice:(NSString *)commodity;
- (NSDictionary *)saveState;
- (BOOL)loadState:(NSDictionary *)state;
@end

uint32_t DTradeHash(uint32_t seed, NSString *station, NSString *commodity);
