#import "../Racing.h"

NSNotificationName const ProfileDidChange = @"ProfileDidChange";
@implementation OwnedCar
- (instancetype)initWithLoadout:(Loadout *)loadout {
    if ((self = [super init])) {
        _id = NSUUID.UUID;
        _loadout = [loadout copy];
    }
    return self;
}
- (CarDesign *)design {
    return _loadout.design;
}
- (id)copyWithZone:(NSZone *)zone {
    OwnedCar *car = [[[self class] allocWithZone:zone] initWithLoadout:_loadout];
    car.id = _id;
    return car;
}
@end

@implementation Profile {
    NSString *_driver;
    BOOL _hasStartedRace;
    NSInteger _credits, _wins, _races, _earnings, _streetRound;
    BOOL _kingBeaten, _assist, _haptics;
    NSMutableArray<OwnedCar *> *_cars;
    NSUUID *_selected;
    NSMutableSet<NSNumber *> *_parts;
    NSMutableSet<NSString *> *_won;
    NSMutableSet<NSString *> *_creditTransactions;
}
+ (NSURL *)url {
    return [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                 inDomains:NSUserDomainMask]
                .firstObject URLByAppendingPathComponent:@"Arcline/profile.json"];
}
+ (Profile *)shared {
    static Profile *p;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ p = [self loadProfile]; });
    return p;
}
- (instancetype)init {
    if ((self = [super init])) {
        _driver = @"DRIVER";
        _credits = EconomyStartingCredits;
        _cars = [NSMutableArray array];
        _parts = [NSMutableSet set];
        _won = [NSMutableSet set];
        _assist = YES;
        _haptics = YES;
    }
    return self;
}
+ (Profile *)loadProfile {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSData *data = [NSData dataWithContentsOfURL:self.url] ?: [defaults dataForKey:@"profile.v1"];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    Profile *profile = [self fromJSONObject:object];
    if (profile) return profile;
    profile = [self new];
    id assist = [defaults objectForKey:@"menu.assist"];
    if (assist) profile->_assist = [assist boolValue];
    OwnedCar *starter = [[OwnedCar alloc] initWithLoadout:[Loadout custom:[GarageBuild loadFrom:defaults]]];
    [profile->_cars addObject:starter];
    profile->_selected = starter.id;
    return profile;
}
+ (Profile *)fromJSONObject:(id)object {
    if (![object isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *d = object;
    if (![d[@"driver"] isKindOfClass:NSString.class] || ![d[@"cars"] isKindOfClass:NSArray.class] ||
        ![d[@"parts"] isKindOfClass:NSArray.class] || ![d[@"won"] isKindOfClass:NSArray.class])
        return nil;
    for (NSString *key in @[
             @"credits", @"wins", @"races", @"earnings", @"streetRound", @"kingBeaten", @"assist", @"haptics"
         ])
        if (![d[key] isKindOfClass:NSNumber.class]) return nil;
    Profile *p = [self new];
    p->_driver = [d[@"driver"] copy];
    p->_credits = [d[@"credits"] integerValue];
    p->_wins = [d[@"wins"] integerValue];
    p->_hasStartedRace = [d[@"hasStartedRace"] isEqual:@YES];
    p->_races = [d[@"races"] integerValue];
    p->_earnings = [d[@"earnings"] integerValue];
    p->_streetRound = [d[@"streetRound"] integerValue];
    p->_kingBeaten = [d[@"kingBeaten"] boolValue];
    p->_assist = [d[@"assist"] boolValue];
    p->_haptics = [d[@"haptics"] boolValue];
    for (id car in d[@"cars"]) {
        if (![car isKindOfClass:NSDictionary.class] || ![car[@"id"] isKindOfClass:NSString.class]) return nil;
        NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:car[@"id"]];
        Loadout *loadout = LoadoutFromJSONObject(car[@"loadout"]);
        if (!uuid || !loadout) return nil;
        OwnedCar *owned = [[OwnedCar alloc] initWithLoadout:loadout];
        owned.id = uuid;
        [p->_cars addObject:owned];
    }
    id selected = d[@"selected"];
    if (selected && selected != NSNull.null) {
        if (![selected isKindOfClass:NSString.class] ||
            !(p->_selected = [[NSUUID alloc] initWithUUIDString:selected]))
            return nil;
    }
    for (id part in d[@"parts"]) {
        CarPart value;
        if (![part isKindOfClass:NSString.class] || !CarPartFromString(part, &value)) return nil;
        [p->_parts addObject:@(value)];
    }
    for (id won in d[@"won"]) {
        if (![won isKindOfClass:NSString.class]) return nil;
        [p->_won addObject:won];
    }
    id transactions = d[@"creditTransactions"];
    if (transactions && transactions != NSNull.null) {
        if (![transactions isKindOfClass:NSArray.class]) return nil;
        p->_creditTransactions = [NSMutableSet set];
        for (id t in transactions) {
            if (![t isKindOfClass:NSString.class]) return nil;
            [p->_creditTransactions addObject:t];
        }
    }
    return p;
}
- (NSDictionary *)jsonObject {
    NSMutableArray *cars = [NSMutableArray array], *parts = [NSMutableArray array];
    for (OwnedCar *car in _cars)
        [cars addObject:@{@"id" : car.id.UUIDString, @"loadout" : LoadoutJSONObject(car.loadout)}];
    for (NSNumber *part in _parts) [parts addObject:CarPartString(part.integerValue)];
    NSMutableDictionary *d = [@{
        @"driver" : _driver,
        @"credits" : @(_credits),
        @"cars" : cars,
        @"parts" : parts,
        @"wins" : @(_wins),
        @"hasStartedRace" : @(self.hasStartedRace),
        @"races" : @(_races),
        @"earnings" : @(_earnings),
        @"won" : _won.allObjects,
        @"streetRound" : @(_streetRound),
        @"kingBeaten" : @(_kingBeaten),
        @"assist" : @(_assist),
        @"haptics" : @(_haptics)
    } mutableCopy];
    if (_selected) d[@"selected"] = _selected.UUIDString;
    if (_creditTransactions) d[@"creditTransactions"] = _creditTransactions.allObjects;
    return d;
}
- (BOOL)persist:(NSError **)error {
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.jsonObject options:0 error:error];
    if (!data) return NO;
    NSURL *url = Profile.url;
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:error])
        return NO;
    return [data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (void)notify {
    [NSNotificationCenter.defaultCenter postNotificationName:ProfileDidChange object:self];
}
- (void)save {
    NSError *error = nil;
    if (![self persist:&error]) NSLog(@"Arcline profile write failed: %@", error.localizedDescription);
    [self notify];
}
- (BOOL)deliverPurchasedCredits:(NSInteger)amount transaction:(NSString *)transaction {
    if ([_creditTransactions containsObject:transaction]) return YES;
    NSInteger before = _credits;
    NSMutableSet *previous = [_creditTransactions mutableCopy];
    _credits += amount;
    if (!_creditTransactions) _creditTransactions = [NSMutableSet set];
    [_creditTransactions addObject:transaction];
    if (![self persist:nil]) {
        _credits = before;
        _creditTransactions = previous;
        return NO;
    }
    [self notify];
    return YES;
}
- (BOOL)hasCreditPurchases {
    return _creditTransactions.count > 0;
}
- (BOOL)hasStartedRace {
    return _hasStartedRace || _races > 0;
}
- (void)markRaceStarted {
    if (self.hasStartedRace) return;
    _hasStartedRace = YES;
    [self save];
}
- (void)reset {
    _hasStartedRace = NO;
    if (self.hasCreditPurchases) {
        _wins = 0;
        _races = 0;
        _earnings = 0;
        [_won removeAllObjects];
        _streetRound = 0;
        _kingBeaten = NO;
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"garage.build.v1"];
        OwnedCar *starter = [[OwnedCar alloc]
            initWithLoadout:[Loadout custom:[GarageBuild loadFrom:NSUserDefaults.standardUserDefaults]]];
        _driver = @"DRIVER";
        _credits = EconomyStartingCredits;
        _cars = [NSMutableArray arrayWithObject:starter];
        _selected = starter.id;
        _parts = [NSMutableSet set];
        _won = [NSMutableSet set];
        _wins = 0;
        _races = 0;
        _earnings = 0;
        _streetRound = 0;
        _kingBeaten = NO;
        _assist = YES;
        _haptics = YES;
        _creditTransactions = nil;
    }
    [self save];
}
- (NSString *)driver {
    return _driver;
}
- (void)setDriver:(NSString *)driver {
    NSString *upper = driver.uppercaseString;
    __block NSUInteger end = 0, count = 0;
    [upper
        enumerateSubstringsInRange:NSMakeRange(0, upper.length)
                           options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *substring, NSRange range, NSRange enclosingRange, BOOL *stop) {
                            end = NSMaxRange(range);
                            if (++count == 14) *stop = YES;
                        }];
    _driver = [upper substringToIndex:end];
    [self save];
}
- (NSInteger)credits {
    return _credits;
}
- (NSInteger)wins {
    return _wins;
}
- (NSInteger)races {
    return _races;
}
- (NSInteger)earnings {
    return _earnings;
}
- (NSInteger)streetRound {
    return _streetRound;
}
- (BOOL)kingBeaten {
    return _kingBeaten;
}
- (BOOL)assist {
    return _assist;
}
- (BOOL)haptics {
    return _haptics;
}
- (void)setAssist:(BOOL)v {
    _assist = v;
    [self save];
}
- (void)setHaptics:(BOOL)v {
    _haptics = v;
    [self save];
}
- (NSArray<OwnedCar *> *)cars {
    return [[NSArray alloc] initWithArray:_cars copyItems:YES];
}
- (OwnedCar *)selectedCar {
    for (OwnedCar *car in _cars)
        if ([car.id isEqual:_selected]) return [car copy];
    return [_cars.firstObject copy];
}
- (NSInteger)selectedIndex {
    NSUInteger index = [_cars indexOfObjectPassingTest:^BOOL(OwnedCar *car, NSUInteger idx, BOOL *stop) {
        return [car.id isEqual:self.selectedCar.id];
    }];
    return index == NSNotFound ? 0 : (NSInteger)index;
}
- (void)select:(NSUUID *)identifier {
    if ([_selected isEqual:identifier]) return;
    _selected = [identifier copy];
    [self save];
}
- (BOOL)owns:(CarPart)part {
    return CarPartPrice(part) == 0 || [_parts containsObject:@(part)];
}
- (BOOL)ownsBlueprint:(Blueprint)b {
    for (OwnedCar *car in _cars) {
        Loadout *l = car.loadout;
        Blueprint a = l.blueprint;
        if (l.hasBlueprint && a.seed == b.seed && a.focus == b.focus && a.hue == b.hue &&
            a.budget == b.budget)
            return YES;
    }
    return NO;
}
- (BOOL)hasWon:(CircuitEvent *)event {
    return [self hasWonID:event.id];
}
- (BOOL)hasWonID:(NSString *)identifier {
    return [_won containsObject:identifier];
}
- (void)earn:(NSInteger)amount {
    if (amount <= 0) return;
    _credits += amount;
    _earnings += amount;
    [self save];
}
- (BOOL)spend:(NSInteger)price rank:(NSInteger)rank limit:(NSInteger)limit {
    int64_t balance = 0;
    if (!ShopCheckout(_credits, price, rank, limit, &balance)) return NO;
    _credits = (NSInteger)balance;
    return YES;
}
- (BOOL)buy:(DealerCar)car {
    if ([self ownsBlueprint:car.blueprint] || ![self spend:DealerCarPrice(car) rank:0 limit:1]) return NO;
    OwnedCar *owned = [[OwnedCar alloc] initWithLoadout:[Loadout generated:car.blueprint]];
    [_cars addObject:owned];
    _selected = owned.id;
    [self save];
    return YES;
}
- (NSUInteger)indexOf:(NSUUID *)identifier {
    return [_cars indexOfObjectPassingTest:^BOOL(OwnedCar *car, NSUInteger idx, BOOL *stop) {
        return [car.id isEqual:identifier];
    }];
}
- (NSNumber *)sell:(NSUUID *)identifier {
    NSUInteger i = [self indexOf:identifier];
    if (_cars.count <= 1 || i == NSNotFound) return nil;
    NSInteger value = _cars[i].loadout.resale;
    [_cars removeObjectAtIndex:i];
    if ([_selected isEqual:identifier]) _selected = _cars[0].id;
    _credits += value;
    [self save];
    return @(value);
}
- (BOOL)upgrade:(NSUUID *)identifier kind:(UpgradeKind)kind {
    NSUInteger i = [self indexOf:identifier];
    if (i == NSNotFound) return NO;
    Loadout *l = _cars[i].loadout;
    NSInteger level = [l level:kind];
    if (![self spend:UpgradeKindPrice(kind, level) rank:level limit:UpgradeKindMaxLevel]) return NO;
    NSMutableArray *u = [l.upgrades mutableCopy];
    while (u.count < UpgradeKindAllCases().count) [u addObject:@0];
    u[kind] = @(level + 1);
    l.upgrades = u;
    [self save];
    return YES;
}
+ (NSInteger)costOf:(GarageBuild *)build owned:(NSSet<NSNumber *> *)owned {
    NSMutableSet *parts = [NSMutableSet set];
    for (NSNumber *slot in CarSlotAllCases()) {
        CarPart part;
        if ([build partAt:slot.integerValue result:&part] && CarPartPrice(part) > 0 &&
            ![owned containsObject:@(part)])
            [parts addObject:@(part)];
    }
    NSInteger cost = 0;
    for (NSNumber *part in parts) cost += CarPartPrice(part.integerValue);
    return cost;
}
- (NSInteger)costOf:(GarageBuild *)build {
    return [Profile costOf:build owned:_parts];
}
- (BOOL)apply:(GarageBuild *)build to:(NSUUID *)identifier {
    NSUInteger i = [self indexOf:identifier];
    if (i == NSNotFound || ![self spend:[self costOf:build] rank:0 limit:1]) return NO;
    for (NSNumber *slot in CarSlotAllCases()) {
        CarPart part;
        if ([build partAt:slot.integerValue result:&part]) [_parts addObject:@(part)];
    }
    _cars[i].loadout.build = [build copy];
    [build saveTo:NSUserDefaults.standardUserDefaults];
    [self save];
    return YES;
}
- (ProfilePrize)recordEvent:(CircuitEvent *)event position:(NSInteger)position {
    _races++;
    NSInteger prize = [event payoutPosition:position], bonus = 0;
    if (position == 1) {
        _wins++;
        if (![_won containsObject:event.id]) {
            [_won addObject:event.id];
            bonus = EconomyRound(event.purse * .5f);
        }
    }
    _credits += prize + bonus;
    _earnings += prize + bonus;
    [self save];
    return (ProfilePrize){prize, bonus};
}
- (NSInteger)recordChallenger:(Challenger *)challenger won:(BOOL)won {
    _races++;
    _streetRound++;
    NSInteger prize = 0;
    if (won) {
        _wins++;
        if (!challenger.isKing || !_kingBeaten) prize = challenger.victoryPrize;
        if (challenger.isKing) _kingBeaten = YES;
    }
    _credits += prize;
    _earnings += prize;
    [self save];
    return prize;
}
- (NSInteger)recordOnlinePosition:(NSInteger)position finished:(BOOL)finished {
    NSInteger prize = RacePrizesLAN(position, finished);
    [self earn:prize];
    return prize;
}
@end
