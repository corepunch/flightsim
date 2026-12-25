#pragma once
#import "BreachMonster.h"

typedef NS_ENUM(uint8_t, BreachCampaignMorph) {
    BreachLantern, BreachClamp, BreachPrism, BreachBurrower, BreachHarrier, BreachRegent, BreachCrawler
};
@interface BreachCampaignArt : NSObject
- (instancetype)initWithURL:(NSURL *)url morph:(BreachCampaignMorph)morph;
- (BreachMonster *)makeActorAtScale:(float)scale;
@end
