#pragma once

#import "Shared.h"

// The local wallet commits credits, ownership and equipment in the same write.
@interface ShopWallet : NSObject
+ (instancetype)current;
+ (instancetype)walletForGame:(NSString *)game;
- (instancetype)initWithURL:(NSURL *)url;
- (NSInteger)balanceForCatalog:(const ShopCatalog *)catalog;
- (NSUInteger)recordMission:(NSString *)mission stars:(NSUInteger)stars catalog:(const ShopCatalog *)catalog;
- (BOOL)deliverCredits:(NSInteger)amount transaction:(uint64_t)transaction;
- (BOOL)deliverCredits:(NSInteger)amount transactionIdentifier:(NSString *)identifier;
- (CampaignHangarLoadout)loadout;
@end

typedef struct {
    NSInteger balance;
    BOOL owned, equipped, unlocked, canActivate;
} ShopOffer;

ShopOffer ShopOfferForItem(ShopWallet *wallet, const ShopCatalog *catalog, const ShopItem *item);
BOOL ShopActivateItem(ShopWallet *wallet, const ShopCatalog *catalog, const ShopItem *item);
