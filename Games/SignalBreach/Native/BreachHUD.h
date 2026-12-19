#pragma once
#import <SpriteKit/SpriteKit.h>
#import "Input.h"
#import "../Game/BreachRules.h"

typedef NS_ENUM(int, BreachPage) {
    BreachTitle, BreachAction, BreachPause, BreachUpgrades, BreachVictory, BreachDefeat, BreachUnavailable,
};
static inline BOOL BreachPageIsPaused(BreachPage page) { return page == BreachPause || page == BreachUpgrades; }
typedef struct { uint32_t targetID; CGPoint centre; CGFloat radius; } BreachAimReadout;

@interface BreachHUD : SKScene <ScreenInput>
@property(nonatomic) BreachPage page;
@property(nonatomic,copy) NSString *levelLocation;
@property(nonatomic,copy) NSString *levelBriefing;
@property(nonatomic,copy) NSArray<NSString *> *levelSectors;
@property(nonatomic, readonly) BOOL deployRequested;
@property(nonatomic, readonly) BreachOffer purchaseRequested;
- (void)updateGame:(const BreachGame *)game;
- (void)showAim:(BreachAimReadout)aim dt:(float)dt;
- (void)clearRequest;
@end
