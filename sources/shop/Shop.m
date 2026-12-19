#import "Shop.h"
#import "shop-core/ShopCore.h"
#import "Story.h"

typedef struct {
    NSNumber *credits;
    NSSet<NSNumber *> *purchased;
    NSSet<NSString *> *transactions;
    NSDictionary<NSString *, NSNumber *> *missionStars;
    CampaignHangarLoadout loadout;
} WalletState;

@interface ShopWallet ()
- (CampaignHangarLoadout)loadoutForCatalog:(const ShopCatalog *)catalog;
- (ShopOffer)offerForItem:(const ShopItem *)item catalog:(const ShopCatalog *)catalog;
- (BOOL)activateItem:(const ShopItem *)item catalog:(const ShopCatalog *)catalog;
@end

@implementation ShopWallet {
    NSURL *_url;
#if TARGET_OS_TV
    NSString *_defaultsKey;
#endif
    WalletState _state;
    BOOL _readable;
}

+ (instancetype)current { return [self walletForGame:FSGame()]; }

+ (instancetype)walletForGame:(NSString *)game {
    static NSMutableDictionary<NSString *, ShopWallet *> *wallets;
    @synchronized (self) {
        if (!wallets) wallets = [NSMutableDictionary dictionary];
        ShopWallet *wallet = wallets[game];
        if (!wallet) {
#if TARGET_OS_TV
            wallet = [[self alloc] initWithDefaultsKey:[@"SFHangarWallet." stringByAppendingString:game]];
#else
            NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                                   inDomains:NSUserDomainMask].firstObject;
            NSURL *directory = [support URLByAppendingPathComponent:game isDirectory:YES];
            wallet = [[self alloc] initWithURL:[directory URLByAppendingPathComponent:@"hangar.json"]];
#endif
            wallets[game] = wallet;
        }
        return wallet;
    }
}

#if TARGET_OS_TV
- (instancetype)initWithDefaultsKey:(NSString *)key {
    if ((self = [super init])) {
        _defaultsKey = [key copy];
        id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
        [self loadData:[value isKindOfClass:NSData.class] ? value : nil missing:value == nil];
    }
    return self;
}
#endif

- (instancetype)initWithURL:(NSURL *)url {
    if ((self = [super init])) {
        _url = url;
        NSError *error;
        NSData *bytes = [NSData dataWithContentsOfURL:url options:0 error:&error];
        BOOL missing = !bytes && error.code == NSFileReadNoSuchFileError && [error.domain isEqualToString:NSCocoaErrorDomain];
        [self loadData:bytes missing:missing];
    }
    return self;
}

- (void)loadData:(NSData *)bytes missing:(BOOL)missing {
    id data = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil] : nil;
    _readable = missing || [data isKindOfClass:NSDictionary.class];
    if (!_readable) NSLog(@"Cannot read shop wallet");
    _state.credits = JSONNumber(data, @"credits");
    _state.purchased = [NSSet setWithArray:JSONArray(data, @"purchased") ?: @[]];
    NSMutableSet<NSString *> *transactions = [NSMutableSet set];
    for (id value in JSONArray(data, @"transactions") ?: @[]) {
        if ([value isKindOfClass:NSString.class]) [transactions addObject:value];
        else if ([value isKindOfClass:NSNumber.class]) [transactions addObject:[value stringValue]];
    }
    _state.transactions = [transactions copy];
    _state.loadout = (CampaignHangarLoadout){
        .ship = JSONInt(data, @"ship", 0), .enabled = true,
        .upgrades = JSONNumber(data, @"equipped") ? [data[@"equipped"] unsignedIntValue] :
            (JSONInt(data, @"upgrades", 0) & 31u) << 3,
    };
    NSMutableDictionary *stars = [JSONObject(data, @"missionStars") mutableCopy] ?: [NSMutableDictionary dictionary];
    // The first iOS wallet recorded completion without recording stars.
    for (NSString *mission in JSONStrings(data, @"rewardedMissions")) if (!stars[mission]) stars[mission] = @3;
    _state.missionStars = [stars copy];
}

// Call with the wallet locked. A failed write leaves the live balance and inventory intact.
- (BOOL)commit:(WalletState)state {
    if (!_readable) return NO;
    NSError *error;
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{
        @"credits": state.credits, @"purchased": state.purchased.allObjects,
        @"transactions": state.transactions.allObjects, @"missionStars": state.missionStars,
        @"ship": @(state.loadout.ship), @"equipped": @(state.loadout.upgrades),
    } options:0 error:&error];
    if (!data) {
        NSLog(@"Cannot encode shop wallet: %@", error.localizedDescription);
        return NO;
    }
#if TARGET_OS_TV
    // Apple TV's app files are purgeable. Store the complete wallet as one preference.
    if (_defaultsKey) [NSUserDefaults.standardUserDefaults setObject:data forKey:_defaultsKey];
    else
#endif
    if (![NSFileManager.defaultManager createDirectoryAtURL:_url.URLByDeletingLastPathComponent
                                        withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![data writeToURL:_url options:NSDataWritingAtomic error:&error]) {
        NSLog(@"Cannot save shop wallet %@: %@", _url.lastPathComponent, error.localizedDescription);
        return NO;
    }
    _state = state;
    return YES;
}

- (NSInteger)balanceForCatalog:(const ShopCatalog *)catalog {
    @synchronized (self) { return _state.credits ? MAX(0, _state.credits.integerValue) : catalog ? catalog->startingCredits : 0; }
}

- (NSUInteger)recordMission:(NSString *)mission stars:(NSUInteger)stars catalog:(const ShopCatalog *)catalog {
    if (!catalog || !mission.length || !stars) return 0;
    @synchronized (self) {
        NSInteger previous = MAX(0, MIN(3, JSONInt(_state.missionStars, mission, 0)));
        NSInteger best = MIN(stars, (NSUInteger)3);
        if (best <= previous) return 0;
        NSInteger reward = (previous ? 0 : catalog->missionCredits) + (best - previous) * (NSInteger)catalog->starCredits;
        NSInteger balance = [self balanceForCatalog:catalog];
        if (reward > NSIntegerMax - balance) return 0;
        WalletState updated = _state;
        NSMutableDictionary *missions = [_state.missionStars mutableCopy];
        missions[mission] = @(best);
        updated.missionStars = [missions copy];
        updated.credits = @(balance + reward);
        return [self commit:updated] ? reward : 0;
    }
}

- (BOOL)deliverCredits:(NSInteger)amount transaction:(uint64_t)transaction {
    return [self deliverCredits:amount transactionIdentifier:[@(transaction) stringValue]];
}

- (BOOL)deliverCredits:(NSInteger)amount transactionIdentifier:(NSString *)identifier {
    if (amount <= 0 || !identifier.length) return NO;
    @synchronized (self) {
        if ([_state.transactions containsObject:identifier]) return YES;
        NSInteger balance = [self balanceForCatalog:ShopCatalogCurrent()];
        if (amount > NSIntegerMax - balance) return NO;
        WalletState updated = _state;
        updated.credits = @(balance + amount);
        updated.transactions = [_state.transactions setByAddingObject:identifier];
        return [self commit:updated];
    }
}

- (CampaignHangarLoadout)loadout {
    @synchronized (self) { return [self loadoutForCatalog:ShopCatalogCurrent()]; }
}

- (CampaignHangarLoadout)loadoutForCatalog:(const ShopCatalog *)catalog {
    CampaignHangarLoadout loadout = _state.loadout;
    if (catalog && !ShopCatalogShip(catalog, loadout.ship)) loadout.ship = catalog->startingShip;
    return loadout;
}

- (ShopOffer)offerForItem:(const ShopItem *)item catalog:(const ShopCatalog *)catalog {
    @synchronized (self) {
        NSInteger balance = [self balanceForCatalog:catalog];
        CampaignHangarLoadout loadout = [self loadoutForCatalog:catalog];
        BOOL equipped = item->choice ? loadout.ship == item->identifier :
            (loadout.upgrades & (1u << item->identifier)) != 0;
        BOOL purchased = [_state.purchased containsObject:@(item->identifier)];
        NSUInteger cleared = _state.missionStars.count;
        if (item->choice && item->unlock > 0) {
            ProgressSave *story = ProgressSnapshot();
            cleared = MAX(cleared, MAX(story.completed, story.unlocked - 1));
        }
        BOOL unlocked = purchased || equipped || cleared >= (NSUInteger)item->unlock;
        BOOL owned = purchased || (unlocked && item->price == 0);
        int64_t remaining;
        BOOL canActivate = _readable && unlocked && !(item->choice && equipped) &&
            ShopCheckout(balance, owned ? 0 : item->price, 0, 1, &remaining);
        return (ShopOffer){balance, owned, equipped, unlocked, canActivate};
    }
}

- (BOOL)activateItem:(const ShopItem *)item catalog:(const ShopCatalog *)catalog {
    @synchronized (self) {
        ShopOffer offer = [self offerForItem:item catalog:catalog];
        if (!offer.canActivate) return NO;
        int64_t remaining;
        if (!ShopCheckout(offer.balance, offer.owned ? 0 : item->price, 0, 1, &remaining)) return NO;
        WalletState updated = _state;
        updated.credits = @(remaining);
        if (!offer.owned) updated.purchased = [_state.purchased setByAddingObject:@(item->identifier)];
        if (item->choice) updated.loadout.ship = item->identifier;
        else if (offer.equipped) updated.loadout.upgrades &= ~(1u << item->identifier);
        else {
            for (int i = 0; item->slot.length && i < catalog->count; i++) {
                const ShopItem *other = &catalog->items[i];
                if ([item->slot isEqualToString:other->slot])
                    updated.loadout.upgrades &= ~(1u << other->identifier);
            }
            updated.loadout.upgrades |= 1u << item->identifier;
        }
        return [self commit:updated];
    }
}
@end

ShopOffer ShopOfferForItem(ShopWallet *wallet, const ShopCatalog *catalog, const ShopItem *item) {
    return [wallet offerForItem:item catalog:catalog];
}

BOOL ShopActivateItem(ShopWallet *wallet, const ShopCatalog *catalog, const ShopItem *item) {
    return [wallet activateItem:item catalog:catalog];
}
