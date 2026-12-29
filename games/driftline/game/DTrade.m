#import "Driftline.h"
#include <limits.h>

uint32_t DTradeHash(uint32_t seed, NSString *station, NSString *commodity) {
    uint32_t h = seed * 16777619u;
    for (NSString *part in @[station ?: @"", commodity ?: @""]) {
        const char *s = part.UTF8String;
        while (*s) { h ^= (uint8_t)*s++; h *= 16777619u; }
        h ^= 0x9e3779b9u;
    }
    return h;
}

static float Hash01(uint32_t h) { return (h & 0xffffff) / 16777215.0f; }

static NSDictionary *ReadJSON(NSString *folder, NSString *name) {
    return FSJSON(FSURL(folder, name, @"json"));
}

@implementation DCommodity @end
@implementation DStationDef @end
@implementation DShipFit @end
@implementation DUpgrade @end
@implementation DQuote @end

@implementation DMarket
- (DQuote *)quoteFor:(NSString *)commodity {
    for (DQuote *quote in _quotes) if ([quote.commodity isEqualToString:commodity]) return quote;
    return nil;
}
@end

@implementation DLedger
- (instancetype)init {
    if ((self = [super init])) {
        _holds = [NSMutableDictionary dictionary];
        _owned = [NSMutableSet set];
        _upgrades = [NSMutableDictionary dictionary];
    }
    return self;
}
- (NSMutableDictionary<NSString *, NSNumber *> *)holdForShip:(NSString *)ship {
    NSMutableDictionary *hold = _holds[ship];
    if (!hold) _holds[ship] = hold = [NSMutableDictionary dictionary];
    return hold;
}
- (int)tonnageOnShip:(NSString *)ship {
    int total = 0;
    for (NSNumber *n in [self holdForShip:ship].allValues) total += n.intValue;
    return total;
}
- (int)quantityOf:(NSString *)commodity onShip:(NSString *)ship {
    return [self holdForShip:ship][commodity].intValue;
}
@end

@implementation DTrade {
    NSDictionary *_economies;
    NSMutableDictionary<NSString *, NSNumber *> *_hulls;
    NSMutableDictionary<NSString *, NSString *> *_paints;
    NSMutableDictionary<NSString *, NSNumber *> *_factionReputation;
    // FIFO acquisition price per commodity unit. NSNull means legacy cargo
    // with an unknown historical price, not free salvage. Holds still own counts.
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSMutableArray *> *> *_cargoUnitCosts;
    NSString *_startingShip;
    int _ratingPoints;
}

static NSArray<NSString *> *DRatingKeys(void) {
    return @[
        @"driftline.rank.harmless", @"driftline.rank.mostly", @"driftline.rank.poor",
        @"driftline.rank.average", @"driftline.rank.above", @"driftline.rank.competent",
        @"driftline.rank.dangerous", @"driftline.rank.deadly", @"driftline.rank.elite",
    ];
}

static const int kRatingNeed[] = {0, 8, 20, 40, 72, 120, 200, 320, 512};

- (NSArray<NSDictionary *> *)eventCatalog {
    return @[
        @{@"id": @"cinder-ore-boom", @"name": @"driftline.event.oreboom", @"station": @"cinder",
          @"commodity": @"minerals", @"price": @0.68f, @"stock": @1.7f},
        @{@"id": @"helix-med-shortage", @"name": @"driftline.event.medshortage", @"station": @"helix",
          @"commodity": @"medicine", @"price": @1.55f, @"stock": @0.35f},
        @{@"id": @"sluice-fuel-crunch", @"name": @"driftline.event.fuelcrunch", @"station": @"sluice",
          @"commodity": @"radioactives", @"price": @1.48f, @"stock": @0.4f},
        @{@"id": @"freeport-smuggler-run", @"name": @"driftline.event.smugglerrun", @"station": @"freeport",
          @"commodity": @"narcotics", @"price": @0.62f, @"stock": @1.8f},
        @{@"id": @"drift-tech-expo", @"name": @"driftline.event.techexpo", @"station": @"drift",
          @"commodity": @"computers", @"price": @1.42f, @"stock": @0.45f},
    ];
}

- (NSArray<NSDictionary *> *)liveries {
    return @[
        @{@"id": @"concord", @"name": @"driftline.livery.concord", @"r": @0.86, @"g": @0.88, @"b": @0.9},
        @{@"id": @"cinder", @"name": @"driftline.livery.cinder", @"r": @0.72, @"g": @0.42, @"b": @0.18},
        @{@"id": @"helix", @"name": @"driftline.livery.helix", @"r": @0.18, @"g": @0.38, @"b": @0.78},
        @{@"id": @"freeport", @"name": @"driftline.livery.freeport", @"r": @0.12, @"g": @0.12, @"b": @0.13},
        @{@"id": @"hazard", @"name": @"driftline.livery.hazard", @"r": @0.92, @"g": @0.78, @"b": @0.16},
        @{@"id": @"raider", @"name": @"driftline.livery.raider", @"r": @0.62, @"g": @0.12, @"b": @0.14},
    ];
}

- (NSDictionary *)liveryNamed:(NSString *)identifier {
    for (NSDictionary *row in [self liveries]) if ([row[@"id"] isEqualToString:identifier]) return row;
    return [self liveries].firstObject;
}

- (NSString *)liveryForShip:(NSString *)ship {
    if (!_paints) _paints = [NSMutableDictionary dictionary];
    NSString *paint = _paints[ship];
    return paint.length ? paint : @"concord";
}

- (int)paintCost { return 80; }

- (NSDictionary *)activeEvent {
    NSArray *catalog = [self eventCatalog];
    if (!catalog.count) return nil;
    NSInteger index = _eventEpoch % (NSInteger)catalog.count;
    if (index < 0) index = 0;
    return catalog[index];
}

- (NSString *)eventRumor {
    NSDictionary *event = [self activeEvent];
    return event[@"name"] ?: @"driftline.event.oreboom";
}

- (void)applyActiveEvent {
    NSDictionary *event = [self activeEvent];
    DQuote *quote = [[self marketAt:event[@"station"]] quoteFor:event[@"commodity"]];
    if (!quote) return;
    quote.price = MAX(1, (int)lroundf(quote.price * [event[@"price"] floatValue]));
    quote.stock = MAX(0, (int)lroundf(quote.stock * [event[@"stock"] floatValue]));
}

- (void)tickEvents:(float)dt {
    if (_eventLeft <= 0) _eventLeft = 96.f;
    _eventLeft -= dt;
    if (_eventLeft > 0) return;
    _eventEpoch++;
    _eventLeft = 96.f;
    [self rebuildMarkets];
}

+ (instancetype)loadDefault:(NSError **)error {
    DTrade *trade = [DTrade new];
    if (![trade loadCatalogs:error]) return nil;
    trade.eventEpoch = 0;
    trade.eventLeft = 96.f;
    [trade resetLedger];
    [trade rebuildMarkets];
    return trade;
}

- (BOOL)loadCatalogs:(NSError **)error {
    NSDictionary *goods = ReadJSON(@"data/trade", @"commodities");
    NSDictionary *economies = ReadJSON(@"data/trade", @"economies");
    NSDictionary *stations = ReadJSON(@"data/trade", @"stations");
    NSDictionary *fleet = FSJSON(FSURL(@"data", @"fleet", @"json"));
    if (![goods[@"commodities"] isKindOfClass:NSArray.class] ||
        ![economies[@"economies"] isKindOfClass:NSDictionary.class] ||
        ![stations[@"stations"] isKindOfClass:NSArray.class] ||
        ![fleet[@"ships"] isKindOfClass:NSArray.class]) {
        if (error) *error = [NSError errorWithDomain:@"Driftline" code:1
                                           userInfo:@{NSLocalizedDescriptionKey: @"Trade catalogs are missing"}];
        return NO;
    }
    _economies = economies[@"economies"];
    NSMutableArray<DCommodity *> *commodities = [NSMutableArray array];
    for (NSDictionary *row in goods[@"commodities"]) {
        DCommodity *c = [DCommodity new];
        c.identifier = JSONString(row, @"id");
        c.name = JSONString(row, @"name") ?: c.identifier;
        c.basePrice = JSONInt(row, @"basePrice", 1);
        c.baseStock = JSONInt(row, @"baseStock", 1);
        c.volatility = JSONFloat(row, @"volatility", 0.2f);
        c.mass = MAX(1, JSONInt(row, @"mass", 1));
        c.legalityName = JSONString(row, @"legality") ?: @"legal";
        c.legality = [c.legalityName isEqualToString:@"illegal"] ? DIllegal
                   : [c.legalityName isEqualToString:@"restricted"] ? DRestricted : DLegal;
        if (c.identifier.length) [commodities addObject:c];
    }
    NSMutableArray<DStationDef *> *defs = [NSMutableArray array];
    for (NSDictionary *row in stations[@"stations"]) {
        DStationDef *s = [DStationDef new];
        s.identifier = JSONString(row, @"id");
        s.name = JSONString(row, @"name") ?: s.identifier;
        s.economy = JSONString(row, @"economy") ?: @"industrial";
        s.faction = JSONString(row, @"faction") ?: @"";
        s.asset = JSONString(row, @"asset") ?: @"RingStation";
        s.style = JSONString(row, @"style") ?: @"concord";
        s.seed = JSONInt(row, @"seed", 1);
        s.hangar = JSONBool(row, @"hangar", NO);
        s.position = JSONVec3(row, @"pos", simd_make_float3(0, 0, 0));
        if (s.identifier.length) [defs addObject:s];
    }
    NSMutableArray<DShipFit *> *fits = [NSMutableArray array];
    for (NSDictionary *row in fleet[@"ships"]) {
        DShipFit *fit = [DShipFit new];
        fit.identifier = JSONString(row, @"id");
        fit.role = JSONString(row, @"role") ?: @"";
        fit.cargo = MAX(1, JSONInt(row, @"cargo", 4));
        fit.price = MAX(0, JSONInt(row, @"price", 0));
        fit.speed = MAX(1, JSONFloat(row, @"speed", 120));
        fit.turn = MAX(0.1f, JSONFloat(row, @"turn", 1));
        NSDictionary *weapon= [row[@"weapon"] isKindOfClass:NSDictionary.class] ? row[@"weapon"] : nil;
        fit.weaponName=JSONString(weapon,@"name") ?: @"";
        fit.weapon=(DWeapon){
            .speed=JSONFloat(weapon,@"speed",0),
            .damage=JSONFloat(weapon,@"damage",0),
            .interval=JSONFloat(weapon,@"interval",0),
            .life=JSONFloat(weapon,@"life",0),
            .spread=JSONFloat(weapon,@"spread",0),
            .pellets=JSONInt(weapon,@"pellets",0),
        };
        if(!fit.weaponName.length||!isfinite(fit.weapon.speed)||fit.weapon.speed<=0||
           !isfinite(fit.weapon.damage)||fit.weapon.damage<=0||
           !isfinite(fit.weapon.interval)||fit.weapon.interval<=0||
           !isfinite(fit.weapon.life)||fit.weapon.life<=0||
           !isfinite(fit.weapon.spread)||fit.weapon.spread<0||
           fit.weapon.pellets<1||fit.weapon.pellets>8){
            if(error)*error=[NSError errorWithDomain:@"Driftline" code:2
                userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"Invalid weapon for ship %@",fit.identifier?:@"?"]}];
            return NO;
        }
        fit.hasBay = [row[@"bay"] isKindOfClass:NSArray.class] && [row[@"bay"] count] == 3;
        fit.bay = JSONVec3(row, @"bay", simd_make_float3(0, 1, 0));
        fit.hullMin = JSONVec3(row, @"hullMin", simd_make_float3(-2,-.7f,-4));
        fit.hullMax = JSONVec3(row, @"hullMax", simd_make_float3(2,.7f,4));
        if (fit.identifier.length) [fits addObject:fit];
    }
    NSMutableArray<DUpgrade *> *upgrades = [NSMutableArray array];
    for (NSDictionary *row in fleet[@"upgrades"]) {
        DUpgrade *upgrade = [DUpgrade new];
        upgrade.identifier = JSONString(row, @"id");
        upgrade.name = JSONString(row, @"name") ?: upgrade.identifier;
        upgrade.price = MAX(0, JSONInt(row, @"price", 0));
        upgrade.cargo = MAX(0, JSONInt(row, @"cargo", 0));
        upgrade.speed = JSONFloat(row, @"speed", 1);
        upgrade.turn = JSONFloat(row, @"turn", 1);
        upgrade.grip = JSONFloat(row, @"grip", 1);
        if (upgrade.identifier.length) [upgrades addObject:upgrade];
    }
    _commodities = commodities;
    _stations = defs;
    _fleet = fits;
    _upgrades = upgrades;
    _startingCredits = JSONInt(fleet, @"startingCredits", 400);
    _ledger = [DLedger new];
    _startingShip = JSONString(fleet, @"startingShip") ?: fits.firstObject.identifier;
    if (![self fitNamed:_startingShip]) _startingShip = fits.firstObject.identifier;
    _ledger.ship = _startingShip;
    return commodities.count && defs.count && fits.count;
}

- (void)resetLedger {
    _ledger.credits = _startingCredits;
    _ledger.ship = _startingShip;
    _cargoUnitCosts = [NSMutableDictionary dictionary];
    [_ledger.holds removeAllObjects];
    [_ledger.owned removeAllObjects];
    [_ledger.upgrades removeAllObjects];
    for (DShipFit *fit in _fleet) [_ledger holdForShip:fit.identifier];
    if (_ledger.ship.length) [_ledger.owned addObject:_ledger.ship];
}

- (void)rebuildMarkets {
    NSMutableDictionary *markets = [NSMutableDictionary dictionary];
    for (DStationDef *station in _stations) {
        DMarket *market = [DMarket new];
        market.station = station.identifier;
        market.quotes = [NSMutableArray array];
        NSDictionary *economy = _economies[station.economy] ?: @{};
        for (DCommodity *commodity in _commodities) {
            NSDictionary *mod = [economy[commodity.identifier] isKindOfClass:NSDictionary.class] ? economy[commodity.identifier] : @{};
            uint32_t h = DTradeHash((uint32_t)station.seed, station.identifier, commodity.identifier);
            float noise = Hash01(h) * 2.0f - 1.0f;
            float priceMod = JSONFloat(mod, @"price", 1);
            float stockMod = JSONFloat(mod, @"stock", 1);
            DQuote *quote = [DQuote new];
            quote.commodity = commodity.identifier;
            quote.price = MAX(1, (int)lroundf(commodity.basePrice * priceMod * (1.0f + commodity.volatility * noise)));
            quote.stock = MAX(0, (int)lroundf(commodity.baseStock * stockMod + noise * 3.0f));
            if (commodity.legality == DIllegal && ![station.economy isEqualToString:@"anarchy"]) quote.stock = MAX(0, quote.stock / 3);
            else if (commodity.legality == DRestricted && ![station.economy isEqualToString:@"anarchy"]) quote.stock = MAX(0, quote.stock * 2 / 3);
            [market.quotes addObject:quote];
        }
        markets[station.identifier] = market;
    }
    _markets = markets;
    [self applyActiveEvent];
}

- (DCommodity *)commodityNamed:(NSString *)identifier {
    for (DCommodity *c in _commodities) if ([c.identifier isEqualToString:identifier]) return c;
    return nil;
}
- (DStationDef *)stationNamed:(NSString *)identifier {
    for (DStationDef *s in _stations) if ([s.identifier isEqualToString:identifier]) return s;
    return nil;
}
- (DShipFit *)fitNamed:(NSString *)identifier {
    for (DShipFit *fit in _fleet) if ([fit.identifier isEqualToString:identifier]) return fit;
    return nil;
}
- (DMarket *)marketAt:(NSString *)station { return _markets[station]; }
- (int)referencePrice:(NSString *)commodity {
    DCommodity *good = [self commodityNamed:commodity];
    return good ? good.basePrice : 0;
}

- (int)averagePrice:(NSString *)commodity {
    int total = 0, count = 0;
    for (DStationDef *station in _stations) {
        DQuote *quote = [[self marketAt:station.identifier] quoteFor:commodity];
        if (!quote) continue;
        total += quote.price;
        count++;
    }
    if (count) return MAX(1, (int)lroundf((float)total / (float)count));
    return [self referencePrice:commodity];
}

- (BOOL)fail:(NSString **)error message:(NSString *)message {
    if (error) *error = message;
    return NO;
}

static int DLedgerInt(int64_t n) {
    return n > INT_MAX ? INT_MAX : n < INT_MIN ? INT_MIN : (int)n;
}
static BOOL DCargoCostValid(id value) {
    if (value == NSNull.null) return YES;
    if (![value isKindOfClass:NSNumber.class]) return NO;
    double n = [value doubleValue];
    return isfinite(n) && n >= 0 && n <= INT_MAX && floor(n) == n;
}

// Maintain quantity and actual purchase-price history in one place. A legacy
// save or previously unknown lot gets an explicit NSNull per unit; never
// estimate a purchase cost from today's quote or award fictitious profit.
- (NSMutableArray *)unitCosts:(NSString *)commodity onShip:(NSString *)ship {
    if (!_cargoUnitCosts) _cargoUnitCosts = [NSMutableDictionary dictionary];
    NSMutableDictionary *hold = _cargoUnitCosts[ship];
    if (!hold) _cargoUnitCosts[ship] = hold = [NSMutableDictionary dictionary];
    NSMutableArray *rows = hold[commodity];
    if (!rows) hold[commodity] = rows = [NSMutableArray array];
    NSUInteger count = (NSUInteger)MAX(0, [_ledger quantityOf:commodity onShip:ship]);
    if (rows.count > count) [rows removeObjectsInRange:NSMakeRange(count, rows.count-count)];
    while (rows.count < count) [rows addObject:NSNull.null];
    return rows;
}

- (NSArray *)cargoAcquisitionCosts:(NSString *)commodity onShip:(NSString *)ship {
    return [[self unitCosts:commodity onShip:ship] copy];
}

- (void)appendCargo:(NSString *)commodity costs:(NSArray *)costs onShip:(NSString *)ship {
    if (!costs.count) return;
    [[self unitCosts:commodity onShip:ship] addObjectsFromArray:costs];
    NSMutableDictionary *hold = [_ledger holdForShip:ship];
    hold[commodity] = @([hold[commodity] intValue] + (int)costs.count);
}

- (NSArray *)consumeCargo:(NSString *)commodity tonnes:(int)tonnes onShip:(NSString *)ship {
    NSMutableDictionary *hold = [_ledger holdForShip:ship];
    int have = [hold[commodity] intValue];
    if (tonnes <= 0 || tonnes > have) return @[];
    NSMutableArray *rows = [self unitCosts:commodity onShip:ship];
    NSRange range = NSMakeRange(0, (NSUInteger)tonnes);
    NSArray *removed = [rows subarrayWithRange:range];
    [rows removeObjectsInRange:range];
    if (have == tonnes) {
        [hold removeObjectForKey:commodity];
        [_cargoUnitCosts[ship] removeObjectForKey:commodity];
    } else hold[commodity] = @(have - tonnes);
    return removed;
}

// Use the same free tonnage for a manual order and every destination
// considered by the route advisor. A free quote has no credit limit.
static int DMaxBuy(int stock, int price, int credits, int space, int mass) {
    if (stock <= 0 || price < 0 || credits < 0 || space <= 0 || mass <= 0) return 0;
    int units = MIN(stock, space / mass);
    return price ? MIN(units, credits / price) : units;
}

static int DMaxSell(int stock, int price, int credits, int held) {
    if (stock < 0 || price < 0 || held <= 0) return 0;
    int units = MIN(held, INT_MAX - stock);
    return price ? (int)MIN(units, ((int64_t)INT_MAX - credits) / price) : units;
}

- (int)freeCargoSpace {
    return [self cargoCapacityForShip:_ledger.ship] - [_ledger tonnageOnShip:_ledger.ship];
}

- (int)maxBuyUnits:(NSString *)commodity at:(NSString *)station {
    DCommodity *good = [self commodityNamed:commodity];
    DQuote *quote = [[self marketAt:station] quoteFor:commodity];
    return DMaxBuy(quote.stock, quote.price, _ledger.credits, self.freeCargoSpace, good.mass);
}

- (int)maxSellUnits:(NSString *)commodity at:(NSString *)station {
    DQuote *quote = [[self marketAt:station] quoteFor:commodity];
    if (!quote) return 0;
    int held = [_ledger quantityOf:commodity onShip:_ledger.ship];
    return DMaxSell(quote.stock, quote.price, _ledger.credits, held);
}

- (BOOL)buy:(NSString *)commodity tonnes:(int)tonnes at:(NSString *)station error:(NSString **)error {
    DCommodity *good = [self commodityNamed:commodity];
    DQuote *quote = [[self marketAt:station] quoteFor:commodity];
    DShipFit *fit = [self fitNamed:_ledger.ship];
    if (!good || !quote || !fit || tonnes <= 0) return [self fail:error message:@"driftline.error.lot"];
    if (quote.stock < tonnes) return [self fail:error message:@"driftline.error.short"];
    if ((int64_t)tonnes * good.mass > self.freeCargoSpace)
        return [self fail:error message:@"driftline.error.full"];
    int64_t cost = (int64_t)quote.price * tonnes;
    if (cost < 0 || _ledger.credits < cost) return [self fail:error message:@"driftline.error.credits"];
    _ledger.credits -= (int)cost;
    quote.stock -= tonnes;
    NSMutableArray *costs = [NSMutableArray arrayWithCapacity:(NSUInteger)tonnes];
    for (int i=0; i<tonnes; ++i) [costs addObject:@(quote.price)];
    [self appendCargo:commodity costs:costs onShip:_ledger.ship];
    _trades++;
    return YES;
}

- (BOOL)sell:(NSString *)commodity tonnes:(int)tonnes at:(NSString *)station error:(NSString **)error {
    DQuote *quote = [[self marketAt:station] quoteFor:commodity];
    if (!quote || tonnes <= 0) return [self fail:error message:@"driftline.error.lot"];
    int have = [_ledger quantityOf:commodity onShip:_ledger.ship];
    if (have < tonnes) return [self fail:error message:@"driftline.error.hold"];
    int64_t proceeds=(int64_t)quote.price*tonnes;
    if (proceeds < 0 || (int64_t)_ledger.credits+proceeds>INT_MAX || (int64_t)quote.stock+tonnes>INT_MAX)
        return [self fail:error message:@"driftline.error.lot"];
    _ledger.credits = (int)((int64_t)_ledger.credits+proceeds);
    quote.stock += tonnes;
    NSArray *costs = [self consumeCargo:commodity tonnes:tonnes onShip:_ledger.ship];
    _trades++;
    int64_t gained = 0;
    BOOL unknownCost = NO;
    for (id cost in costs) {
        if (cost == NSNull.null) unknownCost = YES;
        else gained += (int64_t)quote.price - [cost intValue];
    }
    if (unknownCost) gained = MIN(0, gained);
    _profit = DLedgerInt((int64_t)_profit+gained);
    if (gained > 0) [self addRating:DLedgerInt(MAX(1, gained / 20))];
    return YES;
}

- (BOOL)ownsShip:(NSString *)ship {
    return ship.length && [_ledger.owned containsObject:ship];
}

- (NSMutableSet<NSString *> *)upgradeSetForShip:(NSString *)ship {
    NSMutableSet *set = _ledger.upgrades[ship];
    if (!set) _ledger.upgrades[ship] = set = [NSMutableSet set];
    return set;
}

- (BOOL)hasUpgrade:(NSString *)upgrade onShip:(NSString *)ship {
    return upgrade.length && ship.length && [[self upgradeSetForShip:ship] containsObject:upgrade];
}

- (DUpgrade *)upgradeNamed:(NSString *)identifier {
    for (DUpgrade *upgrade in _upgrades) if ([upgrade.identifier isEqualToString:identifier]) return upgrade;
    return nil;
}

- (int)cargoCapacityForShip:(NSString *)ship {
    DShipFit *fit = [self fitNamed:ship];
    int cargo = fit ? fit.cargo : 0;
    for (NSString *identifier in [self upgradeSetForShip:ship]) {
        DUpgrade *upgrade = [self upgradeNamed:identifier];
        cargo += upgrade.cargo;
    }
    return MAX(1, cargo);
}

- (float)speedScaleForShip:(NSString *)ship {
    float scale = 1;
    for (NSString *identifier in [self upgradeSetForShip:ship])
        scale *= MAX(1, [self upgradeNamed:identifier].speed);
    return scale;
}

- (float)turnScaleForShip:(NSString *)ship {
    float scale = 1;
    for (NSString *identifier in [self upgradeSetForShip:ship]) {
        DUpgrade *upgrade = [self upgradeNamed:identifier];
        scale *= MAX(1, upgrade.turn) * MAX(1, upgrade.grip);
    }
    return scale;
}

- (float)maxSpeedForShip:(NSString *)ship {
    DShipFit *fit = [self fitNamed:ship];
    float speed = fit && fit.speed > 0 ? fit.speed : 120;
    return speed * [self speedScaleForShip:ship];
}

- (float)turnRateForShip:(NSString *)ship {
    DShipFit *fit = [self fitNamed:ship];
    float turn = fit && fit.turn > 0 ? fit.turn : 1;
    return turn * [self turnScaleForShip:ship];
}

- (int)cargoSlotsForTonnage:(int)tonnage capacity:(int)capacity slots:(int)slots {
    if (tonnage <= 0 || slots <= 0) return 0;
    int cap = MAX(1, capacity);
    return MIN(slots, MAX(1, (tonnage * slots + cap - 1) / cap));
}

- (NSDictionary *)bestRouteFrom:(NSString *)station {
    NSDictionary *best = nil;
    int64_t bestProfit = 0;
    DMarket *here = [self marketAt:station];
    DStationDef *origin = [self stationNamed:station];
    int space = self.freeCargoSpace;
    if (!here || !origin || space <= 0) return nil;
    for (DStationDef *dest in _stations) {
        if ([dest.identifier isEqualToString:station]) continue;
        DMarket *there = [self marketAt:dest.identifier];
        for (DCommodity *good in _commodities) {
            if (good.legality == DIllegal && ![origin.economy isEqualToString:@"anarchy"]) continue;
            DQuote *buy = [here quoteFor:good.identifier];
            DQuote *sell = [there quoteFor:good.identifier];
            if (!buy || !sell) continue;
            int tonnes = DMaxBuy(buy.stock, buy.price, _ledger.credits, space, good.mass);
            if (tonnes <= 0) continue;
            int64_t profit = (int64_t)sell.price - buy.price;
            int64_t trip = profit * tonnes;
            if (profit > 0 && (trip > bestProfit || (trip == bestProfit && profit > [best[@"profit"] intValue]))) {
                bestProfit = trip;
                best = @{
                    @"commodity": good.identifier,
                    @"from": station,
                    @"to": dest.identifier,
                    @"buy": @(buy.price),
                    @"sell": @(sell.price),
                    @"profit": @(profit),
                    @"tonnes": @(tonnes),
                    @"trip": @(trip),
                };
            }
        }
    }
    return best;
}

- (NSDictionary *)spreadHintAt:(NSString *)station {
    return [self bestRouteFrom:station];
}

- (int)reputationForFaction:(NSString *)faction {
    if (!faction.length) return 0;
    return MAX(-100, MIN(100, [_factionReputation[faction] intValue]));
}

- (void)changeReputation:(int)delta forFaction:(NSString *)faction {
    if (!faction.length) return;
    int current = [self reputationForFaction:faction];
    int64_t next = (int64_t)current + delta;
    if (!_factionReputation) _factionReputation = [NSMutableDictionary dictionary];
    _factionReputation[faction] = @(MAX(-100, MIN(100, next)));
}

- (int)contractBonusPercentAt:(NSString *)station {
    NSString *faction = [self stationNamed:station].faction;
    return faction.length ? [self reputationForFaction:faction] / 5 : 0;
}

- (int)contractReward:(int)reward at:(NSString *)station {
    if (reward <= 0) return MAX(0, reward);
    int percent = [self contractBonusPercentAt:station];
    int64_t adjusted = ((int64_t)reward * (100 + percent) + 50) / 100;
    return DLedgerInt(adjusted);
}

- (void)changeContractReputation:(NSDictionary *)contract success:(BOOL)success {
    NSString *station = [contract[@"from"] isKindOfClass:NSString.class] ? contract[@"from"] : nil;
    NSString *faction = [self stationNamed:station].faction;
    if (!success) {
        [self changeReputation:-2 forFaction:faction];
        return;
    }
    int gain = [contract[@"elite"] boolValue] ? 5 : 3;
    [self changeReputation:gain forFaction:faction];
    if ([contract[@"type"] isEqualToString:@"smuggle"]) {
        [self changeReputation:4 forFaction:@"syndicate"];
        [self changeReputation:-3 forFaction:@"concord"];
    }
}

- (BOOL)buyShip:(NSString *)ship error:(NSString **)error {
    DShipFit *fit = [self fitNamed:ship];
    if (!fit) return [self fail:error message:@"driftline.error.ship"];
    if ([self ownsShip:ship]) return [self selectShip:ship error:error];
    if (_ledger.credits < fit.price) return [self fail:error message:@"driftline.error.credits"];
    if (![self claimShip:ship error:error]) return NO;
    _ledger.credits -= fit.price;
    return YES;
}

// A prize and a purchased hull both use selectShip's capacity check and
// FIFO cargo transfer. A failed transfer must not grant ownership.
- (BOOL)claimShip:(NSString *)ship error:(NSString **)error {
    if (![self fitNamed:ship] || [self ownsShip:ship])
        return [self fail:error message:@"driftline.error.ship"];
    [_ledger.owned addObject:ship];
    if ([self selectShip:ship error:error]) return YES;
    [_ledger.owned removeObject:ship];
    return NO;
}

- (BOOL)buyUpgrade:(NSString *)upgrade onShip:(NSString *)ship error:(NSString **)error {
    DUpgrade *fit = [self upgradeNamed:upgrade];
    if (!fit || ![self fitNamed:ship]) return [self fail:error message:@"driftline.error.lot"];
    if (![self ownsShip:ship]) return [self fail:error message:@"driftline.error.ship"];
    if ([self hasUpgrade:upgrade onShip:ship]) return [self fail:error message:@"driftline.error.owned"];
    if (_ledger.credits < fit.price) return [self fail:error message:@"driftline.error.credits"];
    _ledger.credits -= fit.price;
    [[self upgradeSetForShip:ship] addObject:upgrade];
    return YES;
}

- (BOOL)selectShip:(NSString *)ship error:(NSString **)error {
    DShipFit *fit = [self fitNamed:ship];
    if (!fit) return [self fail:error message:@"driftline.error.ship"];
    if (![self ownsShip:ship]) return [self fail:error message:@"driftline.error.unowned"];
    if ([_ledger.ship isEqualToString:ship]) {
        [_ledger holdForShip:ship];
        return YES;
    }
    NSMutableDictionary *from = [_ledger holdForShip:_ledger.ship];
    int moving = [_ledger tonnageOnShip:_ledger.ship];
    int already = [_ledger tonnageOnShip:ship];
    if (moving + already > [self cargoCapacityForShip:ship]) return [self fail:error message:@"driftline.error.overflow"];
    NSString *oldShip = _ledger.ship;
    [from enumerateKeysAndObjectsUsingBlock:^(NSString *commodity, NSNumber *qty, BOOL *stop) {
        NSArray *costs = [self cargoAcquisitionCosts:commodity onShip:oldShip];
        [self appendCargo:commodity costs:costs onShip:ship];
    }];
    [from removeAllObjects];
    [_cargoUnitCosts removeObjectForKey:oldShip];
    _ledger.ship = ship;
    return YES;
}

- (BOOL)lawfulStation:(NSString *)station {
    DStationDef *def = [self stationNamed:station];
    return def && ![def.economy isEqualToString:@"anarchy"];
}

- (BOOL)contraband:(NSString *)commodity at:(NSString *)station {
    DCommodity *good = [self commodityNamed:commodity];
    if (!good || good.legality == DLegal) return NO;
    return [self lawfulStation:station];
}

- (NSString *)legalityBadge:(NSString *)commodity at:(NSString *)station {
    DCommodity *good = [self commodityNamed:commodity];
    if (!good) return @"driftline.legal.legal";
    if ([self contraband:commodity at:station]) return @"driftline.legal.contraband";
    if (good.legality == DRestricted) return @"driftline.legal.restricted";
    if (good.legality == DIllegal) return @"driftline.legal.illegal";
    return @"driftline.legal.legal";
}

- (int)contrabandTonnes {
    int total = 0;
    NSDictionary *hold = [_ledger holdForShip:_ledger.ship];
    for (NSString *commodity in hold) {
        DCommodity *good = [self commodityNamed:commodity];
        if (good && good.legality != DLegal) total += [hold[commodity] intValue];
    }
    return total;
}

- (BOOL)jettisonContraband {
    NSMutableDictionary *hold = [_ledger holdForShip:_ledger.ship];
    BOOL dumped = NO;
    for (NSString *commodity in hold.allKeys) {
        DCommodity *good = [self commodityNamed:commodity];
        if (good && good.legality != DLegal) {
            [self consumeCargo:commodity tonnes:[hold[commodity] intValue] onShip:_ledger.ship];
            dumped = YES;
        }
    }
    return dumped;
}

- (BOOL)payCredits:(int)amount error:(NSString **)error {
    if (amount <= 0) return YES;
    if (_ledger.credits < amount) return [self fail:error message:@"driftline.error.credits"];
    _ledger.credits -= amount;
    return YES;
}

- (int)scanFine {
    return 40 + [self contrabandTonnes] * 25 + _heat * 30;
}

- (int)scanBribe {
    return [self scanFine] + 40;
}

- (int)dockingFine {
    return 35 + _heat * 25;
}

- (int)clearanceCostAt:(NSString *)station {
    int cost = MAX(40, _bounty);
    if ([self lawfulStation:station]) return DLedgerInt((int64_t)cost + cost / 2);
    return cost;
}

- (BOOL)clearHeatAt:(NSString *)station error:(NSString **)error {
    if (_heat <= 0 && _bounty <= 0) return [self fail:error message:@"driftline.error.clean"];
    if (![self payCredits:[self clearanceCostAt:station] error:error]) return NO;
    _heat = 0;
    _bounty = 0;
    _heatCool = 0;
    return YES;
}

- (NSArray<NSDictionary *> *)boardAt:(NSString *)station {
    DStationDef *here = [self stationNamed:station];
    if (!here) return @[];
    NSArray *types = @[@"cargo", @"smuggle", @"courier", @"patrol", @"bounty"];
    NSArray *legal = @[@"food", @"textiles", @"liquor", @"alloys", @"machinery", @"medicine"];
    NSArray *hot = @[@"narcotics", @"firearms", @"radioactives"];
    NSArray *marks = @[@"relay", @"beacon", @"gate"];
    NSMutableArray *jobs = [NSMutableArray array];
    for (int i = 0; i < 5; i++) {
        uint32_t h = DTradeHash((uint32_t)(_contractEpoch + 19), station, [NSString stringWithFormat:@"job%d", i]);
        NSString *type = types[i];
        NSMutableArray *dests = [NSMutableArray array];
        for (DStationDef *dest in _stations) {
            if ([dest.identifier isEqualToString:station]) continue;
            if ([type isEqualToString:@"smuggle"] && ![self lawfulStation:dest.identifier] && [self lawfulStation:station]) continue;
            [dests addObject:dest];
        }
        if (!dests.count) dests = [_stations mutableCopy];
        DStationDef *dest = dests[h % dests.count];
        NSString *commodity = @"";
        int tonnes = 0;
        int reward = 120;
        int seconds = 180;
        NSString *waypoint = @"";
        if ([type isEqualToString:@"cargo"]) {
            commodity = legal[h % legal.count];
            tonnes = 2 + (int)(h % 3);
            reward = 70 + tonnes * 45;
            seconds = 240;
        } else if ([type isEqualToString:@"smuggle"]) {
            commodity = hot[h % hot.count];
            tonnes = 1 + (int)(h % 3);
            reward = 180 + tonnes * 95;
            seconds = 210;
            if (![self lawfulStation:dest.identifier]) {
                for (DStationDef *lawful in _stations) if ([self lawfulStation:lawful.identifier]) { dest = lawful; break; }
            }
        } else if ([type isEqualToString:@"courier"]) {
            reward = 150 + (int)(h % 40);
            seconds = 150;
        } else if ([type isEqualToString:@"bounty"]) {
            waypoint = marks[h % marks.count];
            dest = dests.count ? dests[h % dests.count] : here;
            commodity = [NSString stringWithFormat:@"RAIDER-%u", (h % 90) + 10];
            reward = 240 + (int)(h % 80);
            seconds = 210;
        } else {
            waypoint = marks[h % marks.count];
            dest = here;
            reward = 110 + (int)(h % 30);
            seconds = 180;
        }
        reward = [self contractReward:reward at:station];
        [jobs addObject:@{
            @"id": [NSString stringWithFormat:@"%@-%d-%d", station, _contractEpoch, i],
            @"type": type,
            @"from": station,
            @"to": dest.identifier,
            @"commodity": commodity,
            @"tonnes": @(tonnes),
            @"reward": @(reward),
            @"seconds": @(seconds),
            @"waypoint": waypoint,
        }];
    }
    if ([self ratingTier] >= 5) {
        uint32_t h = DTradeHash((uint32_t)(_contractEpoch + 41), station, @"elite");
        NSMutableArray *dests = [NSMutableArray array];
        for (DStationDef *dest in _stations) if (![dest.identifier isEqualToString:station]) [dests addObject:dest];
        DStationDef *dest = dests.count ? dests[h % dests.count] : here;
        int tier = (int)[self ratingTier];
        int reward = 420 + (tier - 5) * 80 + (int)(h % 40);
        reward = [self contractReward:reward at:station];
        [jobs addObject:@{
            @"id": [NSString stringWithFormat:@"%@-%d-elite", station, _contractEpoch],
            @"type": @"cargo",
            @"from": station,
            @"to": dest.identifier,
            @"commodity": @"computers",
            @"tonnes": @(3 + (tier >= 7 ? 1 : 0)),
            @"reward": @(reward),
            @"seconds": @280,
            @"waypoint": @"",
            @"elite": @YES,
        }];
    }
    return jobs;
}

- (BOOL)acceptContract:(NSDictionary *)job error:(NSString **)error {
    if (_activeContract) return [self fail:error message:@"driftline.error.busy"];
    if (![job isKindOfClass:NSDictionary.class] || ![job[@"id"] length]) return [self fail:error message:@"driftline.error.lot"];
    _activeContract = [job copy];
    _contractLeft = [job[@"seconds"] floatValue];
    _contractReady = NO;
    return YES;
}

- (BOOL)cancelContract {
    if (!_activeContract) return NO;
    [self changeContractReputation:_activeContract success:NO];
    _activeContract = nil;
    _contractLeft = 0;
    _contractReady = NO;
    _contractEpoch++;
    return YES;
}

- (BOOL)claimBountyContract:(NSString *)identifier error:(NSString **)error {
    if (!identifier.length || ![_activeContract[@"type"] isEqualToString:@"bounty"] ||
        ![_activeContract[@"id"] isEqualToString:identifier] || _contractLeft <= 0)
        return [self fail:error message:@"driftline.error.contract"];
    int reward=[_activeContract[@"reward"] intValue];
    if (reward < 0 || (int64_t)_ledger.credits+reward>INT_MAX)
        return [self fail:error message:@"driftline.error.lot"];
    _ledger.credits+=reward;
    _profit=DLedgerInt((int64_t)_profit+reward);
    _bountiesClaimed++;_contractsDone++;
    // A normal verified player kill supplies 8 points; keep the existing
    // total of 28 for a successful bounty, without granting NPC kill credit.
    [self addRating:20];
    [self changeContractReputation:_activeContract success:YES];
    _activeContract = nil;
    _contractLeft = 0;
    _contractReady = NO;
    _contractEpoch++;
    return YES;
}

- (BOOL)contractCompletableAt:(NSString *)station waypointReady:(BOOL)waypointReady {
    if (!_activeContract || !station.length) return NO;
    NSString *type = _activeContract[@"type"];
    NSString *dest = _activeContract[@"to"];
    if ([type isEqualToString:@"patrol"])
        return waypointReady && [station isEqualToString:_activeContract[@"from"]];
    // Bounties settle through a verified sector encounter, never a generic
    // board turn-in or a stale saved waypoint flag.
    if ([type isEqualToString:@"bounty"])
        return NO;
    if (![station isEqualToString:dest]) return NO;
    if ([type isEqualToString:@"courier"]) return YES;
    NSString *commodity = _activeContract[@"commodity"];
    int tonnes = [_activeContract[@"tonnes"] intValue];
    return [_ledger quantityOf:commodity onShip:_ledger.ship] >= tonnes;
}

- (BOOL)completeContractAt:(NSString *)station waypointReady:(BOOL)waypointReady error:(NSString **)error {
    if (![self contractCompletableAt:station waypointReady:waypointReady])
        return [self fail:error message:@"driftline.error.contract"];
    NSString *type = _activeContract[@"type"];
    NSDictionary *contract = _activeContract;
    int reward = [_activeContract[@"reward"] intValue];
    if (reward < 0 || (int64_t)_ledger.credits+reward>INT_MAX) return [self fail:error message:@"driftline.error.lot"];
    int64_t net = reward;
    BOOL unknownCost = NO;
    if ([type isEqualToString:@"cargo"] || [type isEqualToString:@"smuggle"]) {
        NSString *commodity = _activeContract[@"commodity"];
        int tonnes = [_activeContract[@"tonnes"] intValue];
        int have = [_ledger quantityOf:commodity onShip:_ledger.ship];
        if (tonnes <= 0 || have < tonnes) return [self fail:error message:@"driftline.error.hold"];
        NSArray *costs = [self consumeCargo:commodity tonnes:tonnes onShip:_ledger.ship];
        for (id cost in costs) {
            if (cost == NSNull.null) unknownCost = YES;
            else net -= [cost intValue];
        }
    }
    _ledger.credits += reward;
    // If any delivered cost is unknown, record no unproven positive margin.
    _profit = DLedgerInt((int64_t)_profit+(unknownCost ? MIN(0, net) : net));
    _contractsDone++;
    [self addRating:[_activeContract[@"elite"] boolValue] ? 24 : 12];
    [self changeContractReputation:contract success:YES];
    _activeContract = nil;
    _contractLeft = 0;
    _contractReady = NO;
    _contractEpoch++;
    return YES;
}

- (void)noteTradeProfit:(int)profit {
    _profit += profit;
}

- (void)resetCareer {
    [self resetLedger];
    [self rebuildMarkets];
    _heat = 0;
    _bounty = 0;
    _heatCool = 0;
    _contractEpoch = 0;
    _contractLeft = 0;
    _contractReady = NO;
    _activeContract = nil;
    _trades = 0;
    _profit = 0;
    _contractsDone = 0;
    _piratesDestroyed = 0;
    _bountiesClaimed = 0;
    _ratingPoints = 0;
    [_hulls removeAllObjects];
    [_paints removeAllObjects];
    _eventEpoch = 0;
    _eventLeft = 96.f;
    [_factionReputation removeAllObjects];
    [self rebuildMarkets];
}

- (BOOL)paintShip:(NSString *)ship livery:(NSString *)livery atStation:(NSString *)station error:(NSString **)error {
    if (![self fitNamed:ship] || ![self liveryNamed:livery]) return [self fail:error message:@"driftline.error.ship"];
    if (![self ownsShip:ship]) return [self fail:error message:@"driftline.error.unowned"];
    BOOL same = [[self liveryForShip:ship] isEqualToString:livery];
    BOOL spray = [station isEqualToString:@"freeport"] && _heat > 0;
    if (same && !spray) return [self fail:error message:@"driftline.error.painted"];
    if (![self payCredits:[self paintCost] error:error]) return NO;
    if (!_paints) _paints = [NSMutableDictionary dictionary];
    _paints[ship] = livery;
    if (spray) {
        int drop = _heat >= 2 ? 2 : 1;
        _heat = MAX(0, _heat - drop);
        _bounty = MAX(0, _bounty - drop * 40);
        if (_heat <= 0) { _bounty = 0; _heatCool = 0; }
    }
    return YES;
}

- (NSDictionary *)brokerIntelAt:(NSString *)station {
    if (_heat >= 3) {
        return @{@"kind": @"patrol", @"station": station.length ? station : @"drift"};
    }
    NSDictionary *event = [self activeEvent];
    NSDictionary *route = [self bestRouteFrom:station.length ? station : @"drift"];
    NSDictionary *hot = nil;
    int hotProfit = 0;
    DMarket *free = [self marketAt:@"freeport"];
    for (DCommodity *good in _commodities) {
        if (good.legality == DLegal) continue;
        DQuote *buy = [free quoteFor:good.identifier];
        if (!buy || buy.stock <= 0) continue;
        for (DStationDef *dest in _stations) {
            if ([dest.identifier isEqualToString:@"freeport"]) continue;
            DQuote *sell = [[self marketAt:dest.identifier] quoteFor:good.identifier];
            int profit = sell.price - buy.price;
            if (profit > hotProfit) {
                hotProfit = profit;
                hot = @{@"commodity": good.identifier, @"from": @"freeport", @"to": dest.identifier, @"profit": @(profit)};
            }
        }
    }
    if (event) {
        NSMutableDictionary *intel = [event mutableCopy];
        intel[@"kind"] = @"event";
        if (route) intel[@"route"] = route;
        if (hot) intel[@"hot"] = hot;
        return intel;
    }
    if (hot) return @{@"kind": @"hot", @"hot": hot};
    if (route) return @{@"kind": @"route", @"route": route};
    return @{@"kind": @"quiet"};
}

- (NSString *)crewRemark {
    float hull = [self hullForShip:_ledger.ship];
    float maxHull = [self maxHullForShip:_ledger.ship];
    int load = [_ledger tonnageOnShip:_ledger.ship];
    int hold = [self cargoCapacityForShip:_ledger.ship];
    if (_heat >= 3) return @"driftline.crew.heat";
    if (maxHull > 0 && hull / maxHull < 0.4f) return @"driftline.crew.hull";
    if (hold > 0 && load >= hold) return @"driftline.crew.full";
    if (load <= 0) return @"driftline.crew.empty";
    if ([self ratingTier] >= 8) return @"driftline.crew.elite";
    if ([self ratingTier] >= 5) return @"driftline.crew.rated";
    return @"driftline.crew.ready";
}

- (int)ratingPoints { return _ratingPoints; }

- (NSInteger)ratingTier {
    NSInteger tier = 0;
    for (int i = 0; i < 9; i++) if (_ratingPoints >= kRatingNeed[i]) tier = i;
    return tier;
}

- (NSString *)ratingKey { return DRatingKeys()[[self ratingTier]]; }

- (BOOL)addRating:(int)points {
    if (points <= 0) return NO;
    NSInteger before = [self ratingTier];
    _ratingPoints = DLedgerInt((int64_t)_ratingPoints+points);
    return [self ratingTier] > before;
}

- (float)baseHullForShip:(NSString *)ship {
    // The inherited game already defines the actual hull strength of each
    // fitted craft (e.g. interceptor 1, gunship 1.4, courier 2.5 hull units).
    // Driftline uses hundredths of that same authored, visible statistic.
    const ShipDef *def=ShipDefNamed(ship);
    return def&&isfinite(def->hull)&&def->hull>0?100.f*def->hull:100.f;
}

- (float)maxHullForShip:(NSString *)ship {
    float hull = [self baseHullForShip:ship];
    for (NSString *identifier in [self upgradeSetForShip:ship]) {
        DUpgrade *upgrade = [self upgradeNamed:identifier];
        if (upgrade.grip > 1.f) hull *= upgrade.grip;
    }
    return hull;
}

- (float)hullForShip:(NSString *)ship {
    if (!_hulls) _hulls = [NSMutableDictionary dictionary];
    NSNumber *saved = _hulls[ship];
    float maxHull = [self maxHullForShip:ship];
    if (!saved) return maxHull;
    return clampf(saved.floatValue, 0, maxHull);
}

- (void)setHull:(float)hull onShip:(NSString *)ship {
    if (!ship.length) return;
    if (!_hulls) _hulls = [NSMutableDictionary dictionary];
    _hulls[ship] = @(clampf(hull, 0, [self maxHullForShip:ship]));
}

- (BOOL)damageHull:(float)amount onShip:(NSString *)ship {
    float next = [self hullForShip:ship] - MAX(0, amount);
    [self setHull:next onShip:ship];
    return next <= 0;
}

- (int)repairCostForShip:(NSString *)ship {
    float maxHull = [self maxHullForShip:ship];
    float missing = MAX(0, maxHull - [self hullForShip:ship]);
    if (missing < 0.5f) return 0;
    return MAX(12, (int)lroundf(missing / maxHull * 90.f));
}

- (BOOL)repairHullOnShip:(NSString *)ship error:(NSString **)error {
    int cost = [self repairCostForShip:ship];
    if (cost <= 0) return [self fail:error message:@"driftline.error.sound"];
    if (![self payCredits:cost error:error]) return NO;
    [self setHull:[self maxHullForShip:ship] onShip:ship];
    return YES;
}

- (BOOL)addCargo:(NSString *)commodity tonnes:(int)tonnes error:(NSString **)error {
    return [self addCargo:commodity tonnes:tonnes acquisitionCosts:nil error:error];
}

- (BOOL)addCargo:(NSString *)commodity tonnes:(int)tonnes acquisitionCosts:(NSArray *)costs error:(NSString **)error {
    DCommodity *good = [self commodityNamed:commodity];
    if (!good || tonnes <= 0) return [self fail:error message:@"driftline.error.lot"];
    if ((int64_t)tonnes * good.mass > self.freeCargoSpace)
        return [self fail:error message:@"driftline.error.full"];
    if (costs) {
        if (costs.count != (NSUInteger)tonnes) return [self fail:error message:@"driftline.error.lot"];
        for (id cost in costs) if (!DCargoCostValid(cost)) return [self fail:error message:@"driftline.error.lot"];
    } else {
        NSMutableArray *salvage = [NSMutableArray arrayWithCapacity:(NSUInteger)tonnes];
        for (int i=0; i<tonnes; ++i) [salvage addObject:@0];
        costs = salvage;
    }
    [self appendCargo:commodity costs:costs onShip:_ledger.ship];
    return YES;
}

- (void)clearHoldOnShip:(NSString *)ship {
    [[_ledger holdForShip:ship] removeAllObjects];
    [_cargoUnitCosts removeObjectForKey:ship];
}

- (int)rescueFee {
    return MIN(_ledger.credits, MAX(40, _ledger.credits / 10));
}

- (void)tickContract:(float)dt {
    if (!_activeContract || dt <= 0) return;
    _contractLeft -= dt;
    if (_contractLeft > 0) return;
    [self changeContractReputation:_activeContract success:NO];
    _activeContract = nil;
    _contractLeft = 0;
    _contractReady = NO;
    _contractEpoch++;
}

- (NSDictionary *)saveState {
    NSMutableDictionary *holds = [NSMutableDictionary dictionary];
    NSMutableDictionary *costs = [NSMutableDictionary dictionary];
    [_ledger.holds enumerateKeysAndObjectsUsingBlock:^(NSString *ship, NSDictionary *hold, BOOL *stop) {
        holds[ship] = [hold copy];
        NSMutableDictionary *rows = [NSMutableDictionary dictionary];
        for (NSString *commodity in hold) rows[commodity] = [self cargoAcquisitionCosts:commodity onShip:ship];
        if (rows.count) costs[ship] = rows;
    }];
    NSMutableDictionary *markets = [NSMutableDictionary dictionary];
    [_markets enumerateKeysAndObjectsUsingBlock:^(NSString *station, DMarket *market, BOOL *stop) {
        NSMutableDictionary *quotes = [NSMutableDictionary dictionary];
        for (DQuote *quote in market.quotes) quotes[quote.commodity] = @{@"price": @(quote.price), @"stock": @(quote.stock)};
        markets[station] = quotes;
    }];
    NSMutableDictionary *upgrades = [NSMutableDictionary dictionary];
    [_ledger.upgrades enumerateKeysAndObjectsUsingBlock:^(NSString *ship, NSSet *set, BOOL *stop) {
        upgrades[ship] = set.allObjects;
    }];
    return @{
        @"credits": @(_ledger.credits),
        @"ship": _ledger.ship ?: @"",
        @"holds": holds,
        @"cargoUnitCosts": costs,
        @"markets": markets,
        @"owned": _ledger.owned.allObjects,
        @"upgrades": upgrades,
        @"heat": @(_heat),
        @"bounty": @(_bounty),
        @"heatCool": @(_heatCool),
        @"contractEpoch": @(_contractEpoch),
        @"contractLeft": @(_contractLeft),
        @"contractReady": @(_contractReady),
        @"contract": _activeContract ?: @{},
        @"trades": @(_trades),
        @"profit": @(_profit),
        @"contractsDone": @(_contractsDone),
        @"piratesDestroyed": @(_piratesDestroyed),
        @"bountiesClaimed": @(_bountiesClaimed),
        @"ratingPoints": @(_ratingPoints),
        @"hulls": _hulls ?: @{},
        @"hullProfile": @1,
        @"paints": _paints ?: @{},
        @"eventEpoch": @(_eventEpoch),
        @"eventLeft": @(_eventLeft),
        @"factionReputation": [_factionReputation copy] ?: @{},
    };
}

- (BOOL)loadState:(NSDictionary *)state {
    if (![state isKindOfClass:NSDictionary.class]) return NO;
    // Valid historical fleets carry at most a few dozen units. Reject absurd
    // corrupt quantities before mutating the ledger, rather than dropping a
    // valid older overloaded hold or allocating an unbounded receipt array.
    NSDictionary *receiptHolds = JSONObject(state, @"holds");
    for (DShipFit *fit in _fleet) {
        id saved = receiptHolds[fit.identifier];
        if (![saved isKindOfClass:NSDictionary.class]) continue;
        for (NSString *commodity in saved) {
            id qty = saved[commodity];
            if ([self commodityNamed:commodity] && [qty isKindOfClass:NSNumber.class]) {
                double n=[qty doubleValue];
                if (!isfinite(n) || n<0 || n>4096 || floor(n)!=n) return NO;
            }
        }
    }
    _ledger.credits = JSONInt(state, @"credits", _startingCredits);
    _heat = MAX(0, MIN(5, JSONInt(state, @"heat", 0)));
    _bounty = MAX(0, JSONInt(state, @"bounty", 0));
    _heatCool = JSONFloat(state, @"heatCool", 0);
    _contractEpoch = MAX(0, JSONInt(state, @"contractEpoch", 0));
    _contractLeft = JSONFloat(state, @"contractLeft", 0);
    _contractReady = JSONBool(state, @"contractReady", false);
    NSDictionary *job = JSONObject(state, @"contract");
    _activeContract = job[@"id"] ? job : nil;
    _trades = MAX(0, JSONInt(state, @"trades", 0));
    _profit = JSONInt(state, @"profit", 0);
    _contractsDone = MAX(0, JSONInt(state, @"contractsDone", 0));
    _piratesDestroyed = MAX(0, JSONInt(state, @"piratesDestroyed", 0));
    _bountiesClaimed = MAX(0, JSONInt(state, @"bountiesClaimed", 0));
    if (state[@"ratingPoints"]) _ratingPoints = MAX(0, JSONInt(state, @"ratingPoints", 0));
    else _ratingPoints = _piratesDestroyed * 8 + _bountiesClaimed * 8 + _contractsDone * 12 + MAX(0, _profit) / 40;

    _factionReputation = [NSMutableDictionary dictionary];
    NSDictionary *savedReputation = JSONObject(state, @"factionReputation");
    [savedReputation enumerateKeysAndObjectsUsingBlock:^(NSString *faction, id value, BOOL *stop) {
        if (![faction isKindOfClass:NSString.class] || !faction.length || ![value isKindOfClass:NSNumber.class]) return;
        double raw = [value doubleValue];
        if (!isfinite(raw)) return;
        int reputation = raw <= -100 ? -100 : raw >= 100 ? 100 : (int)raw;
        _factionReputation[faction] = @(reputation);
    }];

    if (!_paints) _paints = [NSMutableDictionary dictionary];
    [_paints removeAllObjects];
    NSDictionary *paints = JSONObject(state, @"paints");
    [paints enumerateKeysAndObjectsUsingBlock:^(NSString *ship, NSString *livery, BOOL *stop) {
        if ([self fitNamed:ship] && [self liveryNamed:livery]) _paints[ship] = livery;
    }];
    _eventEpoch = MAX(0, JSONInt(state, @"eventEpoch", 0));
    _eventLeft = JSONFloat(state, @"eventLeft", 96.f);
    if (_eventLeft <= 0) _eventLeft = 96.f;
    NSString *ship = JSONString(state, @"ship");
    if (ship.length && [self fitNamed:ship]) _ledger.ship = ship;
    [_ledger.owned removeAllObjects];
    NSArray *owned = [state[@"owned"] isKindOfClass:NSArray.class] ? state[@"owned"] : @[];
    for (NSString *identifier in owned) if ([self fitNamed:identifier]) [_ledger.owned addObject:identifier];
    if (_ledger.ship.length) [_ledger.owned addObject:_ledger.ship];
    [_ledger.upgrades removeAllObjects];
    NSDictionary *savedUpgrades = JSONObject(state, @"upgrades");
    [savedUpgrades enumerateKeysAndObjectsUsingBlock:^(NSString *identifier, NSArray *rows, BOOL *stop) {
        if (![self fitNamed:identifier] || ![rows isKindOfClass:NSArray.class]) return;
        NSMutableSet *set = [self upgradeSetForShip:identifier];
        for (NSString *upgrade in rows) if ([self upgradeNamed:upgrade]) [set addObject:upgrade];
    }];
    // Restore after the saved upgrades, so a partially damaged plated hull
    // is never clamped by the previous in-memory ship's armour state.
    if(!_hulls)_hulls=[NSMutableDictionary dictionary];
    [_hulls removeAllObjects];
    NSDictionary *hulls=JSONObject(state,@"hulls");
    BOOL legacyHullProfile=!state[@"hullProfile"];
    [hulls enumerateKeysAndObjectsUsingBlock:^(NSString *ship,NSNumber *value,BOOL *stop){
        if(![self fitNamed:ship]||![value isKindOfClass:NSNumber.class]||!isfinite(value.floatValue))return;
        float actual=value.floatValue;
        // The original ledger used base 100 for every fit. Maintain the
        // physical percentage of damage when opening that older document.
        if(legacyHullProfile)actual*=[self baseHullForShip:ship]/100.f;
        _hulls[ship]=@(clampf(actual,0,[self maxHullForShip:ship]));
    }];
    NSDictionary *holds = JSONObject(state, @"holds");
    NSDictionary *savedCosts = JSONObject(state, @"cargoUnitCosts");
    _cargoUnitCosts = [NSMutableDictionary dictionary];
    [_ledger.holds removeAllObjects];
    for (DShipFit *fit in _fleet) {
        NSMutableDictionary *hold = [_ledger holdForShip:fit.identifier];
        NSDictionary *saved = [holds[fit.identifier] isKindOfClass:NSDictionary.class] ? holds[fit.identifier] : @{};
        [saved enumerateKeysAndObjectsUsingBlock:^(NSString *commodity, NSNumber *qty, BOOL *stop) {
            if ([self commodityNamed:commodity] && [qty isKindOfClass:NSNumber.class] && qty.intValue > 0) {
                hold[commodity] = @(qty.intValue);
                NSMutableArray *rows = [self unitCosts:commodity onShip:fit.identifier];
                NSDictionary *byCommodity = [savedCosts[fit.identifier] isKindOfClass:NSDictionary.class] ? savedCosts[fit.identifier] : nil;
                NSArray *savedRows = [byCommodity[commodity] isKindOfClass:NSArray.class] ? byCommodity[commodity] : nil;
                if (savedRows.count == rows.count) {
                    BOOL valid = YES;
                    for (id value in savedRows) if (!DCargoCostValid(value)) { valid = NO; break; }
                    if (valid) [rows setArray:savedRows];
                }
            }
        }];
    }
    NSDictionary *markets = JSONObject(state, @"markets");
    [markets enumerateKeysAndObjectsUsingBlock:^(NSString *station, NSDictionary *quotes, BOOL *stop) {
        DMarket *market = [self marketAt:station];
        if (!market || ![quotes isKindOfClass:NSDictionary.class]) return;
        [quotes enumerateKeysAndObjectsUsingBlock:^(NSString *commodity, NSDictionary *row, BOOL *stop2) {
            DQuote *quote = [market quoteFor:commodity];
            if (!quote || ![row isKindOfClass:NSDictionary.class]) return;
            quote.price = MAX(1, JSONInt(row, @"price", quote.price));
            quote.stock = MAX(0, JSONInt(row, @"stock", quote.stock));
        }];
    }];
    if (!markets.count) [self rebuildMarkets];
    else if (state[@"eventEpoch"] == nil) [self applyActiveEvent];
    return YES;
}

NSString *DCargoCommodityForSlot(DLedger *ledger, NSString *ship, int slot, int visibleSlots) {
    if (!ledger || !ship.length || slot < 0 || visibleSlots <= 0) return nil;
    int tonnage = [ledger tonnageOnShip:ship];
    if (tonnage <= 0 || slot >= visibleSlots) return nil;
    int tonne = MIN(tonnage - 1, (slot * tonnage) / visibleSlots);
    NSDictionary *hold = [ledger holdForShip:ship];
    NSArray *keys = [hold.allKeys sortedArrayUsingSelector:@selector(compare:)];
    int cursor = 0;
    for (NSString *commodity in keys) {
        int qty = [hold[commodity] intValue];
        if (tonne < cursor + qty) return commodity;
        cursor += qty;
    }
    return keys.lastObject;
}

@end
